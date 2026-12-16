#!/usr/bin/env bash
# Build the pinned Artemis nnn submodule, rather than the distribution binary.
set -euo pipefail
appman_dir="${APPMAN_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
APPMAN_APPS_DIR="${APPMAN_APPS_DIR:-/data/artemis/applications}"
source "$appman_dir/bin/app-storage.sh"
if [[ ! -f "$appman_dir/nnn/src/footswitch.h" ]]; then
    printf 'Artemis nnn sources are missing; update Appman and its nnn submodule.\n' >&2
    exit 1
fi
prepare_app_directory
if [[ ${APPMAN_DATA_ONLY:-0} != 1 ]]; then
    sudo apt-get update
    sudo apt-get install -y build-essential pkg-config libncurses-dev nano
fi
mkdir -p "$APPMAN_APPS_DIR/bin"
stage=$(mktemp -d "$APPMAN_APPS_DIR/.nnn.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cp -a "$appman_dir/nnn/." "$stage/"
make -C "$stage"
install -m 755 "$stage/nnn" "$stage/artemis-nnn"
mv -f "$stage/artemis-nnn" "$APPMAN_APPS_DIR/bin/artemis-nnn"
