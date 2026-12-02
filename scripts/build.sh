#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
bash scripts/check.sh

mkdir -p build dist
application_name=CodexWallpaperEngine
webwallgl_version=3.1.1
webwallgl_archive="build/webwallgl-$webwallgl_version.tgz"
webwallgl_sha512=01369bd230c4585332311065adbf03937c856c2aee4bcb89ff2b87ed4cce7298e828f6b43398d946cb26c6d299f6f8b52376b75a4e32496e6e12b161b8bfc676
verify_webwallgl() {
  [[ -f "$1" ]] && printf '%s  %s\n' "$webwallgl_sha512" "$1" | shasum -a 512 -c --status
}
if ! verify_webwallgl "$webwallgl_archive"; then
  download="$(mktemp build/webwallgl.XXXXXX)"
  trap 'rm -f "$download"' EXIT
  curl -fSL --retry 2 --max-time 60 \
    "https://registry.npmjs.org/webwallgl/-/webwallgl-$webwallgl_version.tgz" -o "$download"
  verify_webwallgl "$download" || { echo "WebWallGL checksum verification failed" >&2; exit 1; }
  mv "$download" "$webwallgl_archive"
  trap - EXIT
fi

for architecture in arm64 x86_64; do
  xcrun swiftc -O -parse-as-library -target "$architecture-apple-macos13.0" \
    -module-cache-path "build/module-cache-$architecture" \
    src/*.swift -o "build/$application_name-$architecture"
done
xcrun lipo -create "build/$application_name-arm64" "build/$application_name-x86_64" \
  -output "build/$application_name"

application_path="$project_root/dist/$application_name.app"
mkdir -p "$application_path/Contents/MacOS" "$application_path/Contents/Resources"
cp "build/$application_name" "$application_path/Contents/MacOS/"
cp src/Info.plist "$application_path/Contents/Info.plist"
resources="$application_path/Contents/Resources"
cp src/helper.mjs src/scene-host.mjs assets/AppIcon.icns docs/使用说明.txt "$resources/"
cp -R src/appearance-presets "$resources/"
tar -xOzf "$webwallgl_archive" package/webwallgl.global.min.js > "$resources/webwallgl.global.min.js"
tar -xOzf "$webwallgl_archive" package/LICENSE > "$resources/WebWallGL-LICENSE.txt"
codesign --force --deep --sign - "$application_path"
codesign --verify --deep --strict "$application_path"

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' src/Info.plist)"
archive_path="$project_root/dist/$application_name-$version-macOS-universal.zip"
ditto -c -k --sequesterRsrc --keepParent "$application_path" "$archive_path"
unzip -t "$archive_path" >/dev/null
echo "已构建：$application_path"
echo "安装包：$archive_path"
