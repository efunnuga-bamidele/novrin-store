# Novrin Store

Your own app store: a website, an Android store app with in-app installs and updates, a one-command
publish tool, and an MCP connector so Claude and ChatGPT can publish for you.

| Path | What |
|---|---|
| `catalog/apps.json` | Store listings: names, descriptions, icons, and where each app's builds live |
| `site/` | The website (static, no build step). `site/catalog.json` is generated |
| `tools/novrin_store.py` | The standard CLI: `build`, `publish`, `add-app`, `edit-app`, `list`, `deploy` |
| `android/` | The Novrin Store Android app (Kotlin, Jetpack Compose) |
| `mcp/` | The Novrin Store MCP connector (Claude Code, Claude Desktop, claude.ai, ChatGPT) |
| `brand/` | Store icon sources |
| `.github/workflows/store.yml` | Hourly catalog refresh and website deploy |

## How it fits together

```
app repo ──GitHub Release──┐
big build ──Google Drive───┼──> novrin_store.py build ──> site/catalog.json ──> website (GitHub Pages)
apps.json (listings) ──────┘                                    │
                                                                └──> Novrin Store app on Android
```

- **GitHub Releases** hold most builds (up to 2 GB per file, free, public).
- **Google Drive** holds anything you'd rather not put on GitHub (huge games, closed-source builds).
  Files are shared as "anyone with the link"; the store downloads them with Drive's direct link.
- The catalog records each Android build's package name, version code and SHA-256, so the app
  knows when an update exists and verifies every download before installing.

## Publishing (the standard method)

One command, whatever the platform:

```bash
python3 tools/novrin_store.py publish path/to/MyApp.apk --app my-app --notes "What changed" --deploy
```

- Android: version is read from the APK. Other platforms: add `--version 1.2.0`.
- Default destination is a GitHub Release in the app's repo. Add `--via drive` for Google Drive
  (needs `rclone`; it reuses DriveSync's `gdrive` remote in `~/.config/drivesync/rclone.conf`).
- `--deploy` commits and pushes, so the live store updates in about a minute.

New app? Create the listing first:

```bash
python3 tools/novrin_store.py add-app --id my-app --name "My App" --repo my-app \
  --category Productivity --tagline "One line about it" --icon path/to/icon.png
```

## Renaming an app (for example Aevora to Novrin)

1. **Rename the listing.** In the Publisher, open the app and click **Edit listing**. Or:
   `python3 tools/novrin_store.py edit-app --app aevora-chat --name "Novrin Chat" --icon new.png --deploy`.
   Never change the listing's ID: links, PC installs and update checks all use it.
2. **Keep the Android package ID and the signing key.** Change only the app's visible name in the build.
   Then the renamed version installs as a normal update. A new package ID makes phones treat it as a
   different app: the old one stays installed and must be removed by hand. The store asks before
   publishing a changed package ("Publish anyway").
3. **Publish the renamed build as usual.** If the file name changed (`Aevora-2.0.apk` to `Novrin-2.0.apk`),
   the listing starts accepting the new name. If the store would still show the old file, publishing
   stops with an error instead of silently doing nothing.
4. **Renamed the GitHub repo too?** Put the new name or link in the listing's "GitHub repo" field.

## Automatic updates from a repo

Each listing follows its GitHub repo. Save the repo once (the "GitHub repo" field in **Edit listing**, or paste
the repo link once under **GitHub release link**). From then on the store checks every 15 minutes and puts
the newest release live by itself: no link to paste per release. In a repo with only one app, a renamed file
is still picked up. In a repo shared by several apps (novrin-store, novrin-kids), files go by name, so a
renamed file there needs its release linked once.


**Instant updates:** every app repo has `.github/workflows/notify-store.yml`, which tells the store
(`repository_dispatch` `app-released`) when a release is published, so it goes live within a minute or two.
It needs the secret `NOVRIN_STORE_TOKEN` in each app repo: a fine-grained token with Contents read and
write on this repo only. Without the secret it skips, and the 15-minute check or the Publisher picks the
release up instead. A new app repo needs the same file and secret.

**In the Publisher:** each app page shows the repo it follows, the release the store has (with a link
to it), and **Check for new release**. When something newer is waiting, **Publish it now** puts it live
straight away instead of within 15 minutes. The Publisher checks every app when it opens and every
15 minutes while it's open, and marks apps with a waiting release **New** in the list. Refresh (↻ or F5)
loads apps added or changed elsewhere. From a terminal: `python3 tools/novrin_store.py check`
(`--apply` to publish what's waiting).
## Making sure every future app lands in the store

Option A (zero config): in the app's GitHub repo, add the topic **`novrin-store`** and attach the
build to a GitHub Release. The store job (every 15 minutes) finds the repo, reads an optional
`novrin-store.json` from its root (see `docs/novrin-store.example.json`) for name, category and
icon, and lists every `.apk`, `.exe`, `.msi`, `.AppImage`, `.deb`, `.rpm` and `.dmg` it finds.

Option B (instant): also copy `docs/notify-store.yml` into the app repo's `.github/workflows/`.
Publishing a release then refreshes the store within a minute.

From then on, **releasing an app is deploying it to the store.**

## Installing on Android without "unknown sources" every time

Android always requires one approval before any app other than Google Play can install apps.
Nobody can remove that step without making the store a device-owner or system app. The store
reduces it to a single, one-time approval:

1. Install the Novrin Store APK once (the browser asks for permission that one time).
2. The first Install inside the store asks to "Allow from this source" for Novrin Store. Once.
3. After that every install is the store's button plus Android's normal confirm sheet, and on
   **Android 12+ updates to apps the store installed happen silently in the background**
   (the `UPDATE_PACKAGES_WITHOUT_USER_ACTION` permission plus `setRequireUserAction`).

Apps you installed some other way (adb, browser) are updated with a confirm prompt the first
time; after the store has installed them once, later updates are silent.

**Signing matters:** an update only installs if it is signed with the same key as the copy on the
phone. Always sign each app with its own release key.

## The MCP connector (Claude and ChatGPT)

Tools: `list_apps`, `get_app`, `publish_build`, `add_app`, `refresh_catalog`.

Claude Code / Claude Desktop (local, stdio):

```bash
claude mcp add novrin-store -- node "/var/home/ebamidele/Documents/Novrin Store/mcp/server.mjs"
```

claude.ai and ChatGPT (remote, needs a public HTTPS address):

```bash
export NOVRIN_STORE_MCP_TOKEN=$(openssl rand -hex 24)
node mcp/server.mjs --http            # listens on 127.0.0.1:8787
```

Expose port 8787 with the same tunnel you use for Aevora Hub (or Cloudflare Tunnel / Tailscale
Funnel), then add the connector URL `https://<your-host>/mcp/<token>`:
- claude.ai: Settings → Connectors → Add custom connector.
- ChatGPT: Settings → Connectors → Advanced → Developer mode → Create.

The token is part of the URL, so treat that URL like a password.

## Going live (one time)

```bash
cd "/var/home/ebamidele/Documents/Novrin Store"
git init -b main && git add -A && git commit -m "Novrin Store"
gh repo create efunnuga-bamidele/novrin-store --public --source . --push
gh api -X POST repos/efunnuga-bamidele/novrin-store/pages -f build_type=workflow
```

The site will be at <https://efunnuga-bamidele.github.io/novrin-store/>. That URL is baked into
the Android app (`android/gradle.properties` → `novrin.catalogUrl`); change it there if you
use a custom domain.

## Building the Android store app

```bash
cd android && ./gradlew assembleRelease
python3 ../tools/novrin_store.py publish app/build/outputs/apk/release/NovrinStore-1.0.0-release.apk --app novrin-store --deploy
```

Release signing reads `~/.config/novrin-store/keystore.properties` (kept out of the repo).
Bump `novrin.versionCode` in `android/gradle.properties` for every store update.

## Novrin Publisher (desktop app)

A window for publishing without the terminal. Install it once:

```bash
./publisher/install.sh
```

Then open **Novrin Publisher** from your app menu. Pick an app (or **+ New app**), then either drop in a build file or paste a GitHub release link, add what's new, and click **Publish**. It runs the same `novrin_store` commands, with the same version checks, and only listens on this computer (127.0.0.1, with a random key per launch). It closes itself 15 minutes after its window is closed.

The same release-link import is available on the command line:

```bash
python3 tools/novrin_store.py link-release https://github.com/OWNER/REPO/releases/tag/v1.2.0 --app my-app --notes "What changed" --deploy
```


The Publisher opens in its own app window (`publisher/electron`, using the Electron that `npm install` in
`desktop/` provides), so it has its own icon and name in the taskbar. Without that, it opens in a browser window.
## Novrin Store for PC (Linux, Windows and Mac)

`desktop/` is the store app for computers. It shows the same store as the website, but **Install**, **Open**, **Update** and **Uninstall** work directly:

- **Linux:** AppImages go to `~/Applications/Novrin/` with an app-menu entry and icon. `.deb`/`.rpm` files open in your software installer.
- **Windows:** `.zip` apps are unpacked to `%LOCALAPPDATA%\Programs\Novrin\` with a Start-menu shortcut. `.exe`/`.msi` installers are downloaded and opened.
- **Mac:** the `.app` inside a `.dmg` (or a `.zip`) goes to `~/Applications/Novrin/`, where Spotlight and Launchpad find it. `.pkg` installers are downloaded and opened. No admin password is needed.
- Every download is checked against the catalog's size (and SHA-256 when listed) before installing.
- It checks for updates at sign-in and every 6 hours. Updates that need no clicks (AppImage, zip, Mac .dmg/.zip) install automatically; others show a notification. It updates itself the same way.

**Releasing a new version:** raise `version` in `desktop/package.json` (and `package-lock.json`) and `macos/VERSION` to the same number, commit, then tag it:

```bash
git tag desktop-v1.1.1 && git push origin desktop-v1.1.1
```

GitHub builds the Linux AppImage and the Windows installer (`.github/workflows/desktop.yml`), attaches them to the release, and refreshes the store. To try it locally: `cd desktop && npm install && npm start`.

The Mac store is a native Swift app in `macos/`, for macOS 14 or later on Apple silicon and Intel. It builds on [novrin-kit](https://github.com/efunnuga-bamidele/novrin-kit), cloned next to this repository: `cd macos && scripts/test.sh && scripts/build-app.sh`. Once GitHub has made the release, add the signed `.dmg` from the Mac that holds the signing identity: `NOVRIN_SIGN=IDENTITY macos/scripts/attach-to-release.sh`.

**First open on a Mac:** the Mac build isn't signed with an Apple Developer ID, so the first time you open Novrin Store macOS says it's from an unidentified developer. Right-click (or Control-click) the app → **Open** → **Open**, once. On newer macOS, where that isn't offered, open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**. Apps the store installs afterwards open without this warning.

### Apps that need setup steps

If a build can't simply be installed (it needs admin rights, a setup code, a script…), add `"installGuide": true` to that platform's source in `catalog/apps.json`. The PC store then shows **How to install**, opening the release page, instead of installing it, and never auto-updates it. The website shows a "read the guide" link. Use a link instead of `true` to point somewhere else. Novrin Kids for Windows uses this.
