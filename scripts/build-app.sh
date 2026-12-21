#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
configuration="${1:-debug}"
swift build -c "$configuration" --disable-sandbox --cache-path .build/cache
app_path="$PWD/dist/Commit.app"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp Resources/Commit.icns "$app_path/Contents/Resources/Commit.icns"
cp Resources/ding-low-complete.mp3 "$app_path/Contents/Resources/ding-low-complete.mp3"
cp scripts/Info.plist "$app_path/Contents/Info.plist"
cp ".build/$configuration/Commit" "$app_path/Contents/MacOS/Commit"
codesign --force --sign - "$app_path"
echo "Built $app_path"
