"use strict";
// Mac installs with a stand-in for hdiutil, ditto and open: everything happens inside a temp folder.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");
const { installMacApp, openMacApp, scheduleSwap, removeOldCopy, ownerOf, stageSelfUpdate } = require("../macos");

function tmpDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), "novrin-mac-"));
}

// Acts like the real tools: a "disk image" or "zip" is a file whose text becomes the app's Info.plist.
// plutil answers with bundleId / the executable "Fake App", lipo with archs, ps with the lines in running.
function fakeTools(appName = "Fake App.app", { archs = "x86_64 arm64", bundleId = "org.example.fake", running = [] } = {}) {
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
    } else if (cmd === "plutil") {
      assert.ok(fs.existsSync(args.at(-1)), "plutil read a missing Info.plist");
      return args[1] === "CFBundleIdentifier" ? `${bundleId}\n` : "Fake App\n";
    } else if (cmd === "lipo") {
      assert.strictEqual(path.basename(args[1]), "Fake App");
      assert.strictEqual(path.basename(path.dirname(args[1])), "MacOS");
      return `${archs}\n`;
    } else if (cmd === "ps") {
      return running.map((l) => `${l}\n`).join("");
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

test("an app built only for another kind of Mac is refused, and the installed copy and folder are left as they were", async () => {
  const dir = tmpDir();
  try {
    const dest = path.join(dir, "Novrin", "Novrin Chat.app");
    const v1 = path.join(dir, "v1.zip");
    fs.writeFileSync(v1, "v1");
    await installMacApp(v1, dest, fakeTools().run, { name: "Novrin Chat", arch: "x64" });
    const v2 = path.join(dir, "v2.zip");
    fs.writeFileSync(v2, "v2");
    await assert.rejects(installMacApp(v2, dest, fakeTools(undefined, { archs: "arm64" }).run, { name: "Novrin Chat", arch: "x64" }),
      /This version of Novrin Chat is for Apple Silicon Macs only\./);
    await assert.rejects(installMacApp(v2, dest, fakeTools(undefined, { archs: "x86_64" }).run, { name: "Novrin Chat", arch: "arm64" }),
      /for Intel Macs only/);
    assert.strictEqual(fs.readFileSync(path.join(dest, "Contents", "Info.plist"), "utf8"), "v1");
    assert.deepStrictEqual(fs.readdirSync(path.dirname(dest)), ["Novrin Chat.app"], "staging files were left behind");
    // lipo names variants such as arm64e; they run on Apple Silicon.
    await installMacApp(v2, dest, fakeTools(undefined, { archs: "arm64e" }).run, { name: "Novrin Chat", arch: "arm64" });
    assert.strictEqual(fs.readFileSync(path.join(dest, "Contents", "Info.plist"), "utf8"), "v2");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

// The running check compares POSIX paths, which only exist on the Mac this installer runs on.
test("a running app isn't replaced: the update says to quit it first and changes nothing", { skip: process.platform === "win32" }, async () => {
  const dir = tmpDir();
  try {
    const dest = path.join(dir, "Novrin", "Novrin Chat.app");
    const v1 = path.join(dir, "v1.zip");
    fs.writeFileSync(v1, "v1");
    await installMacApp(v1, dest, fakeTools().run);
    const v2 = path.join(dir, "v2.zip");
    fs.writeFileSync(v2, "v2");
    const exe = path.join(fs.realpathSync(dest), "Contents", "MacOS", "Fake App");
    const tools = fakeTools(undefined, { running: ["/usr/libexec/other", exe] });
    await assert.rejects(installMacApp(v2, dest, tools.run, { name: "Novrin Chat" }), /Quit Novrin Chat first, then update\./);
    assert.strictEqual(fs.readFileSync(path.join(dest, "Contents", "Info.plist"), "utf8"), "v1");
    assert.deepStrictEqual(fs.readdirSync(path.dirname(dest)), ["Novrin Chat.app"]);
    // Another app whose path merely starts the same way doesn't count.
    await installMacApp(v2, dest, fakeTools(undefined, { running: [`${fs.realpathSync(dest)} Helper.app/Contents/MacOS/x`] }).run);
    assert.strictEqual(fs.readFileSync(path.join(dest, "Contents", "Info.plist"), "utf8"), "v2");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a rename that only changes letter case keeps the new copy; a real rename removes the old one", async () => {
  const dir = tmpDir();
  try {
    fs.writeFileSync(path.join(dir, "probe"), "");
    const caseless = fs.existsSync(path.join(dir, "PROBE")); // macOS's default; on a case-sensitive disk these are two apps
    const zip = path.join(dir, "v1.zip");
    fs.writeFileSync(zip, "v1");
    const dest = path.join(dir, "Novrin", "Novrin chat.app");
    await installMacApp(zip, dest, fakeTools().run);
    if (caseless) {
      assert.strictEqual(await removeOldCopy(path.join(dir, "Novrin", "Novrin Chat.app"), dest), false);
      assert.ok(fs.existsSync(path.join(dest, "Contents", "Info.plist")), "the just-installed app was deleted");
    }
    const old = path.join(dir, "Novrin", "Aevora Chat.app");
    fs.mkdirSync(old);
    assert.strictEqual(await removeOldCopy(old, dest), true);
    assert.ok(!fs.existsSync(old) && fs.existsSync(dest));
    assert.strictEqual(await removeOldCopy(undefined, dest), false);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("an app folder another installed app owns (names differing only in case) is found", () => {
  const dir = tmpDir();
  try {
    const records = { chat: { exec: path.join(dir, "Novrin", "Novrin chat.app") }, web: { exec: null } };
    assert.strictEqual(ownerOf(path.join(dir, "Novrin", "Novrin Chat.app"), records, "chat2"), "chat");
    assert.strictEqual(ownerOf(path.join(dir, "Novrin", "Novrin Chat.app"), records, "chat"), null, "an app's own folder is fine");
    assert.strictEqual(ownerOf(path.join(dir, "Novrin", "Novrin Notes.app"), records, "notes"), null);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a self-update must be Novrin Store for this Mac; a refused one leaves no staging folder", async () => {
  const dir = tmpDir();
  try {
    const bundle = path.join(dir, "Novrin Store.app");
    fs.mkdirSync(bundle);
    const zip = path.join(dir, "u.zip");
    fs.writeFileSync(zip, "u");
    await assert.rejects(stageSelfUpdate(zip, bundle, fakeTools().run), /isn't Novrin Store/);
    await assert.rejects(stageSelfUpdate(zip, bundle, fakeTools(undefined, { bundleId: "org.novrin.store.desktop", archs: "x86_64" }).run,
      { arch: "arm64" }), /This version of Novrin Store is for Intel Macs only\./);
    assert.deepStrictEqual(fs.readdirSync(dir).sort(), ["Novrin Store.app", "u.zip"]);
    const ok = await stageSelfUpdate(zip, bundle, fakeTools(undefined, { bundleId: "org.novrin.store.desktop" }).run);
    assert.ok(fs.existsSync(ok.app));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a self-update into a folder the store can't write to says how to fix it",
  { skip: (process.getuid?.() === 0 || process.platform === "win32") && "root or Windows ignore folder permissions" }, async () => {
    const dir = tmpDir();
    const locked = path.join(dir, "locked");
    try {
      fs.mkdirSync(path.join(locked, "Novrin Store.app"), { recursive: true });
      const zip = path.join(dir, "u.zip");
      fs.writeFileSync(zip, "u");
      fs.chmodSync(locked, 0o555);
      await assert.rejects(stageSelfUpdate(zip, path.join(locked, "Novrin Store.app"), fakeTools().run),
        /can't update itself in this folder\. Move it to Applications in your home folder, or update it from the website\./);
    } finally {
      fs.chmodSync(locked, 0o755);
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
