#!/usr/bin/env bash
# ============================================================================
#  SNAKETEMIS.sh  -  classic terminal Snake, in the ARTEMIS_SHELL style
#  Screen : fixed-size cells fill the terminal between the HUD and controls.
#  Input  : FS1/FS2/FS3/FS5 steer, FS4 starts or pauses, TL quits.
#
#     UP / DOWN / LEFT / RIGHT   steer the snake (it can't reverse onto itself;
#                                two quick turns are buffered so tight corners
#                                never get dropped)
#
#  Rules: eat the apples to grow. Every 5 apples the speed goes up a level and
#  a timed bonus fruit appears - the sooner you reach it, the more it is worth.
#  Apple = 10 x level.  Bonus = (moves left) x level.
#  Title screen: UP/DOWN picks the starting level (1-9), LEFT/RIGHT picks the
#  mode: WALLS (hitting the edge is fatal) or WRAP (edges loop around).
# ============================================================================

[[ -t 0 && -t 1 ]] || { echo "SNAKETEMIS must be run from an interactive terminal." >&2; exit 1; }
(( BASH_VERSINFO[0] >= 5 )) || { echo "SNAKETEMIS needs bash 5 or newer." >&2; exit 1; }

# ---------------------------------------------------------------- glyphs ----
if [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then
    G_RHALF='▐' G_LHALF='▌' G_FULL='█' G_TOP='▀'
else
    G_RHALF='[' G_LHALF=']' G_FULL='=' G_TOP='"'
fi

# ---------------------------------------------------------------- colours ---
RST=$'\e[0m'
C_DIM=$'\e[0;36m'
C_NUM=$'\e[1;33m'
C_BAD=$'\e[1;31m'
C_GOOD=$'\e[1;32m'
C_WARN=$'\e[1;33m'
BAND=$'\e[48;2;18;32;27m'
# ---------------------------------------------------------------- tables ----
DX=(0 1 0 -1)                       # directions: 0=up 1=right 2=down 3=left
DY=(-1 0 1 0)
BONUS_START=30                      # moves a bonus fruit stays on the board
POLL=0.016

# ---------------------------------------------------------------- helpers ---
rep() {                             # rep COUNT STRING  ->  $REPLY
    local n=$1 s=$2 out
    if (( n <= 0 )); then REPLY=''; return; fi
    printf -v out '%*s' "$n" ''
    REPLY=${out// /$s}
}

CONTROLS=('FS1 up  FS2 down  FS3 left  FS5 right' 'TL quit' 'FS4 start/pause')
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/playfield.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"

# Cell types: 0 empty  8 empty (checker)  1/5 body  2 head  3 apple  4 bonus
#             6 dying body  7 bonus (alt colour)  9 dying head
build_palette() {
    local BW=$1
    local mid
    rep $(( BW - 2 )) "$G_FULL"; mid=$REPLY
    local inset="${G_RHALF}${mid}${G_LHALF}"
    rep $(( BW - 2 )) ' ';       mid=$REPLY
    local eyes="${G_TOP}${mid}${G_TOP}"
    rep "$BW" ' ';               local blank=$REPLY
    local bg='\e[48;2;%sm\e[38;2;%sm'
    printf -v "CELLC[0]" "$bg" '0;0;0' '0;0;0';           CELLG[0]=$blank
    printf -v "CELLC[8]" "$bg" '14;16;14' '14;16;14';     CELLG[8]=$blank
    printf -v "CELLC[1]" "$bg" '36;190;56' '20;120;36';   CELLG[1]=$blank
    printf -v "CELLC[5]" "$bg" '28;160;48' '20;120;36';   CELLG[5]=$blank
    printf -v "CELLC[2]" "$bg" '150;255;90' '10;40;10';   CELLG[2]=$eyes
    printf -v "CELLC[3]" "$bg" '0;0;0' '235;40;40';       CELLG[3]=$inset
    printf -v "CELLC[4]" "$bg" '200;40;200' '255;240;80';
    CELLG[4]="${G_TOP}${blank:1}"
    printf -v "CELLC[7]" "$bg" '255;220;40' '200;40;200'; CELLG[7]="${G_TOP}${blank:1}"
    printf -v "CELLC[6]" "$bg" '200;30;30' '120;10;10';   CELLG[6]=$blank
    printf -v "CELLC[9]" "$bg" '255;80;80' '60;0;0';      CELLG[9]=$eyes
}

# ---------------------------------------------------------------- game ------
spawn_item() {                      # spawn_item TYPE  -> 0 on success, sets ITEM_POS
    local t=$1 i n=0
    local -a free=()
    for (( i = 0; i < CELLS; i++ )); do
        (( GRID[i] == 0 )) && free[n++]=$i
    done
    (( n == 0 )) && return 1
    ITEM_POS=${free[ (RANDOM * 32768 + RANDOM) % n ]}
    GRID[ITEM_POS]=$t
    return 0
}

push_head() {                       # push_head X Y
    SNX[HI]=$1; SNY[HI]=$2; HI=$(( HI + 1 ))
}

new_game() {
    finish_score "${SCORE:-0}"
    local i x y
    GW=$VIEW_COLS GH=$VIEW_ROWS
    CELLS=$(( GW * GH ))
    GRID=(); SNX=(); SNY=()
    for (( i = 0; i < CELLS; i++ )); do GRID[i]=0; done
    HI=0; TI=0; STEPN=0
    x=$(( GW / 2 - 1 )); y=$(( GH / 2 ))
    for i in 2 1 0; do
        push_head $(( x - i )) "$y"
        GRID[y*GW + x - i]=$(( i == 0 ? 2 : 1 ))
    done
    DIR=1; DIRQ=(); SCORE=0; FOODS=0; BONUS_LEFT=0; FLASH=0
    LEVEL=$START_LVL
    set_speed
    spawn_item 3
    STATE=play
    now=${EPOCHREALTIME/[.,]/}
    NEXT_STEP=$(( now + 700000 ))
    DIRTY=1
}

set_speed() {
    local ms=$(( 200 - LEVEL * 12 ))
    (( ms < 45 )) && ms=45
    STEP_US=$(( ms * 1000 ))
}

die() {
    STATE=dying; DEATH_T=$now; FLASH=0; DIRTY=1
}

end_game() {                        # STATE is set by the caller (over / win)
    if (( SCORE > TOPS[MODE] )); then
        TOPS[MODE]=$SCORE
        printf '%s\n%s\n' "${TOPS[0]}" "${TOPS[1]}" > "$TOPFILE" 2>/dev/null
    fi
    DIRTY=1
}

step() {
    local d=$DIR hx hy nx ny n t eat=0 t2 len
    if (( ${#DIRQ[@]} )); then
        d=${DIRQ[0]}; DIRQ=("${DIRQ[@]:1}"); DIR=$d
    fi
    hx=${SNX[HI-1]}; hy=${SNY[HI-1]}
    nx=$(( hx + DX[d] )); ny=$(( hy + DY[d] ))
    if (( nx < 0 || nx >= GW || ny < 0 || ny >= GH )); then
        if (( MODE == 1 )); then
            nx=$(( (nx + GW) % GW )); ny=$(( (ny + GH) % GH ))
        else
            die; return
        fi
    fi
    n=$(( ny * GW + nx ))
    t=${GRID[n]}
    (( t == 3 || t == 4 )) && eat=1
    if (( ! eat )); then                          # the tail follows the head
        GRID[SNY[TI]*GW + SNX[TI]]=0
        TI=$(( TI + 1 ))
    fi
    t2=${GRID[n]}
    if (( t2 == 1 || t2 == 5 )); then die; return; fi

    GRID[hy*GW + hx]=$(( STEPN % 2 ? 1 : 5 ))     # striped body
    STEPN=$(( STEPN + 1 ))
    GRID[n]=2
    push_head "$nx" "$ny"

    if (( BONUS_LEFT > 0 && t != 4 )); then       # bonus fruit timing out
        BONUS_LEFT=$(( BONUS_LEFT - 1 ))
        (( BONUS_LEFT == 0 && GRID[BONUS_POS] == 4 )) && GRID[BONUS_POS]=0
    fi
    if (( t == 4 )); then
        SCORE=$(( SCORE + BONUS_LEFT * LEVEL )); BONUS_LEFT=0
    elif (( t == 3 )); then
        SCORE=$(( SCORE + 10 * LEVEL ))
        FOODS=$(( FOODS + 1 ))
        LEVEL=$(( START_LVL + FOODS / 5 )); (( LEVEL > 15 )) && LEVEL=15
        set_speed
        if (( FOODS % 5 == 0 && BONUS_LEFT == 0 )); then
            spawn_item 4 && { BONUS_POS=$ITEM_POS; BONUS_LEFT=$BONUS_START; }
        fi
        if ! spawn_item 3; then                   # no room left: perfect game
            STATE=win; end_game; return
        fi
    fi
    (( SCORE > 999999 )) && SCORE=999999
    DIRTY=1
}

queue_dir() {                       # queue_dir DIR  (ignore reversals / repeats)
    local last=$DIR
    (( ${#DIRQ[@]} )) && last=${DIRQ[-1]}
    (( $1 == last || $1 == (last + 2) % 4 )) && return
    (( ${#DIRQ[@]} < 2 )) && DIRQ+=("$1")
}

to_title() {
    finish_score "${SCORE:-0}"
    STATE=title; GRID=(); BONUS_LEFT=0; SCORE=0; FOODS=0; LEVEL=$START_LVL
    CELLS=0; HI=0; TI=0; DIRTY=1
}

handle_key() {
    now=${EPOCHREALTIME/[.,]/}
    [[ $KEY == QUIT ]] && exit 0
    (( SMALL )) && return
    case $STATE in
        title)
            case $KEY in
                UP)    (( START_LVL < 9 )) && START_LVL=$(( START_LVL + 1 )); LEVEL=$START_LVL; DIRTY=1 ;;
                DOWN)  (( START_LVL > 1 )) && START_LVL=$(( START_LVL - 1 )); LEVEL=$START_LVL; DIRTY=1 ;;
                LEFT|RIGHT) MODE=$(( 1 - MODE )); DIRTY=1 ;;
                ENTER|SPACE) new_game ;;
            esac ;;
        over|win)
            [[ $KEY == ENTER || $KEY == SPACE ]] && to_title ;;
        pause)
            if [[ $KEY == PAUSE || $KEY == SPACE || $KEY == ENTER ]]; then
                STATE=play; NEXT_STEP=$(( now + STEP_US )); DIRTY=1
            fi ;;
        play)
            case $KEY in
                PAUSE|SPACE) STATE=pause; DIRTY=1 ;;
                UP)    queue_dir 0 ;;
                RIGHT) queue_dir 1 ;;
                DOWN)  queue_dir 2 ;;
                LEFT)  queue_dir 3 ;;
            esac ;;
    esac
}

