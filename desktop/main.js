// Novrin Store for desktop (Linux, Windows and Mac).
// The window shows the store UI (a copy of site/); this process downloads, verifies, installs and updates apps.
// The renderer can only name an app id: every URL, file name and checksum comes from the catalog fetched here.
"use strict";

const { app, BrowserWindow, ipcMain, shell, Notification, nativeImage } = require("electron");
const { spawn, execFile } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const fsp = require("node:fs/promises");
const os = require("node:os");
const path = require("node:path");
const { downloadVerified, verifyFile } = require("./download");
const mac = require("./macos");
const { pipeline } = require("node:stream/promises");

const SITE_URL = process.env.NOVRIN_SITE_URL || "https://efunnuga-bamidele.github.io/novrin-store/";
const CATALOG_URL = new URL("catalog.json", SITE_URL).href;
const PLATFORM = process.platform === "win32" ? "windows" : process.platform === "darwin" ? "macos" : "linux";
const CHECK_EVERY_MS = 6 * 60 * 60 * 1000;
const BACKGROUND = process.argv.includes("--background");
const HOME = os.homedir();

const APPS_DIR = PLATFORM === "windows"
  ? path.join(process.env.LOCALAPPDATA || path.join(HOME, "AppData", "Local"), "Programs", "Novrin")
  : path.join(HOME, "Applications", "Novrin");
const LINUX_DESKTOP_DIR = path.join(HOME, ".local", "share", "applications");
const LINUX_ICON_DIR = path.join(HOME, ".local", "share", "icons", "hicolor", "256x256", "apps");
const START_MENU = path.join(process.env.APPDATA || "", "Microsoft", "Windows", "Start Menu", "Programs", "Novrin");

let win = null;
let catalog = null;
const busy = new Set();

/* ---------------- small persistent stores ---------------- */

function jsonStore(name, defaults) {
  const file = path.join(app.getPath("userData"), name);
  let data;
  try { data = { ...defaults, ...JSON.parse(fs.readFileSync(file, "utf8")) }; } catch { data = { ...defaults }; }
  return {
    get: () => data,
    save(next) {
      data = next;
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(`${file}.tmp`, JSON.stringify(data, null, 2));
      fs.renameSync(`${file}.tmp`, file);
    },
  };
}
let installedDb, settingsDb;

/* ---------------- catalog ---------------- */

async function loadCatalog() {
  const res = await fetch(CATALOG_URL, { cache: "no-store" });
  if (!res.ok) throw new Error(`Couldn't reach the store (HTTP ${res.status}).`);
  catalog = await res.json();
  return catalog;
}
function findApp(id) {
  const a = catalog?.apps.find((x) => x.id === id);
  if (!a) throw new Error("That app isn't in the store catalog.");
  return a;
}

/* ---------------- install kinds ---------------- */

function kindOf(fileName) {
  const n = fileName.toLowerCase();
  if (PLATFORM === "linux") {
    if (n.endsWith(".appimage")) return "appimage";
    if (/\.(deb|rpm|flatpak|flatpakref)$/.test(n)) return "package";
  }
  if (PLATFORM === "windows") {
    if (n.endsWith(".zip")) return "zip";
    if (/\.(exe|msi|msix|appx)$/.test(n)) return "installer";
  }
  if (PLATFORM === "macos") {
    if (/\.(dmg|zip)$/.test(n)) return "macapp"; // the .app inside goes to ~/Applications/Novrin
    if (n.endsWith(".pkg")) return "installer";
  }
  return "file";
}
const SILENT_KINDS = new Set(["appimage", "zip", "macapp"]); // can be updated without the user clicking through anything
const capabilities = (rec) => ({
  version: rec.version,
  kind: rec.kind,
  canOpen: Boolean(rec.exec),
  canUninstall: SILENT_KINDS.has(rec.kind),
});

/* ---------------- download + verify ---------------- */

function progress(id, label, extra = {}) {
  win?.webContents.send("novrin:progress", { id, label, ...extra });
}

