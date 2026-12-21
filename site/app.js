"use strict";

const PLATFORMS = {
  android: { label: "Android", ext: "APK", icon: '<path d="M17.6 9.5l1.8-3.1a.4.4 0 0 0-.7-.4l-1.8 3.1a11 11 0 0 0-9.8 0L5.3 6a.4.4 0 0 0-.7.4l1.8 3.1A10.4 10.4 0 0 0 1 18h22a10.4 10.4 0 0 0-5.4-8.5zM7 15.3a1.2 1.2 0 1 1 0-2.5 1.2 1.2 0 0 1 0 2.5zm10 0a1.2 1.2 0 1 1 0-2.5 1.2 1.2 0 0 1 0 2.5z"/>' },
  windows: { label: "Windows", ext: "Installer", icon: '<path d="M3 5.5l7.4-1v7.1H3zm0 13l7.4 1v-7H3zm8.3 1.1L21 21v-8.4h-9.7zm0-15.2v7.2H21V3z"/>' },
  linux: { label: "Linux", ext: "AppImage", icon: '<path d="M12 2c-2.2 0-3.6 1.9-3.6 4.6 0 1.6.4 2.6-.6 4.2C6.4 13 5 15 5.6 17.4c-1 .4-1.9 1-1.6 2 .4 1.2 2.6.8 3.6 1.6 1.4 1.1 3.4 1.2 4.4.2 1 1 3 .9 4.4-.2 1-.8 3.2-.4 3.6-1.6.3-1-.6-1.6-1.6-2 .6-2.4-.8-4.4-2.2-6.6-1-1.6-.6-2.6-.6-4.2C15.6 3.9 14.2 2 12 2zm-1.5 4a.8.8 0 1 1 0 1.6.8.8 0 0 1 0-1.6zm3 0a.8.8 0 1 1 0 1.6.8.8 0 0 1 0-1.6z"/>' },
  macos: { label: "macOS", ext: "DMG", icon: '<path d="M16.4 12.6c0-2.5 2-3.6 2.1-3.7a4.6 4.6 0 0 0-3.6-2c-1.5-.2-3 .9-3.7.9s-2-.9-3.2-.8A4.8 4.8 0 0 0 4 9.4c-1.7 3-.4 7.4 1.2 9.8.8 1.2 1.8 2.5 3 2.4 1.2 0 1.7-.8 3.1-.8s1.9.8 3.2.8 2.1-1.2 2.9-2.4a10 10 0 0 0 1.3-2.7 4.2 4.2 0 0 1-2.3-3.9zM14 5.3A4.3 4.3 0 0 0 15 2a4.4 4.4 0 0 0-2.9 1.5 4.1 4.1 0 0 0-1 3.1A3.6 3.6 0 0 0 14 5.3z"/>' },
  web: { label: "Web", ext: "Open", icon: '<path d="M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20zm6.9 6h-2.9a15.7 15.7 0 0 0-1.4-3.6A8 8 0 0 1 18.9 8zM12 4c.8 1.2 1.5 2.5 1.9 4h-3.8c.4-1.5 1.1-2.8 1.9-4zM4.3 14a8.2 8.2 0 0 1 0-4h3.4a16.5 16.5 0 0 0 0 4zm.8 2h3a15.7 15.7 0 0 0 1.3 3.6A8 8 0 0 1 5.1 16zM8 8H5.1a8 8 0 0 1 4.3-3.6C8.8 5.5 8.3 6.7 8 8zm4 12c-.8-1.2-1.5-2.5-1.9-4h3.8c-.4 1.5-1.1 2.8-1.9 4zm2.3-6H9.7a14.7 14.7 0 0 1 0-4h4.6a14.7 14.7 0 0 1 0 4zm.3 5.6c.6-1.1 1-2.3 1.4-3.6h2.9a8 8 0 0 1-4.3 3.6zm1.7-5.6a16.5 16.5 0 0 0 0-4h3.4a8.2 8.2 0 0 1 0 4z"/>' },
};
const DL_ICON = '<svg viewBox="0 0 24 24"><path d="M11 3h2v9.2l3.6-3.6L18 10l-6 6-6-6 1.4-1.4 3.6 3.6zM5 19h14v2H5z"/></svg>';

