// Downloads a catalog file and checks it against the catalog. No Electron here, so it can be tested with plain Node.
"use strict";

const crypto = require("node:crypto");
const fs = require("node:fs");
const fsp = require("node:fs/promises");
const path = require("node:path");
const { Readable, Transform } = require("node:stream");
const { pipeline } = require("node:stream/promises");

/** Downloads rel.url to dest, reporting whole percentages (or null when the size is unknown). Returns the file's SHA-256. */
async function downloadVerified(rel, dest, onProgress = () => {}) {
  await fsp.mkdir(path.dirname(dest), { recursive: true });
  const res = await fetch(rel.url, { redirect: "follow" });
  if (!res.ok || !res.body) throw new Error(`Download failed (HTTP ${res.status}).`);
  const total = Number(res.headers.get("content-length")) || rel.size || 0;
  let got = 0, lastPct;
  // Progress is a step inside the pipe that writes the file, so every byte counted is a byte written.
  const meter = new Transform({
    transform(chunk, _enc, done) {
      got += chunk.length;
      const pct = total ? Math.floor((got / total) * 100) : null;
      if (pct !== lastPct) { lastPct = pct; onProgress(pct); }
      done(null, chunk);
    },
  });
  await pipeline(Readable.fromWeb(res.body), meter, fs.createWriteStream(dest, { mode: 0o644 }));
  return verifyFile(dest, rel);
}

/** Checks the file as it is on disk against the catalog; returns its SHA-256. */
async function verifyFile(file, rel) {
  const size = (await fsp.stat(file)).size;
  if (rel.size && size !== rel.size) throw new Error(`The download was incomplete (${size} of ${rel.size} bytes). Try again.`);
  const hash = crypto.createHash("sha256");
  await pipeline(fs.createReadStream(file), hash);
  const sha = hash.digest("hex");
  if (rel.sha256 && sha !== rel.sha256.toLowerCase()) throw new Error("The downloaded file didn't match the store's checksum, so it was not installed.");
  return sha;
}

module.exports = { downloadVerified, verifyFile };