read_key() {
    local REPLY
    read_game_key "$1" || return 1
    KEY=''
    case $REPLY in
        up) KEY=UP ;; down) KEY=DOWN ;; left) KEY=LEFT ;; right) KEY=RIGHT ;;
        $'\r'|$'\n') KEY=ENTER ;;
        ' ') KEY=SPACE ;;
        q|Q) KEY=QUIT ;;
        p|P) KEY=PAUSE ;;
        $'\e') KEY=ESC ;;
        *) KEY=OTHER ;;
    esac
    return 0
}

# ---------------------------------------------------------------- drawing ---
build_field() {
    local fill glyph x y t prev s
    local mid=$(( VIEW_ROWS / 2 ))
    local FIELD_BACKGROUND=${CELLC[0]}
    if (( CELLS )); then field_view "$GW" "$GH" "${SNX[HI-1]}" "${SNY[HI-1]}"
    else field_view "$VIEW_COLS" "$VIEW_ROWS" 0 0
    fi
    for (( y = VIEW_Y; y < VIEW_Y + DRAW_ROWS; y++ )); do
        s=''; fill=''; prev=-1
        for (( x = VIEW_X; x < VIEW_X + DRAW_COLS; x++ )); do
            if (( CELLS )); then
                t=${GRID[y*GW+x]}
                if (( t == 0 )); then
                    (( CHECK && ((x + y) & 1) )) && t=8
                elif (( FLASH && (t == 1 || t == 5) )); then t=6
                elif (( FLASH && t == 2 )); then t=9
                elif (( t == 4 && BONUS_LEFT % 2 )); then t=7
                fi
            else
                t=0
                (( CHECK && ((x + y) & 1) )) && t=8
            fi
            if (( t != prev )); then
                s+=${CELLC[t]}
                fill+=${CELLC[t]}
                prev=$t
            fi
            glyph=${CELLG[t]}
            s+=$glyph
            if (( t == 2 || t == 9 )); then fill+=${glyph//"$G_TOP"/ }
            else fill+=$glyph
            fi
        done
        field_row "$(( y - VIEW_Y ))" "$s" "$fill"
    done
    case $STATE in
        title)
            ovl $(( mid - 4 )) 'S N A K E' "$C_GOOD"
            ovl $(( mid - 2 )) "LEVEL   <  $START_LVL  >" "$C_NUM"
            ovl $(( mid ))     "MODE    < $( (( MODE )) && echo ' WRAP ' || echo 'WALLS') >" "$C_NUM"
            ovl $(( mid + 2 )) 'FS1 / FS2 level' "$C_DIM"
            ovl $(( mid + 3 )) 'FS3 / FS5 mode' "$C_DIM"
            ovl $(( mid + 4 )) 'FS4 start' "$C_DIM"
            ;;
        pause)
            ovl "$mid" 'PAUSED   FS4 resume' "$C_WARN"
            ;;
        over)
            ovl "$mid" 'GAME OVER   FS4 continue' "$C_BAD"
            ;;
        win)
            ovl "$mid" 'PERFECT!   FS4 continue' "$C_GOOD"
            ;;
    esac
}