function download(id, rel, dest) {
  return downloadVerified(rel, dest, (pct) => progress(id, pct == null ? "Downloading…" : `Downloading ${pct}%`));
}

function tempPath(fileName) {
  return path.join(app.getPath("temp"), `novrin-${process.pid}-${crypto.randomBytes(4).toString("hex")}`, path.basename(fileName));
}

/* ---------------- platform installers ---------------- */

const safeName = (s) => s.replace(/[^\w .()-]/g, "").trim() || "App";

async function iconFile(a) {
  const src = a.icon || a.iconUrl;
  if (!src) return null;
  try {
    const res = await fetch(new URL(src, SITE_URL));
    if (!res.ok) return null;
    const buf = Buffer.from(await res.arrayBuffer());
    const dir = PLATFORM === "linux" ? LINUX_ICON_DIR : path.join(APPS_DIR, "_icons");
    await fsp.mkdir(dir, { recursive: true });
    const ext = PLATFORM === "windows" ? ".ico" : ".png";
    const file = path.join(dir, `novrin-${a.id}${ext}`);
    // Windows shortcuts want .ico; Electron can produce PNG only, which Windows 10+ accepts inside an .ico wrapper.
    await fsp.writeFile(file, PLATFORM === "windows" ? pngToIco(nativeImage.createFromBuffer(buf).resize({ width: 256 }).toPNG()) : buf);
    return file;
  } catch { return null; }
}

function pngToIco(png) {
  const head = Buffer.alloc(22);
  head.writeUInt16LE(0, 0); head.writeUInt16LE(1, 2); head.writeUInt16LE(1, 4);
  head.writeUInt8(0, 6); head.writeUInt8(0, 7); head.writeUInt8(0, 8); head.writeUInt8(0, 9);
  head.writeUInt16LE(1, 10); head.writeUInt16LE(32, 12); head.writeUInt32LE(png.length, 14); head.writeUInt32LE(22, 18);
  return Buffer.concat([head, png]);
}

function linuxDesktopEntry(a, exec, icon) {
  const esc = (s) => String(s).replace(/[\r\n]/g, " ");
  return ["[Desktop Entry]", "Type=Application", `Name=${esc(a.name)}`, `Comment=${esc(a.tagline || "")}`,
    `Exec="${exec.replace(/"/g, '\\"')}" %U`, `Icon=${icon || "application-x-executable"}`, "Terminal=false",
    `Categories=${a.category === "Games" ? "Game;" : "Utility;"}`, `X-Novrin-App=${a.id}`, ""].join("\n");
}

async function installAppImage(a, rel, file) {
  await fsp.mkdir(APPS_DIR, { recursive: true });
  const dest = path.join(APPS_DIR, `${a.id}.AppImage`);
  await fsp.copyFile(file, `${dest}.new`);
  await fsp.chmod(`${dest}.new`, 0o755);
  await fsp.rename(`${dest}.new`, dest); // atomic: a running copy keeps its old inode
  const icon = await iconFile(a);
  await fsp.mkdir(LINUX_DESKTOP_DIR, { recursive: true });
  await fsp.writeFile(path.join(LINUX_DESKTOP_DIR, `novrin-${a.id}.desktop`), linuxDesktopEntry(a, dest, icon));
  execFile("update-desktop-database", [LINUX_DESKTOP_DIR], () => {});
  return { exec: dest, files: [dest, path.join(LINUX_DESKTOP_DIR, `novrin-${a.id}.desktop`), icon].filter(Boolean) };
}

function powershell(script) {
  return new Promise((resolve, reject) => {
    execFile("powershell.exe", ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script],
      { windowsHide: true }, (err, _out, stderr) => (err ? reject(new Error(stderr || err.message)) : resolve()));
  });
}

