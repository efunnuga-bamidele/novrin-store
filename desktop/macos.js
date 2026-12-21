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

/** Installs the .app from file as dest (e.g. ~/Applications/Novrin/Name.app), replacing any older copy. */
async function installMacApp(file, dest, run = runTool) {
  const { staging, app } = await stageMacApp(file, path.dirname(dest), run);
  try {
    await fsp.rm(`${dest}.old`, { recursive: true, force: true });
    if (fs.existsSync(dest)) await fsp.rename(dest, `${dest}.old`);
    await fsp.rename(app, dest);
    await fsp.rm(`${dest}.old`, { recursive: true, force: true });
  } finally {
    await fsp.rm(staging, { recursive: true, force: true });
  }
  return dest;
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

module.exports = { runTool, findApp, stageMacApp, installMacApp, openMacApp, scheduleSwap };
