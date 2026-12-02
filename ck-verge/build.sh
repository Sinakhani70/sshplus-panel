#!/bin/bash
# Builds the CK Client (Clash Verge Rev based) Windows installer. Run on Windows (Git Bash) with
# Go, Rust (see the upstream rust-toolchain.toml), Node + pnpm and the Visual Studio C++ build tools.
# On GitHub the same steps run in .github/workflows/ck-verge.yml.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
WORK="${WORK:-$REPO/ck-verge/build}"
TARGET="${TARGET:-x86_64-pc-windows-msvc}"
UP="$WORK/clash-verge-rev"

mkdir -p "$WORK"
if [ ! -d "$UP/.git" ]; then git clone https://github.com/clash-verge-rev/clash-verge-rev "$UP"; fi
git -C "$UP" fetch origin "$(cat "$HERE/UPSTREAM_COMMIT")" 2>/dev/null || true
git -C "$UP" checkout -q -f "$(cat "$HERE/UPSTREAM_COMMIT")"
git -C "$UP" clean -fdq -e node_modules
for p in "$HERE"/patches/*.patch; do git -C "$UP" apply "$p"; done
cp "$HERE"/assets/icons/* "$UP/src-tauri/icons/"   # CK logo

# SSH sidecar, shipped next to the app (the installer registers it to start with Windows)
mkdir -p "$UP/src-tauri/resources"
( cd "$REPO/ck-client" && CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go test ./cmd/ckssh ./ckcore \
  && CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -trimpath -ldflags "-H=windowsgui -s -w" -o "$UP/src-tauri/resources/ckssh.exe" ./cmd/ckssh )

cd "$UP"
pnpm i
pnpm run prebuild "$TARGET"
pnpm tauri build --target "$TARGET" -b nsis
echo "installer: $(ls "$UP"/target/"$TARGET"/release/bundle/nsis/*.exe)"
