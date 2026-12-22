#!/bin/bash
# Makes "Novrin Store.app" in .build/app/. Usage: build-app.sh [--debug] [--id BUNDLE_ID] [--sign IDENTITY] [--dmg]
# Signed with the same identity ("Novrin Local Signing"), an update keeps the permissions macOS gave the app before; unsigned, it loses them.
set -euo pipefail
cd "$(dirname "$0")/.."
config=release id=org.novrin.store.desktop sign="${NOVRIN_SIGN:--}" dmg=no
while [ $# -gt 0 ]; do
  case "$1" in
    --debug) config=debug; shift ;;
    --id) id="${2:?--id needs a bundle id}"; shift 2 ;;
    --sign) sign="${2:?--sign needs an identity}"; shift 2 ;;
    --dmg) dmg=yes; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done
name="Novrin Store" version="$(tr -d '[:space:]' < VERSION)" work=.build/app
app="$work/$name.app"

archs=(--arch arm64 --arch x86_64)
if [ "$config" = debug ]; then archs=(); fi
build=(swift build -c "$config" ${archs[@]+"${archs[@]}"} --product NovrinStore)
"${build[@]}"
binary="$("${build[@]}" --show-bin-path)/NovrinStore"

# Only a debug build may know about made-up homes; see Launch.swift.
trial=no
if LC_ALL=C grep -aqF 'NOVRIN_STORE_TRIAL_HOME' "$binary" || LC_ALL=C grep -aqF 'NOVRIN_STORE_TRIAL_HOME' "$(dirname "$binary")"/*.dylib 2>/dev/null; then trial=yes; fi
case "$config/$trial" in
  release/yes) echo "The release build still has the test-copy code in it." >&2; exit 1 ;;
  debug/no) echo "The test-copy name is missing, so the release check means nothing." >&2; exit 1 ;;
esac

rm -rf "$app" "$work/AppIcon.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/AppIcon.iconset"
cp "$binary" "$app/Contents/MacOS/$name"
[ "$config" = debug ] || strip -x "$app/Contents/MacOS/$name"
for size in 16 32 128 256 512; do
  sips -z $size $size ../brand/novrin-store-icon-512.png --out "$work/AppIcon.iconset/icon_${size}x${size}.png" > /dev/null
  [ $size = 512 ] || sips -z $((size * 2)) $((size * 2)) ../brand/novrin-store-icon-512.png --out "$work/AppIcon.iconset/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"

# A test copy must not take over novrin:// links, and may talk to a store on this Mac.
links='<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Novrin Store</string><key>CFBundleURLSchemes</key><array><string>novrin</string></array></dict></array>'
if [ "$config" = debug ]; then links='<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>'; fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSDownloadsFolderUsageDescription</key><string>Apps that come with their own installer are saved in Downloads › Novrin, for you to open.</string>
$links
</dict></plist>
PLIST
plutil -lint -s "$app/Contents/Info.plist"
codesign --force --sign "$sign" "$app"
codesign --verify --strict "$app"
if [ "$dmg" = yes ]; then
  rm -rf "$work/dmg"; mkdir "$work/dmg"
  ditto "$app" "$work/dmg/$name.app"
  ln -s /Applications "$work/dmg/Applications"
  hdiutil create -quiet -ov -volname "$name" -srcfolder "$work/dmg" -format UDZO "$work/NovrinStore-$version-mac-universal.dmg"
  echo "$PWD/$work/NovrinStore-$version-mac-universal.dmg"
fi
echo "$PWD/$app"
