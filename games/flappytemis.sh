#!/usr/bin/env bash
# ============================================================================
#  FLAPPYTEMIS.sh  -  Flappy Bird for the terminal, in the ARTEMIS_SHELL style
#  Screen : fixed-size cells fill the terminal between the HUD and controls.
#  Input  : FS1 or FS4 to flap, FS3/FS5 for difficulty, TL to quit.
#
#     UP or SPACE     flap
#     LEFT / RIGHT    choose difficulty on the title / game-over screens
#     P               pause
#
#  Rules: fly through the gaps in the pipes. One point per pipe passed.
#  Touching a pipe or the ground ends the run. Medals are awarded at
#  10 (bronze), 20 (silver), 30 (gold) and 40 (platinum) points.
#  Difficulty changes the size of the gap: EASY 6, NORMAL 5, HARD 4 rows.
#  Physics runs at a fixed 30 Hz, so the game feels the same on any machine.
# ============================================================================

[[ -t 0 && -t 1 ]] || { echo "FLAPPYTEMIS must be run from an interactive terminal." >&2; exit 1; }
(( BASH_VERSINFO[0] >= 5 )) || { echo "FLAPPYTEMIS needs bash 5 or newer." >&2; exit 1; }

# ---------------------------------------------------------------- glyphs ----
if [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then
    G_RHALF='▐' G_LHALF='▌' G_TOP='▀' G_BOT='▄'
else
    G_RHALF=']' G_LHALF='[' G_TOP='"' G_BOT='_'
fi

# ---------------------------------------------------------------- colours ---
RST=$'\e[0m'
T_NAVY=$'\e[1;38;2;20;40;100m'
T_ORANGE=$'\e[1;38;2;255;120;0m'
T_RED=$'\e[1;38;2;200;20;20m'
BAND=$'\e[48;2;112;198;238m'
# ---------------------------------------------------------------- tables ----
PW=3                                # pipe width in cells
SP=13                               # distance between pipes in cells
FRAME_US=33333                      # physics runs at 30 Hz
SCROLL_TICKS=4                      # world moves one cell every 4 ticks (7.5 cells/s)
GRAVITY=36                          # milli-rows / tick^2   (~32 rows/s^2)
FLAP_V=-400                         # milli-rows / tick     (~2.2 rows of lift)
MAX_V=520
GAPS=(6 5 4)
MODE_NAMES=(EASY NORMAL HARD)
BOB=(0 120 220 300 340 340 300 220 120 0 -120 -220 -300 -340 -340 -300 -220 -120)
POLL=0.016

# ---------------------------------------------------------------- helpers ---
rep() {                             # rep COUNT STRING  ->  $REPLY
    local n=$1 s=$2 out
    if (( n <= 0 )); then REPLY=''; return; fi
    printf -v out '%*s' "$n" ''
    REPLY=${out// /$s}
}

CONTROLS=('FS1 / FS4 flap' 'TL quit' 'FS3 / FS5 mode' 'P pause')
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/playfield.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"

# Cell types: 0 sky  1 cloud  2/3 ground  4 pipe body  5/12 pipe cap
#             6/7 bird (up/down)  10/11 pipe left/right edge  13 sky flash
build_palette() {
    local BW=$1
    local blank rest
    local bg='\e[48;2;%sm\e[38;2;%sm'
    rep "$BW" ' ';                 blank=$REPLY
    rep $(( BW - 1 )) ' ';         rest=$REPLY
    local tops bots
    rep "$BW" "$G_TOP"; tops=$REPLY
    rep "$BW" "$G_BOT"; bots=$REPLY
    printf -v "CELLC[0]"  "$bg" '112;198;238' '255;255;255'; CELLG[0]=$blank
    printf -v "CELLC[13]" "$bg" '255;255;255' '255;255;255'; CELLG[13]=$blank
    printf -v "CELLC[1]"  "$bg" '250;252;255' '250;252;255'; CELLG[1]=$blank
    printf -v "CELLC[2]"  "$bg" '222;216;150' '100;190;40';  CELLG[2]=$tops
    printf -v "CELLC[3]"  "$bg" '222;216;150' '66;146;30';   CELLG[3]=$tops
    printf -v "CELLC[4]"  "$bg" '116;190;40'  '116;190;40';  CELLG[4]=$blank
    printf -v "CELLC[10]" "$bg" '116;190;40'  '40;100;20';   CELLG[10]="${G_LHALF}${rest}"
    printf -v "CELLC[11]" "$bg" '116;190;40'  '40;100;20';   CELLG[11]="${rest}${G_RHALF}"
    printf -v "CELLC[5]"  "$bg" '150;222;64'  '40;100;20';   CELLG[5]=$bots
    printf -v "CELLC[12]" "$bg" '150;222;64'  '40;100;20';   CELLG[12]=$tops
    printf -v "CELLC[6]"  "$bg" '250;220;60'  '40;30;0'
    printf -v "CELLC[7]"  "$bg" '250;220;60'  '40;30;0'
    rep $(( BW - 2 )) ' '; local mid=$REPLY
    CELLG[6]="${G_TOP}${mid}"$'\e[38;2;240;120;30m'"${G_RHALF}"
    CELLG[7]="${G_BOT}${mid}"$'\e[38;2;240;120;30m'"${G_RHALF}"
}

resize_field() {
    layout_full_field 3 48 || return
    GW=$VIEW_COLS GH=$VIEW_ROWS PLAYROWS=$(( VIEW_ROWS - 1 ))
    local pipe bottom=$(( PLAYROWS - GAP - 1 ))
    for pipe in "${!PG[@]}"; do
        (( PG[pipe] > bottom )) && PG[pipe]=$bottom
    done
    (( LASTG > bottom )) && LASTG=$bottom
    if (( POS > (PLAYROWS - 1) * 1000 )); then POS=$(( (PLAYROWS - 1) * 1000 )); fi
    build_palette "$CELL_W"
}

# ---------------------------------------------------------------- game ------
medal_of() {                        # medal_of SCORE -> MEDAL (name) MEDAL_C (colour)
    if   (( $1 >= 40 )); then MEDAL=PLATINUM; MEDAL_C=$'\e[1;38;2;120;200;255m'
    elif (( $1 >= 30 )); then MEDAL=GOLD;     MEDAL_C=$'\e[1;38;2;230;170;0m'
    elif (( $1 >= 20 )); then MEDAL=SILVER;   MEDAL_C=$'\e[1;38;2;140;140;160m'
    elif (( $1 >= 10 )); then MEDAL=BRONZE;   MEDAL_C=$'\e[1;38;2;190;110;40m'
    else MEDAL='-';           MEDAL_C=$T_NAVY
    fi
}

init_clouds() {
    CLX=(); CLY=(); CLW=()
    local i
    for i in 0 1 2; do
        CLX[i]=$(( i * GW / 3 + RANDOM % 4 )); CLY[i]=$(( 1 + RANDOM % 5 )); CLW[i]=$(( 3 + RANDOM % 3 ))
    done
}

reset_run() {
    finish_score "${SCORE:-0}"
    GAP=${GAPS[MODE]}
    PX=(); PG=(); PSC=(); LASTG=-1
    POS=$(( 5 * 1000 )); VEL=0; SC=0; OFF=0; TCOUNT=0
    SCORE=0; FLASH=0; NEWBEST=0; DIE_TICKS=0
    init_clouds
}

spawn_pipe() {                      # spawn_pipe X
    local lo=1 hi=$(( PLAYROWS - GAP - 1 )) gy
    if (( LASTG >= 0 )); then
        (( LASTG - 4 > lo )) && lo=$(( LASTG - 4 ))
        (( LASTG + 4 < hi )) && hi=$(( LASTG + 4 ))
    fi
    gy=$(( lo + RANDOM % (hi - lo + 1) ))
    PX+=("$1"); PG+=("$gy"); PSC+=(0); LASTG=$gy
}

start_ready() {
    reset_run; STATE=ready; DIRTY=1
}

begin_play() {
    STATE=play; VEL=$FLAP_V
    # Keep the time to the first pipe consistent on wider terminals.
    spawn_pipe "$(( GW < 24 ? GW + 3 : 27 ))"
    DIRTY=1
}

scroll_bg() {                       # ground stripes and clouds
    OFF=$(( OFF + 1 ))
    if (( OFF % 2 == 0 )); then
        local i
        for i in 0 1 2; do
            CLX[i]=$(( CLX[i] - 1 ))
            if (( CLX[i] + CLW[i] < 0 )); then
                CLX[i]=$(( GW + RANDOM % 6 )); CLY[i]=$(( 1 + RANDOM % 5 ))
            fi
        done
    fi
}

scroll_world() {
    local i last
    scroll_bg
    for i in "${!PX[@]}"; do PX[i]=$(( PX[i] - 1 )); done
    while (( ${#PX[@]} && PX[0] + PW <= 0 )); do
        PX=("${PX[@]:1}"); PG=("${PG[@]:1}"); PSC=("${PSC[@]:1}")
    done
    if (( ${#PX[@]} == 0 )); then
        spawn_pipe $(( GW + 1 ))
    else
        last=${PX[${#PX[@]}-1]}
        (( last + SP <= GW + 1 )) && spawn_pipe $(( last + SP ))
    fi
    for i in "${!PX[@]}"; do                       # score when the bird has cleared a pipe
        if (( PSC[i] == 0 && PX[i] + PW - 1 < BX )); then
            PSC[i]=1; SCORE=$(( SCORE + 1 ))
        fi
    done
}

die() {                             # die HIT   (1 = pipe, 0 = ground)
    FLASH=4; DIE_TICKS=0
    if (( $1 )); then STATE=dying; VEL=0; else finish_run; fi
    DIRTY=1
}

finish_run() {
    STATE=over; OVER_T=$now
    if (( SCORE > TOPS[MODE] )); then
        TOPS[MODE]=$SCORE; NEWBEST=1
        printf '%s\n%s\n%s\n' "${TOPS[0]}" "${TOPS[1]}" "${TOPS[2]}" > "$TOPFILE" 2>/dev/null
    fi
    DIRTY=1
}

physics() {
    VEL=$(( VEL + GRAVITY )); (( VEL > MAX_V )) && VEL=$MAX_V
    POS=$(( POS + VEL ))
    if (( POS < 0 )); then POS=0; VEL=0; fi         # bonk the ceiling
}

check_collisions() {
    local br=$(( (POS + 500) / 1000 )) i
    if (( POS >= (PLAYROWS - 1) * 1000 )); then
        POS=$(( (PLAYROWS - 1) * 1000 )); die 0; return
    fi
    for i in "${!PX[@]}"; do
        if (( BX >= PX[i] && BX <= PX[i] + PW - 1 )); then
            if (( br < PG[i] || br >= PG[i] + GAP )); then die 1; return; fi
        fi
    done
}

tick() {
    case $STATE in
        ready)
            TCOUNT=$(( TCOUNT + 1 ))
            POS=$(( 5000 + BOB[TCOUNT % 18] ))
            (( TCOUNT % SCROLL_TICKS == 0 )) && scroll_bg
            DIRTY=1 ;;
        play)
            physics
            SC=$(( SC + 1 ))
            (( SC % SCROLL_TICKS == 0 )) && scroll_world
            check_collisions
            DIRTY=1 ;;
        dying)                                      # fall to the ground, world frozen
            DIE_TICKS=$(( DIE_TICKS + 1 ))
            (( FLASH > 0 )) && FLASH=$(( FLASH - 1 ))
            physics
            if (( POS >= (PLAYROWS - 1) * 1000 )); then
                POS=$(( (PLAYROWS - 1) * 1000 )); FLASH=0; finish_run
            fi
            DIRTY=1 ;;
        over)
            if (( FLASH > 0 )); then FLASH=$(( FLASH - 1 )); DIRTY=1; fi ;;
    esac
}

flap() {
    (( now - LAST_UP < 45000 )) && { LAST_UP=$now; return; }   # swallow key-repeat
    LAST_UP=$now
    case $STATE in
        ready) begin_play ;;
        play)  VEL=$FLAP_V ;;
    esac
}

handle_key() {
    now=${EPOCHREALTIME/[.,]/}
    [[ $KEY == QUIT ]] && exit 0
    [[ $KEY == UP || $KEY == SPACE ]] && { flap_pending=1; } || flap_pending=0
    (( SMALL )) && return
    case $STATE in
        title)
            case $KEY in
                LEFT)  MODE=$(( (MODE + 2) % 3 )); DIRTY=1 ;;
                RIGHT) MODE=$(( (MODE + 1) % 3 )); DIRTY=1 ;;
                UP|ENTER|SPACE) LAST_UP=$now; start_ready ;;
            esac ;;
        ready)
            (( flap_pending )) && flap ;;
        play)
            if [[ $KEY == PAUSE ]]; then PAUSE_PREV=play; STATE=pause; DIRTY=1
            elif (( flap_pending )); then flap
            fi ;;
        dying) ;;
        over)
            case $KEY in
                LEFT)  MODE=$(( (MODE + 2) % 3 )); start_ready ;;
                RIGHT) MODE=$(( (MODE + 1) % 3 )); start_ready ;;
                UP|ENTER|SPACE)
                    (( now - OVER_T > 600000 )) && { LAST_UP=$now; start_ready; } ;;
            esac ;;
        pause)
            case $KEY in
                PAUSE|SPACE|ENTER|UP) STATE=play; LAST_UP=$now; LAST=$now; DIRTY=1 ;;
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
    local fill glyph x y i g t prev s br cy
    local -a PGAP=() PEDGE=() CLD=()
    for i in "${!PX[@]}"; do
        for (( x = PX[i]; x < PX[i] + PW; x++ )); do
            (( x >= 0 && x < GW )) && PGAP[x]=${PG[i]}
        done
        (( PX[i] >= 0 && PX[i] < GW )) && PEDGE[PX[i]]=10
        (( PX[i] + PW - 1 >= 0 && PX[i] + PW - 1 < GW )) && PEDGE[PX[i] + PW - 1]=11
    done
    for i in 0 1 2; do
        cy=${CLY[i]}
        for (( x = CLX[i]; x < CLX[i] + CLW[i]; x++ )); do
            (( x >= 0 && x < GW )) && CLD[cy*GW + x]=1
        done
        for (( x = CLX[i] + 1; x < CLX[i] + CLW[i] - 1; x++ )); do
            (( x >= 0 && x < GW )) && CLD[(cy-1)*GW + x]=1
        done
    done
    br=$(( (POS + 500) / 1000 ))
    local sky=0; (( FLASH )) && sky=13
    local FIELD_BACKGROUND=${CELLC[sky]}
    field_view "$GW" "$GH" 0 0
    for (( y = 0; y < GH; y++ )); do
        s=''; fill=''; prev=-1
        for (( x = 0; x < GW; x++ )); do
            g=${PGAP[x]:--1}
            if (( g >= 0 && (y < g || y >= g + GAP) && y < PLAYROWS )); then
                if (( y == g - 1 )); then t=5
                elif (( y == g + GAP )); then t=12
                else t=${PEDGE[x]:-4}
                fi
            elif (( y == PLAYROWS )); then
                (( ((x + OFF) & 3) < 2 )) && t=2 || t=3
            elif (( CLD[y*GW + x] )); then t=1
            else t=$sky
            fi
            if (( x == BX && y == br )); then
                (( VEL < 0 )) && t=6 || t=7
            fi
            if (( t != prev )); then
                s+=${CELLC[t]}
                fill+=${CELLC[t]}
                prev=$t
            fi
            glyph=${CELLG[t]}
            s+=$glyph
            case $t in
                6|7) glyph=$CELL_BLANK ;;
            esac
            fill+=$glyph
        done
        if (( y == PLAYROWS && W % CELL_W )); then
            printf -v FIELD_PADDING '%s%*s' "${CELLC[2]}" "$(( W % CELL_W ))" ''
        fi
        field_row "$y" "$s" "$fill"
    done
    local mid=$(( GH / 2 ))
    case $STATE in
        title)
            ovl "$(( mid - 4 ))" 'F L A P P Y' "$T_ORANGE"
            ovl "$(( mid - 2 ))" "FS3 <  ${MODE_NAMES[MODE]}  > FS5" "$T_NAVY"
            ovl "$mid" 'FS4 start' "$T_NAVY"
            ;;
        ready)
            ovl "$(( mid - 1 ))" 'GET READY' "$T_ORANGE"
            ovl "$mid" 'FS1 or FS4 to flap' "$T_NAVY"
            ;;
        pause)
            ovl "$mid" 'PAUSED   FS4 resume' "$T_ORANGE"
            ;;
        over)
            ovl "$(( mid + 3 ))" 'FS1 or FS4 to retry' "$T_NAVY"
            medal_of "$SCORE"
            ovl "$(( mid - 3 ))" 'G A M E   O V E R' "$T_RED"
            ovl "$(( mid - 2 ))" "SCORE  $SCORE" "$T_NAVY"
            ovl "$(( mid - 1 ))" "MEDAL  $MEDAL" "$MEDAL_C"
            ovl "$mid" "BEST   ${TOPS[MODE]}" "$T_NAVY"
            (( NEWBEST )) && ovl "$(( mid + 1 ))" 'NEW BEST!' "$T_ORANGE"
            ;;
    esac
}

