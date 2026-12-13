#!/usr/bin/env node
// Novrin Publisher: a local desktop app for publishing builds to the Novrin Store.
// Serves a UI on 127.0.0.1 only, with a random per-launch token. Every action runs the
// standard CLI (tools/novrin_store.py), so it publishes exactly like the terminal and the connector.
import { spawn, execFile } from "node:child_process";
import { createReadStream, createWriteStream, existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, extname, join, normalize, resolve } from "node:path";
import { randomBytes, timingSafeEqual } from "node:crypto";
import { pipeline } from "node:stream/promises";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(HERE, "..");
const CLI = join(ROOT, "tools", "novrin_store.py");
const UI = join(HERE, "ui");
const ICONS = join(ROOT, "site", "icons");
const STATE_DIR = join(process.env.XDG_RUNTIME_DIR || join(homedir(), ".cache"), "novrin-publisher");
const STATE = join(STATE_DIR, "instance.json");
const UPLOADS = join(tmpdir(), `novrin-publisher-${process.getuid?.() ?? "u"}`);
const IDLE_MS = 15 * 60 * 1000; // quit 15 minutes after the window stops checking in

const token = randomBytes(24).toString("hex");
const tokenBuf = Buffer.from(token);
const uploads = new Map(); // id -> { path, name, size }
let lastSeen = Date.now();
let busy = false;

const MIME = { ".html": "text/html; charset=utf-8", ".css": "text/css", ".js": "text/javascript", ".png": "image/png", ".svg": "image/svg+xml", ".json": "application/json" };

function authorized(req) {
  const t = Buffer.from(String(req.headers["x-novrin-token"] || ""));
  return t.length === tokenBuf.length && timingSafeEqual(t, tokenBuf);
}

function sendJson(res, code, obj) {
  res.writeHead(code, { "Content-Type": "application/json", "Cache-Control": "no-store" });
  res.end(JSON.stringify(obj));
}

async function readJson(req, limit = 1 << 20) {
  let body = "";
  for await (const c of req) {
    body += c;
    if (body.length > limit) throw new Error("request too large");
  }
  return JSON.parse(body || "{}");
}

