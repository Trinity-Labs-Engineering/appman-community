#!/usr/bin/env bash

# ============================================================================

# MINES.sh  -  Classic Minesweeper for the terminal

# The board uses fixed-size cells below the status line.

# Input  : FS1/FS2/FS3/FS5 move, FS4 reveals or chords, TL quits.

# F to flag, P to pause, R to restart.

# Minesweeper rules with three difficulty modes

# with different mine densities and a guaranteed safe first click with a

# 3x3 mine-free opening zone, automatic flood-fill clearing on zero-count

# tiles, number chording when adjacent flags match the tile count, full

# mine and misflag reveal on detonation, and persistent best times per mode.

# ============================================================================

[[ -t 0 && -t 1 ]] || { echo "MINES must be run from an interactive terminal." >&2; exit 1; }
(( BASH_VERSINFO[0] >= 5 )) || { echo "MINES needs bash 5 or newer." >&2; exit 1; }

# ---------------------------------------------------------------- glyphs ----

if [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then
G_FLAG='▲' G_MINE='●' G_BOOM='✹' G_BADF='✗' G_DOT='·'
else
G_FLAG='F' G_MINE='*' G_BOOM='#' G_BADF='X' G_DOT='.'
fi

# ---------------------------------------------------------------- colours ---

RST=$'\e[0m'
C_LABEL=$'\e[1;37m'
C_NUM=$'\e[1;33m'
C_GOOD=$'\e[1;32m'
C_WARN=$'\e[1;33m'

BG_COV_A=$'\e[48;2;58;64;74m'
BG_COV_B=$'\e[48;2;50;56;66m'
BG_OPEN=$'\e[48;2;24;27;32m'
BG_CUR=$'\e[48;2;217;119;6m'
BG_BOOM=$'\e[48;2;220;38;38m'
BG_MINE=$'\e[48;2;75;28;34m'

FG_DOT=$'\e[38;2;75;85;99m'
FG_FLAG=$'\e[1;38;2;255;150;31m'
FG_MINE=$'\e[1;38;2;252;252;252m'
FG_BADF=$'\e[1;38;2;248;113;113m'
FG_CURSOR=$'\e[1;38;2;255;255;255m'

NUM_C=(
''
$'\e[1;38;2;96;165;250m'    # 1: blue
$'\e[1;38;2;74;222;128m'    # 2: green
$'\e[1;38;2;248;113;113m'   # 3: red
$'\e[1;38;2;167;139;250m'   # 4: purple
$'\e[1;38;2;251;146;60m'    # 5: amber
$'\e[1;38;2;45;212;191m'    # 6: cyan
$'\e[1;38;2;243;244;246m'   # 7: white
$'\e[1;38;2;156;163;175m'   # 8: gray
)

BAND=$'\e[48;2;24;27;32m'

COLS=20
ROWS=10
POLL=0.02

MODE_NAMES=('EASY' 'MEDIUM' 'HARD')
MODE_MINES=(20 32 45)

# ---------------------------------------------------------------- helpers ---

CONTROLS=('FS1 up  FS2 down  FS3 left  FS5 right' 'FS4 reveal/chord' 'TL quit' 'F flag')
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/playfield.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"

# ---------------------------------------------------------------- board -----

place_mines() {                     # place_mines SAFE_R SAFE_C
local sr=$1 sc=$2 r c i j tmp
local -a pool=()
for (( r = 0; r < ROWS; r++ )); do
for (( c = 0; c < COLS; c++ )); do
if (( r >= sr - 1 && r <= sr + 1 && c >= sc - 1 && c <= sc + 1 )); then
continue
fi
pool+=("$(( r * COLS + c ))")
done
done
local n=${#pool[@]}
for (( i = 0; i < MINES && i < n; i++ )); do
j=$(( i + RANDOM % (n - i) ))
tmp=${pool[i]}; pool[i]=${pool[j]}; pool[j]=$tmp
MINE[${pool[i]}]=1
done
local nr nc cnt
for (( r = 0; r < ROWS; r++ )); do
for (( c = 0; c < COLS; c++ )); do
i=$(( r * COLS + c ))
(( MINE[i] )) && continue
cnt=0
for (( nr = r - 1; nr <= r + 1; nr++ )); do
(( nr < 0 || nr >= ROWS )) && continue
for (( nc = c - 1; nc <= c + 1; nc++ )); do
(( nc < 0 || nc >= COLS )) && continue
(( nr == r && nc == c )) && continue
(( MINE[nr*COLS+nc] )) && (( cnt++ ))
done
done
ADJ[i]=$cnt
done
done
}

win_game() {
local i
STATE=win
WINS=$(( WINS + 1 ))
for (( i = 0; i < TOTAL_CELLS; i++ )); do
if (( MINE[i] && !FLAG[i] )); then
FLAG[i]=1; FLAG_CNT=$(( FLAG_CNT + 1 ))
fi
done
(( ELAPSED < 1 )) && ELAPSED=1
if (( BEST[MODE] == 0 || ELAPSED < BEST[MODE] )); then
BEST[MODE]=$ELAPSED
fi
finish_score "$ELAPSED"
save_stats
DIRTY=1
}

reveal_cell() {                     # reveal_cell R C
local r=$1 c=$2 idx=$(( $1 * COLS + $2 ))
(( REV[idx] || FLAG[idx] )) && return
if (( FIRST_MOVE )); then
FIRST_MOVE=0
place_mines "$r" "$c"
START_US=$now
fi
if (( MINE[idx] )); then
BOOM=$idx
REV[idx]=1
STATE=over
DIRTY=1
return
fi
local -a q=("$idx")
local qi=0 cur cr cc nr nc ni
REV[idx]=1
REV_CNT=$(( REV_CNT + 1 ))
while (( qi < ${#q[@]} )); do
cur=${q[qi++]}
if (( ADJ[cur] == 0 )); then
cr=$(( cur / COLS ))
cc=$(( cur % COLS ))
for (( nr = cr - 1; nr <= cr + 1; nr++ )); do
(( nr < 0 || nr >= ROWS )) && continue
for (( nc = cc - 1; nc <= cc + 1; nc++ )); do
(( nc < 0 || nc >= COLS )) && continue
ni=$(( nr * COLS + nc ))
if (( !REV[ni] && !FLAG[ni] && !MINE[ni] )); then
REV[ni]=1
REV_CNT=$(( REV_CNT + 1 ))
(( ADJ[ni] == 0 )) && q+=("$ni")
fi
done
done
fi
done
DIRTY=1
(( REV_CNT >= TOTAL_CELLS - MINES )) && win_game
}

chord_cell() {                      # chord_cell R C
local r=$1 c=$2 idx=$(( $1 * COLS + $2 ))
(( REV[idx] && ADJ[idx] > 0 )) || return
local nr nc fcnt=0
for (( nr = r - 1; nr <= r + 1; nr++ )); do
(( nr < 0 || nr >= ROWS )) && continue
for (( nc = c - 1; nc <= c + 1; nc++ )); do
(( nc < 0 || nc >= COLS )) && continue
(( nr == r && nc == c )) && continue
(( FLAG[nr*COLS+nc] )) && (( fcnt++ ))
done
done
(( fcnt == ADJ[idx] )) || return
for (( nr = r - 1; nr <= r + 1; nr++ )); do
(( nr < 0 || nr >= ROWS )) && continue
for (( nc = c - 1; nc <= c + 1; nc++ )); do
(( nc < 0 || nc >= COLS )) && continue
(( nr == r && nc == c )) && continue
reveal_cell "$nr" "$nc"
done
done
}

toggle_flag() {                     # toggle_flag R C
local idx=$(( $1 * COLS + $2 ))
(( REV[idx] )) && return
if (( FLAG[idx] )); then
FLAG[idx]=0
FLAG_CNT=$(( FLAG_CNT - 1 ))
else
FLAG[idx]=1
FLAG_CNT=$(( FLAG_CNT + 1 ))
fi
DIRTY=1
}

set_mine_count() {
    # Preserve the difficulty densities of the original 200-cell board.
    MINES=$(( (TOTAL_CELLS * MODE_MINES[MODE] + 100) / 200 ))
}

reset_board() {
    local i
    if (( ! SMALL )); then COLS=$VIEW_COLS ROWS=$VIEW_ROWS; fi
    TOTAL_CELLS=$(( COLS * ROWS ))
    MINE=(); ADJ=(); REV=(); FLAG=()
    for (( i = 0; i < TOTAL_CELLS; i++ )); do
        MINE[i]=0; ADJ[i]=0; REV[i]=0; FLAG[i]=0
    done
    set_mine_count
    FLAG_CNT=0; REV_CNT=0; ELAPSED=0; BOOM=-1
    FIRST_MOVE=1; CUR_R=$(( (ROWS-1)/2 )); CUR_C=$(( (COLS-1)/2 ))
    DIRTY=1
}

new_game() {
    reset_board
    STATE=play
}

to_title() {
    reset_board
    STATE=title
}

# ---------------------------------------------------------------- game loop -

tick() {
if [[ $STATE == play ]] && (( !FIRST_MOVE )); then
local sec=$(( (now - START_US) / 1000000 ))
(( sec > 999 )) && sec=999
if (( sec != ELAPSED )); then
ELAPSED=$sec
DIRTY=1
fi
fi
}

handle_key() {
now=${EPOCHREALTIME/[.,]/}
[[ $KEY == QUIT ]] && exit 0
(( SMALL )) && return
case $STATE in
title)
case $KEY in
UP|LEFT)
MODE=$(( (MODE + 2) % 3 ))
set_mine_count; DIRTY=1 ;;
DOWN|RIGHT)
MODE=$(( (MODE + 1) % 3 ))
set_mine_count; DIRTY=1 ;;
ENTER|SPACE)
new_game ;;
esac
;;
over|win)
case $KEY in
ENTER|SPACE|RESTART) new_game ;;
MODE) to_title ;;
esac
;;
pause)
if [[ $KEY == PAUSE || $KEY == SPACE || $KEY == ENTER ]]; then
(( !FIRST_MOVE )) && START_US=$(( START_US + now - PAUSE_US ))
STATE=play; DIRTY=1
fi
;;
play)
case $KEY in
UP)      (( CUR_R > 0 )) && { CUR_R=$(( CUR_R - 1 )); DIRTY=1; } ;;
DOWN)    (( CUR_R < ROWS - 1 )) && { CUR_R=$(( CUR_R + 1 )); DIRTY=1; } ;;
LEFT)    (( CUR_C > 0 )) && { CUR_C=$(( CUR_C - 1 )); DIRTY=1; } ;;
RIGHT)   (( CUR_C < COLS - 1 )) && { CUR_C=$(( CUR_C + 1 )); DIRTY=1; } ;;
SPACE|ENTER)
if (( REV[CUR_R*COLS+CUR_C] )); then
chord_cell "$CUR_R" "$CUR_C"
else
reveal_cell "$CUR_R" "$CUR_C"
fi ;;
FLAG)    toggle_flag "$CUR_R" "$CUR_C" ;;
PAUSE)   PAUSE_US=$now; STATE=pause; DIRTY=1 ;;
RESTART) new_game ;;
MODE)    to_title ;;
esac
;;
esac
}

