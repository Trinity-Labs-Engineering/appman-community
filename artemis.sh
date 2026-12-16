#!/usr/bin/env bash
# ============================================================================
#  ARTEMIS_SHELL.sh  -  maintenance launcher
#  Target : Raspberry Pi OS Lite (Linux framebuffer console, TERM=linux)
#  Screen : 1560x720, max 20 terminal lines (this UI uses 20)
#  Input  : single keypress, no Enter required
# ============================================================================

set -u

# appman.sh lives next to this file.
ARTEMIS_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "$ARTEMIS_DIR/bin/busy.sh"
LAUNCHPAD_DIR=$(dirname "$ARTEMIS_DIR")
SRC_DIR=$(dirname "$LAUNCHPAD_DIR")
USB_HELPER=${LAUNCHPAD_USB_TRANSFER_HELPER:-/usr/local/sbin/artemis-usb-transfer}
SSH_HELPER=${LAUNCHPAD_SSH_ACCESS_HELPER:-/usr/local/sbin/artemis-ssh-access}

[[ -t 0 && -t 1 ]] || {
    echo "ARTEMIS_SHELL must be run from an interactive terminal." >&2
    exit 1
}

# ---------------------------------------------------------------- glyphs ----
# Use double-line box drawing on UTF-8 consoles, plain ASCII otherwise.
if [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then
    TL='╔' TR='╗' BL='╚' BR='╝' HZ='═' VT='║' ML='╠' MR='╣'
else
    TL='+' TR='+' BL='+' BR='+' HZ='-' VT='|' ML='+' MR='+'
fi

# ---------------------------------------------------------------- colours ---
# Use the same Blazing Flame accent as the React applications. True-colour
# escape sequences are supported by the Launchpad terminal and framebuffer.
RST=$'\e[0m'
C_BORDER=$'\e[38;2;241;80;37m'
C_TAG=$'\e[0;37m'
C_NUM=$'\e[1;33m'
C_EXIT=$'\e[1;31m'
C_LABEL=$'\e[1;37m'
C_DIM=$'\e[0;36m'
C_WARN=$'\e[1;33m'
C_BAD=$'\e[1;31m'
C_GOOD=$'\e[1;32m'
C_PROMPT=$'\e[1;32m'
# Blazing Flame into the warmer Houston reds, one colour per logo row.
GRAD=($'\e[38;2;241;80;37m' $'\e[38;2;255;104;31m' \
    $'\e[38;2;255;104;31m' $'\e[38;2;255;47;31m' \
    $'\e[38;2;230;57;70m')

# ---------------------------------------------------------------- logo ------
LA=('    _    ' '   / \   ' '  / _ \  ' ' / ___ \ ' '/_/   \_\')
LR=(' ____  '   '|  _ \ '   '| |_) |'   '|  _ < '   '|_| \_\')
LT=(' _____ '   '|_   _|'   '  | |  '   '  | |  '   '  |_|  ')
LE=(' _____ '   '| ____|'   '|  _|  '   '| |___ '   '|_____|')
LM=(' __  __ '  '|  \/  |'  '| |\/| |'  '| |  | |'  '|_|  |_|')
LI=(' ___ '     '|_ _|'     ' | | '     ' | | '     '|___|')
LS=(' ____  '   '/ ___| '   '\___ \ '   ' ___) |'   '|____/ ')

# ---------------------------------------------------------------- menu ------
OPTS=("Exit" "AppMan" "Repair Houston" "Prod To Dev" "ACP-CLI" "Files" "Roll Back Update")
DENIED="Install the standard bundle with writable root on a separate card."
source_allowed() { /usr/local/sbin/artemis-source-policy >/dev/null 2>&1; }
source_allowed || OPTS[3]="Prod To Dev (Unavailable)"
MENU_WIDTH=25
SELECTED=1                # Start on AppMan, not Exit.

MSG=''
MSG_CLR=''
DRAWN=0
CONFIRM_SELECTED=-1
AUTH_ACTIVE=0
AUTH_LABEL=''
AUTH_DOTS=''
AUTH_ERROR=0
AUTH_LOADING=0
AUTH_LOADING_PHASE=0

storage_summary() {
    local mount label used total percent blocks filled empty bar
    STORAGE=()
    for mount in /data /; do
        [[ $mount == /data ]] && label=data || label=root
        read -r used total percent < <(
            df -P -B1 "$mount" 2>/dev/null |
                awk 'NR == 2 {gsub(/%/, "", $5); print $3, $2, $5}'
        )
        used=${used:-0}; total=${total:-1}; percent=${percent:-0}
        blocks=$(( percent * 8 / 100 )); empty=$(( 8 - blocks ))
        printf -v bar '%*s' "$blocks" ''; bar=${bar// /#}
        printf -v filled '%*s' "$empty" ''; filled=${filled// /-}
        STORAGE+=("${label} ${percent}% [${bar}${filled}]")
    done
}

process_summary() {
    local ui=off firmware ssh=off
    HEALTH=() HEALTH_CLR=()
    [[ ! -f "${XDG_RUNTIME_DIR:-/tmp}/artemis-native-recovery-active" ]] && pgrep -x chromium >/dev/null 2>&1 && {
        HEALTH+=("Chromium: ONLINE"); HEALTH_CLR+=("$C_GOOD")
    } || {
        HEALTH+=("Chromium: OFFLINE"); HEALTH_CLR+=("$C_BAD")
    }
    if systemctl is-active --quiet artemis-guitarix@vl1.service 2>/dev/null && \
        systemctl is-active --quiet artemis-guitarix@vl2.service 2>/dev/null; then
        HEALTH+=("Guitarix: ONLINE"); HEALTH_CLR+=("$C_GOOD")
    else
        HEALTH+=("Guitarix: OFFLINE"); HEALTH_CLR+=("$C_BAD")
    fi
    ui_assets_ready && ui=on
    HEALTH+=("UI Build: ${ui^^}LINE")
    [[ $ui == on ]] && HEALTH_CLR+=("$C_GOOD") || HEALTH_CLR+=("$C_BAD")
    firmware=$(python3 "$LAUNCHPAD_DIR/recovery/firmware_control.py" status 2>/dev/null)
    case $firmware in ONLINE|OFFLINE) ;; *) firmware=UNKNOWN ;; esac
    HEALTH+=("Firmware: $firmware")
    case $firmware in ONLINE) HEALTH_CLR+=("$C_GOOD");; OFFLINE) HEALTH_CLR+=("$C_BAD");; *) HEALTH_CLR+=("$C_WARN");; esac
    [[ $(sudo -n "$SSH_HELPER" status 2>/dev/null | awk -F= '$1 == "enabled" {print $2}') == 1 ]] && ssh=on
    HEALTH+=("SSH: ${ssh^^}LINE")
    [[ $ssh == on ]] && HEALTH_CLR+=("$C_GOOD") || HEALTH_CLR+=("$C_BAD")
    if [[ $(sudo -n "$USB_HELPER" status 2>/dev/null | awk -F= '$1 == "mode" {print $2}') == usb ]]; then
        HEALTH+=("USB Transfer: ONLINE"); HEALTH_CLR+=("$C_GOOD")
    else
        HEALTH+=("USB Transfer: OFFLINE"); HEALTH_CLR+=("$C_BAD")
    fi
}

