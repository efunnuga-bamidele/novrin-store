#!/usr/bin/env python3
"""Novrin Store: the one standard way to publish apps and rebuild the store catalog.

Commands
  list                         Show every app and its latest version per platform.
  build                        Rebuild site/catalog.json from catalog/apps.json, GitHub Releases
                               and repos tagged with the 'novrin-store' topic.
  publish FILE --app ID        Publish a build. Default: a GitHub Release in the app's repo.
          [--via github|drive] --via drive uploads to Google Drive with rclone (for big files).
          [--version V] [--notes TEXT] [--deploy]
  link-release URL --app ID    Attach a GitHub release link (your repos: no re-upload; others: re-published).
          [--notes TEXT] [--deploy]
  add-app --id ID --name NAME  Add a new listing to catalog/apps.json.
  edit-app --app ID [--name N] [--icon PNG] [--tagline T] [--description D] [--category C] [--repo R] [--deploy]
                               Rename or restyle a listing; its id stays, so installs and updates carry over.
          [--repo REPO] [--category C] [--tagline T] [--description D] [--icon PATH]
  deploy [--message M]         Commit and push the site so the live store updates.

Standard library only. Uses the GitHub CLI (`gh`) for releases and `rclone` for Drive.
"""
import argparse
import datetime as dt
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from apkinfo import apk_info  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
APPS_FILE = ROOT / "catalog" / "apps.json"
CACHE_FILE = ROOT / "catalog" / "build-cache.json"
SITE = ROOT / "site"
CATALOG_OUT = SITE / "catalog.json"

RCLONE_CONFIG = os.environ.get("NOVRIN_RCLONE_CONFIG", str(Path.home() / ".config/drivesync/rclone.conf"))
RCLONE_REMOTE = os.environ.get("NOVRIN_RCLONE_REMOTE", "gdrive")
DRIVE_FOLDER = os.environ.get("NOVRIN_DRIVE_FOLDER", "Novrin Store")

PLATFORM_BY_EXT = [
    (re.compile(r"\.apk$", re.I), "android"),
    (re.compile(r"\.(exe|msi|msix|appx)$", re.I), "windows"),
    (re.compile(r"\.(appimage|deb|rpm|flatpak)$", re.I), "linux"),
    (re.compile(r"\.(dmg|pkg)$", re.I), "macos"),
    (re.compile(r"win(dows)?.*\.zip$", re.I), "windows"),  # after MAC_ZIP in platform_of: "darwin" contains "win"
]
# A .zip is a Mac build when its name has one of these words and none of WIN_WORD ("tool-win64-mac.zip" is ambiguous).
MAC_WORD = re.compile(r"(?<![a-z])(mac(os)?|osx|darwin|universal)(?![a-z])", re.I)
WIN_WORD = re.compile(r"(?<![a-z])win(dows|32|64)?(?![a-z])", re.I)
_warned = set()
SKIP_ASSET = re.compile(r"(sha256|checksums?|\.txt$|\.json$|\.ps1$|\.sig$|\.idsig$|\.asc$)", re.I)


class StoreError(Exception):
    """A failure the user must act on. Message says what to do."""


# ---------------------------------------------------------------- helpers

def load_json(path, default=None):
    if not path.exists():
        if default is None:
            raise StoreError(f"{path} is missing")
        return default
    return json.loads(path.read_text())


def save_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(f".{os.getpid()}.tmp")  # unique, so two publishes at once never collide
    tmp.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
    tmp.replace(path)


def now_iso():
    return dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def github_token():
    tok = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if tok:
        return tok
    if shutil.which("gh"):
        r = subprocess.run(["gh", "auth", "token"], capture_output=True, text=True)
        if r.returncode == 0:
            return r.stdout.strip()
    return None


def gh_api(path, token, raw=False):
    url = path if path.startswith("http") else f"https://api.github.com/{path.lstrip('/')}"
    req = urllib.request.Request(url, headers={
        "Accept": "application/vnd.github.raw" if raw else "application/vnd.github+json",
        "User-Agent": "novrin-store-builder",
        **({"Authorization": f"Bearer {token}"} if token else {}),
    })
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            body = r.read()
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        raise StoreError(f"GitHub API {url} failed: HTTP {e.code} {e.reason}") from e
    return body if raw else json.loads(body)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def download(url, dest, token=None):
    headers = {"User-Agent": "novrin-store-builder", "Accept": "application/octet-stream"}
    if token and "api.github.com" in url:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=600) as r, open(dest, "wb") as f:
        shutil.copyfileobj(r, f, 1 << 20)


def platform_of(name):
    if SKIP_ASSET.search(name):
        return None
    if name.lower().endswith(".zip") and MAC_WORD.search(name):
        if not WIN_WORD.search(name):
            return "macos"
        if name not in _warned:
            _warned.add(name)
            print(f"warning: skipped {name}: its name says both Mac and Windows. Rename it (e.g. -mac- or -win-) "
                  f"or publish it with --platform.", file=sys.stderr)
        return None
    for rx, plat in PLATFORM_BY_EXT:
        if rx.search(name):
            return plat
    return None


