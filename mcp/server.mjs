#!/usr/bin/env node
// Novrin Store MCP connector: lets Claude and ChatGPT browse the store and publish builds.
// Every action goes through the standard CLI (tools/novrin_store.py), so the connector,
// the terminal and CI all publish the same way.
//
//   node server.mjs                     stdio (Claude Code, Claude Desktop)
//   node server.mjs --http              Streamable HTTP on 127.0.0.1:8787 (claude.ai, ChatGPT)
//     needs NOVRIN_STORE_MCP_TOKEN; the endpoint is /mcp/<token>
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { StreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/streamableHttp.js";
import { execFile } from "node:child_process";
import { createServer } from "node:http";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { timingSafeEqual } from "node:crypto";
import { z } from "zod";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const CLI = join(ROOT, "tools", "novrin_store.py");
const CATALOG = join(ROOT, "site", "catalog.json");
const PLATFORMS = ["android", "windows", "linux", "macos"];

function cli(args, timeoutMs = 15 * 60 * 1000) {
  return new Promise((ok) => {
    execFile("python3", [CLI, ...args], { cwd: ROOT, timeout: timeoutMs, maxBuffer: 8 << 20 }, (err, stdout, stderr) => {
      ok({ ok: !err, out: [stdout, stderr].filter(Boolean).join("\n").trim() || (err ? String(err) : "done") });
    });
  });
}

const text = (t, isError = false) => ({ content: [{ type: "text", text: t }], isError });
const json = (obj) => text(JSON.stringify(obj, null, 2));

async function catalog() {
  return JSON.parse(await readFile(CATALOG, "utf8"));
}

function summary(app) {
  return {
    id: app.id,
    name: app.name,
    category: app.category,
    tagline: app.tagline,
    updatedAt: app.updatedAt,
    platforms: Object.fromEntries(Object.entries(app.releases).map(([p, r]) => [p, r.versionName || "web"])),
  };
}

async function downloadTo(url, dir) {
  const u = new URL(url);
  if (u.protocol !== "https:") throw new Error("download_url must be https");
  const res = await fetch(u, { redirect: "follow" });
  if (!res.ok) throw new Error(`download failed: HTTP ${res.status}`);
  if ((res.headers.get("content-type") || "").startsWith("text/html")) {
    throw new Error("the link returned a web page, not a file (for Google Drive, share it as 'Anyone with the link')");
  }
  const cd = res.headers.get("content-disposition") || "";
  const name = (cd.match(/filename\*?=(?:UTF-8'')?"?([^";]+)/i)?.[1] || basename(u.pathname) || "build").replace(/[^\w.\-]/g, "_");
  const path = join(dir, decodeURIComponent(name));
  await writeFile(path, Buffer.from(await res.arrayBuffer()));
  return path;
}