ui_assets_ready() {
    local target
    for target in launchpad houston; do
        [[ -f "$SRC_DIR/$target/ui/dist/index.html" ]] || return 1
        find "$SRC_DIR/$target/ui/dist/assets" -type f -print -quit 2>/dev/null |
            grep -q . || return 1
    done
}

sudo_password() {
    local password='' key discarded rc auth_result auth_pid auth_status
    AUTH_ACTIVE=1
    AUTH_LABEL='Device Password for Sudo:'
    AUTH_DOTS=''

    # Do our own masked input rather than using read -s: the visual feedback
    # matters when this is entered through the on-screen keyboard.
    while true; do
        draw
        IFS= read -rsn1 key
        rc=$?
        (( rc > 128 )) && continue
        (( rc == 0 )) || return 130
        case $key in
            $'\r'|'') break ;;
            $'\e')
                # Footswitches arrive as F-key escape sequences. Drain one
                # rather than letting its leading Escape dismiss the launcher.
                IFS= read -rsn4 -t 0.3 discarded || true
                [[ -z $discarded ]] && return 130
                [[ $discarded == '[29~' ]] && break
                ;;
            $'\177'|$'\b')
                password=${password%?}
                AUTH_DOTS=${AUTH_DOTS%?}
                ;;
            *)
                password+=$key
                AUTH_DOTS+='.'
                ;;
        esac
    done

    # sudo can take a moment to validate a password. Keep the dedicated auth
    # page responsive and show a small progress animation while it does.
    auth_result=$(mktemp "${TMPDIR:-/tmp}/artemis-sudo.XXXXXX") || {
        AUTH_ACTIVE=0
        return 1
    }
    AUTH_LOADING=1
    (
        printf '%s\n' "$password" | sudo -S -p '' -v >/dev/null 2>&1
        printf '%s\n' "$?" > "$auth_result"
    ) &
    auth_pid=$!
    while [[ ! -s $auth_result ]]; do
        AUTH_LOADING_PHASE=$(( (AUTH_LOADING_PHASE % 3) + 1 ))
        draw
        sleep 0.18
    done
    wait "$auth_pid" || true
    # Ignore switch presses (or extra taps) made while authentication ran.
    while IFS= read -rsn1 -t 0 discarded; do :; done
    auth_status=$(<"$auth_result")
    rm -f -- "$auth_result"
    AUTH_LOADING=0
    AUTH_ACTIVE=0

    if (( auth_status != 0 )); then
        AUTH_ERROR=1
        unset password
        return 1
    fi
    unset password
    AUTH_ERROR=0
    MSG=''
    return 0
}

read_secret() { # LABEL
    local key discarded rc
    SECRET_VALUE=''
    AUTH_ACTIVE=1
    AUTH_LABEL=$1
    AUTH_DOTS=''
    while true; do
        draw
        IFS= read -rsn1 key; rc=$?
        (( rc == 0 )) || continue
        case $key in
            $'\r'|'') break ;;
            $'\e') IFS= read -rsn4 -t 0.3 discarded || true; [[ $discarded == '[29~' ]] && break ;;
            $'\177'|$'\b') SECRET_VALUE=${SECRET_VALUE%?}; AUTH_DOTS=${AUTH_DOTS%?} ;;
            *) SECRET_VALUE+=$key; AUTH_DOTS+='.' ;;
        esac
    done
    AUTH_ACTIVE=0
    DRAWN=0
}

enable_ssh() {
    local first second
    read_secret 'SSH PASSWORD:'; first=$SECRET_VALUE
    read_secret 'CONFIRM PASSWORD:'; second=$SECRET_VALUE
    if [[ -z $first || $first != "$second" ]]; then
        MSG='SSH passwords did not match.'; MSG_CLR=$C_BAD
    elif printf '%s' "$first" | sudo -n "$SSH_HELPER" enable >/dev/null 2>&1; then
        MSG='SSH enabled with its new password.'; MSG_CLR=$C_GOOD
    else
        MSG='SSH could not be enabled (password must be at least 6 characters).'; MSG_CLR=$C_BAD
    fi
    unset first second SECRET_VALUE
}

