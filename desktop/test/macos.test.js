"use strict";
// Mac installs with a stand-in for hdiutil, ditto and open: everything happens inside a temp folder.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");
const { installMacApp, openMacApp, scheduleSwap } = require("../macos");

function tmpDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), "novrin-mac-"));
}

// Acts like the real tools: a "disk image" or "zip" is a file whose text becomes the app's Info.plist.
function fakeTools(appName = "Fake App.app") {
  const calls = [];
  const mounted = new Set();
  const makeApp = (dir, file) => {
    fs.mkdirSync(path.join(dir, appName, "Contents"), { recursive: true });
    fs.writeFileSync(path.join(dir, appName, "Contents", "Info.plist"), fs.readFileSync(file));
  };
  const run = async (cmd, args) => {
    calls.push([cmd, ...args]);
    if (cmd === "hdiutil" && args[0] === "attach") {
      const mnt = args[args.indexOf("-mountpoint") + 1];
      makeApp(mnt, args.at(-1));
      fs.symlinkSync("/Applications", path.join(mnt, "Applications")); // DMGs usually carry this link
      mounted.add(mnt);
    } else if (cmd === "hdiutil" && args[0] === "detach") {
      if (!mounted.delete(args[1])) throw new Error("hdiutil failed: not mounted");
      fs.rmSync(args[1], { recursive: true, force: true });
      fs.mkdirSync(args[1]);
    } else if (cmd === "ditto" && args[0] === "-x") {
      makeApp(args[3], args[2]);
    } else if (cmd === "ditto") {
      fs.cpSync(args[0], args[1], { recursive: true, verbatimSymlinks: true });
    } else if (cmd !== "open") throw new Error(`unexpected ${cmd}`);
  };
  return { run, calls, mounted };
}

test("a .dmg is mounted read-only, its app copied into the folder, and the image detached", async () => {
  const dir = tmpDir();
  try {
    const dmg = path.join(dir, "App-1.0.dmg");
    fs.writeFileSync(dmg, "v1");
    const dest = path.join(dir, "Applications", "Novrin", "Novrin Chat.app");
    const tools = fakeTools();
    assert.strictEqual(await installMacApp(dmg, dest, tools.run), dest);
    assert.strictEqual(fs.readFileSync(path.join(dest, "Contents", "Info.plist"), "utf8"), "v1");
    const attach = tools.calls.find((c) => c[1] === "attach");
    assert.deepStrictEqual(attach.slice(0, 4), ["hdiutil", "attach", "-nobrowse", "-readonly"]);
    assert.strictEqual(tools.mounted.size, 0, "the disk image was left mounted");
    assert.deepStrictEqual(fs.readdirSync(path.dirname(dest)), ["Novrin Chat.app"], "staging files were left behind");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a .zip holding an app is unpacked with ditto, and an update replaces the old copy", async () => {
  const dir = tmpDir();
  try {
    const dest = path.join(dir, "Novrin", "Novrin Chat.app");
    for (const v of ["v1", "v2"]) {
      const zip = path.join(dir, `App-${v}.zip`);
      fs.writeFileSync(zip, v);
      const tools = fakeTools();
      await installMacApp(zip, dest, tools.run);
      assert.deepStrictEqual(tools.calls[0].slice(0, 3), ["ditto", "-x", "-k"]);
    }
    assert.strictEqual(fs.readFileSync(path.join(dest, "Contents", "Info.plist"), "utf8"), "v2");
    assert.deepStrictEqual(fs.readdirSync(path.dirname(dest)), ["Novrin Chat.app"]);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a download without an app is refused, the image is still detached, and nothing is installed", async () => {
  const dir = tmpDir();
  try {
    const dmg = path.join(dir, "NotAnApp.dmg");
    fs.writeFileSync(dmg, "x");
    const tools = fakeTools("readme.txt");
    const dest = path.join(dir, "Novrin", "X.app");
    await assert.rejects(installMacApp(dmg, dest, tools.run), /doesn't contain a Mac app/);
    assert.strictEqual(tools.mounted.size, 0);
    assert.deepStrictEqual(fs.readdirSync(path.dirname(dest)), []);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("opening an app goes through open -a", async () => {
  const tools = fakeTools();
  await openMacApp("/x/Novrin Chat.app", tools.run);
  assert.deepStrictEqual(tools.calls, [["open", "-a", "/x/Novrin Chat.app"]]);
});

test("self-update swaps the app only after the running copy exits, then opens the new one",
  { skip: process.platform === "win32" && "needs /bin/sh" }, async () => {
    const dir = tmpDir();
    try {
      const bin = path.join(dir, "bin");
      fs.mkdirSync(bin);
      fs.writeFileSync(path.join(bin, "open"), `#!/bin/sh\necho "$@" > "${path.join(dir, "opened")}"\n`, { mode: 0o755 });
      const cur = path.join(dir, "Novrin Store.app");
      const staging = path.join(dir, ".novrin-staging-1");
      const staged = path.join(staging, "Novrin Store.app");
      fs.mkdirSync(cur); fs.writeFileSync(path.join(cur, "v"), "old");
      fs.mkdirSync(staged, { recursive: true }); fs.writeFileSync(path.join(staged, "v"), "new");
      const running = spawn(process.execPath, ["-e", "setTimeout(() => {}, 600)"]);
      const oldPath = process.env.PATH;
      process.env.PATH = `${bin}${path.delimiter}${oldPath}`;
      let swapper;
      try { swapper = scheduleSwap(running.pid, cur, staged, staging); swapper.ref(); } finally { process.env.PATH = oldPath; }
      await new Promise((r) => setTimeout(r, 300));
      assert.strictEqual(fs.readFileSync(path.join(cur, "v"), "utf8"), "old", "swapped while the old copy was still running");
      await new Promise((r) => swapper.on("exit", r));
      assert.strictEqual(fs.readFileSync(path.join(cur, "v"), "utf8"), "new");
      assert.ok(!fs.existsSync(staging) && !fs.existsSync(`${cur}.old`), "leftovers after the swap");
      assert.strictEqual(fs.readFileSync(path.join(dir, "opened"), "utf8").trim(), cur);
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });
