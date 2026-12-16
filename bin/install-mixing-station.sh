#!/usr/bin/env bash
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/app-storage.sh"
prepare_app_directory
app_dir="$APPMAN_APPS_DIR/mixing-station"
mkdir -p "$app_dir"
stage=$(mktemp -d "$app_dir/.download.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
curl -fL https://mixingstation.app/backend/api/web/download/update/mixing-station-pc/release -o "$stage/release.zip"
unzip -p "$stage/release.zip" mixing-station-desktop.jar > "$stage/mixing-station-desktop.jar"
test -s "$stage/mixing-station-desktop.jar"
mv -f "$stage/mixing-station-desktop.jar" "$app_dir/mixing-station-desktop.jar"