read_key() {
    local REPLY
    read_game_key "$1" || return 1
    KEY=''
    case $REPLY in
        up|w|W|k|K) KEY=UP ;;
        down|s|S|j|J) KEY=DOWN ;;
        left|a|A|h|H) KEY=LEFT ;;
        right|d|D|l|L) KEY=RIGHT ;;
        $'\r'|$'\n') KEY=ENTER ;;
        ' ') KEY=SPACE ;;
        f|F|x|X) KEY=FLAG ;;
        p|P) KEY=PAUSE ;;
        r|R) KEY=RESTART ;;
        m|M) KEY=MODE ;;
        q|Q) KEY=QUIT ;;
        $'\e') KEY=ESC ;;
        *) KEY=OTHER ;;
    esac
    return 0
}

# ---------------------------------------------------------------- drawing ---

render_cell() {                     # render_cell R C  appends to line and fill
local r=$1 c=$2 idx=$(( $1 * COLS + $2 ))
local bg fg glyph

if [[ $STATE == over ]]; then
    if (( idx == BOOM )); then
        bg=$BG_BOOM; fg=$FG_MINE; glyph=$G_BOOM
    elif (( MINE[idx] && !FLAG[idx] )); then
        bg=$BG_MINE; fg=$FG_MINE; glyph=$G_MINE
    elif (( !MINE[idx] && FLAG[idx] )); then
        bg=$BG_MINE; fg=$FG_BADF; glyph=$G_BADF
    elif (( FLAG[idx] )); then
        (( (r + c) % 2 == 0 )) && bg=$BG_COV_A || bg=$BG_COV_B
        fg=$FG_FLAG; glyph=$G_FLAG
    elif (( REV[idx] )); then
        bg=$BG_OPEN
        if (( ADJ[idx] > 0 )); then
            fg=${NUM_C[ADJ[idx]]}; glyph=${ADJ[idx]}
        else
            fg=$FG_DOT; glyph=$G_DOT
        fi
    else
        (( (r + c) % 2 == 0 )) && bg=$BG_COV_A || bg=$BG_COV_B
        fg=''; glyph=' '
    fi
else
    if (( REV[idx] )); then
        bg=$BG_OPEN
        if (( ADJ[idx] > 0 )); then
            fg=${NUM_C[ADJ[idx]]}; glyph=${ADJ[idx]}
        else
            fg=$FG_DOT; glyph=$G_DOT
        fi
    elif (( FLAG[idx] )); then
        (( (r + c) % 2 == 0 )) && bg=$BG_COV_A || bg=$BG_COV_B
        fg=$FG_FLAG; glyph=$G_FLAG
    else
        (( (r + c) % 2 == 0 )) && bg=$BG_COV_A || bg=$BG_COV_B
        fg=''; glyph=' '
    fi
fi

if [[ $STATE == play ]] && (( r == CUR_R && c == CUR_C )); then
    bg=$BG_CUR
    fg=$FG_CURSOR
fi
local left=$(( (CELL_W - 1) / 2 ))
line+="$bg${CELL_BLANK:0:left}$fg$glyph${CELL_BLANK:left+1}"
fill+="$bg$CELL_BLANK"
}

