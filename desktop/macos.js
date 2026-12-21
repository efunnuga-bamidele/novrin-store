// Installs Mac apps: the .app inside a verified .dmg or .zip goes into a folder. No Electron here, so it can be
// tested with plain Node; `run` (which runs hdiutil, ditto, open) can be swapped for a stand-in.
"use strict";

const { execFile, spawn } = require("node:child_process");
const fs = require("node:fs");
const fsp = require("node:fs/promises");
const os = require("node:os");
const path = require("node:path");

function runTool(cmd, args) {
  return new Promise((resolve, reject) => {
    const child = execFile(cmd, args, (err, stdout, stderr) =>
      (err ? reject(new Error(`${cmd} failed: ${String(stderr || err.message).trim()}`)) : resolve(stdout)));
    child.stdin.end(); // a disk image with a licence prompt fails instead of waiting for an answer
  });
}

/** The one .app at the top of dir (or inside a single top folder). */
async function findApp(dir) {
  let entries = await fsp.readdir(dir, { withFileTypes: true });
  let apps = entries.filter((e) => e.isDirectory() && e.name.endsWith(".app"));
  const folders = entries.filter((e) => e.isDirectory() && !e.name.startsWith(".") && e.name !== "__MACOSX");
  if (!apps.length && folders.length === 1) {
    dir = path.join(dir, folders[0].name);
    entries = await fsp.readdir(dir, { withFileTypes: true });
    apps = entries.filter((e) => e.isDirectory() && e.name.endsWith(".app"));
  }
  if (apps.length !== 1) throw new Error(apps.length ? `The download holds ${apps.length} apps; expected one.` : "The download doesn't contain a Mac app (.app).");
  return path.join(dir, apps[0].name);
}

