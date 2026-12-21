"use strict";
// The store page's motion: curves, timing table and the CSS that has to match them.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const M = require("../../site/motion.js");

const site = path.join(__dirname, "..", "..", "site");
const css = fs.readFileSync(path.join(site, "styles.css"), "utf8");

test("the curves start at 0, end at 1, and outBack overshoots", () => {
  for (const f of Object.values(M.EASINGS)) { assert.ok(Math.abs(f(0)) < 1e-12); assert.ok(Math.abs(f(1) - 1) < 1e-12); }
  assert.ok(Math.max(...[...Array(50)].map((_, i) => M.EASINGS.outBack(i / 50))) > 1.05);
  assert.match(M.cssEasing("outCubic"), /^linear\(0, 0\.1199, .*, 1\)$/);
  assert.equal(M.easeVar("inOutSine"), "--ease-in-out-sine");
});

test("styles.css carries every curve as the sampled linear() and every timed animation as in the table", () => {
  for (const name of Object.keys(M.EASINGS)) {
    const v = `${M.easeVar(name)}: ${M.cssEasing(name)};`;
    assert.ok(css.includes(v), v);
  }
  for (const [k, t] of Object.entries(M.TIMING)) {
    if (t.css) assert.ok(css.includes(t.css), `${k}: ${t.css}`);
    if (t.css) assert.ok(t.css.includes(`${t.ms}ms`), `${k}: duration matches`);
  }
  assert.ok((css.match(/@keyframes /g) || []).length >= 12);
});

test("reduced motion stops the drift, the shimmer and every long animation", () => {
  const i = css.indexOf("@media (prefers-reduced-motion: reduce)");
  assert.ok(i >= 0);
  const block = css.slice(i, css.indexOf("\n}", i));
  assert.match(block, /animation-duration: 1ms !important/);
  assert.match(block, /transition-duration: 1ms !important/);
  assert.match(block, /\.glow[^{]*\{[^}]*animation: none/);
});

test("motion uses transform and opacity only", () => {
  for (const m of css.matchAll(/@keyframes [\w-]+ \{([^@]*?)\}\s*\}/g)) {
    const props = [...m[1].matchAll(/([\w-]+):/g)].map((x) => x[1]);
    for (const p of props) assert.ok(["transform", "opacity"].includes(p), `${m[0].slice(0, 30)}: ${p}`);
  }
});

test("progress labels from the main process become a share, or null when they give none", () => {
  assert.equal(M.progressOf("Downloading 42%"), 0.42);
  assert.equal(M.progressOf("Downloading 100%"), 1);
  for (const l of ["Starting…", "Downloading…", "Installing…", "", undefined]) assert.equal(M.progressOf(l), null);
});

test("stagger is capped, FLIP inverts the move, done animations resume where they were", () => {
  assert.equal(M.stagger(0), 0);
  assert.equal(M.stagger(3), 3 * M.TIMING.stagger.ms);
  assert.equal(M.stagger(500), M.STAGGER_CAP * M.TIMING.stagger.ms);
  assert.deepEqual(M.flipFrom({ left: 10, top: 200 }, { left: 310, top: 50 }), { dx: -300, dy: 150 });
  assert.equal(M.elapsedDelay(1000, 1250), "-250ms");
  assert.equal(M.elapsedDelay(1000, 900), "-0ms");
});

test("the desktop window gets motion.js before app.js, behind the same CSP", () => {
  execFileSync(process.execPath, [path.join(__dirname, "..", "scripts", "copy-site.mjs")]);
  const web = path.join(__dirname, "..", "web");
  assert.equal(fs.readFileSync(path.join(web, "motion.js"), "utf8"), fs.readFileSync(path.join(site, "motion.js"), "utf8"));
  const html = fs.readFileSync(path.join(web, "index.html"), "utf8");
  assert.match(html, /Content-Security-Policy" content="default-src 'self'; script-src 'self';/);
  assert.ok(html.indexOf('src="motion.js') > 0 && html.indexOf('src="motion.js') < html.indexOf('src="app.js'));
  assert.ok(!/https?:\/\/[^"]*\.(css|js|woff2?)/.test(html), "no external scripts, styles or fonts");
});