build_hud() {
    medal_of "$SCORE"
    hud=" SCORE $SCORE | BEST ${TOPS[MODE]} | ${MODE_NAMES[MODE]}"
    [[ $MEDAL != - ]] && hud+=" | $MEDAL"
}

# ---------------------------------------------------------------- main ------
cleanup() {
    finish_score "${SCORE:-0}"
    printf '\e[0m\e[?7h\e[?25h\e[?1049l'
    [[ -n ${OLD_STTY:-} ]] && stty "$OLD_STTY" 2>/dev/null
}

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
score_game=flappytemis
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
TOPS=(0 0 0)
if [[ -r $TOPFILE ]]; then { read -r TOPS[0]; read -r TOPS[1]; read -r TOPS[2]; } < "$TOPFILE"; fi
for _i in 0 1 2; do [[ ${TOPS[_i]} =~ ^[0-9]+$ ]] || TOPS[_i]=0; done
unset _i

declare -a PX=() PG=() PSC=() CLX=() CLY=() CLW=() CELLC=() CELLG=()
MODE=1; GAP=${GAPS[1]}; GW=24; BX=6
POS=5000; VEL=0; SC=0; OFF=0; TCOUNT=0; SCORE=0; FLASH=0; NEWBEST=0; DIE_TICKS=0
LASTG=-1; LAST_UP=0; OVER_T=0; PAUSE_PREV=play; flap_pending=0
STATE=title; RESIZE=0; DIRTY=1; KEY=''
now=${EPOCHREALTIME/[.,]/}

resize_field
reset_run

OLD_STTY=$(stty -g 2>/dev/null)
trap cleanup EXIT
trap 'exit 130' INT TERM
trap 'RESIZE=1' WINCH
stty -echo 2>/dev/null
printf '\e[?1049h\e[?7l\e[?25l\e[0m\e[H\e[2J'

LAST=${EPOCHREALTIME/[.,]/}
while true; do
    if (( RESIZE )); then
        RESIZE=0; resize_field
        printf '\e[0m\e[H\e[2J'; DIRTY=1
    fi
    if read_key "$POLL"; then
        handle_key
        while read_key 0.002; do handle_key; done      # drain key-repeat bursts
    fi
    now=${EPOCHREALTIME/[.,]/}
    if (( SMALL )); then
        (( DIRTY )) && draw
        LAST=$now
        continue
    fi
    frames=$(( (now - LAST) / FRAME_US ))
    if (( frames > 0 )); then
        LAST=$(( LAST + frames * FRAME_US ))
        (( frames > 4 )) && frames=4
        if [[ $STATE != pause ]]; then
            for (( f = 0; f < frames; f++ )); do tick; done
        fi
    fi
    (( DIRTY )) && draw
done
