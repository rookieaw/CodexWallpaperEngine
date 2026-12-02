(
  set -e
  bash scripts/build.sh

  application_name=CodexWallpaperEngine
  app="$PWD/dist/$application_name.app"
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
  dmg="$PWD/dist/$application_name-$version-macOS-universal.dmg"

  staging="$(mktemp -d "${TMPDIR:-/tmp}/CodexWallpaperEngine-dmg.XXXXXX")"
  trap 'rm -rf -- "$staging"' EXIT

  ditto "$app" "$staging/$application_name.app"
  ln -s /Applications "$staging/Applications"

  hdiutil create -volname "$application_name" -srcfolder "$staging" -format UDZO "$dmg"
  hdiutil verify "$dmg"
  printf '\nDMG 已生成：%s\n' "$dmg"
)