wifi_status() {
    local ssid
    ssid=$(nmcli -t -f ACTIVE,SSID device wifi 2>/dev/null |
        awk -F: '$1 == "yes" {print $2; exit}')
    if [[ -n $ssid ]]; then
        printf 'Wi-Fi: %s (w: configure)' "$ssid"
    else
        printf 'Wi-Fi: disconnected (w: configure)'
    fi
}

wifi_configure() {
    local ssid password
    command -v nmcli >/dev/null 2>&1 || {
        MSG='NetworkManager (nmcli) is not available.'
        MSG_CLR=$C_BAD
        return
    }
    nmcli radio wifi on >/dev/null 2>&1 || true
    MSG='Wi-Fi setup: enter a network name. Open Keyboard if needed.'
    MSG_CLR=$C_DIM
    draw 'Network name (Enter to cancel): '
    IFS= read -r ssid
    [[ -n $ssid ]] || return
    MSG="Wi-Fi: ${ssid}. Enter its password with the on-screen keyboard."
    MSG_CLR=$C_DIM
    draw 'Wi-Fi password: '
    IFS= read -rs password
    if nmcli device wifi connect "$ssid" password "$password" >/dev/null 2>&1; then
        MSG="Connected to ${ssid}"
        MSG_CLR=$C_GOOD
    else
        MSG="Could not connect to ${ssid}"
        MSG_CLR=$C_BAD
    fi
}

toggle_process() {
    local choice=$1
    process_summary
    case $choice in
        5) local action=enable
           [[ ${HEALTH[5]} == *ONLINE ]] && action=disable
           if sudo -n "$USB_HELPER" "$action" >/dev/null 2>&1; then
               MSG="USB transfer: ${action} completed."; MSG_CLR=$C_GOOD
           else MSG='USB transfer failed. Eject the drive on the host first.'; MSG_CLR=$C_BAD; fi ;;
        0)  pkill chromium && { MSG='Chromium stopped. Artemis may restart it.'; MSG_CLR=$C_GOOD; } || { MSG='Chromium could not be stopped.'; MSG_CLR=$C_BAD; } ;;
        1)  if [[ ${HEALTH[1]} == *ONLINE ]]; then
                bash "$ARTEMIS_DIR/bin/mask_guitarix.sh" >/dev/null 2>&1 && { MSG='Guitarix masked until reboot.'; MSG_CLR=$C_GOOD; } || { MSG='Guitarix could not be masked.'; MSG_CLR=$C_BAD; }
            else
                sudo -n systemctl unmask --runtime artemis-guitarix@vl1.service artemis-guitarix@vl2.service >/dev/null 2>&1 && \
                sudo -n systemctl start artemis-guitarix@vl1.service artemis-guitarix@vl2.service >/dev/null 2>&1 && { MSG='Guitarix is running.'; MSG_CLR=$C_GOOD; } || { MSG='Guitarix could not be started.'; MSG_CLR=$C_BAD; }
            fi ;;
        2)  source_allowed || { MSG="$DENIED"; MSG_CLR=$C_WARN; return; }
            "$SRC_DIR/../main.sh" build >/dev/null 2>&1 && { MSG='UI assets were built.'; MSG_CLR=$C_GOOD; } || { MSG='One or more UI builds failed.'; MSG_CLR=$C_BAD; } ;;
        3)  flash_firmware ;;
        4)  if [[ ${HEALTH[4]} == *ONLINE ]]; then
                sudo -n "$SSH_HELPER" disable >/dev/null 2>&1 && { MSG='SSH disabled.'; MSG_CLR=$C_GOOD; } || { MSG='SSH could not be disabled.'; MSG_CLR=$C_BAD; }
            else enable_ssh; fi ;;
    esac
}

flash_firmware() {
    local result
    result=$(python3 "$LAUNCHPAD_DIR/recovery/firmware_control.py" flash 2>&1)
    if [[ $result == OK ]]; then
        MSG='Firmware flashed and responding.'; MSG_CLR=$C_GOOD
    else
        MSG="Firmware: ${result#ERROR: }"; MSG_CLR=$C_BAD
    fi
}