def drive_download_url(file_id):
    return f"https://drive.usercontent.google.com/download?id={file_id}&export=download&confirm=t"


def version_from_tag(tag, prefix=""):
    t = tag[len(prefix):] if prefix and tag.startswith(prefix) else tag
    return t[1:] if re.match(r"^v\d", t) else t


# ---------------------------------------------------------------- build

def describe_apk(path):
    info = apk_info(path)
    info["sha256"] = sha256_file(path)
    info["size"] = os.path.getsize(path)
    return info


MAC_ARCH_WORD = re.compile(r"(?<![a-z0-9])(universal|arm64|aarch64|x64|x86[_-]64|intel)(?![a-z0-9])", re.I)


def mac_rank(name):
    """The catalog holds one Mac file per app: universal before arm64 before Intel, then .dmg before .zip."""
    n = name.lower()
    arch = 0 if "universal" in n else 1 if re.search(r"arm64|aarch64", n) else 2
    return arch, {".dmg": 0, ".zip": 1}.get(n[n.rfind("."):], 2)


def same_mac_build(cands):
    """True when the files differ only in architecture and .dmg/.zip, i.e. they are one app."""
    return len({MAC_ARCH_WORD.sub("", c["name"].lower()).rsplit(".", 1)[0] for c in cands}) == 1


def pick_asset(rel, src, shared):
    """The file in this release for the listing's platform, or None if the release has none for it.
    A repo with one app follows renames: when the release has a single file for the platform, it is used
    even if its name changed (Aevora-2.0.apk -> Novrin-2.0.apk). A repo shared by several apps goes by
    file name only, so one app never picks up another's file."""
    cands = [a for a in rel.get("assets", []) if platform_of(a["name"]) == src["platform"]]
    rx = re.compile(src.get("asset", "."), re.I)
    named = [a for a in cands if rx.search(a["name"])]
    if src["platform"] == "macos":
        named.sort(key=lambda a: mac_rank(a["name"]))
    if named:
        return named[0]
    if shared or not cands:
        return None
    if len(cands) == 1:
        return cands[0]
    # Can't tell which is the app: keep showing the previous version, and say so.
    print(f"warning: {src['repo']} release {rel['tag_name']} has {len(cands)} {src['platform']} files and none is "
          f"named like {src.get('asset')} ({', '.join(a['name'] for a in cands)}); link the right one in the "
          f"Publisher. Showing an older release meanwhile.", file=sys.stderr)
    return None


def resolve_github_source(src, owner, token, cache, release_cache, shared=False):
    repo = src["repo"]
    key = f"{owner}/{repo}"
    if key not in release_cache:
        release_cache[key] = gh_api(f"repos/{owner}/{repo}/releases?per_page=30", token) or []
    prefix = src.get("tagPrefix", "")
    for rel in release_cache[key]:  # newest first
        if rel.get("draft") or not rel["tag_name"].startswith(prefix):
            continue
        a = pick_asset(rel, src, shared)
        if a is None:
            continue
        out = {
            "fileName": a["name"],
            "url": a["browser_download_url"],
            "size": a["size"],
            "versionName": version_from_tag(rel["tag_name"], prefix),
            "releasedAt": rel.get("published_at") or a.get("updated_at"),
            "releaseNotes": (rel.get("body") or "").strip()[:2000],
            "source": "github",
            "releaseUrl": rel.get("html_url"),
        }
        if str(a.get("digest") or "").startswith("sha256:"):
            out["sha256"] = a["digest"].split(":", 1)[1]  # GitHub's own fingerprint; PC store checks it
        if src["platform"] == "android":
            ck = f"gh:{a['id']}:{a['updated_at']}"
            if ck not in cache:
                with tempfile.TemporaryDirectory() as td:
                    p = Path(td) / "a.apk"
                    print(f"  reading {repo}/{a['name']} ...", file=sys.stderr)
                    download(a["browser_download_url"], p, token)
                    cache[ck] = describe_apk(p)
            meta = cache[ck]
            out.update({k: meta[k] for k in ("packageName", "versionCode", "minSdk", "targetSdk", "sha256")})
            if meta.get("versionName"):
                out["versionName"] = meta["versionName"]
        return out
    return None


def resolve_drive_source(src, cache):
    if not src.get("driveId"):
        return None  # not uploaded yet
    ck = f"drive:{src['driveId']}"
    meta = cache.get(ck)
    if meta is None and src.get("localPath"):
        p = Path(os.path.expanduser(src["localPath"]))
        if p.exists():
            meta = describe_apk(p) if src["platform"] == "android" else {
                "sha256": sha256_file(p), "size": p.stat().st_size}
            meta["fileName"] = src.get("fileName") or p.name
            meta["releasedAt"] = dt.datetime.fromtimestamp(p.stat().st_mtime, dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
            cache[ck] = meta
    if meta is None:
        raise StoreError(f"Drive file {src['driveId']} has no recorded metadata. Re-publish it with "
                         f"`novrin_store.py publish FILE --app ... --via drive`.")
    out = {
        "fileName": meta.get("fileName") or src.get("fileName") or "download",
        "url": drive_download_url(src["driveId"]),
        "size": meta.get("size"),
        "sha256": meta.get("sha256"),
        "versionName": meta.get("versionName") or src.get("versionName") or "",
        "releasedAt": meta.get("releasedAt") or src.get("releasedAt"),
        "releaseNotes": src.get("releaseNotes", ""),
        "source": "drive",
    }
    for k in ("packageName", "versionCode", "minSdk", "targetSdk"):
        if k in meta:
            out[k] = meta[k]
    return out


def discover_topic_repos(cfg, token, known_repos):
    """Repos tagged with the discovery topic that have no listing yet become listings."""
    owner, topic = cfg["store"]["owner"], cfg["store"]["discoveryTopic"]
    res = gh_api(f"search/repositories?q={urllib.parse.quote(f'user:{owner} topic:{topic}')}&per_page=100", token)
    found = []
    for repo in (res or {}).get("items", []):
        if repo["name"] in known_repos:
            continue
        meta = {}
        raw = gh_api(f"repos/{owner}/{repo['name']}/contents/novrin-store.json", token, raw=True)
        if raw:
            meta = json.loads(raw)
        app = {
            "id": meta.get("id", repo["name"]),
            "name": meta.get("name", repo["name"].replace("-", " ").title()),
            "developer": meta.get("developer", "BJTM Technologies"),
            "category": meta.get("category", "Tools"),
            "tagline": meta.get("tagline", repo.get("description") or ""),
            "description": meta.get("description", repo.get("description") or ""),
            "icon": None,
            "iconUrl": meta.get("iconUrl") or (
                f"https://raw.githubusercontent.com/{owner}/{repo['name']}/HEAD/{meta['icon']}" if meta.get("icon") else None),
            "accent": meta.get("accent", "#7c5cff"),
            "featured": bool(meta.get("featured", False)),
            "repo": repo["name"],
            "webUrl": meta.get("webUrl") or repo.get("homepage") or None,
            "sources": meta.get("sources") or [
                {"platform": p, "kind": "github", "repo": repo["name"]} for p in ("android", "windows", "linux", "macos")],
            "discovered": True,
        }
        for s in app["sources"]:
            s.setdefault("kind", "github")
            s.setdefault("repo", repo["name"])
        found.append(app)
    return found


def build(args=None):
    cfg = load_json(APPS_FILE)
    cache = load_json(CACHE_FILE, {})
    token = github_token()
    owner = cfg["store"]["owner"]
    apps = list(cfg["apps"])
    known = {a.get("repo") for a in apps} | {s.get("repo") for a in apps for s in a["sources"]}
    try:
        apps += discover_topic_repos(cfg, token, known)
    except StoreError as e:
        print(f"warning: topic discovery skipped: {e}", file=sys.stderr)

    release_cache = {}
    out_apps, problems = [], []
    # Repos that more than one listing takes files from: those match by file name only.
    users = {}
    for a in apps:
        for s in a["sources"]:
            if s.get("repo"):
                users.setdefault(s["repo"].lower(), set()).add(a["id"])
    shared = {r for r, ids in users.items() if len(ids) > 1}
    for app in apps:
        releases = {}
        for src in app["sources"]:
            try:
                r = (resolve_github_source(src, owner, token, cache, release_cache, src["repo"].lower() in shared)
                     if src["kind"] == "github"
                     else resolve_drive_source(src, cache) if src["kind"] == "drive" else None)
            except StoreError as e:
                problems.append(f"{app['id']}/{src['platform']}: {e}")
                continue
            if r and src["platform"] not in releases:
                guide = src.get("installGuide")
                if guide:
                    # Needs manual setup (admin rights, codes...): stores show the guide instead of installing.
                    r["installGuide"] = guide if isinstance(guide, str) and guide.startswith("https://") else r.get("releaseUrl")
                releases[src["platform"]] = r
        if app.get("webUrl"):
            releases["web"] = {"url": app["webUrl"], "versionName": "", "source": "web"}
        entry = {k: app.get(k) for k in ("id", "name", "developer", "category", "tagline", "description",
                                         "icon", "accent", "featured")}
        entry["iconUrl"] = app.get("iconUrl")
        entry["repoUrl"] = f"https://github.com/{owner}/{app['repo']}" if app.get("repo") else None
        entry["screenshots"] = app.get("screenshots", [])
        entry["releases"] = releases
        dates = [r["releasedAt"] for r in releases.values() if r.get("releasedAt")]
        entry["updatedAt"] = max(dates) if dates else None
        out_apps.append(entry)

    out_apps.sort(key=lambda a: (a["id"] != "novrin-store", -(dt.datetime.fromisoformat(a["updatedAt"].replace("Z", "+00:00")).timestamp() if a["updatedAt"] else 0)))
    catalog = {
        "schema": 1,
        "store": {"name": cfg["store"]["name"], "siteUrl": cfg["store"]["siteUrl"]},
        "generatedAt": now_iso(),
        "apps": out_apps,
    }
    save_json(CATALOG_OUT, catalog)
    save_json(CACHE_FILE, cache)
    n = sum(1 for a in out_apps if a["releases"])
    print(f"catalog: {len(out_apps)} apps, {n} with downloads -> {CATALOG_OUT.relative_to(ROOT)}")
    for p in problems:
        print(f"problem: {p}", file=sys.stderr)
    return catalog


# ---------------------------------------------------------------- publish

def find_app(cfg, app_id):
    for a in cfg["apps"]:
        if a["id"] == app_id:
            return a
    raise StoreError(f"No app '{app_id}' in catalog/apps.json. Add it first with `add-app`.")


def run(cmd, **kw):
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        raise StoreError(f"`{' '.join(cmd[:3])} ...` failed:\n{r.stderr.strip() or r.stdout.strip()}")
    return r.stdout.strip()


def check_newer(app_id, meta):
    """Refuse an Android build phones would never install as an update of this listing."""
    live = next((a for a in load_json(CATALOG_OUT, {"apps": []})["apps"] if a["id"] == app_id), None)
    cur = ((live or {}).get("releases") or {}).get("android") or {}
    if cur.get("packageName") and meta.get("packageName") and meta["packageName"] != cur["packageName"]:
        raise StoreError(
            f"This build is {meta['packageName']}, but {(live or {}).get('name', app_id)} in the store is "
            f"{cur['packageName']}. Is this the right app? Phones treat a different package name as a different "
            f"app: existing installs would not update, the new one installs beside them. If you renamed the app "
            f"on purpose, use --force (in the Publisher: tick 'Publish anyway').")
    if cur.get("versionCode") is not None and meta["versionCode"] <= cur["versionCode"]:
        same = meta.get("sha256") == cur.get("sha256")
        raise StoreError(
            (f"This exact build ({meta['versionName']}, code {meta['versionCode']}) is already published. Nothing to do."
             if same else
             f"versionCode {meta['versionCode']} is not higher than the published {cur['versionCode']} "
             f"({cur.get('versionName')}). Phones only update to a higher versionCode: raise it in the app's "
             f"build settings and rebuild.") + " (Use --force to publish anyway.)")


RELEASE_URL = re.compile(
    r"^https://github\.com/([\w.-]+)/([\w.-]+?)(?:\.git)?(?:/releases(?:/(?:tag/([^/?#]+)|download/([^/?#]+)/([^/?#]+)|latest))?)?/?(?:[?#].*)?$")


def asset_pattern(name):
    """A regex matching this asset and its future versions, e.g. AevoraKids-Android-v0.1.1.apk -> ^AevoraKids\\-Android\\-.*\\.apk$"""
    stem, dot, ext = name.rpartition(".")
    m = re.search(r"[vV]?\d", stem)
    if not m:
        return "^" + re.escape(name) + "$"
    return "^" + re.escape(stem[:m.start()]) + ".*" + re.escape(dot + ext) + "$"


def name_words(a):
    return {w for w in re.split(r"[^a-z0-9]+", f"{a['name']} {a['id']}".lower()) if len(w) > 2}


def distinctive_words(app, apps):
    """Words that tell this app's files apart: "parent" for Novrin Parent, not the "novrin" every app shares."""
    mine = name_words(app)
    others = set().union(*(name_words(o) for o in apps if o["id"] != app["id"]))
    return sorted(mine - others) or sorted(mine)


def link_release(args):
    """Attach a GitHub release to a listing. Own repos: point the listing at it (no re-upload).
    Other repos: download the asset and publish it like an uploaded file."""
    m = RELEASE_URL.match(args.url.strip())
    if not m:
        raise StoreError("That isn't a GitHub link. Use the repo (https://github.com/OWNER/REPO), a release "
                         "(.../releases/tag/TAG) or a direct .../releases/download/TAG/FILE link.")
    r_owner, repo, tag, dl_tag, dl_asset = m.groups()
    tag = tag or dl_tag
    cfg = load_json(APPS_FILE)
    app = find_app(cfg, args.app)
    owner = cfg["store"]["owner"]
    token = github_token()

    if r_owner.lower() != owner.lower():
        if not dl_asset:
            raise StoreError(f"{r_owner}/{repo} isn't one of your repos. Paste the direct download link of the file "
                             f"(right-click the asset on the release page > Copy link) and it will be re-published.")
        with tempfile.TemporaryDirectory() as td:
            f = Path(td) / urllib.parse.unquote(dl_asset)
            print(f"downloading {f.name} ...")
            download(args.url, f, token)
            return publish(argparse.Namespace(file=str(f), app=args.app, via=None, platform=None, version=args.version,
                                              notes=args.notes, repo=None, deploy=args.deploy, force=args.force))

    rel = gh_api(f"repos/{owner}/{repo}/releases/" + (f"tags/{tag}" if tag else "latest"), token)
    if not rel:
        raise StoreError(f"No release {'tag ' + tag if tag else '(latest)'} in {owner}/{repo}. Is it published (not a draft)?")
    assets = [a for a in rel.get("assets", []) if platform_of(a["name"]) and (not dl_asset or a["name"] == urllib.parse.unquote(dl_asset))]
    if not assets:
        raise StoreError(f"Release {rel['tag_name']} in {repo} has no installable files (.apk, .exe, .msi, .AppImage, .deb, .rpm, .dmg, .zip).")
    by_plat = {}
    for a in assets:
        by_plat.setdefault(platform_of(a["name"]), []).append(a)
    words = distinctive_words(app, cfg["apps"])
    score = lambda c: sum(w in c["name"].lower() for w in words)
    names_this_app = any(score(c) for cs in by_plat.values() for c in cs)
    for plat, cands in list(by_plat.items()):
        if names_this_app and not any(score(c) for c in cands):
            # The release names this app in other files, so these belong to a sibling app (e.g. Kids vs Parent).
            print(f"skipped {plat}: {', '.join(c['name'] for c in cands)} (not {app['name']})")
            del by_plat[plat]
            continue
        if len(cands) == 1:
            by_plat[plat] = cands[0]
            continue
        scored = sorted(((sum(w in c["name"].lower() for w in words), c) for c in cands), key=lambda t: -t[0])
        top = [c for s, c in scored if s == scored[0][0]]
        if plat == "macos" and len(top) > 1 and same_mac_build(top):
            # One Mac app in several builds (universal/arm64/x64, .dmg/.zip): the catalog holds one of them.
            by_plat[plat] = min(top, key=lambda c: mac_rank(c["name"]))
            continue
        if scored[0][0] == 0 or scored[0][0] == scored[1][0]:
            raise StoreError(
                f"Release {rel['tag_name']} has several {plat} files ({', '.join(c['name'] for c in cands)}) and none "
                f"clearly belongs to {app['name']}. Paste the direct link of the right file instead "
                f"(right-click it on the release page > Copy link).")
        by_plat[plat] = scored[0][1]

    vm = re.search(r"[vV]?\d", rel["tag_name"])
    prefix = rel["tag_name"][:vm.start()] if vm else ""
    for plat, a in by_plat.items():
        if plat == "android" and not args.force:
            with tempfile.TemporaryDirectory() as td:
                f = Path(td) / "a.apk"
                print(f"checking {a['name']} ...")
                download(a["browser_download_url"], f, token)
                check_newer(app["id"], describe_apk(f))
        src = {"platform": plat, "kind": "github", "repo": repo, "asset": asset_pattern(a["name"])}
        if prefix:
            src["tagPrefix"] = prefix
        old = next((s for s in app["sources"] if s["platform"] == plat), {})
        if old.get("installGuide"):
            src["installGuide"] = old["installGuide"]
        app["sources"] = [s for s in app["sources"] if s["platform"] != plat] + [src]
        print(f"linked {plat}: {repo} release {rel['tag_name']} / {a['name']}")
    if not any(s.get("repo") == app.get("repo") for s in app["sources"]):
        app["repo"] = repo  # the old repo no longer provides anything: this is the app's repo now
    save_json(APPS_FILE, cfg)
    build()
    print(f"following github.com/{owner}/{repo}: its new releases go live by themselves, no need to link them")
    if args.deploy:
        deploy(argparse.Namespace(message=f"Link {app['name']} {rel['tag_name']} ({', '.join(by_plat)})"))


def publish(args):
    f = Path(args.file).expanduser().resolve()
    if not f.is_file():
        raise StoreError(f"{f} does not exist")
    plat = args.platform or platform_of(f.name)
    if not plat:
        raise StoreError(f"Can't tell the platform of {f.name}; pass --platform android|windows|linux|macos")
    cfg = load_json(APPS_FILE)
    app = find_app(cfg, args.app)
    meta = describe_apk(f) if plat == "android" else {"sha256": sha256_file(f), "size": f.stat().st_size}
    version = args.version or meta.get("versionName")
    if not version:
        raise StoreError("Pass --version for non-Android builds (e.g. --version 1.2.0)")
    via = args.via or ("github" if app.get("repo") else "drive")
    owner = cfg["store"]["owner"]

    if plat == "android" and not args.force:
        check_newer(app["id"], meta)

    if via == "github":
        repo = args.repo or app.get("repo")
        if not repo:
            raise StoreError(f"App '{app['id']}' has no repo; pass --repo or use --via drive")
        prefix = next((s.get("tagPrefix", "") for s in app["sources"] if s.get("repo") == repo), "")
        tag = f"{prefix}{version}" if prefix else f"v{version}"
        exists = subprocess.run(["gh", "release", "view", tag, "-R", f"{owner}/{repo}"], capture_output=True).returncode == 0
        if exists:
            run(["gh", "release", "upload", tag, str(f), "--clobber", "-R", f"{owner}/{repo}"])
        else:
            run(["gh", "release", "create", tag, str(f), "-R", f"{owner}/{repo}", "--title",
                 f"{app['name']} {version}", "--notes", args.notes or f"{app['name']} {version}"])
        src = next((s for s in app["sources"] if s["platform"] == plat and s.get("repo") == repo), None)
        if src is None:
            src = {"platform": plat, "kind": "github", "repo": repo, **({"tagPrefix": prefix} if prefix else {})}
            app["sources"].append(src)
        if src.get("asset") and not re.search(src["asset"], f.name, re.I):
            # The file was renamed (e.g. Aevora -> Novrin): accept the new name from now on.
            print(f"file name changed: the listing now accepts {f.name} (was {src['asset']})")
            src["asset"] = asset_pattern(f.name)
        # This repo now provides this platform: list it ahead of any older source for it.
        app["sources"] = [src] + [s for s in app["sources"] if s is not src]
        print(f"published {f.name} to github.com/{owner}/{repo} release {tag}")
    elif via == "drive":
        rclone = shutil.which("rclone")
        if not rclone:
            raise StoreError("rclone is not installed. Install it (https://rclone.org/install/) and run again.")
        if not Path(RCLONE_CONFIG).exists():
            raise StoreError(f"rclone config {RCLONE_CONFIG} not found. Set NOVRIN_RCLONE_CONFIG.")
        dest = f"{RCLONE_REMOTE}:{DRIVE_FOLDER}/{app['id']}/{version}/{f.name}"
        base = [rclone, "--config", RCLONE_CONFIG]
        run(base + ["copyto", str(f), dest])
        link = run(base + ["link", dest])  # makes it 'anyone with the link' and prints the link
        m = re.search(r"id=([\w-]+)", link) or re.search(r"/d/([\w-]+)", link)
        if not m:
            raise StoreError(f"Could not read a Drive file id from rclone link output: {link}")
        file_id = m.group(1)
        cache = load_json(CACHE_FILE, {})
        meta.update({"fileName": f.name, "versionName": version, "releasedAt": now_iso()})
        cache[f"drive:{file_id}"] = meta
        save_json(CACHE_FILE, cache)
        src = next((s for s in app["sources"] if s["platform"] == plat and s["kind"] == "drive"), None)
        if src is None:
            src = {"platform": plat, "kind": "drive"}
            app["sources"].insert(0, src)
        src.update({"driveId": file_id, "releaseNotes": args.notes or "", "versionName": version})
        print(f"uploaded {f.name} to Google Drive ({DRIVE_FOLDER}/{app['id']}/{version}), id {file_id}")
    else:
        raise StoreError("--via must be github or drive")

    save_json(APPS_FILE, cfg)
    catalog = build()
    shown = next((a for a in catalog["apps"] if a["id"] == app["id"]), {}).get("releases", {}).get(plat, {})
    if via == "github" and shown.get("fileName") != f.name:
        raise StoreError(f"{f.name} was uploaded, but the store still shows {shown.get('fileName') or 'nothing'} for "
                         f"{plat}, so nothing was made live. Check the listing's sources in catalog/apps.json.")
    if args.deploy:
        deploy(argparse.Namespace(message=f"Publish {app['name']} {version} ({plat})"))


def repo_name(value):
    """A repo name from a name or any GitHub link to it: https://github.com/OWNER/REPO[/releases/...] -> REPO"""
    m = RELEASE_URL.match(value.strip())
    name = m.group(2) if m else value.strip().strip("/")
    if not re.fullmatch(r"[\w.-]+", name):
        raise StoreError(f"'{value}' isn't a GitHub repo name or link")
    return name


def add_app(args):
    cfg = load_json(APPS_FILE)
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", args.id or ""):
        raise StoreError("The ID must be lowercase letters, numbers and dashes, e.g. novrin-vpn")
    if args.repo:
        args.repo = repo_name(args.repo)
    if any(a["id"] == args.id for a in cfg["apps"]):
        raise StoreError(f"An app with id '{args.id}' already exists")
    icon = None
    if args.icon:
        src = Path(args.icon).expanduser()
        if not src.is_file():
            raise StoreError(f"Icon {src} not found")
        icon = f"icons/{args.id}{src.suffix.lower()}"
        shutil.copyfile(src, SITE / icon)
    cfg["apps"].append({
        "id": args.id, "name": args.name, "developer": "BJTM Technologies", "category": args.category,
        "tagline": args.tagline or "", "description": args.description or args.tagline or "",
        "icon": icon, "accent": args.accent, "featured": False,
        **({"repo": args.repo} if args.repo else {}), "sources": [],
    })
    save_json(APPS_FILE, cfg)
    print(f"added '{args.id}'")
    if args.repo:
        # Follow the repo from the start: its latest release becomes the first build.
        owner = cfg["store"]["owner"]
        try:
            return link_release(argparse.Namespace(url=f"https://github.com/{owner}/{args.repo}", app=args.id, version=None,
                                                   notes=None, force=False, deploy=args.deploy))
        except StoreError as e:
            print(f"no build linked yet: {e}")
    build()
    if args.deploy:
        deploy(argparse.Namespace(message=f"Add {args.name}"))


def edit_app(args):
    """Rename or restyle a listing. The id never changes, so links, installs and update history carry over."""
    cfg = load_json(APPS_FILE)
    app = find_app(cfg, args.app)
    changes = []
    for field in ("name", "tagline", "description", "category", "accent"):
        val = getattr(args, field)
        if val is not None and val != app.get(field):
            changes.append(f"{field}: {app.get(field)!r} -> {val!r}")
            app[field] = val
    if args.icon:
        src = Path(args.icon).expanduser()
        if not src.is_file():
            raise StoreError(f"Icon {src} not found")
        rel = f"icons/{app['id']}{src.suffix.lower()}"
        shutil.copyfile(src, SITE / rel)
        app["icon"] = f"{rel}?v={int(dt.datetime.now().timestamp())}"  # new URL, so no one sees a cached old icon
        changes.append(f"icon: {src.name}")
    if args.repo:
        args.repo = repo_name(args.repo)  # a pasted link works too
    if args.repo and args.repo != app.get("repo"):
        old = app.get("repo")
        for s in app["sources"]:
            if s.get("repo") == old:
                s["repo"] = args.repo
        app["repo"] = args.repo
        changes.append(f"repo: {old} -> {args.repo}")
    if not changes:
        print("nothing to change")
        return
    save_json(APPS_FILE, cfg)
    print(f"{app['id']}: " + "; ".join(changes))
    build()
    if args.deploy:
        deploy(argparse.Namespace(message=f"Update listing: {app['name']}"))


def deploy(args):
    if not (ROOT / ".git").exists():
        raise StoreError("This folder is not a git repository yet; see README 'Going live'.")
    run(["git", "-C", str(ROOT), "add", "site", "catalog"])
    if subprocess.run(["git", "-C", str(ROOT), "diff", "--cached", "--quiet"]).returncode == 0:
        print("nothing to deploy")
        return
    run(["git", "-C", str(ROOT), "commit", "-m", args.message])
    if subprocess.run(["git", "-C", str(ROOT), "push", "-q"]).returncode != 0:
        print("the live store changed meanwhile; merging and retrying ...")
        # Only generated files can conflict; ours wins and the store rebuilds the catalog after the push anyway.
        run(["git", "-C", str(ROOT), "pull", "-q", "--rebase", "--autostash", "-X", "theirs"])
        run(["git", "-C", str(ROOT), "push", "-q"])
    print("pushed; the live store updates in about a minute")


def list_apps(_args):
    cat = load_json(CATALOG_OUT)
    for a in cat["apps"]:
        plats = ", ".join(f"{p} {r.get('versionName') or ''}".strip() for p, r in a["releases"].items()) or "no builds yet"
        print(f"{a['id']:<18} {a['name']:<20} {plats}")


def check_releases(args):
    """Compare each listing's saved repo with the live store: which apps have a newer release waiting.
    --apply puts them live now (the store's own job does the same every 15 minutes)."""
    cfg = load_json(APPS_FILE)
    owner = cfg["store"]["owner"]
    token = github_token()
    url = cfg["store"]["siteUrl"].rstrip("/") + f"/catalog.json?t={int(dt.datetime.now().timestamp())}"
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "novrin-store-builder"}), timeout=30) as r:
            live = {a["id"]: a for a in json.loads(r.read())["apps"]}
    except (OSError, ValueError) as e:
        raise StoreError(f"Couldn't read the live store ({e}). Check your connection.") from e
    users = {}
    for a in cfg["apps"]:
        for s in a["sources"]:
            if s.get("repo"):
                users.setdefault(s["repo"].lower(), set()).add(a["id"])
    shared = {r for r, ids in users.items() if len(ids) > 1}
    apps = [find_app(cfg, args.app)] if args.app else cfg["apps"]
    cache, release_cache, results = load_json(CACHE_FILE, {}), {}, []
    for app in apps:
        seen = set()
        for src in app["sources"]:
            if src["kind"] != "github" or src["platform"] in seen:
                continue
            seen.add(src["platform"])
            item = {"app": app["id"], "name": app["name"], "platform": src["platform"],
                    "repoUrl": f"https://github.com/{owner}/{src['repo']}"}
            try:
                found = resolve_github_source(src, owner, token, cache, release_cache, src["repo"].lower() in shared)
            except StoreError as e:
                results.append({**item, "status": "error", "message": str(e)})
                continue
            now = live.get(app["id"], {}).get("releases", {}).get(src["platform"]) or {}
            prefix = src.get("tagPrefix", "")
            newest = next((r for r in release_cache.get(f"{owner}/{src['repo']}", [])
                           if not r.get("draft") and r["tag_name"].startswith(prefix)
                           and any(platform_of(x["name"]) == src["platform"] for x in r.get("assets", []))), None)
            item.update({"live": now.get("versionName"), "liveReleaseUrl": now.get("releaseUrl"),
                         "latest": found and found["versionName"], "latestReleaseUrl": found and found.get("releaseUrl"),
                         "fileName": found and found["fileName"]})
            if found is None:
                item["status"] = "none"
            elif now.get("url") != found["url"]:
                item["status"] = "new"
            else:
                item["status"] = "current"
            if newest and found and newest.get("html_url") != found.get("releaseUrl") and item["status"] == "current":
                # A newer release has a file for this platform that the listing can't tell apart (shared repo, renamed file).
                item.update({"status": "unmatched", "newestReleaseUrl": newest.get("html_url"), "newestTag": newest["tag_name"]})
            results.append(item)
    save_json(CACHE_FILE, cache)
    waiting = [r for r in results if r["status"] == "new"]
    if args.json:
        print(json.dumps({"checkedAt": now_iso(), "results": results}))
    else:
        for r in results:
            msg = {"new": f"new release {r.get('latest')} waiting (live: {r.get('live') or 'none'})",
                   "current": f"up to date ({r.get('live')})", "none": "no release with a file for this platform",
                   "unmatched": f"newer release {r.get('newestTag')} isn't picked up: link it once ({r.get('newestReleaseUrl')})",
                   "error": r.get("message", "")}[r["status"]]
            print(f"{r['name']} [{r['platform']}]: {msg}")
    if args.apply:
        if not waiting:
            print("nothing new to publish")
            return
        build()
        deploy(argparse.Namespace(message="Publish new releases: " + ", ".join(f"{r['name']} {r['latest']}" for r in waiting)))


