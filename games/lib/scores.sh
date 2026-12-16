# The original best-score files are also used by each game's own HUD.
legacy_scores() {
    local name=$1
    case $name in
        breakoutemis) name=breakouttemis ;;
        froggertemis) name=froggerartemis ;;
        minetemis) name=mines ;;
        supertemisbros) name=mariotemis ;;
        temtris) name=tartis ;;
    esac
    printf '%s/.%s_top' "${HOME:-/tmp}" "$name"
}

# Legacy files contain at most three mode records. Mines has a fourth
# value (total wins), and ranks shorter times first.
rank_scores() {
    local game=$1 order=-nr
    [[ $game == minetemis ]] && order=-n
    awk '{for (i=1; i<=NF && ++seen<=3; i++) if ($i ~ /^[0-9]+$/ && length($i)<=12 && $i+0>0) printf "%.0f\n", $i+0}' |
        LC_ALL=C sort "$order" | head -3
}

score_path() {
    printf '%s/%s' "${APPMAN_STATE_DIR:-${HOME:-/tmp}/.appman}/highscores" "$1"
}

read_scores() {
    local path legacy
    path=$(score_path "$1")
    if [[ -f $path ]]; then rank_scores "$1" < "$path"; return; fi
    legacy=$(legacy_scores "$1")
    if [[ -r $legacy ]]; then rank_scores "$1" < "$legacy"; fi
}

# Seed before the game changes a legacy record. Replace the sorted table
# under a lock so simultaneous sessions can both submit their runs.
save_score() (
    local game=$1 value=${2:-} path tmp order=-nr
    path=$(score_path "$game")
    mkdir -p -- "${path%/*}" || return 1
    exec 9>"$path.lock" || return 1
    flock -x 9 || return 1
    [[ -f $path && -z $value ]] && return 0
    [[ $game == minetemis ]] && order=-n
    tmp=$(mktemp "$path.XXXXXX") || return 1
    trap 'rm -f -- "$tmp"' EXIT
    { read_scores "$game"; [[ -z $value ]] || printf '%s\n' "$value"; } |
        LC_ALL=C sort "$order" | head -3 > "$tmp" && mv -- "$tmp" "$path"
)

finish_score() {
    local value=${1:-0}
    if [[ $value =~ ^[1-9][0-9]{0,11}$ ]]; then save_score "$score_game" "$value"; fi
}