/** Copies the .app out of a .dmg or .zip into a new hidden folder inside dir. Returns { staging, app }. */
async function stageMacApp(file, dir, run = runTool) {
  await fsp.mkdir(dir, { recursive: true });
  const staging = await fsp.mkdtemp(path.join(dir, ".novrin-staging-"));
  try {
    if (/\.dmg$/i.test(file)) {
      const mnt = await fsp.mkdtemp(path.join(os.tmpdir(), "novrin-mnt-"));
      try {
        await run("hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mnt, file]);
        try {
          const src = await findApp(mnt);
          await run("ditto", [src, path.join(staging, path.basename(src))]);
        } finally {
          await run("hdiutil", ["detach", mnt, "-force"]);
        }
      } finally {
        await fsp.rm(mnt, { recursive: true, force: true });
      }
    } else if (/\.zip$/i.test(file)) {
      await run("ditto", ["-x", "-k", file, staging]);
    } else {
      throw new Error(`${path.basename(file)} isn't a .dmg or .zip.`);
    }
    return { staging, app: await findApp(staging) };
  } catch (e) {
    await fsp.rm(staging, { recursive: true, force: true });
    throw e;
  }
}

const ARCH_NAMES = { arm64: "Apple Silicon", x86_64: "Intel" };

/** Reads one key from the bundle's Info.plist. */
async function plistValue(appPath, key, run) {
  return String(await run("plutil", ["-extract", key, "raw", "-o", "-", path.join(appPath, "Contents", "Info.plist")])).trim();
}

/**
 * Refuses a bundle this Mac can't run (its main executable lacks this Mac's architecture) or, when bundleId is
 * given, a bundle that isn't that app. arch is Node's process.arch; an x64 copy under Rosetta asks for x86_64.
 */
async function checkMacApp(appPath, { name, arch = process.arch, bundleId } = {}, run = runTool) {
  const label = name || path.basename(appPath, ".app");
  if (bundleId) {
    const id = await plistValue(appPath, "CFBundleIdentifier", run).catch(() => "");
    if (id !== bundleId) throw new Error(`The download isn't ${label} (it is ${id || "an unknown app"}).`);
  }
  const exe = path.join(appPath, "Contents", "MacOS", await plistValue(appPath, "CFBundleExecutable", run));
  const archs = String(await run("lipo", ["-archs", exe])).trim().split(/\s+/).filter(Boolean);
  // lipo can name variants (arm64e, x86_64h); group them by family.
  const families = [...new Set(archs.map((x) => (x.startsWith("arm64") ? "arm64" : x.startsWith("x86_64") ? "x86_64" : x)))];
  if (families.includes(arch === "arm64" ? "arm64" : "x86_64")) return archs;
  const only = families.length === 1 && ARCH_NAMES[families[0]];
  throw new Error(only ? `This version of ${label} is for ${only} Macs only.`
    : `This version of ${label} doesn't run on this Mac (it is built for ${archs.join(", ") || "no known Mac"}).`);
}

/** stageMacApp, then checkMacApp on the result; the staging folder is removed if the check fails. */
async function stageCheckedApp(file, dir, opts = {}, run = runTool) {
  const staged = await stageMacApp(file, dir, run);
  try {
    await checkMacApp(staged.app, opts, run);
    return staged;
  } catch (e) {
    await fsp.rm(staged.staging, { recursive: true, force: true });
    throw e;
  }
}

/** Whether a running process's executable lives inside the bundle appPath. */
async function appIsRunning(appPath, run = runTool) {
  let real;
  try { real = await fsp.realpath(appPath); } catch { return false; }
  const prefix = `${real}/`.toLowerCase(); // APFS is case-insensitive by default; a false "running" only delays an update
  const out = String(await run("ps", ["-axo", "comm="]));
  return out.split("\n").some((line) => line.trim().toLowerCase().startsWith(prefix));
}

/** True when a and b are the same file or folder on disk (e.g. two spellings on a case-insensitive volume). */
async function samePlace(a, b) {
  try {
    const [x, y] = await Promise.all([fsp.stat(a), fsp.stat(b)]);
    return x.ino === y.ino && x.dev === y.dev;
  } catch { return false; }
}

/**
 * After an app was installed as dest, removes its previous copy prevPath unless that is dest itself under another
 * spelling ("Novrin Chat.app" vs "Novrin chat.app" on a case-insensitive volume). Returns whether it removed it.
 */
async function removeOldCopy(prevPath, dest) {
  if (!prevPath || await samePlace(prevPath, dest) || !fs.existsSync(prevPath)) return false;
  await fsp.rm(prevPath, { recursive: true, force: true });
  return true;
}

/** A comparable key for a path that may not exist yet: its folder resolved on disk, the whole lowercased. */
function placeKey(p) {
  let dir = path.resolve(path.dirname(p));
  try { dir = fs.realpathSync.native(dir); } catch { /* not created yet */ }
  return path.join(dir, path.basename(p)).toLowerCase();
}

/** The id of another installed app (records: id -> { exec }) that already lives at dest, or null. */
function ownerOf(dest, records, selfId) {
  const key = placeKey(dest);
  for (const [id, rec] of Object.entries(records || {})) {
    if (id !== selfId && rec?.exec && placeKey(rec.exec) === key) return id;
  }
  return null;
}

/**
 * Installs the .app from file as dest (e.g. ~/Applications/Novrin/Name.app), replacing any older copy.
 * opts: name (for messages), arch (defaults to this Mac's). Refuses an app built for another Mac, and refuses to
 * replace a copy that is running.
 */
async function installMacApp(file, dest, run = runTool, opts = {}) {
  const name = opts.name || path.basename(dest, ".app");
  const { staging, app } = await stageCheckedApp(file, path.dirname(dest), { ...opts, name }, run);
  try {
    if (await appIsRunning(dest, run)) throw new Error(`Quit ${name} first, then update.`);
    await fsp.rm(`${dest}.old`, { recursive: true, force: true });
    if (fs.existsSync(dest)) await fsp.rename(dest, `${dest}.old`);
    await fsp.rename(app, dest);
    await fsp.rm(`${dest}.old`, { recursive: true, force: true });
  } finally {
    await fsp.rm(staging, { recursive: true, force: true });
  }
  return dest;
}

const SELF_ID = "org.novrin.store.desktop";

/** Stages a Novrin Store update next to the running bundle, checked to be Novrin Store for this Mac. */
async function stageSelfUpdate(file, bundle, run = runTool, opts = {}) {
  try {
    return await stageCheckedApp(file, path.dirname(bundle), { name: "Novrin Store", bundleId: SELF_ID, ...opts }, run);
  } catch (e) {
    if (e.code === "EACCES" || e.code === "EPERM") {
      throw new Error("Novrin Store can't update itself in this folder. Move it to Applications in your home folder, or update it from the website.");
    }
    throw e;
  }
}

function openMacApp(appPath, run = runTool) {
  return run("open", ["-a", appPath]);
}

// Waits for pid to exit, puts the staged app in place of the current one, then opens it.
// If the second move fails, the old app is put back so there is always a working copy.
const SWAP_SCRIPT = `pid=$1; cur=$2; new=$3; staging=$4
while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
rm -rf "$cur.old" && mv "$cur" "$cur.old" || exit 1
if mv "$new" "$cur"; then rm -rf "$cur.old"; else mv "$cur.old" "$cur"; fi
rm -rf "$staging"
open "$cur"`;

/** After process pid exits, replaces the app bundle `current` with `staged` and relaunches it. */
function scheduleSwap(pid, current, staged, staging) {
  const child = spawn("/bin/sh", ["-c", SWAP_SCRIPT, "sh", String(pid), current, staged, staging], { detached: true, stdio: "ignore" });
  child.unref();
  return child;
}

module.exports = {
  runTool, findApp, stageMacApp, checkMacApp, stageCheckedApp, appIsRunning, removeOldCopy, ownerOf, installMacApp,
  stageSelfUpdate, openMacApp, scheduleSwap,
};