build_hud() {
    local mode=WALLS
    (( MODE )) && mode=WRAP
    hud=" SCORE $SCORE | LV $LEVEL | LEN $(( HI-TI ))"
    (( BONUS_LEFT )) && hud+=" | BONUS $(( BONUS_LEFT*LEVEL ))"
    hud+=" | $mode | BEST ${TOPS[MODE]}"
}

# ---------------------------------------------------------------- main ------
cleanup() {
    finish_score "${SCORE:-0}"
    printf '\e[0m\e[?7h\e[?25h\e[?1049l'
    [[ -n ${OLD_STTY:-} ]] && stty "$OLD_STTY" 2>/dev/null
}

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
score_game=snaketemis
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
TOPS=(0 0)
if [[ -r $TOPFILE ]]; then { read -r TOPS[0]; read -r TOPS[1]; } < "$TOPFILE"; fi
[[ ${TOPS[0]} =~ ^[0-9]+$ ]] || TOPS[0]=0
[[ ${TOPS[1]} =~ ^[0-9]+$ ]] || TOPS[1]=0

declare -a GRID=() SNX=() SNY=() CELLC=() CELLG=() DIRQ=()
START_LVL=1; LEVEL=1; MODE=0; SCORE=0; FOODS=0; BONUS_LEFT=0; BONUS_POS=0
CELLS=0; HI=0; TI=0; STEPN=0; DIR=1; FLASH=0; STEP_US=188000; NEXT_STEP=0
STATE=title; RESIZE=0; DIRTY=1; KEY=''; DEATH_T=0
now=${EPOCHREALTIME/[.,]/}

