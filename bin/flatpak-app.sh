#!/usr/bin/env bash
set -euo pipefail

script_dir=$(dirname -- "${BASH_SOURCE[0]}")
source "$script_dir/app-storage.sh"
export FLATPAK_USER_DIR="$APPMAN_APPS_DIR/flatpak"
action=$1
app=$2
shift 2

install_app() {
    prepare_app_directory
    flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    flatpak install --user -y --noninteractive flathub "$app"
}

remove_app() {
    local location=$1 installed
    shift
    installed=$("$@" flatpak list "$location" --app --columns=application)
    if grep -Fxq -- "$app" <<< "$installed"; then
        "$@" flatpak uninstall "$location" -y --noninteractive "$app"
    fi
    "$@" flatpak uninstall "$location" --unused -y --noninteractive
}

case "$action" in
    status)
        flatpak info --user "$app" 2>/dev/null || flatpak info --system "$app"
        ;;
    install)
        install_app
        ;;
    update)
        if flatpak info --user "$app" >/dev/null 2>&1; then
            prepare_app_directory
            flatpak update --user -y --noninteractive "$app"
        else
            # Keep the legacy copy usable if installing to /data fails.
            install_app
            if [[ ${APPMAN_DATA_ONLY:-0} != 1 ]]; then remove_app --system sudo; fi
        fi
        ;;
    remove)
        if command -v flatpak >/dev/null; then
            if [[ -d $FLATPAK_USER_DIR ]]; then
                remove_app --user
            fi
            if [[ ${APPMAN_DATA_ONLY:-0} != 1 ]]; then remove_app --system sudo; fi
        fi
        ;;
    run)
        location=--system
        if flatpak info --user "$app" >/dev/null 2>&1; then
            location=--user
        fi
        if [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
            exec flatpak run "$location" "$app" "$@"
        fi
        if [[ -f "$script_dir/../../recovery/with_keyboard.sh" ]]; then
            exec cage -s -- bash "$script_dir/../../recovery/with_keyboard.sh" flatpak run "$location" "$app" "$@"
        fi
        exec cage -s -- flatpak run "$location" "$app" "$@"
        ;;
    *) exit 2 ;;
esac
