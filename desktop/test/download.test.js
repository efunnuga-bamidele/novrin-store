"use strict";
const test = require("node:test");
const assert = require("node:assert");
const crypto = require("node:crypto");
const fs = require("node:fs");
const http = require("node:http");
const os = require("node:os");
const path = require("node:path");
const { downloadVerified } = require("../download");

// Serves a file in small, spaced-out chunks, like a real download.
function serve(data) {
  const server = http.createServer(async (_req, res) => {
    res.writeHead(200, { "Content-Length": data.length });
    for (let i = 0; i < data.length; i += 64 * 1024) {
      res.write(data.subarray(i, i + 64 * 1024));
      await new Promise((r) => setTimeout(r, 1));
    }
    res.end();
  });
  return new Promise((r) => server.listen(0, "127.0.0.1", () => r(server)));
}

test("the saved file is identical to the download, first byte to last", async () => {
  const data = crypto.randomBytes(6 * 1024 * 1024);
  const sha = crypto.createHash("sha256").update(data).digest("hex");
  const server = await serve(data);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "novrin-dl-"));
  try {
    const dest = path.join(dir, "sub", "file.bin");
    const seen = [];
    const got = await downloadVerified({ url: `http://127.0.0.1:${server.address().port}/f`, size: data.length, sha256: sha }, dest, (p) => seen.push(p));
    assert.strictEqual(got, sha);
    assert.ok(fs.readFileSync(dest).equals(data), "file on disk differs from what was served");
    assert.strictEqual(seen.at(-1), 100);
  } finally {
    server.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a file that doesn't match the catalog checksum is refused", async () => {
  const data = crypto.randomBytes(256 * 1024);
  const server = await serve(data);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "novrin-dl-"));
  try {
    await assert.rejects(
      downloadVerified({ url: `http://127.0.0.1:${server.address().port}/f`, size: data.length, sha256: "0".repeat(64) }, path.join(dir, "f")),
      /didn't match/);
  } finally {
    server.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