/** Run the CLI and stream its output to the client; the last line is "__EXIT__ <code>". */
function runCli(res, args, cleanup) {
  if (busy) return sendJson(res, 409, { error: "Another publish is still running. Wait for it to finish." });
  busy = true;
  res.writeHead(200, { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" });
  res.write(`$ novrin_store ${args.map((a) => (/\s/.test(a) ? JSON.stringify(a) : a)).join(" ")}\n`);
  const env = { ...process.env, PATH: `${join(homedir(), ".local/bin")}:${process.env.PATH}`, PYTHONUNBUFFERED: "1" };
  const p = spawn("python3", [CLI, ...args], { cwd: ROOT, env });
  p.stdout.on("data", (d) => res.write(d));
  p.stderr.on("data", (d) => res.write(d));
  p.on("error", (e) => res.write(`error: ${e.message}\n`));
  p.on("close", (code) => {
    busy = false;
    cleanup?.();
    res.end(`\n__EXIT__ ${code ?? 1}\n`);
  });
}

function catalogData() {
  const apps = JSON.parse(readFileSync(join(ROOT, "catalog", "apps.json"), "utf8"));
  const cat = existsSync(join(ROOT, "site", "catalog.json")) ? JSON.parse(readFileSync(join(ROOT, "site", "catalog.json"), "utf8")) : { apps: [] };
  const live = Object.fromEntries(cat.apps.map((a) => [a.id, a]));
  return {
    store: apps.store,
    apps: apps.apps.map((a) => ({
      id: a.id, name: a.name, category: a.category, tagline: a.tagline, description: a.description || "", icon: a.icon, accent: a.accent, repo: a.repo || null,
      releases: Object.fromEntries(Object.entries(live[a.id]?.releases || {}).map(([p, r]) => [p, {
        versionName: r.versionName, versionCode: r.versionCode ?? null, source: r.source, url: r.url, releasedAt: r.releasedAt ?? null,
        releaseUrl: r.releaseUrl ?? null,
      }])),
      // The saved GitHub repo each platform follows: new releases there go live by themselves.
      follows: a.sources.filter((s) => s.kind === "github" && s.repo).map((s) => ({
        platform: s.platform, repoUrl: `https://github.com/${apps.store.owner}/${s.repo}`, tagPrefix: s.tagPrefix || "" })),
      updatedAt: live[a.id]?.updatedAt ?? null,
    })),
  };
}

function takeUpload(id) {
  const u = uploads.get(id);
  if (!u || !existsSync(u.path)) throw new Error("That upload has expired. Add the file again.");
  uploads.delete(id);
  return u;
}

/** Run the CLI and collect its output (for quick JSON answers, not publishes). */
function runCliQuiet(args) {
  return new Promise((done) => {
    execFile("python3", [CLI, ...args], { cwd: ROOT, maxBuffer: 8 << 20, env: { ...process.env, PYTHONUNBUFFERED: "1" } },
      (err, stdout, stderr) => done({ code: err ? (err.code ?? 1) : 0, stdout, stderr }));
  });
}

/** Bring this copy of the store up to date with GitHub (apps added or changed elsewhere, catalog updates). */
function syncRepo() {
  return new Promise((done) => {
    if (busy) return done(false);
    execFile("git", ["pull", "-q", "--rebase", "--autostash"], { cwd: ROOT, timeout: 60_000 }, (err) => done(!err));
  });
}

const routes = {
  "GET /api/catalog": async (req, res, url) => {
    const synced = url.searchParams.get("sync") === "1" ? await syncRepo() : null;
    sendJson(res, 200, { ...catalogData(), synced });
  },

  // Which apps have a newer release in their saved repo than the live store shows.
  "GET /api/check": async (req, res, url) => {
    if (busy) return sendJson(res, 409, { error: "A publish is running. Check again when it finishes." });
    const app = url.searchParams.get("app");
    const r = await runCliQuiet(["check", "--json", ...(app ? ["--app", app] : [])]);
    if (r.code !== 0) {
      const msg = (r.stderr.match(/^error: (.*)$/m) || [])[1] || "The check failed.";
      return sendJson(res, 502, { error: msg });
    }
    try { sendJson(res, 200, JSON.parse(r.stdout.trim().split("\n").pop())); }
    catch { sendJson(res, 502, { error: "The check returned something unexpected." }); }
  },

  // Put every waiting release live now.
  "POST /api/apply": (req, res) => runCli(res, ["check", "--apply"]),

  "POST /api/ping": (req, res) => { lastSeen = Date.now(); sendJson(res, 200, { ok: true, busy }); },

  // Raw file body, name in the query string. Streamed to disk so huge games don't sit in memory.
  "POST /api/upload": async (req, res, url) => {
    const name = basename(url.searchParams.get("name") || "").replace(/[^\w.\- ]/g, "_");
    if (!name || name.startsWith(".")) return sendJson(res, 400, { error: "missing file name" });
    mkdirSync(UPLOADS, { recursive: true, mode: 0o700 });
    const id = randomBytes(8).toString("hex");
    const dir = join(UPLOADS, id);
    mkdirSync(dir, { mode: 0o700 });
    const path = join(dir, name);
    try {
      await pipeline(req, createWriteStream(path));
    } catch (e) {
      rmSync(dir, { recursive: true, force: true });
      return sendJson(res, 500, { error: `upload failed: ${e.message}` });
    }
    const size = statSync(path).size;
    uploads.set(id, { path, name, size, dir });
    sendJson(res, 200, { uploadId: id, name, size });
  },

  "POST /api/publish": async (req, res) => {
    const b = await readJson(req);
    let u;
    try { u = takeUpload(b.uploadId); } catch (e) { return sendJson(res, 400, { error: e.message }); }
    const args = ["publish", u.path, "--app", String(b.app)];
    if (b.version) args.push("--version", String(b.version));
    if (b.notes) args.push("--notes", String(b.notes));
    if (b.via === "github" || b.via === "drive") args.push("--via", b.via);
    if (b.force) args.push("--force");
    if (b.deploy !== false) args.push("--deploy");
    runCli(res, args, () => rmSync(u.dir, { recursive: true, force: true }));
  },

  "POST /api/link": async (req, res) => {
    const b = await readJson(req);
    const args = ["link-release", String(b.url || ""), "--app", String(b.app)];
    if (b.version) args.push("--version", String(b.version));
    if (b.notes) args.push("--notes", String(b.notes));
    if (b.force) args.push("--force");
    if (b.deploy !== false) args.push("--deploy");
    runCli(res, args);
  },

  "POST /api/add-app": async (req, res) => {
    const b = await readJson(req);
    const args = ["add-app", "--id", String(b.id || ""), "--name", String(b.name || ""), "--category", String(b.category || "Tools")];
    if (b.tagline) args.push("--tagline", String(b.tagline));
    if (b.description) args.push("--description", String(b.description));
    if (b.repo) args.push("--repo", String(b.repo));
    if (b.accent && /^#[0-9a-f]{6}$/i.test(b.accent)) args.push("--accent", b.accent);
    let u = null;
    if (b.iconUploadId) {
      try { u = takeUpload(b.iconUploadId); } catch (e) { return sendJson(res, 400, { error: e.message }); }
      args.push("--icon", u.path);
    }
    args.push("--deploy");
    runCli(res, args, () => u && rmSync(u.dir, { recursive: true, force: true }));
  },

  "POST /api/edit-app": async (req, res) => {
    const b = await readJson(req);
    const args = ["edit-app", "--app", String(b.app || "")];
    for (const k of ["name", "category", "tagline", "description"]) if (typeof b[k] === "string") args.push(`--${k}`, b[k]);
    if (b.repo) args.push("--repo", String(b.repo));
    if (b.accent && /^#[0-9a-f]{6}$/i.test(b.accent)) args.push("--accent", b.accent);
    let u = null;
    if (b.iconUploadId) {
      try { u = takeUpload(b.iconUploadId); } catch (e) { return sendJson(res, 400, { error: e.message }); }
      args.push("--icon", u.path);
    }
    args.push("--deploy");
    runCli(res, args, () => u && rmSync(u.dir, { recursive: true, force: true }));
  },

  "POST /api/deploy": (req, res) => runCli(res, ["deploy", "--message", "Update store catalog"]),
};

function serveStatic(res, base, rel) {
  const p = normalize(join(base, rel));
  if (!p.startsWith(base) || !existsSync(p) || statSync(p).isDirectory()) { res.writeHead(404).end(); return; }
  res.writeHead(200, { "Content-Type": MIME[extname(p)] || "application/octet-stream", "Cache-Control": "no-store" });
  createReadStream(p).pipe(res);
}

const server = createServer(async (req, res) => {
  // Only this machine, and only our own page: block DNS-rebinding and cross-site requests.
  const host = String(req.headers.host || "");
  if (!/^(127\.0\.0\.1|localhost):\d+$/.test(host)) { res.writeHead(403).end(); return; }
  const url = new URL(req.url, `http://${host}`);
  try {
    if (url.pathname.startsWith("/api/")) {
      if (!authorized(req)) return sendJson(res, 401, { error: "unauthorized" });
      const route = routes[`${req.method} ${url.pathname}`];
      if (!route) return sendJson(res, 404, { error: "not found" });
      lastSeen = Date.now();
      return await route(req, res, url);
    }
    if (req.method !== "GET") { res.writeHead(405).end(); return; }
    if (url.pathname.startsWith("/icons/")) return serveStatic(res, ICONS, url.pathname.slice(7));
    return serveStatic(res, UI, url.pathname === "/" ? "index.html" : url.pathname.slice(1));
  } catch (e) {
    if (!res.headersSent) sendJson(res, 500, { error: e.message });
    else res.end(`\nerror: ${e.message}\n__EXIT__ 1\n`);
  }
});

server.listen(Number(process.env.PORT || 0), "127.0.0.1", () => {
  const { port } = server.address();
  const url = `http://127.0.0.1:${port}/#t=${token}`;
  mkdirSync(STATE_DIR, { recursive: true, mode: 0o700 });
  writeFileSync(STATE, JSON.stringify({ pid: process.pid, port, url }), { mode: 0o600 });
  console.log(url);
});

const timer = setInterval(() => {
  if (!busy && Date.now() - lastSeen > IDLE_MS) shutdown();
}, 30_000);

function shutdown() {
  clearInterval(timer);
  try { if (JSON.parse(readFileSync(STATE, "utf8")).pid === process.pid) rmSync(STATE); } catch {}
  for (const u of uploads.values()) rmSync(u.dir, { recursive: true, force: true });
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 2000).unref();
}
process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
