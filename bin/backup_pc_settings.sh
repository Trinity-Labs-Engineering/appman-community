#!/usr/bin/env bash
# Back up or restore Moonlight's PC-streaming client settings on the persistent
# data partition. The saved file contains Moonlight's pairing private key.

set -euo pipefail

usage() {
    cat <<'EOF'
Usage: bin/backup_pc_settings.sh [backup|restore] [--user USER] [--data-dir DIR]

backup   Save Moonlight.conf to the persistent data partition (default).
restore  Restore the saved Moonlight.conf after Moonlight is reinstalled.

The default backup location is:
  /data/artemis/settings/appman/moonlight/<user>/Moonlight.conf
EOF
}

action=backup
target_user=${SUDO_USER:-$(id -un)}
data_dir=

while (($#)); do
    case $1 in
        backup|restore)
            action=$1
            ;;
        --user)
            shift
            [[ ${1:-} ]] || { usage >&2; exit 2; }
            target_user=$1
            ;;
        --data-dir)
            shift
            [[ ${1:-} ]] || { usage >&2; exit 2; }
            data_dir=$1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'Unknown option: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

user_home=$(getent passwd "$target_user" | awk -F: '{print $6}')
if [[ -z $user_home || ! -d $user_home ]]; then
    printf 'Cannot find a home directory for user %s.\n' "$target_user" >&2
    exit 1
fi

config_file="$user_home/.config/Moonlight Game Streaming Project/Moonlight.conf"
data_dir=${data_dir:-"${APPMAN_STATE_DIR:-/data/artemis/settings/appman}/moonlight/$target_user"}
saved_file="$data_dir/Moonlight.conf"

case $action in
    backup)
        if [[ ! -f $config_file ]]; then
            printf 'Moonlight settings not found: %s\n' "$config_file" >&2
            printf 'Pair Moonlight with your PC first, then run this command again.\n' >&2
            exit 1
        fi
        install -d -m 700 "$(dirname "$data_dir")" "$data_dir"
        install -m 600 "$config_file" "$saved_file"
        ;;
    restore)
        if [[ ! -f $saved_file ]]; then
            printf 'No saved Moonlight settings found: %s\n' "$saved_file" >&2
            exit 1
        fi
        install -d -m 700 "$(dirname "$config_file")"
        install -m 600 "$saved_file" "$config_file"
        if [[ $(id -u) -eq 0 ]]; then
            chown "$target_user":"$(id -gn "$target_user")" "$config_file"
        fi
        ;;
esac

printf '%s Moonlight settings: %s\n' "${action^}" "$saved_file"