const state = { catalog: null, category: "All", query: "", installed: {}, busy: {} };
const $ = (s) => document.querySelector(s);
// Set by the Novrin Store desktop app (Linux/Windows/Mac). On the website it is undefined and nothing below changes.
const DESKTOP = window.novrin || null;
const BASE = DESKTOP ? DESKTOP.siteUrl : location.href;
// Timings and curves (motion.js). Motion is decoration: with motion.js missing the page still works.
const MOTION = window.motion || null;
const calm = () => !MOTION || matchMedia("(prefers-reduced-motion: reduce)").matches;

function esc(s) {
  return String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}
function safeUrl(u) {
  try {
    const url = new URL(u, BASE);
    return ["https:", "http:"].includes(url.protocol) ? url.href : "#";
  } catch { return "#"; }
}
function safeColor(c) { return /^#[0-9a-f]{3,8}$/i.test(c || "") ? c : "#7c5cff"; }
function fmtSize(n) {
  if (!n) return "";
  const u = ["B", "KB", "MB", "GB"]; let i = 0;
  while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
  return `${n.toFixed(n >= 100 || i === 0 ? 0 : 1)} ${u[i]}`;
}
function fmtDate(iso) {
  if (!iso) return "";
  return new Date(iso).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });
}
function userPlatform() {
  if (DESKTOP) return DESKTOP.platform;
  const ua = navigator.userAgent;
  if (/Android/i.test(ua)) return "android";
  if (/Windows/i.test(ua)) return "windows";
  if (/Mac OS X/i.test(ua) && !/iPhone|iPad/i.test(ua)) return "macos";
  if (/Linux|X11/i.test(ua)) return "linux";
  return null;
}
function platSvg(p) { return `<svg viewBox="0 0 24 24">${PLATFORMS[p].icon}</svg>`; }
/** A platform label with that platform's version, e.g. "Android 1.0.1". */
function platChip(p, r) {
  const v = r?.versionName && p !== "web" ? ` <b>${esc(r.versionName)}</b>` : "";
  return `<span class="plat">${platSvg(p)}${PLATFORMS[p].label}${v}</span>`;
}
function platChips(app) { return Object.entries(app.releases).map(([p, r]) => platChip(p, r)).join(""); }

function iconHtml(app, cls = "") {
  const src = app.icon || app.iconUrl;
  const accent = safeColor(app.accent);
  if (src) return `<img class="icon ${cls}" src="${esc(safeUrl(src))}" alt="" loading="lazy" style="--accent:${accent}">`;
  const letters = esc(app.name.split(/\s+/).map((w) => w[0]).join("").slice(0, 2));
  return `<div class="icon ${cls} mono" style="background:${accent}">${letters}</div>`;
}
function primaryRelease(app) {
  const mine = userPlatform();
  if (mine && app.releases[mine]) return [mine, app.releases[mine]];
  const order = ["android", "windows", "linux", "macos", "web"];
  for (const p of order) if (app.releases[p]) return [p, app.releases[p]];
  return [null, null];
}
function versionOf(app) {
  const [, r] = primaryRelease(app);
  return r?.versionName || "";
}

/* ---------- views ---------- */

const ON_THIS_PC = "On this PC";
/** Every app; the desktop app hides only its own listing. */
function shelf() {
  if (!DESKTOP) return state.catalog.apps;
  return state.catalog.apps.filter((a) => a.id !== "novrin-store");
}
/** On the desktop app: apps that can be installed or opened on this PC. */
function runsHere(a) { return Boolean(a.releases[DESKTOP.platform] || a.releases.web); }

function tabs() {
  const cats = ["All", ...new Set(shelf().map((a) => a.category).filter(Boolean))].sort((a, b) => (a === "All" ? -1 : b === "All" ? 1 : a.localeCompare(b)));
  if (DESKTOP) cats.splice(1, 0, ON_THIS_PC);
  $("#tabs").innerHTML = cats.map((c) => `<button class="tab ${c === state.category ? "on" : ""}" data-cat="${esc(c)}">${esc(c)}</button>`).join("");
}

function listing(app) {
  const plats = platChips(app);
  const [, r] = primaryRelease(app);
  return `<a class="listing" href="#/app/${encodeURIComponent(app.id)}">
    ${iconHtml(app, "sm")}
    <div class="txt">
      <div class="name">${esc(app.name)}</div>
      <div class="tag">${esc(app.tagline)}</div>
      <div class="meta">${plats || '<span class="plat">Coming soon</span>'}${r?.size ? `<span>· ${fmtSize(r.size)}</span>` : ""}</div>
    </div></a>`;
}
function tile(app) {
  return `<a class="tile" href="#/app/${encodeURIComponent(app.id)}">${iconHtml(app)}
    <div class="name">${esc(app.name)}</div><div class="meta">${esc(app.category)}${versionOf(app) ? " · " + esc(versionOf(app)) : ""}</div></a>`;
}

