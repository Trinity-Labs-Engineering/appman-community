#!/usr/bin/env bash
# ============================================================================
#  2048TEMIS.sh  -  2048 in the ARTEMIS_SHELL terminal style
#  Run: ./2048TEMIS.sh  |  Bash 5+, ANSI terminal, at least 44x20
#  Arrow keys / WASD : slide           U : undo the last valid move
#  R : restart       P : pause         Q : quit       Enter / Space : start
#
#  Matching tiles merge once per move. Reach 2048 to win, then keep playing
#  if you want. Your best score is saved locally.
# ============================================================================

if (( BASH_VERSINFO[0] < 5 )); then
    printf '%s\n' '2048TEMIS needs Bash 5 or newer.' >&2
    exit 1
fi
if [[ ! -t 0 || ! -t 1 || ${TERM:-dumb} == dumb ]]; then
    printf '%s\n' 'Run 2048TEMIS in an interactive ANSI terminal.' >&2
    exit 1
fi

if [[ $(locale charmap 2>/dev/null) == UTF-8 ]]; then
    EMPTY='·'
else
    EMPTY='.'
fi

RST=$'\e[0m'
BAND=$'\e[48;2;24;29;48m'
LABEL=$'\e[1;37m'
GOLD=$'\e[1;33m'
GW=4 GH=4
PALETTE=(
    $'\e[48;2;35;39;63;38;2;93;102;143m'    # empty
    $'\e[48;2;246;224;187;38;2;64;45;37m'   # 2
    $'\e[48;2;248;201;129;38;2;63;45;34m'   # 4
    $'\e[48;2;247;159;91;38;2;57;30;37m'    # 8
    $'\e[48;2;247;122;82;38;2;64;28;34m'    # 16
    $'\e[48;2;230;75;76;38;2;255;241;226m'  # 32
    $'\e[48;2;185;53;108;38;2;255;237;235m' # 64
    $'\e[48;2;128;65;172;38;2;251;238;255m' # 128
    $'\e[48;2;89;69;192;38;2;247;239;255m'   # 256
    $'\e[48;2;52;110;202;38;2;237;250;255m'  # 512
    $'\e[48;2;24;143;151;38;2;235;255;246m'  # 1024
    $'\e[48;2;251;220;78;38;2;68;42;21m'    # 2048
    $'\e[48;2;167;235;113;38;2;36;66;25m'   # 4096+
)

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
score_game=2048temis
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
BEST=0
if [[ -f $TOPFILE && -r $TOPFILE ]]; then
    IFS= read -r v < "$TOPFILE" || :
    [[ $v =~ ^[0-9]{1,12}$ ]] && BEST=$((10#$v))
fi

PREVIEW=(0 2 4 8 0 16 32 64 0 128 256 512 0 0 1024 2048)

CONTROLS=('TL quit' 'FS1 up FS2 down FS3 left FS5 right' 'U undo  P pause  R restart')
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/playfield.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"

# winsize pixel dimensions are optional. In character-only terminals use
# the conventional two columns per row for a square.
fit_square_cells() {
    local ratio a b multiple
    ratio=$(python3 -c '
import fcntl, struct, termios
from fractions import Fraction

rows, cols, w, h = struct.unpack("4H", fcntl.ioctl(0, termios.TIOCGWINSZ, bytes(8)))
if w and h and rows and cols:
    aspect = Fraction(h * cols, w * rows)
else:
    # Linux virtual consoles can report the font dimensions directly.
    font = struct.Struct("@5IP")
    request = font.pack(1, 0, 0, 0, 0, 0)  # KD_FONT_OP_GET, no glyph data
    _, _, width, height, _, _ = font.unpack(fcntl.ioctl(0, 0x4B72, request))
    aspect = Fraction(height, width)
print(aspect.numerator, aspect.denominator)
' 2>/dev/null) || ratio='2 1'
    read -r a b <<< "$ratio"
    multiple=$(( CELL_W / a ))
    (( CELL_H / b < multiple )) && multiple=$(( CELL_H / b ))
    if (( multiple > 0 )); then
        CELL_W=$(( multiple * a ))
        CELL_H=$(( multiple * b ))
    else
        # Whole character cells may only approximate the reported ratio.
        if (( CELL_H * a > CELL_W * b )); then
            CELL_H=$(( (CELL_W * b + a/2) / a ))
        else
            CELL_W=$(( (CELL_H * a + b/2) / b ))
        fi
        (( CELL_H < 1 )) && CELL_H=1
        (( CELL_W < 1 )) && CELL_W=1
    fi
}

record_best() {
    if (( SCORE > BEST )); then
        BEST=$SCORE
        { printf '%s\n' "$BEST" > "$TOPFILE"; } 2>/dev/null || :
    fi
}

spawn_tile() {
    local i
    local -a empty=()
    for (( i=0; i<16; i++ )); do
        (( BOARD[i] == 0 )) && empty+=("$i")
    done
    (( ${#empty[@]} )) || return
    i=${empty[RANDOM % ${#empty[@]}]}
    BOARD[i]=$(( RANDOM % 10 == 0 ? 4 : 2 ))
    FRESH=$i
}

start_run() {
    finish_score "${SCORE:-0}"
    BOARD=(0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
    SCORE=0 MOVES=0 WON=0 CAN_UNDO=0 FRESH=-1
    spawn_tile
    spawn_tile
    STATE=play NOTICE='MERGE MATCHING TILES TO REACH 2048' DIRTY=1
}

slot() {                             # slot DIRECTION LINE OFFSET -> IDX
    case $1 in
        left)  IDX=$(( $2 * 4 + $3 )) ;;
        right) IDX=$(( $2 * 4 + 3 - $3 )) ;;
        up)    IDX=$(( $3 * 4 + $2 )) ;;
        down)  IDX=$(( (3 - $3) * 4 + $2 )) ;;
    esac
}

has_move() {
    local i a
    for (( i=0; i<16; i++ )); do
        a=${BOARD[i]}
        if (( a == 0 || (i%4 != 3 && a == BOARD[i+1]) || (i < 12 && a == BOARD[i+4]) )); then
            return 0
        fi
    done
    return 1
}

slide() {
    local direction=$1 r p n v j gain=0 changed=0 made_goal=0
    local -a next=() packed=()
    for (( r=0; r<4; r++ )); do
        packed=()
        for (( p=0; p<4; p++ )); do
            slot "$direction" "$r" "$p"
            (( BOARD[IDX] )) && packed+=("${BOARD[IDX]}")
        done
        n=${#packed[@]}
        j=0
        for (( p=0; p<4; p++ )); do
            v=${packed[j]:-0}
            if (( j+1 < n && v == packed[j+1] )); then
                v=$(( v * 2 ))
                gain=$(( gain + v ))
                j=$(( j + 2 ))
                if (( v >= 2048 )); then made_goal=1; fi
            else
                j=$(( j + 1 ))
            fi
            slot "$direction" "$r" "$p"
            next[IDX]=$v
            if (( v != BOARD[IDX] )); then changed=1; fi
        done
    done
    DIRTY=1
    if (( ! changed )); then
        if has_move; then NOTICE='NO TILES MOVED'
        else STATE=over
        fi
        return
    fi
    OLD_BOARD=("${BOARD[@]}")
    OLD_SCORE=$SCORE OLD_MOVES=$MOVES OLD_WON=$WON OLD_FRESH=$FRESH CAN_UNDO=1
    BOARD=("${next[@]}")
    SCORE=$(( SCORE + gain )) MOVES=$(( MOVES + 1 ))
    spawn_tile
    record_best
    NOTICE=''
    if (( gain )); then NOTICE="+$gain POINTS"; fi
    if (( made_goal && ! WON )); then
        WON=1 STATE=win
    elif ! has_move; then
        STATE=over
    fi
}

undo() {
    DIRTY=1
    if (( ! CAN_UNDO )); then
        NOTICE='NOTHING TO UNDO'
        return
    fi
    BOARD=("${OLD_BOARD[@]}")
    SCORE=$OLD_SCORE MOVES=$OLD_MOVES WON=$OLD_WON FRESH=$OLD_FRESH
    STATE=play CAN_UNDO=0 NOTICE='LAST MOVE UNDONE'
}

handle_key() {
    [[ $KEY == quit ]] && exit 0
    (( SMALL )) && return
    case $STATE in
        title)
            case $KEY in start|restart) start_run ;; esac ;;
        play)
            case $KEY in
                up|down|left|right) slide "$KEY" ;;
                undo) undo ;;
                pause) STATE=pause DIRTY=1 ;;
                restart) STATE=confirm PREV=play DIRTY=1 ;;
            esac ;;
        win)
            case $KEY in
                start)
                    if has_move; then STATE=play NOTICE='KEEP GOING!'
                    else STATE=over
                    fi
                    DIRTY=1 ;;
                undo) undo ;;
                restart) STATE=confirm PREV=win DIRTY=1 ;;
            esac ;;
        over)
            case $KEY in start|restart) start_run ;; undo) undo ;; esac ;;
        pause)
            case $KEY in
                pause|start|cancel) STATE=play DIRTY=1 ;;
                restart) STATE=confirm PREV=pause DIRTY=1 ;;
            esac ;;
        confirm)
            case $KEY in
                start) start_run ;;
                cancel|pause) STATE=$PREV DIRTY=1 ;;
            esac ;;
    esac
}

