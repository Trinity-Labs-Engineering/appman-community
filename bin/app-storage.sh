#!/usr/bin/env bash

# Keep application files away from Houston backups and the USB transfer volume.
prepare_app_directory() {
    local directory archive transfer
    directory=$(realpath -m -- "$APPMAN_APPS_DIR") || return
    archive=$(realpath -m -- "${LAUNCHPAD_HOUSTON_ROOT:-${ARTEMIS_HOUSTON_ROOT:-${HOUSTON_ROOT:-/data/artemis/houston}}}") || return
    transfer=$(realpath -m -- "${LAUNCHPAD_USER_FILES_ROOT:-${ARTEMIS_USER_FILES_ROOT:-/data/artemis/user-files}}") || return
    if [[ $directory == "$archive" || $directory == "$archive/"* ||
          $directory == "$transfer" || $directory == "$transfer/"* ]]; then
        printf 'Application storage must be outside the Houston archive and transfer volume.\n' >&2
        return 1
    fi
    if [[ $APPMAN_APPS_DIR == /data/* ]] && ! mountpoint -q /data; then
        printf 'The Artemis data partition is unavailable.\n' >&2
        return 1
    fi
    mkdir -p -- "$APPMAN_APPS_DIR"
}
