source "${BASH_SOURCE[0]%/*}/controls.sh"

# Read a keyboard or hardware event into REPLY. A timeout lets the game
# continue its frame loop. EOF ends the game through its normal cleanup.
read_game_key() {
    local message byte sequence rc
    if [[ -n ${APPMAN_GAME_HOME_FD:-} ]] &&
        read -t 0 -u "$APPMAN_GAME_HOME_FD" &&
        IFS= read -rN4 -t 0.01 -u "$APPMAN_GAME_HOME_FD" message &&
        [[ $message == home ]]; then
        REPLY=q
        return 0
    fi

    IFS= read -rsN1 -t "$1"; rc=$?
    if (( rc != 0 )); then
        (( rc > 128 || RESIZE )) && return 1
        exit 0
    fi
    [[ $REPLY == $'\e' ]] || return 0

    # The terminal sends CSI/SS3 arrows and F13–F17 for the footswitches.
    IFS= read -rsN1 -t 0.03 byte || return 0
    case $byte in
        '['|O) sequence=$byte ;;
        *) REPLY=$byte; return 0 ;;
    esac
    REPLY=''
    while (( ${#sequence} < 16 )) && IFS= read -rsN1 -t 0.03 byte; do
        sequence+=$byte
        case $byte in
            [0-9]|';'|'?'|'>') ;;
            *) break ;;
        esac
    done
    case $sequence in
        '['*A|OA|'[25~') REPLY=up ;;
        '['*B|OB|'[26~') REPLY=down ;;
        '['*D|OD|'[28~') REPLY=left ;;
        '[29~')
            if [[ $STATE == pause ]]; then REPLY=$'\n'; else REPLY=' '; fi ;;
        '['*C|OC|'[31~') REPLY=right ;;
    esac
}