async function findMainExe(dir, a) {
  const exes = [];
  async function walk(d, depth) {
    for (const e of await fsp.readdir(d, { withFileTypes: true })) {
      const p = path.join(d, e.name);
      if (e.isDirectory() && depth < 3) await walk(p, depth + 1);
      else if (e.isFile() && /\.exe$/i.test(e.name) && !/^(unins|uninstall|crashpad|elevate|update|setup)/i.test(e.name)) {
        exes.push({ p, size: (await fsp.stat(p)).size, name: e.name.toLowerCase() });
      }
    }
  }
  await walk(dir, 0);
  const words = `${a.name} ${a.id}`.toLowerCase().split(/[^a-z0-9]+/).filter((w) => w.length > 2);
  exes.sort((x, y) => (words.filter((w) => y.name.includes(w)).length - words.filter((w) => x.name.includes(w)).length) || y.size - x.size);
  return exes[0]?.p || null;
}

async function installZip(a, rel, file) {
  const dest = path.join(APPS_DIR, a.id);
  const staging = `${dest}.new`;
  await fsp.rm(staging, { recursive: true, force: true });
  await fsp.mkdir(staging, { recursive: true });
  const q = (s) => `'${s.replace(/'/g, "''")}'`;
  progress(a.id, "Installing…");
  await powershell(`Expand-Archive -LiteralPath ${q(file)} -DestinationPath ${q(staging)} -Force`);
  // A zip with a single top folder: use what's inside it.
  const top = await fsp.readdir(staging, { withFileTypes: true });
  const root = top.length === 1 && top[0].isDirectory() ? path.join(staging, top[0].name) : staging;
  await fsp.rm(`${dest}.old`, { recursive: true, force: true });
  if (fs.existsSync(dest)) await fsp.rename(dest, `${dest}.old`).catch(() => { throw new Error(`Close ${a.name} and try again.`); });
  await fsp.rename(root, dest);
  await fsp.rm(staging, { recursive: true, force: true });
  await fsp.rm(`${dest}.old`, { recursive: true, force: true }).catch(() => {});
  const exe = await findMainExe(dest, a);
  const files = [dest];
  if (exe) {
    await fsp.mkdir(START_MENU, { recursive: true });
    const lnk = path.join(START_MENU, `${safeName(a.name)}.lnk`);
    const icon = await iconFile(a);
    shell.writeShortcutLink(lnk, { target: exe, cwd: path.dirname(exe), description: a.tagline || a.name, ...(icon ? { icon, iconIndex: 0 } : {}) });
    files.push(lnk);
  }
  return { exec: exe, files };
}

const macDest = (a) => path.join(APPS_DIR, `${safeName(a.name)}.app`);

/** Before downloading: refuse a Mac install that would overwrite another app's folder or a running copy. */
async function checkMacTarget(a, prev) {
  const dest = macDest(a);
  const other = mac.ownerOf(dest, installedDb.get(), a.id);
  if (other) {
    const otherName = catalog?.apps.find((x) => x.id === other)?.name || other;
    throw new Error(`${a.name} would be installed as ${path.basename(dest)}, which ${otherName} already uses. Uninstall ${otherName} first.`);
  }
  for (const p of new Set([dest, prev?.exec].filter(Boolean))) {
    if (await mac.appIsRunning(p)) throw new Error(`Quit ${a.name} first, then update.`);
  }
}

async function installMacApp(a, rel, file, prev) {
  const dest = macDest(a);
  await mac.installMacApp(file, dest, undefined, { name: a.name });
  // The app's name in the store changed since the last install: don't leave the old copy behind
  // (unless the "old" path is the new copy under another spelling on a case-insensitive disk).
  if (prev?.kind === "macapp") await mac.removeOldCopy(prev.exec, dest);
  return { exec: dest, files: [dest] };
}

async function handOff(a, rel, file, where) {
  // Installers and system packages: keep the file and hand it to the system's own installer.
  const keep = path.join(where, path.basename(rel.fileName));
  await fsp.mkdir(where, { recursive: true });
  await fsp.copyFile(file, keep);
  const err = await shell.openPath(keep);
  if (err) throw new Error(`Downloaded to ${keep}, but it couldn't be opened: ${err}`);
  return { exec: null, files: [], handedOff: keep };
}

/* ---------------- actions ---------------- */

