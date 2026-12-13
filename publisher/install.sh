#!/usr/bin/env bash
# Adds Novrin Publisher to your app menu and to ~/.local/bin.
set -euo pipefail
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
ROOT="$(dirname "$HERE")"
mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/512x512/apps"
ln -sf "$HERE/novrin-publisher" "$HOME/.local/bin/novrin-publisher"
cp "$ROOT/brand/novrin-publisher-icon-512.png" "$HOME/.local/share/icons/hicolor/512x512/apps/novrin-publisher.png"
cat > "$HOME/.local/share/applications/novrin-publisher.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Novrin Publisher
GenericName=App publisher
Comment=Publish apps and updates to the Novrin Store
Exec=$HOME/.local/bin/novrin-publisher
Icon=novrin-publisher
Terminal=false
Categories=Development;
Keywords=novrin;store;publish;release;apk;
StartupWMClass=novrin-publisher
DESKTOP
update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
gtk-update-icon-cache -q "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
echo "Installed. Open 'Novrin Publisher' from your app menu, or run: novrin-publisher"
