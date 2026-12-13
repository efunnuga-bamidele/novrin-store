"use strict";

// The launcher opens this page with #t=<token>; keep it for reloads and hide it from the address bar.
const token = (location.hash.match(/t=([0-9a-f]+)/) || [])[1] || sessionStorage.getItem("novrin-token") || "";
if (token) { sessionStorage.setItem("novrin-token", token); history.replaceState(null, "", location.pathname); }

const $ = (s, root = document) => root.querySelector(s);
const state = { data: null, selected: null, filter: "", check: null, checking: false };

const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const fmtSize = (n) => { const u = ["B", "KB", "MB", "GB"]; let i = 0; while (n >= 1024 && i < 3) { n /= 1024; i++; } return `${n.toFixed(i ? 1 : 0)} ${u[i]}`; };
const PLAT = { android: "Android", windows: "Windows", linux: "Linux", macos: "macOS", web: "Web" };

async function api(path, opts = {}) {
  const res = await fetch(path, { ...opts, headers: { "X-Novrin-Token": token, ...(opts.headers || {}) } });
  if (res.status === 401) throw new Error("This window lost its session. Close it and open Novrin Publisher again.");
  return res;
}

function iconHtml(app, cls = "") {
  if (app.icon) return `<img class="icon ${cls}" src="/${esc(app.icon)}" alt="">`;
  const letters = esc(app.name.split(/\s+/).map((w) => w[0]).join("").slice(0, 2));
  const c = /^#[0-9a-f]{6}$/i.test(app.accent || "") ? app.accent : "#3554d1";
  return `<div class="icon ${cls} mono" style="background:${c}">${letters}</div>`;
}
const versionLine = (app) => Object.entries(app.releases).map(([p, r]) => `${PLAT[p] || p} ${r.versionName || ""}`.trim()).join(" · ") || "No builds yet";

async function loadCatalog(sync = false) {
  state.data = await (await api(`/api/catalog${sync ? "?sync=1" : ""}`)).json();
  $("#storeLink").href = state.data.store.siteUrl;
  renderList();
}

function renderList() {
  const q = state.filter.toLowerCase();
  const apps = state.data.apps.filter((a) => !q || `${a.name} ${a.id}`.toLowerCase().includes(q));
  $("#appList").innerHTML = apps.map((a) => {
    const waiting = checkFor(a.id).filter((r) => r.status === "new" || r.status === "unmatched");
    const badge = waiting.length ? `<span class="badge" title="A newer release is waiting">New ${esc(waiting[0].latest && waiting[0].status === "new" ? waiting[0].latest : waiting[0].newestTag || "")}</span>` : "";
    return `
    <button class="app-item ${a.id === state.selected ? "on" : ""}" data-id="${esc(a.id)}">
      ${iconHtml(a)}<div class="t"><div class="n">${esc(a.name)}</div><div class="v">${esc(versionLine(a))}</div></div>${badge}
    </button>`;
  }).join("") || '<div class="hint" style="padding:8px">No matches</div>';
}

/* ---------------- new releases in the saved repos ---------------- */

const checkFor = (id) => (state.check?.results || []).filter((r) => r.app === id);
const ago = (iso) => { const m = Math.round((Date.now() - new Date(iso)) / 60000); return m < 1 ? "just now" : m < 60 ? `${m} min ago` : `${Math.round(m / 60)} h ago`; };