CHECK=1; [[ $TERM == linux ]] && CHECK=0
layout_full_field 3 48
(( SMALL )) || build_palette "$CELL_W"

OLD_STTY=$(stty -g 2>/dev/null)
trap cleanup EXIT
trap 'exit 130' INT TERM
trap 'RESIZE=1' WINCH
stty -echo 2>/dev/null
printf '\e[?1049h\e[?7l\e[?25l\e[0m\e[H\e[2J'

while true; do
    if (( RESIZE )); then
        RESIZE=0; layout_full_field 3 48; (( SMALL )) || build_palette "$CELL_W"
        printf '\e[0m\e[H\e[2J'; DIRTY=1
    fi
    if read_key "$POLL"; then
        handle_key
        while read_key 0.002; do handle_key; done      # drain key-repeat bursts
    fi
    now=${EPOCHREALTIME/[.,]/}
    if (( SMALL )); then
        (( DIRTY )) && draw
        NEXT_STEP=$(( now + STEP_US ))
        DEATH_T=$now
        continue
    fi
    case $STATE in
        play)
            if (( now >= NEXT_STEP )); then
                NEXT_STEP=$(( NEXT_STEP + STEP_US ))
                (( now - NEXT_STEP > 3 * STEP_US )) && NEXT_STEP=$(( now + STEP_US ))
                step
            fi ;;
        dying)
            f=$(( ((now - DEATH_T) / 130000) % 2 ))
            (( f != FLASH )) && { FLASH=$f; DIRTY=1; }
            if (( now - DEATH_T > 1100000 )); then
                FLASH=0; STATE=over; end_game
            fi ;;
    esac
    (( DIRTY )) && draw
done