def main(argv=None):
    p = argparse.ArgumentParser(prog="novrin_store", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("list").set_defaults(fn=list_apps)
    sub.add_parser("build").set_defaults(fn=build)
    pp = sub.add_parser("publish")
    pp.add_argument("file")
    pp.add_argument("--app", required=True)
    pp.add_argument("--via", choices=["github", "drive"])
    pp.add_argument("--platform", choices=["android", "windows", "linux", "macos"])
    pp.add_argument("--version")
    pp.add_argument("--notes")
    pp.add_argument("--repo")
    pp.add_argument("--deploy", action="store_true")
    pp.add_argument("--force", action="store_true", help="publish even if the versionCode is not higher")
    pp.set_defaults(fn=publish)
    pl = sub.add_parser("link-release", help="attach a GitHub release link to an app")
    pl.add_argument("url")
    pl.add_argument("--app", required=True)
    pl.add_argument("--version")
    pl.add_argument("--notes")
    pl.add_argument("--deploy", action="store_true")
    pl.add_argument("--force", action="store_true")
    pl.set_defaults(fn=link_release)
    pa = sub.add_parser("add-app")
    pa.add_argument("--id", required=True)
    pa.add_argument("--name", required=True)
    pa.add_argument("--repo")
    pa.add_argument("--category", default="Tools")
    pa.add_argument("--tagline")
    pa.add_argument("--description")
    pa.add_argument("--icon")
    pa.add_argument("--accent", default="#7c5cff")
    pa.add_argument("--deploy", action="store_true")
    pa.set_defaults(fn=add_app)
    pe = sub.add_parser("edit-app", help="rename or restyle a listing (the id stays the same)")
    pe.add_argument("--app", required=True)
    for opt in ("--name", "--tagline", "--description", "--category", "--accent", "--icon", "--repo"):
        pe.add_argument(opt)
    pe.add_argument("--deploy", action="store_true")
    pe.set_defaults(fn=edit_app)
    pk = sub.add_parser("check", help="check each app's saved repo for a newer release than the live store")
    pk.add_argument("--app")
    pk.add_argument("--json", action="store_true")
    pk.add_argument("--apply", action="store_true", help="publish the new releases now")
    pk.set_defaults(fn=check_releases)
    pd = sub.add_parser("deploy")
    pd.add_argument("--message", default="Update store catalog")
    pd.set_defaults(fn=deploy)
    args = p.parse_args(argv)
    try:
        args.fn(args)
    except StoreError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
