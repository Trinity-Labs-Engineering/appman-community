#!/usr/bin/env bash
# ============================================================================
#  FROGGERARTEMIS.sh  -  Frogger for the terminal, in the ARTEMIS_SHELL style
#  Run: ./FROGGERARTEMIS.sh   |   Bash 5+, ANSI terminal, at least 48x20
#  Arrows / WASD : hop         P : pause / resume         Q : quit
#  Left / Right : difficulty on menus                    Enter / Space : start
#
#  Dodge traffic, ride logs, and fill all five home bays to clear a round.
#  Water, cars, occupied bays, and running out of time cost a life.
#  Best scores are saved separately for EASY, NORMAL, and HARD.
# ============================================================================

if (( BASH_VERSINFO[0] < 5 )); then
    printf '%s\n' 'FROGGERARTEMIS needs Bash 5 or newer.' >&2
    exit 1
fi
if [[ ! -t 0 || ! -t 1 || ${TERM:-dumb} == dumb ]]; then
    printf '%s\n' 'Run FROGGERARTEMIS in an interactive ANSI terminal.' >&2
    exit 1
fi

RST=$'\e[0m'
LABEL=$'\e[1;37m'
GOLD=$'\e[1;33m'
GOOD=$'\e[1;32m'
BAD=$'\e[1;31m'
TITLE=$'\e[1;38;2;172;255;89m'
BAND=$'\e[48;2;12;31;40m'
PALETTE=(
    $'\e[48;2;18;77;48;38;2;95;145;77m'     # grass
    $'\e[48;2;17;91;143;38;2;78;165;207m'   # river
    $'\e[48;2;124;68;32;38;2;255;203;128m'  # log
    $'\e[48;2;46;49;60;38;2;123;129;147m'   # road
    $'\e[48;2;192;48;63;38;2;255;221;163m'  # red car
    $'\e[48;2;118;67;177;38;2;255;221;163m' # purple car
    $'\e[48;2;8;38;30;38;2;146;239;176m'    # home bay
    $'\e[48;2;49;126;62;38;2;221;255;155m'  # filled bay
    $'\e[48;2;159;236;72;38;2;15;55;21m'    # frog
    $'\e[48;2;204;64;39;38;2;255;243;184m'  # crash
)