async function install(id, { quiet = false } = {}) {
  if (busy.has(id)) throw new Error("Already working on this app.");
  busy.add(id);
  const a = findApp(id);
  const rel = a.releases[PLATFORM];
  let tmp;
  try {
    if (!rel) throw new Error(`${a.name} isn't available for ${{ windows: "Windows", macos: "Mac" }[PLATFORM] || "Linux"}.`);
    if (rel.installGuide) throw new Error(`${a.name} needs a few setup steps. Use "How to install".`);
    const kind = kindOf(rel.fileName);
    if (kind === "macapp") await checkMacTarget(a, installedDb.get()[id]);
    progress(id, "Starting…");
    tmp = tempPath(rel.fileName);
    const sha = await download(id, rel, tmp);
    progress(id, "Installing…");
    let out;
    const prev = installedDb.get()[id];
    if (kind === "appimage") out = await installAppImage(a, rel, tmp);
    else if (kind === "zip") out = await installZip(a, rel, tmp);
    else if (kind === "macapp") out = await installMacApp(a, rel, tmp, prev);
    else if (kind === "installer") out = await handOff(a, rel, tmp, path.join(app.getPath("downloads"), "Novrin"));
    else out = await handOff(a, rel, tmp, path.join(app.getPath("downloads"), "Novrin"));
    const db = installedDb.get();
    db[id] = { version: rel.versionName, kind, exec: out.exec, files: out.files, sha256: sha, fileName: rel.fileName, installedAt: new Date().toISOString() };
    installedDb.save(db);
    win?.webContents.send("novrin:installed-changed");
    const verb = prev ? "updated to" : "installed:";
    const message = out.handedOff
      ? `${a.name}: the installer has opened. Finish it there. (Saved in ${path.dirname(out.handedOff)})`
      : `${a.name} ${verb} ${rel.versionName}`.replace(" installed:", " is installed,") + (prev ? "" : " version " + rel.versionName);
    if (quiet) notify(`${a.name} updated`, `Now on version ${rel.versionName}.`);
    return { message: out.handedOff ? message : prev ? `${a.name} updated to ${rel.versionName}.` : `${a.name} is installed. ${PLATFORM === "macos" ? "Find it with Spotlight or in Launchpad." : "Find it in your app menu."}` };
  } finally {
    busy.delete(id);
    progress(id, "", { done: true });
    if (tmp) fsp.rm(path.dirname(tmp), { recursive: true, force: true }).catch(() => {});
  }
}

async function openGuide(id) {
  const rel = findApp(id).releases[PLATFORM];
  const url = rel?.installGuide;
  if (!url || !url.startsWith("https://")) throw new Error("This app has no setup guide.");
  await shell.openExternal(url);
}

async function uninstall(id) {
  const db = installedDb.get();
  const rec = db[id];
  if (!rec) return { message: "Not installed." };
  if (!SILENT_KINDS.has(rec.kind)) throw new Error("This app was installed by its own installer. Remove it from your system settings.");
  for (const f of rec.files || []) await fsp.rm(f, { recursive: true, force: true });
  delete db[id];
  installedDb.save(db);
  return { message: `${findApp(id).name} was removed.` };
}

async function openApp(id) {
  const rec = installedDb.get()[id];
  if (!rec?.exec || !fs.existsSync(rec.exec)) throw new Error("Couldn't find the installed app. Try reinstalling it.");
  if (rec.kind === "macapp") return void await mac.openMacApp(rec.exec);
  const child = spawn(rec.exec, [], { detached: true, stdio: "ignore", cwd: path.dirname(rec.exec) });
  child.on("error", () => {});
  child.unref();
}

/* ---------------- the store updating itself ---------------- */

function newer(latest, current) {
  const a = String(latest || "").split(/[^0-9]+/).filter(Boolean).map(Number);
  const b = String(current || "").split(/[^0-9]+/).filter(Boolean).map(Number);
  if (!a.length || !b.length) return Boolean(latest) && latest !== current;
  for (let i = 0; i < Math.max(a.length, b.length); i++) if ((a[i] || 0) !== (b[i] || 0)) return (a[i] || 0) > (b[i] || 0);
  return false;
}

