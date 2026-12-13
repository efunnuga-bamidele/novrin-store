// Novrin Publisher's own window: shows the local Publisher page (server.mjs) as a desktop app with
// its own icon and name, instead of a browser tab. Started by ../novrin-publisher with --url=...
const { app, BrowserWindow, shell, Menu } = require("electron");
const path = require("path");

const arg = process.argv.find((a) => a.startsWith("--url="));
const url = arg ? arg.slice(6) : "";
const origin = (() => { try { return new URL(url).origin; } catch { return ""; } })();
if (!/^http:\/\/127\.0\.0\.1:\d+$/.test(origin)) {
  console.error("usage: electron publisher/electron --url=http://127.0.0.1:PORT/#t=TOKEN");
  process.exit(2);
}

app.setName("Novrin Publisher");
let win = null;
if (!app.requestSingleInstanceLock()) app.quit();
app.on("second-instance", (_e, argv) => {
  if (!win) return;
  const next = argv.find((a) => a.startsWith("--url="));
  if (next && next.slice(6) !== win.webContents.getURL()) win.loadURL(next.slice(6)); // a restarted server
  if (win.isMinimized()) win.restore();
  win.focus();
});

app.whenReady().then(() => {
  Menu.setApplicationMenu(null);
  win = new BrowserWindow({
    width: 1240, height: 860, minWidth: 900, minHeight: 600,
    title: "Novrin Publisher",
    icon: path.join(__dirname, "..", "..", "brand", "novrin-publisher-icon-512.png"),
    backgroundColor: "#0b0d17",
    autoHideMenuBar: true,
    webPreferences: { contextIsolation: true, sandbox: true, nodeIntegration: false },
  });
  // Links to the store and GitHub open in the normal browser; this window only shows the Publisher.
  win.webContents.setWindowOpenHandler(({ url: target }) => {
    if (/^https:\/\//.test(target)) shell.openExternal(target);
    return { action: "deny" };
  });
  win.webContents.on("will-navigate", (e, target) => {
    if (new URL(target).origin !== origin) {
      e.preventDefault();
      if (/^https:\/\//.test(target)) shell.openExternal(target);
    }
  });
  win.on("closed", () => { win = null; });
  win.loadURL(url);
});
app.on("window-all-closed", () => app.quit());