repair_houston() {
    if ! ui_assets_ready && source_allowed; then
        toggle_process 2
        [[ $MSG_CLR == "$C_GOOD" ]] || return
    fi
    flash_firmware
    [[ $MSG_CLR == "$C_GOOD" ]] || return
    sudo -n systemctl unmask --runtime artemis-guitarix@vl1.service artemis-guitarix@vl2.service >/dev/null 2>&1 && \
    sudo -n systemctl start artemis-guitarix@vl1.service artemis-guitarix@vl2.service >/dev/null 2>&1 || { MSG='Houston repair: Guitarix could not start.'; MSG_CLR=$C_BAD; return; }
    process_summary
    if [[ ${HEALTH[1]} == *ONLINE && ${HEALTH[2]} == *ONLINE && ${HEALTH[3]} == *ONLINE ]]; then
        MSG='Repair completed. Exit recovery to start Houston.'; MSG_CLR=$C_GOOD
    else
        MSG='Repair incomplete: check the displayed component states.'; MSG_CLR=$C_WARN
    fi
}

open_files() {
    # This is the same mounted volume exported by USB transfer.
    local root="${ARTEMIS_USER_FILES_ROOT:-/data/artemis/user-files}"
    local PATH="${APPMAN_APPS_DIR:-/data/artemis/applications}/bin:$PATH"
    printf '\e[0m\e[H\e[2J'
    mkdir -p "$root"
    if command -v artemis-nnn >/dev/null 2>&1; then artemis-nnn "$root"
    elif command -v mc >/dev/null 2>&1; then mc "$root"
    elif command -v ranger >/dev/null 2>&1; then ranger "$root"
    elif command -v nnn >/dev/null 2>&1; then nnn "$root"
    else
        printf 'No terminal file manager is installed. Install Files in Appman to manage %s.\n' "$root"
        printf 'Press any key to return... '; IFS= read -rsn1 _
    fi
    DRAWN=0
}

rollback_update() {
    local current target
    current=$(sudo -n rauc status --output-format=json 2>/dev/null | python3 -c '
import json, sys
try:
    print(json.load(sys.stdin).get("booted", ""))
except Exception:
    pass
')
    case $current in
        rootfs.0) target=rootfs.1 ;;
        rootfs.1) target=rootfs.0 ;;
        *) MSG='Could not determine the active RAUC slot.'; MSG_CLR=$C_BAD; return ;;
    esac
    if sudo -n rauc status mark-active "$target" >/dev/null 2>&1; then
        MSG="Rollback selected: ${target} will boot after restart."
        MSG_CLR=$C_WARN
    else
        MSG='Could not select the other RAUC slot.'; MSG_CLR=$C_BAD
    fi
}

# ---------------------------------------------------------------- helpers ---
spaces() { printf '%*s' "$1" ''; }

repeat() {
    local i s=''
    for ((i = 0; i < $2; i++)); do s+=$1; done
    printf '%s' "$s"
}

# Horizontal rule: hr LEFT_CORNER RIGHT_CORNER
hr() {
    printf '%s%s%s%s%s\n' "$(spaces "$MARGIN")" "$C_BORDER" "$1" \
        "$(repeat "$HZ" "$INNER")" "$2$RST"
}