async function selfUpdate() {
  await loadCatalog();
  const rel = findApp("novrin-store").releases[PLATFORM];
  if (!rel || !newer(rel.versionName, app.getVersion())) return { message: "Novrin Store is up to date." };
  const tmp = tempPath(rel.fileName);
  await download("novrin-store", rel, tmp);
  if (PLATFORM === "linux" && process.env.APPIMAGE) {
    const me = process.env.APPIMAGE;
    await fsp.copyFile(tmp, `${me}.new`);
    await verifyFile(`${me}.new`, rel);
    await fsp.chmod(`${me}.new`, 0o755);
    await fsp.rename(`${me}.new`, me);
    // Start the new file once this copy has exited and released the single-instance lock.
    // (app.relaunch starts it too early: it sees this copy still running and quits.)
    const env = { ...process.env };
    for (const k of ["APPIMAGE", "APPDIR", "ARGV0", "OWD"]) delete env[k];
    if (env.LD_LIBRARY_PATH?.includes(process.env.APPDIR || "\0")) delete env.LD_LIBRARY_PATH;
    spawn("/bin/sh", ["-c", 'sleep 2; exec "$0"', me], { detached: true, stdio: "ignore", env }).unref();
    app.exit(0);
  } else if (PLATFORM === "windows" && /\.exe$/i.test(rel.fileName)) {
    spawn(tmp, ["/S", "--force-run"], { detached: true, stdio: "ignore" }).unref();
    setTimeout(() => app.quit(), 500);
  } else if (PLATFORM === "macos" && app.isPackaged && kindOf(rel.fileName) === "macapp") {
    // This process runs from inside the bundle, so the swap happens after it has quit (see macos.js).
    const bundle = path.resolve(process.execPath, "..", "..", "..");
    if (!bundle.endsWith(".app") || bundle.includes("/AppTranslocation/") || bundle.startsWith("/Volumes/")) {
      throw new Error("Move Novrin Store to your Applications folder, open it from there, and try again.");
    }
    progress("novrin-store", "Installing…");
    let staged, staging;
    try {
      ({ staging, app: staged } = await mac.stageSelfUpdate(tmp, bundle));
    } finally {
      await fsp.rm(path.dirname(tmp), { recursive: true, force: true });
    }
    mac.scheduleSwap(process.pid, bundle, staged, staging);
    app.exit(0);
  } else {
    throw new Error("This copy of Novrin Store can't replace itself. Download the new version from the website.");
  }
  return { message: "Restarting…" };
}

/* ---------------- update checks ---------------- */

function notify(title, body) {
  if (!Notification.isSupported()) return;
  const n = new Notification({ title, body, icon: path.join(__dirname, "build", "icon.png") });
  n.on("click", () => { showWindow(); win?.webContents.executeJavaScript('location.hash="#/installed"'); });
  n.show();
}

async function checkUpdates() {
  await loadCatalog();
  const db = installedDb.get();
  const pending = [];
  for (const [id, rec] of Object.entries(db)) {
    const a = catalog.apps.find((x) => x.id === id);
    const rel = a?.releases[PLATFORM];
    if (rel && !rel.installGuide && newer(rel.versionName, rec.version)) pending.push({ a, rec, rel });
  }
  const auto = settingsDb.get().autoUpdate;
  const manual = [];
  for (const p of pending) {
    if (auto && SILENT_KINDS.has(p.rec.kind) && kindOf(p.rel.fileName) === p.rec.kind) {
      // A Mac app in use isn't replaced under it: leave the update for the next check.
      if (p.rec.kind === "macapp" && await mac.appIsRunning(p.rec.exec).catch(() => true)) continue;
      try { await install(p.a.id, { quiet: true }); continue; } catch { /* fall through to a notification */ }
    }
    manual.push(p);
  }
  if (manual.length) {
    notify(manual.length === 1 ? `Update available: ${manual[0].a.name}` : `${manual.length} updates available`,
      manual.map((p) => `${p.a.name} ${p.rel.versionName}`).join(", "));
  }
  const store = catalog.apps.find((x) => x.id === "novrin-store")?.releases[PLATFORM];
  if (store && newer(store.versionName, app.getVersion())) notify("Novrin Store update", `Version ${store.versionName} is ready to install.`);
  win?.webContents.send("novrin:installed-changed");
}