read_key() {
    local REPLY
    read_game_key 0.10 || return 1
    KEY=''
    case $REPLY in
        up|down|left|right) KEY=$REPLY ;;
        a|A) KEY=left ;; d|D) KEY=right ;; w|W) KEY=up ;; s|S) KEY=down ;;
        u|U) KEY=undo ;; r|R) KEY=restart ;;
        $'\e') KEY=cancel ;;
        p|P) KEY=pause ;; q|Q) KEY=quit ;;
        ' '|$'\r'|$'\n') KEY=start ;;
    esac
    [[ -n $KEY ]]
}

build_hud() {
    hud=" SCORE $SCORE | BEST $BEST | MOVES $MOVES"
    if [[ $STATE == play && -n $NOTICE ]]; then hud="$NOTICE | $hud"
    elif [[ -z $INSTRUCTIONS ]]; then hud+=" | U undo   P pause   R restart   TL quit"
    fi
}

build_field() {
    local r j i v c n accent text left line fill
    for (( r=0; r<GH; r++ )); do
        line='' fill=''
        for (( j=0; j<GW; j++ )); do
            i=$(( r*GW + j ))
            if [[ $STATE == title ]]; then v=${PREVIEW[i]}; else v=${BOARD[i]}; fi
            c=0
            for (( n=v; n>1; n/=2 )); do (( c++ )); done
            accent=${PALETTE[c < 12 ? c : 12]}
            if (( v )); then text=$v; else text=$EMPTY; fi
            (( ${#text} > CELL_W )) && text="2^$c"
            left=$(( (CELL_W - ${#text}) / 2 ))
            line+="$accent${CELL_BLANK:0:left}"
            if (( i == FRESH )) && [[ $STATE != title ]]; then line+=$'\e[1;4m'; fi
            line+="$text"$'\e[24m'"${CELL_BLANK:left+${#text}}$RST"
            fill+="$accent$CELL_BLANK"
        done
        field_row "$r" "$line" "$fill"
    done
    case $STATE in
        title) ovl 1 '2048' "$GOLD"; ovl 3 'FS4 start' "$LABEL" ;;
        pause) ovl 2 'PAUSED   FS4 resume' "$GOLD" ;;
        confirm) ovl 1 'START OVER?' "$GOLD"; ovl 3 'FS4 confirm   Esc cancel' "$LABEL" ;;
        win) ovl 1 '2048! YOU WIN' "$GOLD"; ovl 3 'FS4 keep playing   U undo' "$LABEL" ;;
        over) ovl 1 'NO MOVES LEFT' "$GOLD"; ovl 3 'FS4 new game   U undo' "$LABEL" ;;
    esac
}

cleanup() {
    finish_score "${SCORE:-0}"
    [[ -n ${OLD_STTY:-} ]] && stty "$OLD_STTY" 2>/dev/null
    printf '\e[0m\e[?7h\e[?25h\e[?1049l'
}

OLD_STTY=$(stty -g 2>/dev/null) || exit 1
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
trap 'RESIZE=1' WINCH
stty -echo -icanon min 1 time 0 2>/dev/null || exit 1
printf '\e[?1049h\e[?25l\e[?7l\e[0m\e[2J'

STATE=title SCORE=0 MOVES=0 FRESH=-1 DIRTY=1 RESIZE=0
layout 1 44 square
while :; do
    if (( RESIZE )); then
        RESIZE=0
        layout 1 44 square
        printf '\e[0m\e[H\e[2J'
        DIRTY=1
    fi
    (( DIRTY )) && draw
    if read_key; then
        previous_state=$STATE
        handle_key
        [[ $STATE == "$previous_state" ]] || printf '\e[0m\e[H\e[2J'
    fi
done