GW=24
GH=14
START_X=11
START_Y=13
TICK_US=50000                         # fixed 20 Hz clock
MODES=(EASY NORMAL HARD)
SECONDS_PER_FROG=(40 35 30)
DIR=(0 1 -1 1 -1 1 0 -1 1 -1 1 -1 1 0)
PERIOD=(1 8 12 8 12 8 1 12 8 12 8 12 8 1)
LENGTH=(0 5 7 4 5 5 0 2 3 2 4 2 3 0)
PACE=(0 9 11 10 12 9 0 10 8 11 9 10 8 0)
HOMES_X=(2 7 11 16 21)
TOPS=(0 0 0)
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
score_game=froggertemis
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
if [[ -f $TOPFILE && -r $TOPFILE ]]; then
    for i in 0 1 2; do
        IFS= read -r v || [[ -n $v ]] || break
        [[ $v =~ ^[0-9]{1,9}$ ]] && TOPS[i]=$((10#$v))
    done < "$TOPFILE"
fi

CONTROLS=('TL quit' 'FS1 up FS2 down FS3 left FS5 right' 'P pause')
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/playfield.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"

reset_lanes() {
    local y
    for (( y=0; y<GH; y++ )); do
        OFFSET[y]=$(( RANDOM % PERIOD[y] ))
        LANE_CLOCK[y]=0
    done
}

reset_frog() {
    FX=$START_X FY=$START_Y FURTHEST=$START_Y
    TIMER=$(( SECONDS_PER_FROG[MODE] * 20 ))
}

start_run() {
    finish_score "${SCORE:-0}"
    SCORE=0 LIVES=3 ROUND=1 FILLED=0 NEW_BEST=0
    HOMES=(0 0 0 0 0)
    reset_lanes
    reset_frog
    STATE=play DIRTY=1 NOTICE='CROSS THE ROAD, THEN RIDE THE LOGS' NOTICE_T=40
}

record_best() {
    if (( SCORE > TOPS[MODE] )); then
        TOPS[MODE]=$SCORE
        NEW_BEST=1
        { printf '%s\n' "${TOPS[@]}" > "$TOPFILE"; } 2>/dev/null || :
    fi
}

occupied() {                          # occupied ROW COL: true on a car or log
    local y=$1 x=$2
    (( (x - OFFSET[y] + PERIOD[y]) % PERIOD[y] < LENGTH[y] ))
}

crash() {
    LIVES=$(( LIVES - 1 ))
    STATE=hit HIT_T=11 NOTICE=$1 DIRTY=1
}

check_hazard() {
    if (( FY >= 1 && FY <= 5 )); then
        if (( FX < 0 || FX >= GW )) || ! occupied "$FY" "$FX"; then
            if (( FX < 0 )); then FX=0; elif (( FX >= GW )); then FX=$(( GW - 1 )); fi
            crash 'SPLASH! STAY ON THE LOGS'
        fi
    elif (( FY >= 7 && FY <= 12 )) && occupied "$FY" "$FX"; then
        crash 'WATCH OUT FOR TRAFFIC'
    fi
}

hop() {
    local nx=$(( FX + $1 )) ny=$(( FY + $2 )) i bay=-1
    (( nx < 0 || nx >= GW || ny < 0 || ny >= GH )) && return
    FX=$nx FY=$ny DIRTY=1
    if (( FY == 0 )); then
        for i in "${!HOMES_X[@]}"; do
            if (( FX >= HOMES_X[i] - 1 && FX <= HOMES_X[i] + 1 )); then bay=$i; break; fi
        done
        if (( bay < 0 )); then crash 'AIM FOR AN OPEN HOME BAY'; return; fi
        if (( HOMES[bay] )); then crash 'THAT HOME BAY IS ALREADY FULL'; return; fi
        HOMES[bay]=1
        FILLED=$(( FILLED + 1 ))
        SCORE=$(( SCORE + 100 + (TIMER + 19) / 20 ))
        NOTICE='SAFE AT HOME!' NOTICE_T=34
        if (( FILLED == 5 )); then
            SCORE=$(( SCORE + 500 ))
            ROUND=$(( ROUND + 1 )) FILLED=0
            HOMES=(0 0 0 0 0)
            reset_lanes
            NOTICE="ALL FIVE HOME! ROUND $ROUND" NOTICE_T=55
        fi
        record_best
        reset_frog
    else
        check_hazard
        if [[ $STATE == play ]] && (( FY < FURTHEST )); then
            FURTHEST=$FY
            SCORE=$(( SCORE + 10 ))
        fi
    fi
}

tick() {
    local y pace carry=0 boost=$(( ROUND - 1 ))
    case $STATE in
        hit)
            HIT_T=$(( HIT_T - 1 ))
            if (( HIT_T == 0 )); then
                if (( LIVES == 0 )); then
                    record_best
                    STATE=over OVER_AT=$now
                else
                    reset_frog
                    STATE=play NOTICE_T=23
                fi
                DIRTY=1
            fi
            ;;
        play)
            TIMER=$(( TIMER - 1 ))
            if (( TIMER == 0 )); then crash 'TIME IS UP'; return; fi
            (( TIMER % 20 == 0 )) && DIRTY=1
            if (( NOTICE_T > 0 )); then
                NOTICE_T=$(( NOTICE_T - 1 ))
                (( NOTICE_T == 0 )) && DIRTY=1
            fi
            (( boost > 4 )) && boost=4
            for (( y=1; y<=12; y++ )); do
                (( DIR[y] == 0 )) && continue
                pace=$(( PACE[y] + 2 - 2 * MODE - boost ))
                (( pace < 3 )) && pace=3
                LANE_CLOCK[y]=$(( LANE_CLOCK[y] + 1 ))
                if (( LANE_CLOCK[y] >= pace )); then
                    if (( FY == y && y <= 5 )) && occupied "$y" "$FX"; then carry=${DIR[y]}; fi
                    OFFSET[y]=$(( (OFFSET[y] + DIR[y] + PERIOD[y]) % PERIOD[y] ))
                    LANE_CLOCK[y]=0 DIRTY=1
                fi
            done
            FX=$(( FX + carry ))
            check_hazard
            ;;
    esac
}

handle_key() {
    [[ $KEY == quit ]] && exit 0
    (( SMALL )) && return
    case $STATE in
        title|over)
            case $KEY in
                left)  MODE=$(( (MODE + 2) % 3 )); DIRTY=1 NEW_BEST=0 ;;
                right) MODE=$(( (MODE + 1) % 3 )); DIRTY=1 NEW_BEST=0 ;;
                start|up)
                    if [[ $STATE == title ]] || (( now - OVER_AT >= 400000 )); then
                        start_run
                        LAST=$now
                    fi
                    ;;
            esac ;;
        play)
            case $KEY in
                up)    hop 0 -1 ;;
                down)  hop 0 1 ;;
                left)  hop -1 0 ;;
                right) hop 1 0 ;;
                pause) STATE=pause DIRTY=1 ;;
            esac ;;
        pause)
            case $KEY in pause|start) STATE=play LAST=$now DIRTY=1 ;; esac ;;
    esac
}

read_key() {
    local REPLY
    read_game_key 0.025 || return 1
    KEY=''
    case $REPLY in
        up|down|left|right) KEY=$REPLY ;;
        a|A) KEY=left ;; d|D) KEY=right ;; w|W) KEY=up ;; s|S) KEY=down ;;
        p|P) KEY=pause ;; q|Q) KEY=quit ;;
        ' '|$'\r'|$'\n') KEY=start ;;
    esac
    [[ -n $KEY ]]
}