# Row with content placed at a given left indent: lrow INDENT PLAIN COLORED
lrow() {
    local l=$1 plain=$2 colored=$3 r
    r=$(( INNER - l - ${#plain} ))
    (( r < 0 )) && r=0
    printf '%s%s%s%s%s%s%s\n' "$(spaces "$MARGIN")" "$C_BORDER$VT$RST" \
        "$(spaces "$l")" "$colored" "$RST" "$(spaces "$r")" "$C_BORDER$VT$RST"
}

# Left-aligned row.  Keep the name for the existing drawing calls.
crow() {
    lrow 1 "$1" "$2"
}

# ---------------------------------------------------------------- drawing ---
draw_auth() {
    local cols lines prompt prompt_col prompt_row prompt_colour=$C_PROMPT loading

    cols=$(tput cols 2>/dev/null || echo 80)
    lines=$(tput lines 2>/dev/null || echo 20)
    prompt="${AUTH_LABEL} ${AUTH_DOTS}"
    prompt_col=$(( (cols - ${#prompt}) / 2 + 1 ))
    prompt_row=$(( lines / 2 - 3 ))
    (( prompt_col < 1 )) && prompt_col=1
    (( prompt_row < 1 )) && prompt_row=1
    (( AUTH_ERROR )) && prompt_colour=$C_BAD

    # Authentication deliberately has no menu chrome: the only visible UI is
    # the masked password prompt, centred in the terminal above the OSK.
    printf '\e[H\e[2J\e[%d;%dH%s%s%s' \
        "$prompt_row" "$prompt_col" "$prompt_colour" "$prompt" "$RST"
    if [[ $AUTH_LABEL == 'Device Password for Sudo:' ]]; then
        local help='Enter your device password. Press Esc to cancel.'
        (( AUTH_ERROR )) && help='Incorrect password. Try again or press Esc to cancel.'
        printf '\e[%d;%dH%s' "$((prompt_row+2))" "$(((cols-${#help})/2+1))" "$help"
    fi
    if (( AUTH_LOADING )); then
        printf -v loading '%*s' "$AUTH_LOADING_PHASE" ''
        loading=${loading// /.}
        printf '\e[%d;%dH%s%s%s' "$(( prompt_row + 1 ))" \
            "$(( (cols - ${#loading}) / 2 + 1 ))" "$C_BORDER" "$loading" "$RST"
    fi
    printf '\e[%d;%dH' "$prompt_row" "$(( prompt_col + ${#prompt} ))"
    DRAWN=0
}

draw() {
    local cols i n status clock wifi indent frame marker right_marker numclr rowclr
    local line right combined
    local left left_padded left_col right_col padding

    if (( AUTH_ACTIVE )); then
        draw_auth
        return
    fi

    cols=$(tput cols 2>/dev/null || echo 80)
    # The Launchpad terminal already sizes its PTY to its visible xterm grid.
    # Use that whole grid rather than retaining the old 72-column console cap.
    W=$cols
    INNER=$(( W - 2 ))
    MARGIN=0

    clock=$(date +%H:%M:%S)
    wifi=$(wifi_status)
    wifi=${wifi:0:INNER-${#clock}-1}
    printf -v status '%-*s%s' "$(( INNER - ${#clock} - 1 ))" "$wifi" "$clock"
    indent=1
    left_col=56
    right_col=$(( INNER - indent - left_col - 1 ))
    storage_summary
    process_summary

    frame=$(
        hr "$TL" "$TR"                                                  # 1

        for i in 0 1 2 3 4; do                                          # 2-6
            line="${LA[i]}${LR[i]}${LT[i]}${LE[i]}${LM[i]}${LI[i]}${LS[i]}"
            case $i in
                1) right=STORAGE ;;
                2) right=${STORAGE[0]} ;;
                3) right=${STORAGE[1]} ;;
                *) right='' ;;
            esac
            right=${right:0:right_col}
            printf -v left_padded '%-*s' "$left_col" "$line"
            combined="${left_padded} ${right}"
            padding=$(( left_col - ${#line} ))
            lrow 1 "$combined" "${GRAD[i]}${line}${RST}$(spaces "$padding") "\
"${C_DIM}${right}"
        done

        crow "" ""
        for n in "${!OPTS[@]}"; do
            marker=' '
            if (( n == 0 )); then numclr=$C_EXIT; else numclr=$C_NUM; fi
            rowclr=$C_LABEL
            if (( n == SELECTED )); then
                marker='>'
                rowclr=$C_PROMPT
            fi
            left="${marker} ${n}: ${OPTS[n]}"
            right_marker=' '
            if (( n < ${#HEALTH[@]} && SELECTED == n + 7 )); then
                right_marker='>'
            fi
            if (( n < ${#HEALTH[@]} )); then
                right="${right_marker} $((n + 7)): ${HEALTH[n]}"
            else
                right=''
            fi
            printf -v left_padded '%-32s' "$left"
            combined="${left_padded} ${right}"
            padding=$(( 32 - ${#left} ))
            lrow "$indent" "$combined" \
                "${rowclr}${marker}${RST} ${numclr}${n}${C_DIM}:${RST} "\
"${C_LABEL}${OPTS[n]}${RST}$(spaces "$padding") "\
"${HEALTH_CLR[n]:-$RST}${right_marker}${RST} ${C_NUM}$((n + 7))${C_DIM}:${RST} "\
"${HEALTH_CLR[n]:-$RST}${HEALTH[n]:-}"
        done

        crow "${MSG:0:INNER-2}" "${MSG_CLR}${MSG:0:INNER-2}"
        hr "$ML" "$MR"                                                  # 15
        crow "$status" "${C_DIM}${status}"                              # 16
        hr "$BL" "$BR"                                                  # 18
    )

    busy_stop
    STATUS_ROW=$(($(printf '%s\n' "$frame" | wc -l) - 1))
    # The clock refreshes once a second. Clearing the framebuffer before each
    # redraw makes that harmless update flash, especially through xterm.
    # Every frame has a fixed height, so moving home overwrites it in place.
    if (( DRAWN )); then
        printf '\e[H%s\n' "$frame"
    else
        printf '\e[H\e[2J%s\n' "$frame"
        DRAWN=1
    fi
    printf '%s%s 1/3 up  2/5 down  4 select | : number | w Wi-Fi: %s' \
        "$(spaces "$MARGIN")" "$C_PROMPT" "$RST"
}

read_menu_key() {
    local suffix=''
    IFS= read -rsn1 -t 1 key
    rc=$?
    if [[ $key != $'\e' ]]; then
        return
    fi
    # Read complete terminal sequences a byte at a time. Footswitch input can
    # arrive in fragments, especially while the display is being redrawn.
    local char
    while IFS= read -rsn1 -t 0.3 char; do
        suffix+=$char
        case $suffix in
            '['|'[2'|'[3'|'[25'|'[26'|'[28'|'[29'|'[31') ;;
            *) break ;;
        esac
    done
    case $suffix in
        '[25~') key=FS1 ;;
        '[26~') key=FS2 ;;
        '[28~') key=FS3 ;;
        '[29~') key=FS4 ;;
        '[31~') key=FS5 ;;
        '[A') key=UP ;;
        '[B') key=DOWN ;;
        *) key=ESC ;;
    esac
    rc=0
}

move_selection() {
    local count=13
    SELECTED=$(( SELECTED + $1 ))
    if (( SELECTED < 0 )); then
        SELECTED=$((count - 1))
    elif (( SELECTED >= count )); then
        SELECTED=0
    fi
    CONFIRM_SELECTED=-1
}

activate_selection() {
    local action
    if (( SELECTED >= 7 && SELECTED <= 12 )); then
        if (( CONFIRM_SELECTED == SELECTED )); then
            CONFIRM_SELECTED=-1
            if (( SELECTED != 11 )); then
                MSG='Working...'; MSG_CLR=$C_DIM; draw
                busy_start "$STATUS_ROW" "$W"
            fi
            toggle_process "$((SELECTED - 7))"
            busy_stop
        else
            CONFIRM_SELECTED=$SELECTED
            case $SELECTED in
                7) action='stop Chromium (it may restart)' ;;
                8)
                    process_summary
                    [[ ${HEALTH[1]} == *ON ]] && action='mask Guitarix until reboot' || \
                        action='unmask and start Guitarix'
                    ;;
                9) action='build the UI assets' ;;
                10) action='flash the fixed firmware image' ;;
                11) action='toggle SSH access' ;;
                12) action='toggle USB transfer (eject on the host first)' ;;
            esac
            MSG="Press F4 again to ${action}."
            MSG_CLR=$C_WARN
        fi
        return
    fi

    CONFIRM_SELECTED=-1
    case $SELECTED in
        0) quit ;;
        1) bash "$ARTEMIS_DIR/appman.sh"
           W=$(tput cols 2>/dev/null || echo 80)
           INNER=$((W - 2)); MARGIN=0
           printf '\e[H\e[2J'
           hr "$TL" "$TR"
           crow 'Loading Artemis...' "${C_DIM}Loading Artemis..."
           crow '' ''
           hr "$BL" "$BR"
           DRAWN=0
           busy_start 3 "$W" center ;;
        2) MSG="Working..."; MSG_CLR=$C_DIM; draw; busy_start "$STATUS_ROW" "$W"; repair_houston; busy_stop ;;
        3) source_allowed || { MSG="$DENIED"; MSG_CLR=$C_WARN; return; }
           export ARTEMIS_PROD_TO_DEV_MENU="$ARTEMIS_DIR/artemis.sh"
           exec python3 "$ARTEMIS_DIR/bin/prod_to_dev.py" ;;
        4) (cd "$SRC_DIR/artemis-fw" && ./acpcli.sh) || { MSG='ACP-CLI is not available.'; MSG_CLR=$C_BAD; } ;;
        5) open_files ;;
        6) MSG="Working..."; MSG_CLR=$C_DIM; draw; busy_start "$STATUS_ROW" "$W"; rollback_update; busy_stop ;;
        *)
            MSG="\"${OPTS[SELECTED]}\" is not implemented yet"
            MSG_CLR=$C_WARN
            ;;
    esac
}