/** Check every app's saved repo (or one app's). Updates the badges and the open app page. */
async function checkReleases(appId = null) {
  if (state.checking) return state.check;
  state.checking = true;
  $("#checkStatus").textContent = "Checking GitHub for new releases…";
  try {
    const res = await api(`/api/check${appId ? `?app=${encodeURIComponent(appId)}` : ""}`);
    const j = await res.json();
    if (!res.ok) throw new Error(j.error || `HTTP ${res.status}`);
    if (appId && state.check) {
      state.check = { checkedAt: j.checkedAt, results: [...state.check.results.filter((r) => r.app !== appId), ...j.results] };
    } else {
      state.check = j;
    }
    const waiting = new Set(state.check.results.filter((r) => r.status === "new").map((r) => r.app));
    $("#checkStatus").textContent = waiting.size
      ? `${waiting.size} app${waiting.size > 1 ? "s have" : " has"} a new release · checked ${ago(state.check.checkedAt)}`
      : `All apps up to date · checked ${ago(state.check.checkedAt)}`;
  } catch (e) {
    $("#checkStatus").textContent = `Couldn't check: ${e.message}`;
  } finally {
    state.checking = false;
    renderList();
    if (state.selected && $("#main [data-slot=follow]")) renderFollow(state.data.apps.find((a) => a.id === state.selected));
  }
  return state.check;
}

/** The app page's "Updates from GitHub" card: the saved links and what the last check found. */
function renderFollow(app) {
  const main = $("#main");
  const slot = (n) => $(`[data-slot="${n}"]`, main);
  if (!app || !slot("follow")) return;
  if (!app.follows.length) {
    slot("followList").innerHTML = `<p class="hint">No GitHub repo saved. Paste the repo link once under <b>GitHub release link</b> below, or set it in <b>Edit listing</b>: after that, new releases are found by themselves.</p>`;
    slot("check").hidden = true;
    return;
  }
  const results = checkFor(app.id);
  slot("followList").innerHTML = app.follows.map((f) => {
    const r = results.find((x) => x.platform === f.platform);
    const live = app.releases[f.platform];
    const state_ = !r ? `<span class="hint">not checked yet</span>`
      : r.status === "new" ? `<b class="new">New release ${esc(r.latest)}</b> waiting (store has ${esc(r.live || "nothing")})`
      : r.status === "current" ? `Up to date`
      : r.status === "unmatched" ? `<b class="new">${esc(r.newestTag)}</b> isn't picked up automatically: its file name changed in a repo shared by several apps. <a href="${esc(r.newestReleaseUrl)}" target="_blank" rel="noopener">Link that release</a> once below.`
      : r.status === "none" ? `No release with a ${esc(PLAT[f.platform] || f.platform)} file yet`
      : `Check failed: ${esc(r.message || "")}`;
    return `<div class="follow-row">
      <div><b>${esc(PLAT[f.platform] || f.platform)}</b> · follows <a href="${esc(f.repoUrl)}/releases" target="_blank" rel="noopener">${esc(f.repoUrl.replace("https://", ""))}</a>${f.tagPrefix ? ` <span class="hint">(tags ${esc(f.tagPrefix)}…)</span>` : ""}</div>
      <div class="hint">In the store: ${live ? `${esc(live.versionName || "")}${live.releaseUrl ? ` · <a href="${esc(live.releaseUrl)}" target="_blank" rel="noopener">release page</a>` : ""}` : "nothing yet"}</div>
      <div>${state_}</div>
    </div>`;
  }).join("");
  const waiting = results.filter((r) => r.status === "new");
  slot("apply").hidden = !waiting.length;
  slot("apply").textContent = waiting.length ? `Publish ${waiting.map((r) => r.latest).filter((v, i, a) => a.indexOf(v) === i).join(", ")} now` : "Publish it now";
  slot("checkNote").textContent = state.check ? `Checked ${ago(state.check.checkedAt)}. The store also picks up new releases by itself every 15 minutes.` : "";
}

/** Read a streamed CLI run into the log; resolves with the exit code. */
async function streamRun(res, logEl) {
  logEl.hidden = false;
  logEl.textContent = "";
  if (!res.ok && res.headers.get("content-type")?.includes("json")) {
    const j = await res.json();
    logEl.textContent = j.error || `HTTP ${res.status}`;
    return { code: 1, text: logEl.textContent };
  }
  const reader = res.body.getReader();
  const dec = new TextDecoder();
  let text = "";
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    text += dec.decode(value, { stream: true });
    logEl.textContent = text.replace(/\n__EXIT__ \d+\n?$/, "");
    logEl.scrollTop = logEl.scrollHeight;
  }
  const m = text.match(/__EXIT__ (\d+)/);
  return { code: m ? Number(m[1]) : 1, text };
}