function buildServer() {
  const server = new McpServer({ name: "novrin-store", version: "1.0.0" }, {
    instructions:
      "Novrin Store is the user's own app store (website + Android store app). Use list_apps/get_app to see what is " +
      "published. To release a new build use publish_build: it creates a GitHub Release in the app's repo (or uploads " +
      "to Google Drive for large files), rebuilds the catalog and, with deploy=true, pushes the live store. New apps " +
      "need add_app first. Publishing makes the build downloadable by anyone with the store link, so confirm with the user first.",
  });

  server.registerTool("list_apps", {
    title: "List store apps",
    description: "List every app in the Novrin Store with its latest version per platform.",
    inputSchema: {},
    annotations: { readOnlyHint: true },
  }, async () => json((await catalog()).apps.map(summary)));

  server.registerTool("get_app", {
    title: "Get app details",
    description: "Full listing for one app: description, release notes, download links, package name and version codes.",
    inputSchema: { app_id: z.string().describe("App id, e.g. 'wildkin'") },
    annotations: { readOnlyHint: true },
  }, async ({ app_id }) => {
    const app = (await catalog()).apps.find((a) => a.id === app_id);
    return app ? json(app) : text(`No app '${app_id}'. Use list_apps to see ids.`, true);
  });

  server.registerTool("publish_build", {
    title: "Publish a build",
    description:
      "Publish a new build of an existing app to the store. Give either file_path (a file on the store machine) or " +
      "download_url (an https link the server downloads). Android version is read from the APK; other platforms need version.",
    inputSchema: {
      app_id: z.string(),
      file_path: z.string().optional().describe("Absolute path to the build on the store machine"),
      download_url: z.string().optional().describe("https URL of the build, if not a local file"),
      version: z.string().optional().describe("Version for non-Android builds, e.g. 1.2.0"),
      notes: z.string().optional().describe("Release notes shown under What's new"),
      via: z.enum(["github", "drive"]).optional().describe("github (default when the app has a repo) or drive for big files"),
      platform: z.enum(PLATFORMS).optional(),
      deploy: z.boolean().default(true).describe("Push the updated catalog so the live store shows it now"),
    },
    annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: true },
  }, async (a) => {
    if (!a.file_path === !a.download_url) return text("Give exactly one of file_path or download_url.", true);
    let tmp;
    try {
      let file = a.file_path;
      if (a.download_url) {
        tmp = await mkdtemp(join(tmpdir(), "novrin-store-"));
        file = await downloadTo(a.download_url, tmp);
      }
      const args = ["publish", file, "--app", a.app_id];
      if (a.version) args.push("--version", a.version);
      if (a.notes) args.push("--notes", a.notes);
      if (a.via) args.push("--via", a.via);
      if (a.platform) args.push("--platform", a.platform);
      if (a.deploy) args.push("--deploy");
      const r = await cli(args);
      return text(r.out, !r.ok);
    } catch (e) {
      return text(String(e.message || e), true);
    } finally {
      if (tmp) await rm(tmp, { recursive: true, force: true });
    }
  });

  server.registerTool("add_app", {
    title: "Add a new app listing",
    description: "Create a store listing for a new app. Then publish a build with publish_build.",
    inputSchema: {
      id: z.string().regex(/^[a-z0-9][a-z0-9-]*$/).describe("Short id, lowercase-with-dashes"),
      name: z.string(),
      category: z.enum(["Games", "Productivity", "Education", "Tools", "Communication", "Business", "System", "Entertainment"]).default("Tools"),
      tagline: z.string().describe("One line shown under the name"),
      description: z.string().optional(),
      repo: z.string().optional().describe("GitHub repo name (under the store owner) that holds releases"),
      icon_path: z.string().optional().describe("Path to a square PNG icon on the store machine"),
      accent: z.string().regex(/^#[0-9a-fA-F]{6}$/).optional(),
    },
    annotations: { readOnlyHint: false, destructiveHint: false },
  }, async (a) => {
    const args = ["add-app", "--id", a.id, "--name", a.name, "--category", a.category, "--tagline", a.tagline];
    if (a.description) args.push("--description", a.description);
    if (a.repo) args.push("--repo", a.repo);
    if (a.icon_path) args.push("--icon", a.icon_path);
    if (a.accent) args.push("--accent", a.accent);
    const r = await cli(args);
    return text(r.out, !r.ok);
  });

  server.registerTool("refresh_catalog", {
    title: "Refresh the catalog",
    description: "Re-read GitHub Releases and Drive entries and rebuild the store catalog. Set deploy=true to push it live.",
    inputSchema: { deploy: z.boolean().default(false) },
    annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: true },
  }, async ({ deploy }) => {
    const b = await cli(["build"]);
    if (!b.ok || !deploy) return text(b.out, !b.ok);
    const d = await cli(["deploy", "--message", "Refresh store catalog"]);
    return text(`${b.out}\n${d.out}`, !d.ok);
  });

  return server;
}

async function main() {
  if (!process.argv.includes("--http")) {
    await buildServer().connect(new StdioServerTransport());
    return;
  }
  const token = process.env.NOVRIN_STORE_MCP_TOKEN || "";
  if (token.length < 24) {
    console.error("Set NOVRIN_STORE_MCP_TOKEN to a random secret of at least 24 characters (e.g. `openssl rand -hex 24`).");
    process.exit(1);
  }
  const port = Number(process.env.PORT || 8787);
  const host = process.env.HOST || "127.0.0.1";
  const expected = Buffer.from(`/mcp/${token}`);

  createServer(async (req, res) => {
    const path = Buffer.from((req.url || "").split("?")[0]);
    if (path.length !== expected.length || !timingSafeEqual(path, expected)) {
      res.writeHead(404).end();
      return;
    }
    if (req.method !== "POST") {
      res.writeHead(405, { Allow: "POST" }).end();
      return;
    }
    let body = "";
    for await (const chunk of req) body += chunk;
    let parsed;
    try { parsed = JSON.parse(body); } catch { res.writeHead(400).end("bad json"); return; }
    // Stateless: a fresh server + transport per request.
    const server = buildServer();
    const transport = new StreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true });
    res.on("close", () => { transport.close(); server.close(); });
    await server.connect(transport);
    await transport.handleRequest(req, res, parsed);
  }).listen(port, host, () => console.error(`Novrin Store MCP on http://${host}:${port}/mcp/<token>`));
}

main().catch((e) => { console.error(e); process.exit(1); });