build_field() {
    local r c line fill
    local mid=$(( VIEW_ROWS / 2 ))
    local FIELD_BACKGROUND=$BG_OPEN
    field_view "$COLS" "$ROWS" "$CUR_C" "$CUR_R"
    for (( r=VIEW_Y; r<VIEW_Y+DRAW_ROWS; r++ )); do
        line='' fill=''
        for (( c=VIEW_X; c<VIEW_X+DRAW_COLS; c++ )); do render_cell "$r" "$c"; done
        field_row "$(( r - VIEW_Y ))" "$line" "$fill"
    done
    case $STATE in
        title)
            ovl "$(( mid - 4 ))" 'M I N E S W E E P E R' "$C_LABEL"
            ovl "$(( mid - 2 ))" "FS3 <  ${MODE_NAMES[MODE]}  > FS5" "$C_NUM"
            ovl "$mid" 'FS4 start' "$C_GOOD" ;;
        pause) ovl "$mid" 'PAUSED   FS4 resume' "$C_WARN" ;;
    esac
}

build_hud() {
    hud=" MINES $(( MINES - FLAG_CNT )) | TIME ${ELAPSED}s | CLEAR $REV_CNT/$(( TOTAL_CELLS - MINES ))"
    case $STATE in
        over) hud="GAME OVER   FS4 retry | $hud" ;;
        win) hud="YOU WIN!   FS4 play again | $hud" ;;
    esac
    hud+=" | ${MODE_NAMES[MODE]} | WINS $WINS"
    (( BEST[MODE] )) && hud+=" | BEST ${BEST[MODE]}s"
}