function lastError(text) {
  const lines = text.split("\n").filter((l) => l.startsWith("error:"));
  return lines.length ? lines[lines.length - 1].slice(6).trim() : "Something went wrong. See the details below.";
}

function uploadFile(file, onProgress) {
  return new Promise((resolve, reject) => {
    const xhr = new XMLHttpRequest();
    xhr.open("POST", `/api/upload?name=${encodeURIComponent(file.name)}`);
    xhr.setRequestHeader("X-Novrin-Token", token);
    xhr.upload.onprogress = (e) => e.lengthComputable && onProgress(e.loaded / e.total);
    xhr.onload = () => {
      try {
        const j = JSON.parse(xhr.responseText);
        xhr.status === 200 ? resolve(j) : reject(new Error(j.error || `upload failed (${xhr.status})`));
      } catch { reject(new Error(`upload failed (${xhr.status})`)); }
    };
    xhr.onerror = () => reject(new Error("upload failed: the Publisher isn't responding"));
    xhr.send(file);
  });
}

/* ---------------- publish view ---------------- */

function showApp(id) {
  state.selected = id;
  renderList();
  const app = state.data.apps.find((a) => a.id === id);
  const main = $("#main");
  main.replaceChildren($("#tplPublish").content.cloneNode(true));
  const slot = (n) => $(`[data-slot="${n}"]`, main);

  slot("icon").innerHTML = iconHtml(app, "lg");
  slot("name").textContent = app.name;
  slot("sub").textContent = `${app.category}${app.repo ? " · updates automatically from github.com/" + state.data.store.owner + "/" + app.repo : " · no GitHub repo (files go to Google Drive)"}`;
  slot("versions").innerHTML = Object.entries(app.releases).map(([p, r]) =>
    `<span class="chip">${esc(PLAT[p] || p)} <b>${esc(r.versionName || "")}</b>${r.versionCode != null ? ` (code ${esc(r.versionCode)})` : ""}</span>`).join("")
    || '<span class="chip">No builds published yet</span>';
  slot("view").href = `${state.data.store.siteUrl}#/app/${encodeURIComponent(app.id)}`;
  slot("edit").addEventListener("click", () => showNew(app));
  slot("go").textContent = `Publish to ${app.name}`;
  // The saved repo, ready to use: the link box starts with it.
  if (app.follows.length) slot("url").value = app.follows[0].repoUrl;
  renderFollow(app);
  slot("check").addEventListener("click", async () => {
    slot("check").disabled = true;
    slot("check").textContent = "Checking…";
    await checkReleases(app.id);
    slot("check").disabled = false;
    slot("check").textContent = "Check for new release";
  });
  slot("apply").addEventListener("click", async () => {
    const btn = slot("apply"), result = slot("checkResult");
    btn.disabled = true;
    result.hidden = true;
    try {
      const run = await streamRun(await api("/api/apply", { method: "POST" }), slot("checkLog"));
      result.hidden = false;
      result.className = `result ${run.code === 0 ? "ok" : "err"}`;
      result.innerHTML = run.code === 0 ? "Published. The live store updates in about a minute." : esc(lastError(run.text));
      await loadCatalog();
      await checkReleases();
      showApp(app.id);
    } catch (e) {
      result.hidden = false; result.className = "result err"; result.textContent = e.message;
    } finally { btn.disabled = false; }
  });

  let mode = "file";
  let file = null;
  main.querySelectorAll(".seg-btn").forEach((b) => b.addEventListener("click", () => {
    mode = b.dataset.mode;
    main.querySelectorAll(".seg-btn").forEach((x) => x.classList.toggle("on", x === b));
    main.querySelectorAll("[data-pane]").forEach((p) => { p.hidden = p.dataset.pane !== mode; });
  }));

  const drop = slot("drop");
  const pick = (f) => {
    if (!f) return;
    file = f;
    drop.classList.add("has");
    slot("dropMain").textContent = `${f.name} · ${fmtSize(f.size)}`;
    slot("versionRow").hidden = /\.apk$/i.test(f.name);
  };
  slot("file").addEventListener("change", (e) => pick(e.target.files[0]));
  drop.addEventListener("dragover", (e) => { e.preventDefault(); drop.classList.add("over"); });
  drop.addEventListener("dragleave", () => drop.classList.remove("over"));
  drop.addEventListener("drop", (e) => { e.preventDefault(); drop.classList.remove("over"); pick(e.dataTransfer.files[0]); });

  const go = slot("go"), progress = slot("progress"), bar = slot("bar"), ptext = slot("ptext"), result = slot("result"), log = slot("log");
  const setProgress = (frac, label) => {
    progress.hidden = false;
    bar.classList.toggle("indet", frac == null);
    bar.style.width = frac == null ? "" : `${Math.round(frac * 100)}%`;
    ptext.textContent = label;
  };
  const finish = (ok, html) => {
    progress.hidden = true;
    go.disabled = false;
    result.hidden = false;
    result.className = `result ${ok ? "ok" : "err"}`;
    result.innerHTML = html;
  };

  go.addEventListener("click", async () => {
    result.hidden = true;
    const notes = slot("notes").value.trim();
    const deploy = slot("deploy").checked;
    const force = slot("force").checked;
    try {
      let res;
      if (mode === "file") {
        if (!file) return finish(false, "Choose a build file first.");
        if (!/\.apk$/i.test(file.name) && !slot("version").value.trim()) return finish(false, "Enter the version for this build, e.g. 1.2.0.");
        go.disabled = true;
        setProgress(0, "Uploading…");
        const up = await uploadFile(file, (f) => setProgress(f, `Uploading ${Math.round(f * 100)}%`));
        setProgress(null, "Publishing…");
        res = await api("/api/publish", { method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ app: app.id, uploadId: up.uploadId, notes, version: slot("version").value.trim(), via: slot("via").value, deploy, force }) });
      } else {
        const url = slot("url").value.trim();
        if (!url) return finish(false, "Paste a GitHub repo or release link first.");
        go.disabled = true;
        setProgress(null, "Linking release…");
        res = await api("/api/link", { method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ app: app.id, url, notes, deploy, force }) });
      }
      const run = await streamRun(res, log);
      if (run.code === 0) {
        await loadCatalog();
        const fresh = state.data.apps.find((a) => a.id === app.id);
        finish(true, `Published. ${esc(app.name)} is now <b>${esc(versionLine(fresh))}</b>. ${deploy
          ? `The live store updates in about a minute: <a href="${esc(state.data.store.siteUrl)}#/app/${encodeURIComponent(app.id)}" target="_blank" rel="noopener">view it</a>.`
          : "It isn't live yet; publish again with \"Push to the live store\" ticked when you're ready."}`);
        slot("versions").innerHTML = Object.entries(fresh.releases).map(([p, r]) =>
          `<span class="chip">${esc(PLAT[p] || p)} <b>${esc(r.versionName || "")}</b>${r.versionCode != null ? ` (code ${esc(r.versionCode)})` : ""}</span>`).join("");
      } else {
        finish(false, esc(lastError(run.text)));
      }
    } catch (e) {
      finish(false, esc(e.message));
    }
  });
}

