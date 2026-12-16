#!/usr/bin/env bash
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/app-storage.sh"
prepare_app_directory
mkdir -p "$APPMAN_APPS_DIR/bin"
stage=$(mktemp -d "$APPMAN_APPS_DIR/.btop.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cd "$stage"
apt-get download btop
dpkg-deb -x btop_*.deb package
package/usr/bin/btop --version >/dev/null
mv -f package/usr/bin/btop "$APPMAN_APPS_DIR/bin/btop"