function homeView() {
  const apps = shelf();
  const q = state.query.trim().toLowerCase();
  let shown = apps.filter((a) => a.id !== "novrin-store" || state.category === "All");
  if (state.category === ON_THIS_PC) shown = shown.filter(runsHere);
  else if (state.category !== "All") shown = shown.filter((a) => a.category === state.category);
  if (q) shown = apps.filter((a) => [a.name, a.tagline, a.description, a.category].join(" ").toLowerCase().includes(q));

  if (q || state.category !== "All") {
    return `<section class="section"><h2>${q ? `Results for “${esc(state.query)}”` : esc(state.category)}<small>${shown.length} apps</small></h2>
      ${shown.length ? `<div class="grid">${shown.map(listing).join("")}</div>` : '<div class="empty">Nothing found.</div>'}</section>`;
  }

  const featured = apps.filter((a) => a.featured);
  const recent = [...apps].filter((a) => a.updatedAt && a.id !== "novrin-store").sort((a, b) => b.updatedAt.localeCompare(a.updatedAt));
  const games = apps.filter((a) => a.category === "Games");
  const isAndroid = userPlatform() === "android";
  const store = apps.find((a) => a.id === "novrin-store");

  return `${selfUpdateBanner()}
    ${featured.length ? `<section class="section"><div class="hero">${featured.map((a) => `
      <a class="feature" href="#/app/${encodeURIComponent(a.id)}" style="--accent:${safeColor(a.accent)}">
        ${(a.icon || a.iconUrl) ? `<img class="big-icon" src="${esc(safeUrl(a.icon || a.iconUrl))}" alt="">` : ""}
        <span class="kicker">${esc(a.category)}</span><h3>${esc(a.name)}</h3><p>${esc(a.tagline)}</p>
      </a>`).join("")}</div></section>` : ""}
    ${!DESKTOP && store?.releases?.[userPlatform()] ? `<a class="promo" href="#/app/novrin-store">${iconHtml(store)}<div><b>Get the Novrin Store app${isAndroid ? "" : " for your PC"}</b><span>${isAndroid ? "Install once, then install and update every app with one tap." : "Install apps in one click and get updates automatically."}</span></div><span class="btn">Install</span></a>` : ""}
    <section class="section"><h2>Recently updated</h2><div class="row">${recent.slice(0, 12).map(tile).join("")}</div></section>
    ${games.length ? `<section class="section"><h2>Games</h2><div class="row">${games.map(tile).join("")}</div></section>` : ""}
    <section class="section"><h2>All apps<small>${apps.length} apps</small></h2><div class="grid">${apps.map(listing).join("")}</div></section>`;
}

// A Mac app can come as a .dmg, .zip or .pkg; say which.
function fileKind(p, r) {
  return p === "macos" ? (/\.(\w+)$/.exec(r.fileName || "")?.[1] || PLATFORMS.macos.ext).toUpperCase() : PLATFORMS[p].ext;
}

function downloadRow(app, p, r) {
  const isWeb = p === "web";
  const sub = isWeb ? "Runs in your browser" : [r.versionName && `v${r.versionName}`, fmtSize(r.size)].filter(Boolean).map(esc).join(" · ");
  const guide = r.installGuide ? `<span>Needs setup: <a href="${esc(safeUrl(r.installGuide))}" target="_blank" rel="noopener">read the guide</a></span>` : "";
  return `<div class="dl"><div class="pi">${platSvg(p)}</div><div class="t"><b>${PLATFORMS[p].label}${isWeb ? "" : " · " + esc(fileKind(p, r))}</b><span title="${esc(r.fileName || "")}">${sub}</span>${guide}</div>
    <a class="btn ghost" href="${esc(safeUrl(r.url))}" ${isWeb ? 'target="_blank" rel="noopener"' : "rel=\"noopener\""}>${isWeb ? "Open" : DL_ICON + "Download"}</a></div>`;
}