/* ---------------- new app view ---------------- */

/** The listing form: a new app, or (with `editing`) an existing listing, whose id never changes. */
function showNew(editing = null) {
  state.selected = editing?.id || null;
  renderList();
  const main = $("#main");
  main.replaceChildren($("#tplNew").content.cloneNode(true));
  const slot = (n) => $(`[data-slot="${n}"]`, main);
  if (editing) {
    slot("title").textContent = `Edit ${editing.name}`;
    slot("lead").textContent = "Change the name, icon or text shown in the store. The ID stays the same, so installed copies keep getting updates.";
    slot("iconHint").textContent = "leave empty to keep the current icon";
    slot("name").value = editing.name;
    slot("id").value = editing.id;
    slot("id").disabled = true;
    if (![...slot("category").options].some((o) => o.value === editing.category)) slot("category").add(new Option(editing.category));
    slot("category").value = editing.category;
    slot("repo").value = editing.repo || "";
    slot("tagline").value = editing.tagline || "";
    slot("description").value = editing.description || "";
    if (/^#[0-9a-f]{6}$/i.test(editing.accent || "")) slot("accent").value = editing.accent;
    slot("go").textContent = "Save and publish";
  }
  let idTouched = Boolean(editing);
  slot("id").addEventListener("input", () => { idTouched = true; });
  slot("name").addEventListener("input", (e) => {
    if (!idTouched) slot("id").value = e.target.value.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
  });
  slot("cancel").addEventListener("click", () => (editing ? showApp(editing.id) : showWelcome()));
  slot("go").addEventListener("click", async () => {
    const result = slot("result"), log = slot("log"), go = slot("go");
    const show = (ok, html) => { result.hidden = false; result.className = `result ${ok ? "ok" : "err"}`; result.innerHTML = html; go.disabled = false; };
    const id = slot("id").value.trim(), name = slot("name").value.trim();
    if (!name || !/^[a-z0-9][a-z0-9-]*$/.test(id)) return show(false, "Enter a name and an ID made of lowercase letters, numbers and dashes.");
    go.disabled = true;
    try {
      let iconUploadId = null;
      const icon = slot("icon").files[0];
      if (icon) iconUploadId = (await uploadFile(icon, () => {})).uploadId;
      const fields = { name, category: slot("category").value, tagline: slot("tagline").value.trim(),
        description: slot("description").value.trim(), repo: slot("repo").value.trim(), accent: slot("accent").value, iconUploadId };
      const res = editing
        ? await api("/api/edit-app", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ app: id, ...fields }) })
        : await api("/api/add-app", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ id, ...fields }) });
      const run = await streamRun(res, log);
      if (run.code !== 0) return show(false, esc(lastError(run.text)));
      await loadCatalog();
      showApp(id);
    } catch (e) {
      show(false, esc(e.message));
    }
  });
}