build_hud() {
    hud=" SCORE $SCORE | LIVES $LIVES | $(( (TIMER+19)/20 ))s | HOMES $FILLED/5"
    if [[ $STATE == hit ]] || (( NOTICE_T )); then hud+=" | $NOTICE"
    else hud+=" | ROUND $ROUND | ${MODES[MODE]} | BEST ${TOPS[MODE]}"
    fi
}

build_field() {
    local x y i t prev glyph line fill left
    local -a bay=()
    for i in "${!HOMES_X[@]}"; do
        for (( x=HOMES_X[i]-1; x<=HOMES_X[i]+1; x++ )); do bay[x]=$i; done
    done
    for (( y=0; y<GH; y++ )); do
        line='' fill='' prev=-1
        for (( x=0; x<GW; x++ )); do
            case $y in
                0)
                    i=${bay[x]:--1}; t=0 glyph='::'
                    if (( i >= 0 )); then
                        t=6 glyph='  '
                        if (( HOMES[i] )); then
                            t=7
                            (( x == HOMES_X[i] )) && glyph='oo'
                        elif (( x == HOMES_X[i] )); then glyph='[]'
                        fi
                    fi ;;
                1|2|3|4|5)
                    t=1 glyph='~~'
                    if occupied "$y" "$x"; then t=2 glyph='=='; fi ;;
                6|13)
                    t=0 glyph='  '
                    (( (x + y) % 3 == 0 )) && glyph='..' ;;
                *)
                    t=3 glyph='  '
                    (( x % 3 == 1 )) && glyph='--'
                    if occupied "$y" "$x"; then
                        t=$(( 4 + y % 2 ))
                        if (( DIR[y] > 0 )); then glyph='>>'; else glyph='<<'; fi
                    fi ;;
            esac
            if (( x == FX && y == FY )) && [[ $STATE != title ]]; then
                t=8 glyph='oo'
                [[ $STATE == hit || $STATE == over ]] && { t=9; glyph='XX'; }
            fi
            if (( t != prev )); then
                line+=${PALETTE[t]}
                fill+=${PALETTE[t]}
                prev=$t
            fi
            left=$(( (CELL_W-2)/2 ))
            line+="${CELL_BLANK:0:left}$glyph${CELL_BLANK:left+2}"
            fill+=$CELL_BLANK
        done
        field_row "$y" "$line" "$fill"
    done
    case $STATE in
        title)
            ovl 3 'F R O G G E R' "$TITLE"
            ovl 4 "FS3 <  ${MODES[MODE]}  > FS5" "$GOLD"
            ovl 6 'Dodge cars. Ride logs.' "$LABEL"
            ovl 7 'Fill all five home bays.' "$LABEL"
            ovl 9 'FS4 start' "$GOOD"
            ;;
        pause)
            ovl 6 'P A U S E D' "$GOLD"
            ovl 7 'PRESS FS4 resume' "$LABEL"
            ;;
        over)
            ovl 3 'G A M E   O V E R' "$BAD"
            ovl 4 "SCORE $SCORE   BEST ${TOPS[MODE]}" "$LABEL"
            ovl 5 "FS3 <  ${MODES[MODE]}  > FS5" "$GOLD"
            (( NEW_BEST )) && ovl 6 'NEW BEST!' "$GOOD"
            ovl 8 'FS4 retry' "$GOOD"
            ;;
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

MODE=1 SCORE=0 LIVES=3 ROUND=1 FILLED=0 NOTICE_T=0 NEW_BEST=0
HOMES=(0 0 0 0 0)
OFFSET=() LANE_CLOCK=()
STATE=title DIRTY=1 RESIZE=0
reset_lanes
reset_frog
layout
now=${EPOCHREALTIME/[.,]/}
LAST=$now
while :; do
    if (( RESIZE )); then
        RESIZE=0
        layout
        printf '\e[0m\e[H\e[2J'
        LAST=${EPOCHREALTIME/[.,]/}
        DIRTY=1
    fi
    (( DIRTY )) && draw
    if read_key; then
        now=${EPOCHREALTIME/[.,]/}
        handle_key
    fi
    now=${EPOCHREALTIME/[.,]/}
    if (( SMALL )) || [[ $STATE == pause || $STATE == title || $STATE == over ]]; then
        LAST=$now
        continue
    fi
    frames=$(( (now - LAST) / TICK_US ))
    if (( frames > 0 )); then
        LAST=$(( LAST + frames * TICK_US ))
        (( frames > 5 )) && frames=5
        for (( frame=0; frame<frames; frame++ )); do tick; done
    elif (( frames < 0 )); then
        LAST=$now
    fi
done