save_stats() {
printf '%d %d %d %d\n' "${BEST[0]}" "${BEST[1]}" "${BEST[2]}" "$WINS" > "$TOPFILE" 2>/dev/null
}

cleanup() {
printf '\e[0m\e[?7h\e[?25h\e[?1049l'
[[ -n ${OLD_STTY:-} ]] && stty "$OLD_STTY" 2>/dev/null
}

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
score_game=minetemis
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
BEST=(0 0 0)
WINS=0
if [[ -r $TOPFILE ]]; then
read -r _b0 _b1 _b2 _w < "$TOPFILE"
[[ $_b0 =~ ^[0-9]+$ ]] && BEST[0]=$_b0
[[ $_b1 =~ ^[0-9]+$ ]] && BEST[1]=$_b1
[[ $_b2 =~ ^[0-9]+$ ]] && BEST[2]=$_b2
[[ $_w =~ ^[0-9]+$ ]] && WINS=$_w
unset _b0 _b1 _b2 _w
fi

declare -a MINE=() ADJ=() REV=() FLAG=()
MODE=1
STATE=title; RESIZE=0; DIRTY=1; KEY=''
START_US=0; PAUSE_US=0;
now=${EPOCHREALTIME/[.,]/}

layout_full_field 4 40
to_title

OLD_STTY=$(stty -g 2>/dev/null)
trap cleanup EXIT
trap 'exit 130' INT TERM
trap 'RESIZE=1' WINCH
stty -echo 2>/dev/null
printf '\e[?1049h\e[?7l\e[?25l\e[0m\e[H\e[2J'

while true; do
if (( RESIZE )); then
RESIZE=0; layout_full_field 4 40
[[ $STATE == title ]] && (( ! SMALL )) && to_title
printf '\e[0m\e[H\e[2J'; DIRTY=1
fi
if read_key "$POLL"; then
handle_key
while read_key 0.002; do handle_key; done
fi
now=${EPOCHREALTIME/[.,]/}
tick
(( DIRTY )) && draw
done