quit() {
    printf '\e[0m\e[H\e[2J'
    exit 0
}

# ---------------------------------------------------------------- main ------
trap 'busy_stop; printf "\e[0m\e[?25h"' EXIT
trap 'exit 130' INT TERM
trap ':' WINCH                     # a resize interrupts read(), forcing a redraw

printf '\e[?25h'                   # make sure the cursor is visible at the prompt

# The graphical setup normally runs before opening this menu.
if [[ -x $SSH_HELPER ]] && sudo -n "$SSH_HELPER" status | grep -qx password_configured=0; then
    printf 'Set a Device Password in Launchpad. Open Terminal to start setup.\n'
    exit 130
fi

# Authenticate once up front. Every privileged action below uses the cached
# sudo ticket, so navigating the process controls never opens another prompt.
while true; do
    sudo_password
    auth_rc=$?
    (( auth_rc == 130 )) && exit 130
    (( auth_rc == 0 )) && break
done

while true; do
    draw

    read_menu_key

    if (( rc > 128 )); then        # interrupted by terminal resize
        continue
    elif (( rc == 142 )); then      # refresh the clock while idle
        continue
    elif (( rc != 0 )); then       # EOF / closed terminal
        quit
    fi

    MSG=''
    MSG_CLR=''

    case "$key" in
        FS1|FS3|UP) move_selection -1 ;;
        FS2|FS5|DOWN) move_selection 1 ;;
        FS4) activate_selection ;;
        [0-9]) SELECTED=$key; activate_selection ;;
        :) printf '\r\e[KOption (0-12): '; IFS= read -r number
           if [[ $number =~ ^([0-9]|1[0-2])$ ]]; then
               SELECTED=$((10#$number)); activate_selection
           fi; DRAWN=0 ;;
        w|W) wifi_configure ;;
        $'\r'|'') activate_selection ;;
        ESC) ;;
        *)
            MSG="Use 1/3 up, 2/5 down, or 4 to select"
            MSG_CLR=$C_BAD
            ;;
    esac
done
