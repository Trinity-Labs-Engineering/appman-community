#!/usr/bin/env bash
set -euo pipefail

script_dir=$(dirname -- "${BASH_SOURCE[0]}")
source "$script_dir/app-storage.sh"

export APPMAN_APPS_DIR="${APPMAN_APPS_DIR:-/data/artemis/applications}"
app_dir="$APPMAN_APPS_DIR/chiaki-ng"
image="$app_dir/chiaki-ng.AppImage"
partial="$image.partial"
release=v1.10.1
sha256=e5d50f615f286e5ef8d6351ecc3710712a80d84bde6b7aacbe9941b87e5d9674
legacy_app=io.github.streetpea.Chiaki4deck

legacy() {
    bash "$script_dir/flatpak-app.sh" "$1" "$legacy_app"
}

action=$1
shift
case "$action" in
    status)
        [[ -f "$image" && -x "$image" ]] || legacy status
        ;;
    install)
        if [[ $(uname -m) != aarch64 ]]; then
            printf 'The Chiaki-ng AppImage requires ARM64.\n' >&2
            exit 1
        fi
        prepare_app_directory
        mkdir -p -- "$app_dir"
        exec 9<"$app_dir"
        flock 9
        trap 'rm -f -- "$partial"' EXIT
        curl --fail --show-error --location --retry 2 --output "$partial" \
            "https://github.com/chiaki-ng/chiaki-ng/releases/download/$release/chiaki-ng.AppImage_arm64"
        if ! printf '%s  %s\n' "$sha256" "$partial" | sha256sum --check --status; then
            printf 'Chiaki-ng AppImage checksum verification failed.\n' >&2
            exit 1
        fi
        chmod 0755 "$partial"
        mv -f -- "$partial" "$image"
        ;;
    remove)
        if [[ -d "$app_dir" ]]; then
            exec 9<"$app_dir"
            flock 9
            rm -f -- "$partial" "$image"
            flock -u 9
        fi
        if legacy status >/dev/null 2>&1; then
            legacy remove
        fi
        ;;
    run)
        if [[ ! -x "$image" ]]; then
            legacy run
        elif [[ -n ${WAYLAND_DISPLAY:-}${DISPLAY:-} ]]; then
            exec "$image" "$@"
        elif [[ -f "$script_dir/../../recovery/with_keyboard.sh" ]]; then
            exec cage -s -- bash "$script_dir/../../recovery/with_keyboard.sh" "$image" "$@"
        else
            exec cage -s -- "$image" "$@"
        fi
        ;;
    *) exit 2 ;;
esac