function detailView(id) {
  const app = state.catalog.apps.find((a) => a.id === id);
  if (!app) return `<a class="back" href="#/">← Back</a><div class="empty">App not found.</div>`;
  const [pp, pr] = primaryRelease(app);
  const plats = Object.keys(app.releases);
  const store = state.catalog.apps.find((a) => a.id === "novrin-store");
  const androidViaStore = userPlatform() === "android" && pp === "android" && app.id !== "novrin-store" && store?.releases?.android;

  let primaryBtn = `<span class="btn disabled">Coming soon</span>`;
  if (DESKTOP && pp !== "web") {
    primaryBtn = desktopActions(app);
  } else if (pr) {
    primaryBtn = pp === "web"
      ? `<a class="btn" href="${esc(safeUrl(pr.url))}" target="_blank" rel="noopener">Open web app</a>`
      : pr.installGuide
        ? `<a class="btn" href="${esc(safeUrl(pr.installGuide))}" target="_blank" rel="noopener">How to install${plats.length > 1 ? " on " + PLATFORMS[pp].label : ""}</a>`
        : `<a class="btn" href="${esc(safeUrl(pr.url))}" rel="noopener">${DL_ICON} Install${plats.length > 1 ? " for " + PLATFORMS[pp].label : ""}</a>`;
  }
  const android = app.releases.android;
  const notes = Object.values(app.releases).find((r) => r.releaseNotes)?.releaseNotes;

  return `
    <a class="back" href="#/">← Back to store</a>
    <div class="detail-head">
      ${iconHtml(app, "lg")}
      <div>
        <h1>${esc(app.name)}</h1>
        <span class="dev">by ${esc(app.developer || "BJTM Technologies")}</span>
        <div class="stats">
          <div class="stat"><b>${esc(versionOf(app) || "—")}</b><span>${pp && pp !== "web" && plats.length > 1 ? PLATFORMS[pp].label + " version" : "Version"}</span></div>
          <div class="stat"><b>${esc(fmtSize(pr?.size) || "—")}</b><span>Size</span></div>
          <div class="stat"><b>${esc(app.category)}</b><span>Category</span></div>
          <div class="stat"><b>${esc(fmtDate(app.updatedAt) || "—")}</b><span>Updated</span></div>
        </div>
        ${plats.length ? `<div class="versions">${platChips(app)}</div>` : ""}
        <div class="actions">${primaryBtn}
          ${androidViaStore ? `<a class="btn ghost" href="novrin://app/${encodeURIComponent(app.id)}">Open in Novrin Store</a>` : ""}
          ${app.repoUrl ? `<a class="btn ghost" href="${esc(safeUrl(app.repoUrl))}" target="_blank" rel="noopener">Source</a>` : ""}
        </div>
        ${DESKTOP && pr && !app.releases[DESKTOP.platform] ? `<div class="hint">This app doesn't run on ${PLATFORMS[DESKTOP.platform].label}. You can still download its files below, for example to copy to your phone.</div>` : ""}
        ${!DESKTOP && pp === "android" ? `<div class="hint">Tip: install from the Novrin Store app for one-tap installs and automatic updates. <a href="#/help" style="text-decoration:underline">How installing works</a></div>` : ""}
      </div>
    </div>
    ${app.screenshots?.length ? `<div class="section screens">${app.screenshots.map((s) => `<img src="${esc(safeUrl(s))}" alt="" loading="lazy">`).join("")}</div>` : ""}
    <div class="cols">
      <div>
        <div class="panel"><h3>About this app</h3><p>${esc(app.description)}</p><div class="meta" style="display:flex;gap:6px;flex-wrap:wrap">${platChips(app)}</div></div>
        ${notes ? `<div class="panel" style="margin-top:16px"><h3>What's new</h3><div class="notes">${esc(notes)}</div></div>` : ""}
      </div>
      <div>
        <div class="panel"><h3>Downloads</h3><div class="dl-list">${plats.length ? plats.map((p) => downloadRow(app, p, app.releases[p])).join("") : '<span class="hint">No builds published yet.</span>'}</div></div>
        ${android ? `<div class="panel" style="margin-top:16px"><h3>App info</h3><dl class="kv">
          <dt>Package</dt><dd>${esc(android.packageName)}</dd>
          <dt>Version code</dt><dd>${esc(android.versionCode)}</dd>
          <dt>Requires</dt><dd>Android ${esc(sdkToAndroid(android.minSdk))} or later</dd>
          ${android.sha256 ? `<dt>SHA-256</dt><dd>${esc(android.sha256)}</dd>` : ""}
        </dl></div>` : ""}
      </div>
    </div>`;
}

/* ---------- desktop app: install, open, update ---------- */

function isNewer(latest, current) {
  if (!latest || !current) return Boolean(latest && !current);
  const a = String(latest).split(/[^0-9]+/).filter(Boolean).map(Number);
  const b = String(current).split(/[^0-9]+/).filter(Boolean).map(Number);
  if (!a.length || !b.length) return latest !== current;
  for (let i = 0; i < Math.max(a.length, b.length); i++) {
    if ((a[i] || 0) !== (b[i] || 0)) return (a[i] || 0) > (b[i] || 0);
  }
  return false;
}
function updatesAvailable() {
  return shelf().filter((a) => state.installed[a.id] && isNewer(a.releases[DESKTOP.platform]?.versionName, state.installed[a.id].version));
}
const TICK = '<svg viewBox="0 0 24 24"><path d="M9.5 16.2 5.3 12l-1.4 1.4 5.6 5.6L20.1 8.4 18.7 7z"/></svg>';
/** The bar's share for a progress label: the percentage when given; full while installing. */
function shareOf(label) {
  const p = MOTION ? MOTION.progressOf(label) : null;
  return p ?? (/^Installing/.test(label || "") ? 1 : 0);
}
/** An install/update in progress: a pill that fills as the download goes, then a tick when done. */
function progressPill(b) {
  if (b.done) {
    const delay = MOTION ? MOTION.elapsedDelay(b.at, Date.now()) : "0ms";
    return `<span class="btn prog complete" style="--p:1"><span class="fill"></span><span class="lbl"><span class="tick" style="animation-delay:${delay}">${TICK}</span>Done</span></span>`;
  }
  const p = shareOf(b.label);
  return `<span class="btn prog" role="progressbar" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${Math.round(p * 100)}" style="--p:${p}"><span class="fill"></span><span class="lbl">${esc(b.label)}</span></span>`;
}
function desktopActions(app, settle) {
  const r = app.releases[DESKTOP.platform];
  const inst = state.installed[app.id];
  const busy = state.busy[app.id];
  const id = esc(app.id);
  let html;
  if (busy) html = progressPill(busy);
  else if (!r) {
    const where = Object.keys(app.releases).map((p) => PLATFORMS[p]?.label).filter(Boolean).join(", ");
    html = `<span class="btn disabled">${where ? `For ${esc(where)}` : "Coming soon"}</span>`;
  }
  else if (r.installGuide) html = `<button class="btn" data-act="guide" data-id="${id}">How to install</button>`;
  else if (!inst) html = `<button class="btn" data-act="install" data-id="${id}">${DL_ICON} Install</button>`;
  else {
    const upd = isNewer(r.versionName, inst.version);
    html = (upd ? `<button class="btn" data-act="install" data-id="${id}">Update to ${esc(r.versionName)}</button>` : "")
      + (inst.canOpen ? `<button class="btn ${upd ? "ghost" : ""}" data-act="open" data-id="${id}">Open</button>` : (upd ? "" : `<span class="btn disabled">Installed</span>`))
      + (inst.canUninstall ? `<button class="btn ghost" data-act="uninstall" data-id="${id}">Uninstall</button>` : "");
  }
  return `<span class="desk-actions${settle ? " settle" : ""}" data-actions-for="${id}">${html}</span>`;
}
function selfUpdateBanner() {
  if (!DESKTOP) return "";
  const r = state.catalog.apps.find((a) => a.id === "novrin-store")?.releases?.[DESKTOP.platform];
  if (!r || !isNewer(r.versionName, DESKTOP.version)) return "";
  const busy = state.busy["novrin-store"];
  return `<div class="banner"><div><b>Novrin Store ${esc(r.versionName)} is available</b><span>You have ${esc(DESKTOP.version)}.</span></div>
    ${busy ? progressPill(busy) : `<button class="btn" data-act="self-update">Update now</button>`}</div>`;
}
function installedView() {
  const mine = shelf().filter((a) => state.installed[a.id]);
  const upd = updatesAvailable();
  const row = (a) => {
    const inst = state.installed[a.id];
    const r = a.releases[DESKTOP.platform];
    return `<div class="inst-row">${iconHtml(a, "sm")}<a class="txt" href="#/app/${encodeURIComponent(a.id)}"><div class="name">${esc(a.name)}</div>
      <div class="tag">Version ${esc(inst.version)}${r && isNewer(r.versionName, inst.version) ? ` · <b>${esc(r.versionName)} available</b>` : ""}</div></a>
      ${desktopActions(a)}</div>`;
  };
  return `<a class="back" href="#/">← Back to store</a>${selfUpdateBanner()}
    <section class="section"><h2>Updates<small>${upd.length ? upd.length + " available" : "All up to date"}</small>
      ${upd.length > 1 ? `<button class="btn" data-act="update-all" style="margin-left:auto">Update all</button>` : ""}</h2>
      ${upd.length ? `<div class="inst-list">${upd.map(row).join("")}</div>` : ""}</section>
    <section class="section"><h2>Installed on this PC<small>${mine.length} apps</small></h2>
      ${mine.length ? `<div class="inst-list">${mine.map(row).join("")}</div>` : '<div class="empty">Nothing installed from Novrin Store yet.</div>'}</section>
    <section class="section"><h2>Settings</h2><div class="panel settings">
      <label class="check"><input type="checkbox" data-setting="autoUpdate" ${DESKTOP.settings.autoUpdate ? "checked" : ""}> Install updates automatically when possible</label>
      <label class="check"><input type="checkbox" data-setting="checkAtLogin" ${DESKTOP.settings.checkAtLogin ? "checked" : ""}> Check for updates when I sign in to this PC</label>
      <div><button class="btn ghost" data-act="check-updates">Check for updates</button></div>
      <div class="hint">Novrin Store ${esc(DESKTOP.version)} · apps are installed in ${esc(DESKTOP.appsDir)}</div>
    </div></section>`;
}
function refreshDesktopChrome() {
  const n = updatesAvailable().length;
  const top = $("#getStoreTop");
  top.href = "#/installed";
  top.innerHTML = `Installed${n ? ` <span class="badge">${n}</span>` : ""}`;
}
function toast(msg, isError) {
  const t = document.createElement("div");
  t.className = `toast ${isError ? "err" : ""}`;
  t.textContent = msg;
  document.body.appendChild(t);
  setTimeout(() => {
    t.classList.add("out");
    setTimeout(() => t.remove(), MOTION ? MOTION.TIMING.toastOut.ms : 0);
  }, isError ? 9000 : 4000);
}
async function desktopAct(act, id) {
  try {
    if (act === "open") return await DESKTOP.open(id);
    if (act === "guide") return await DESKTOP.openGuide(id);
    if (act === "check-updates") {
      const res = await DESKTOP.checkUpdates();
      const fresh = await fetch(new URL("catalog.json", BASE), { cache: "no-cache" });
      if (fresh.ok) state.catalog = await fresh.json();
      return toast(res.message);
    }
    if (act === "update-all") { for (const a of updatesAvailable()) await desktopAct("install", a.id); return; }
    if (act === "uninstall" && !confirm(`Uninstall ${state.catalog.apps.find((a) => a.id === id)?.name}?`)) return;
    const res = act === "self-update" ? await DESKTOP.selfUpdate() : act === "install" ? await DESKTOP.install(id) : await DESKTOP.uninstall(id);
    if (res?.message) toast(res.message);
  } catch (e) {
    toast(String(e.message || e).replace(/^Error invoking remote method '[^']+': (Error: )?/, ""), true);
  } finally {
    state.installed = await DESKTOP.installed();
    render(true);
  }
}
/** Redraw one app's buttons. A running bar is updated in place, so it eases to the new share. */
function swapActions(id, settle) {
  const app = state.catalog.apps.find((a) => a.id === id);
  if (!app) return;
  const b = state.busy[id];
  document.querySelectorAll(`[data-actions-for="${CSS.escape(id)}"]`).forEach((el) => {
    const pill = el.querySelector(".prog:not(.complete)");
    if (pill && b && !b.done) {
      const p = shareOf(b.label);
      pill.style.setProperty("--p", p);
      pill.setAttribute("aria-valuenow", Math.round(p * 100));
      pill.querySelector(".lbl").textContent = b.label;
    } else if (pill && b?.done) {
      pill.classList.add("complete");
      pill.removeAttribute("role");
      pill.style.setProperty("--p", 1);
      pill.querySelector(".lbl").innerHTML = `<span class="tick">${TICK}</span>Done`;
    } else {
      el.outerHTML = desktopActions(app, settle && !calm());
    }
  });
}
function initDesktop() {
  document.documentElement.classList.add("desktop");
  DESKTOP.onProgress(async (p) => {
    if (p.done) {
      if (!state.busy[p.id]) return;
      // "done" also ends a failed run, so the tick shows only when the new version is in place.
      state.installed = await DESKTOP.installed();
      const app = state.catalog.apps.find((a) => a.id === p.id);
      const want = app?.releases[DESKTOP.platform]?.versionName;
      if (want && state.installed[p.id]?.version === want) {
        state.busy[p.id] = { done: true, at: Date.now() };
        setTimeout(() => { delete state.busy[p.id]; swapActions(p.id, true); }, MOTION ? MOTION.TIMING.doneHold.ms : 0);
      } else delete state.busy[p.id];
    } else state.busy[p.id] = p;
    swapActions(p.id, false);
    if (p.id === "novrin-store") render(true);
  });
  DESKTOP.onInstalledChanged(async () => { state.installed = await DESKTOP.installed(); render(true); });
  document.addEventListener("click", (e) => {
    const b = e.target.closest("[data-act]");
    if (b) { e.preventDefault(); desktopAct(b.dataset.act, b.dataset.id); }
  });
  document.addEventListener("change", (e) => {
    const s = e.target.closest("[data-setting]");
    if (s) DESKTOP.setSetting(s.dataset.setting, s.checked).then((v) => { DESKTOP.settings = v; });
  });
}

function sdkToAndroid(sdk) {
  const m = { 21: "5.0", 22: "5.1", 23: "6", 24: "7", 25: "7.1", 26: "8", 27: "8.1", 28: "9", 29: "10", 30: "11", 31: "12", 32: "12L", 33: "13", 34: "14", 35: "15", 36: "16" };
  return m[sdk] || (sdk ? `API ${sdk}` : "—");
}

function helpView() {
  return `<a class="back" href="#/">← Back to store</a><div class="help">
    <h1>How installing works</h1>
    <h3>On Android</h3>
    <ol>
      <li>Download the <b>Novrin Store</b> app and open the APK. Android asks once whether your browser may install apps; allow it for this one install.</li>
      <li>Open Novrin Store. The first time you install an app, Android asks whether <b>Novrin Store</b> may install apps. Allow it once; it is remembered.</li>
      <li>From then on, tap <b>Install</b> or <b>Update</b>. Android shows its normal confirmation and the app installs. On Android 12 and later, updates to apps that Novrin Store installed can happen in the background without a prompt.</li>
    </ol>
    <p>Android always asks the user to allow at least one app to install apps from outside Google Play. Only device-owner or system apps can skip that step entirely. Novrin Store keeps it to a single, one-time approval.</p>
    <h3>On Windows, Linux and macOS</h3>
    <p>The easiest way is <a href="#/app/novrin-store"><b>Novrin Store for PC</b></a>: install it once and it installs, opens and updates every app for you, checking for updates when you sign in. On Linux it puts apps in your app menu; on Windows it adds them to the Start menu; on a Mac it puts them in Applications › Novrin in your home folder (apps with their own installer open that installer).</p>
    <p>You can also download a file from an app's page. Linux AppImages need to be made executable once (<code>chmod +x</code>, or right-click → Properties → “Allow executing”).</p>
    <h3>Where files come from</h3>
    <p>Builds are served from GitHub Releases or Google Drive. Every Android build lists its SHA-256 fingerprint, and the store app checks it before installing.</p>
  </div>`;
}

/* ---------- router ---------- */

/** Cards and panels rise in one after another on a fresh page; a redraw in place (keepScroll) stays still. */
const ENTERING = ".feature, .tile, .listing, .inst-row, .panel, .promo, .banner, .detail-head > div, .section > h2, .help";
let lastRoute = null;
function animateIn(view, route, keepScroll) {
  if (keepScroll || calm()) { view.classList.remove("in", "page"); lastRoute = route; return; }
  view.querySelectorAll(ENTERING).forEach((el, i) => el.style.setProperty("--i", Math.min(i, MOTION.STAGGER_CAP)));
  view.classList.add("in");
  if (lastRoute !== null && route !== lastRoute) {
    view.classList.remove("page");
    void view.offsetWidth; // restart the page animation
    view.classList.add("page");
  }
  lastRoute = route;
}
/** A category or search change: cards that stay slide to their new place (FLIP), new ones rise in. */
function renderFiltered() {
  const view = $("#view");
  const key = (el) => el.getAttribute("href");
  const before = new Map();
  if (!calm()) view.querySelectorAll(".grid .listing").forEach((el) => { if (!before.has(key(el))) before.set(key(el), el.getBoundingClientRect()); });
  render();
  if (!before.size) return;
  const easing = MOTION.cssEasing(MOTION.TIMING.flip.ease);
  const seen = new Set();
  const kept = [...view.querySelectorAll(".grid .listing")].filter((el) => before.has(key(el)) && !seen.has(key(el)) && seen.add(key(el)));
  kept.forEach((el) => { el.dataset.kept = ""; }); // first, so their entrance doesn't skew the measurement
  kept.forEach((el) => {
    const { dx, dy } = MOTION.flipFrom(before.get(key(el)), el.getBoundingClientRect());
    if (dx || dy) el.animate([{ transform: `translate(${dx}px, ${dy}px)` }, { transform: "none" }], { duration: MOTION.TIMING.flip.ms, easing });
  });
}

function render(keepScroll) {
  const h = location.hash.replace(/^#\/?/, "");
  const view = $("#view");
  const y = window.scrollY;
  if (DESKTOP) refreshDesktopChrome();
  if (DESKTOP && h === "installed") {
    $("#tabs").style.display = "none";
    view.innerHTML = installedView();
  } else if (h.startsWith("app/")) {
    $("#tabs").style.display = "none";
    view.innerHTML = detailView(decodeURIComponent(h.slice(4)));
    window.scrollTo(0, 0);
  } else if (h === "help") {
    $("#tabs").style.display = "none";
    view.innerHTML = helpView();
    window.scrollTo(0, 0);
  } else {
    $("#tabs").style.display = "";
    tabs();
    view.innerHTML = homeView();
  }
  animateIn(view, h, keepScroll);
  if (keepScroll) window.scrollTo(0, y);
}

/** Load the newest catalog without reopening: new and changed apps appear, the current page stays. */
let lastRefresh = 0;
async function refreshCatalog(manual) {
  if (!manual && Date.now() - lastRefresh < 30_000) return;
  lastRefresh = Date.now();
  const btn = $("#refresh");
  btn?.classList.add("spin");
  try {
    const res = await fetch(new URL(`catalog.json?t=${Date.now()}`, BASE), { cache: "no-store" });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const fresh = await res.json();
    const changed = fresh.generatedAt !== state.catalog?.generatedAt;
    state.catalog = fresh;
    if (DESKTOP) state.installed = await DESKTOP.installed();
    $("#genAt").textContent = `Catalog updated ${fmtDate(state.catalog.generatedAt)}`;
    if (changed || manual) { tabs(); render(true); }
    if (manual) toast(changed ? "Store refreshed" : "Already up to date");
  } catch (e) {
    if (manual) toast(`Couldn't refresh the store (${e.message})`, true);
  } finally {
    btn?.classList.remove("spin");
  }
}

async function init() {
  try {
    const res = await fetch(new URL("catalog.json", BASE), { cache: "no-cache" });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    state.catalog = await res.json();
  } catch (e) {
    $("#view").innerHTML = `<div class="empty">Couldn't load the store catalog (${esc(e.message)}). Check your connection and reload.</div>`;
    return;
  }
  if (DESKTOP) {
    state.installed = await DESKTOP.installed();
    initDesktop();
  }
  $("#genAt").textContent = `Catalog updated ${fmtDate(state.catalog.generatedAt)}`;
  lastRefresh = Date.now();
  $("#refresh").addEventListener("click", () => refreshCatalog(true));
  document.addEventListener("keydown", (e) => {
    if (e.key === "F5" || ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "r")) { e.preventDefault(); refreshCatalog(true); }
  });
  window.addEventListener("focus", () => refreshCatalog(false));
  setInterval(() => refreshCatalog(false), 5 * 60_000);
  $("#tabs").addEventListener("click", (e) => {
    const b = e.target.closest("[data-cat]");
    if (!b) return;
    state.category = b.dataset.cat;
    if (location.hash.startsWith("#/app") || location.hash === "#/help" || location.hash === "#/installed") location.hash = "#/";
    renderFiltered();
  });
  $("#q").addEventListener("input", (e) => {
    state.query = e.target.value;
    if (location.hash.startsWith("#/app") || location.hash === "#/help" || location.hash === "#/installed") location.hash = "#/"; else renderFiltered();
  });
  window.addEventListener("hashchange", render);
  render();
}
init();
