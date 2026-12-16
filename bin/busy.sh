# Shared indeterminate activity indicator for the launchers' status row.
BUSY_PID=''
busy_start() { # row, columns, optional position (center or right)
    local row=$1 cols=$2
    [[ -t 1 && $row -gt 0 && $cols -ge 30 ]] || return 0
    (
        local phase=0 bar column=$((cols - 28))
        [[ ${3:-right} == center ]] && column=$(( (cols - 10) / 2 + 1 ))
        while :; do
            case $phase in
                0) bar='[===     ]' ;; 1) bar='[ ===    ]' ;;
                2) bar='[  ===   ]' ;; 3) bar='[   ===  ]' ;;
                4) bar='[    === ]' ;; *) bar='[     ===]' ;;
            esac
            # Save and restore the foreground cursor, without disturbing input.
            printf '\e7\e[%s;%sH\e[0;36m%s\e[0m\e8' "$row" "$column" "$bar"
            phase=$(( (phase + 1) % 6 ))
            sleep 0.2
        done
    ) &
    BUSY_PID=$!
}
busy_stop() {
    if [[ -n $BUSY_PID ]]; then
        kill "$BUSY_PID" 2>/dev/null || true
        wait "$BUSY_PID" 2>/dev/null || true
        BUSY_PID=''
    fi
}