/* ---------------- start at login, menu entry ---------------- */

function applyLoginItem() {
  const on = settingsDb.get().checkAtLogin;
  if (PLATFORM === "windows") {
    app.setLoginItemSettings({ openAtLogin: on, args: ["--background"] });
  } else if (PLATFORM === "macos" && app.isPackaged) {
    // macOS starts login items without arguments; wasOpenedAtLogin tells the store to start in the background.
    app.setLoginItemSettings({ openAtLogin: on });
  } else if (PLATFORM === "linux" && process.env.APPIMAGE) {
    const f = path.join(HOME, ".config", "autostart", "novrin-store.desktop");
    if (on) {
      fs.mkdirSync(path.dirname(f), { recursive: true });
      fs.writeFileSync(f, ["[Desktop Entry]", "Type=Application", "Name=Novrin Store updates",
        `Exec="${process.env.APPIMAGE}" --background`, "X-GNOME-Autostart-Delay=60", "NoDisplay=true", ""].join("\n"));
    } else fs.rmSync(f, { force: true });
  }
}

function integrateLinux() {
  // An AppImage isn't in the app menu until something adds it; do that on every start so a moved file still works.
  if (PLATFORM !== "linux" || !process.env.APPIMAGE) return;
  try {
    fs.mkdirSync(LINUX_ICON_DIR, { recursive: true });
    fs.copyFileSync(path.join(__dirname, "build", "icon.png"), path.join(LINUX_ICON_DIR, "novrin-store.png"));
    fs.mkdirSync(LINUX_DESKTOP_DIR, { recursive: true });
    fs.writeFileSync(path.join(LINUX_DESKTOP_DIR, "novrin-store.desktop"), ["[Desktop Entry]", "Type=Application",
      "Name=Novrin Store", "Comment=Install and update Novrin apps", `Exec="${process.env.APPIMAGE}" %U`, "Icon=novrin-store",
      "Terminal=false", "Categories=System;PackageManager;", "MimeType=x-scheme-handler/novrin;", "StartupWMClass=Novrin Store", ""].join("\n"));
    execFile("update-desktop-database", [LINUX_DESKTOP_DIR], () => {});
  } catch { /* not fatal */ }
}

/* ---------------- window ---------------- */

function deepLink(argv) {
  const link = argv.find((x) => x.startsWith("novrin://app/"));
  return link ? `#/app/${encodeURIComponent(decodeURIComponent(link.slice("novrin://app/".length)).replace(/\/$/, ""))}` : "";
}

