#!/bin/bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app_path="${1:-$script_dir/../apps/deck_mobile/build/ios/iphoneos/Runner.app}"

verify_binary() {
  local binary="$1"
  local metadata
  metadata="$(xcrun vtool -show-build "$binary")"
  if ! awk '$1 == "platform" { found = 1; if ($2 != "IOS") bad = 1 } END { exit (!found || bad) }' <<< "$metadata"; then
    printf 'Not an iOS device binary: %s\n%s\n' "$binary" "$metadata" >&2
    return 1
  fi
}

app_executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app_path/Info.plist")"
verify_binary "$app_path/$app_executable"
shopt -s nullglob
for framework in "$app_path"/Frameworks/*.framework; do
  executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$framework/Info.plist")"
  verify_binary "$framework/$executable"
done
codesign --verify --deep --strict "$app_path"
printf 'Verified iOS device build and signature: %s\n' "$app_path"