function showWelcome() {
  state.selected = null;
  renderList();
  $("#main").innerHTML = `<div class="empty"><h2 style="color:var(--text);margin:0 0 6px">Choose an app</h2>
    Pick the app you're publishing on the left, or click <b>+ New app</b>.</div>`;
}

/* ---------------- start ---------------- */

$("#appList").addEventListener("click", (e) => { const b = e.target.closest("[data-id]"); if (b) showApp(b.dataset.id); });
$("#filter").addEventListener("input", (e) => { state.filter = e.target.value; renderList(); });
$("#newAppBtn").addEventListener("click", () => showNew());
setInterval(() => api("/api/ping", { method: "POST" }).catch(() => {}), 60_000);

// Refresh: pull what changed on GitHub (apps added or edited elsewhere) and show it, keeping the open page.
async function refreshAll() {
  $("#refreshBtn").disabled = true;
  try {
    await loadCatalog(true);
    if (state.selected && state.data.apps.some((a) => a.id === state.selected) && $("#main [data-slot=follow]")) showApp(state.selected);
  } finally { $("#refreshBtn").disabled = false; }
  checkReleases();
}
$("#refreshBtn").addEventListener("click", refreshAll);
$("#checkAllBtn").addEventListener("click", () => checkReleases());
document.addEventListener("keydown", (e) => {
  if (e.key === "F5" || ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "r")) { e.preventDefault(); refreshAll(); }
});
// Check by itself: when the Publisher opens (below), then every 15 minutes while it's open.
setInterval(() => { loadCatalog(true).then(() => checkReleases()).catch(() => {}); }, 15 * 60_000);

loadCatalog(true)
  .then(() => { showWelcome(); checkReleases(); })
  .catch((e) => { $("#main").innerHTML = `<div class="empty">${esc(e.message)}</div>`; });