function showWindow(hash = "") {
  if (win) {
    if (win.isMinimized()) win.restore();
    win.show(); win.focus();
    if (hash) win.webContents.executeJavaScript(`location.hash=${JSON.stringify(hash)}`);
    return;
  }
  win = new BrowserWindow({
    width: 1180, height: 820, minWidth: 420, minHeight: 500, title: "Novrin Store", show: false,
    icon: path.join(__dirname, "build", "icon.png"), autoHideMenuBar: true,
    webPreferences: { preload: path.join(__dirname, "preload.js"), contextIsolation: true, sandbox: true, nodeIntegration: false },
  });
  win.removeMenu();
  win.loadFile(path.join(__dirname, "web", "index.html"), { hash: hash.replace(/^#/, "") || undefined });
  win.once("ready-to-show", () => win.show());
  // Links to the web (downloads, source code) open in the normal browser; the window never leaves the store.
  win.webContents.setWindowOpenHandler(({ url }) => { if (/^https?:/.test(url)) shell.openExternal(url); return { action: "deny" }; });
  win.webContents.on("will-navigate", (e, url) => {
    if (url.startsWith("file:")) return;
    e.preventDefault();
    if (/^https?:/.test(url)) shell.openExternal(url);
  });
  win.on("closed", () => { win = null; });
}

/* ---------------- IPC ---------------- */

function handle(name, fn) {
  ipcMain.handle(name, async (e, ...args) => {
    if (!e.senderFrame?.url.startsWith("file:")) throw new Error("not allowed");
    if (!catalog) await loadCatalog();
    return fn(...args);
  });
}

function registerIpc() {
  ipcMain.on("novrin:info", (e) => {
    e.returnValue = { platform: PLATFORM, version: app.getVersion(), siteUrl: SITE_URL, appsDir: APPS_DIR, settings: settingsDb.get() };
  });
  handle("novrin:installed", async () => {
    const db = installedDb.get();
    // Forget apps whose files were deleted by hand.
    let changed = false;
    for (const [id, rec] of Object.entries(db)) {
      if (SILENT_KINDS.has(rec.kind) && rec.exec && !fs.existsSync(rec.exec)) { delete db[id]; changed = true; }
    }
    if (changed) installedDb.save(db);
    return Object.fromEntries(Object.entries(db).map(([id, rec]) => [id, capabilities(rec)]));
  });
  handle("novrin:install", (id) => install(String(id)));
  handle("novrin:uninstall", (id) => uninstall(String(id)));
  handle("novrin:open", (id) => openApp(String(id)));
  handle("novrin:guide", (id) => openGuide(String(id)));
  handle("novrin:self-update", () => selfUpdate());
  handle("novrin:check-updates", async () => {
    await checkUpdates();
    const rel = findApp("novrin-store").releases[PLATFORM];
    return { message: rel && newer(rel.versionName, app.getVersion()) ? `Novrin Store ${rel.versionName} is available.` : "Everything is up to date." };
  });
  handle("novrin:set-setting", (key, value) => {
    if (!["autoUpdate", "checkAtLogin"].includes(key)) throw new Error("unknown setting");
    settingsDb.save({ ...settingsDb.get(), [key]: Boolean(value) });
    if (key === "checkAtLogin") applyLoginItem();
    return settingsDb.get();
  });
}

/* ---------------- start ---------------- */

if (process.argv.includes("--version")) {
  process.stdout.write(`Novrin Store ${app.getVersion()}\n`);
  app.exit(0);
} else if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.setName("Novrin Store");
  if (PLATFORM === "windows") app.setAppUserModelId("org.novrin.store.desktop");
  app.setAsDefaultProtocolClient("novrin");

  app.on("second-instance", (_e, argv) => {
    if (argv.includes("--background")) return;
    showWindow(deepLink(argv));
  });
  // On a Mac, novrin:// links and Dock clicks arrive as events, not as a second start.
  let pendingLink = "";
  app.on("open-url", (e, url) => {
    e.preventDefault();
    if (app.isReady()) showWindow(deepLink([url])); else pendingLink = deepLink([url]);
  });
  app.on("activate", () => { if (app.isReady()) showWindow(); });

  app.whenReady().then(async () => {
    installedDb = jsonStore("installed.json", {});
    settingsDb = jsonStore("settings.json", { autoUpdate: true, checkAtLogin: true });
    registerIpc();
    integrateLinux();
    applyLoginItem();
    if (BACKGROUND || (PLATFORM === "macos" && !pendingLink && app.getLoginItemSettings().wasOpenedAtLogin)) {
      try { await checkUpdates(); } catch { /* offline: try next time */ }
      if (!win) setTimeout(() => { if (!win && busy.size === 0) app.quit(); }, 15000);
    } else {
      showWindow(pendingLink || deepLink(process.argv));
      setTimeout(() => checkUpdates().catch(() => {}), 5000);
    }
    setInterval(() => checkUpdates().catch(() => {}), CHECK_EVERY_MS);
  });

  app.on("window-all-closed", () => { if (busy.size === 0) app.quit(); });
}
