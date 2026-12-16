#!/usr/bin/env bash
# Extract a single binary from the signed image, without running package scripts.
set -euo pipefail
case "$1" in btop|wayvnc) name=$1 ;; *) exit 2 ;; esac
source "$(dirname -- "${BASH_SOURCE[0]}")/app-storage.sh"
prepare_app_directory
mkdir -p "$APPMAN_APPS_DIR/bin"
stage=$(mktemp -d "$APPMAN_APPS_DIR/.$name.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
dpkg-deb -x "/usr/share/artemis/appman/$name.deb" "$stage"
"$stage/usr/bin/$name" --version >/dev/null
mv -fT -- "$stage/usr/bin/$name" "$APPMAN_APPS_DIR/bin/$name"
