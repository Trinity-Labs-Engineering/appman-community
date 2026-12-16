#!/usr/bin/env bash
set -euo pipefail

case "$1" in
    apt)
        package=$2
        shift 2
        if dpkg-query -W "$package" >/dev/null 2>&1; then
            apt-get remove -y "$package"
        fi
        if [[ -d /var/cache/apt/archives ]]; then
            find /var/cache/apt/archives -maxdepth 2 -type f -name "${package}_*" -delete
        fi
        if (( $# )); then
            # Restrict cleanup to this app's known dependencies that APT can orphan.
            plan=$(LC_ALL=C apt-get -s autoremove)
            unused=()
            for dependency; do
                if awk -v package="$dependency" '
                    $1 == "Remv" && ($2 == package || index($2, package ":") == 1) { found = 1 }
                    END { exit !found }
                ' <<< "$plan"; then
                    unused+=("$dependency")
                fi
            done
            if (( ${#unused[@]} )); then
                apt-get remove -y "${unused[@]}"
            fi
        fi
        ;;
    *)
        echo "Unsupported package manager: $1" >&2
        exit 2
        ;;
esac
