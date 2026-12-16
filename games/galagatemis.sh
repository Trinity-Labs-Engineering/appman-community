#!/usr/bin/env bash
# ============================================================================
#  GALAGATEMIS.sh  -  Galaga for the terminal, in the ARTEMIS_SHELL style
#  Run: ./GALAGATEMIS.sh  |  Bash 5+, ANSI terminal, at least 52x20
#  Left / Right or A / D : move    Space : fire    P : pause    Q : quit
#  Left / Right on menus : difficulty             Enter / Space : start
#
#  Dive attacks pay more than formation kills. Purple bosses take two hits.
#  A tractor beam can steal a ship. Destroy the gold carrier to get it back
#  as a second cannon. Losing that extra cannon does not cost a life.
# ============================================================================

if (( BASH_VERSINFO[0] < 5 )); then
    printf '%s\n' 'GALAGATEMIS needs Bash 5 or newer.' >&2
    exit 1
fi
if [[ ! -t 0 || ! -t 1 || ${TERM:-dumb} == dumb ]]; then
    printf '%s\n' 'Run GALAGATEMIS in an interactive ANSI terminal.' >&2
    exit 1
fi

if [[ $(locale charmap 2>/dev/null) == UTF-8 ]]; then
    STAR=' ·' LASER_G=' │' BOLT_G=' ¦'
else
    STAR=' .' LASER_G=' |' BOLT_G=' :'
fi

RST=$'\e[0m'
LABEL=$'\e[1;37m'
GOLD=$'\e[1;33m'
GOOD=$'\e[1;32m'
BAD=$'\e[1;31m'
TITLE=$'\e[1;38;2;122;246;255m'
BAND=$'\e[48;2;22;25;60m'
PALETTE=(
    $'\e[48;2;9;12;29;38;2;100;125;176m'   # starfield
    $'\e[48;2;108;56;162;38;2;248;210;255m' # boss
    $'\e[48;2;175;54;93;38;2;255;216;223m'  # damaged boss
    $'\e[48;2;32;96;143;38;2;179;240;255m'  # butterfly
    $'\e[48;2;40;111;76;38;2;230;255;179m'  # bee
    $'\e[48;2;39;178;190;38;2;12;38;67m'   # fighter
    $'\e[48;2;9;12;29;38;2;160;255;244m'   # player laser
    $'\e[48;2;9;12;29;38;2;255;172;79m'    # enemy bolt
    $'\e[48;2;114;77;25;38;2;255;220;111m'  # captive carrier
    $'\e[48;2;42;29;94;38;2;185;151;255m'  # tractor beam
    $'\e[48;2;176;59;53;38;2;255;220;163m'  # hit
)

GW=25 GH=14 SHIP_Y=13 N=15 COLS=5
TICK_US=50000
MODES=(EASY NORMAL HARD)
DIVE_INTERVAL=(43 34 27)
DIVE_LIMIT=(1 2 3)
BOLT_PACE=(5 4 3)
VALUE=(80 50 30)
TOPS=(0 0 0)
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
score_game=galagatemis
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
if [[ -f $TOPFILE && -r $TOPFILE ]]; then
    for i in 0 1 2; do
        IFS= read -r v || [[ -n $v ]] || break
        [[ $v =~ ^[0-9]{1,9}$ ]] && TOPS[i]=$((10#$v))
    done < "$TOPFILE"
fi

CONTROLS=('FS3 left  FS5 right' 'FS4 fire' 'TL quit' 'P pause')
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/playfield.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"

record_best() {
    if (( SCORE > TOPS[MODE] )); then
        TOPS[MODE]=$SCORE NEW_BEST=1
        { printf '%s\n' "${TOPS[@]}" > "$TOPFILE"; } 2>/dev/null || :
    fi
}

dock() {
    local i=$1
    AX[i]=$(( FORM_X + (i % COLS) * 4 ))
    AY[i]=$(( 2 + i / COLS ))
}

reset_fighter() {
    SX=$(( GW / 2 )) SHOT_CD=0 GRACE=24
    LX=() LY=() BX=() BY=()
}

setup_wave() {
    local i
    FORM_X=4 FORM_D=1 T=0 DIVE_T=22 CAPTIVE=-1 BEAM_BOSS=-1 BEAM_X=-1 BEAM_Y=0
    BEAM_WAIT=$(( 115 + RANDOM % 40 ))
    REMAIN=$N
    for (( i=0; i<N; i++ )); do
        HP[i]=$(( i < COLS ? 2 : 1 ))
        AGE[i]=0
        dock "$i"
    done
    reset_fighter
}

start_run() {
    finish_score "${SCORE:-0}"
    SCORE=0 LIVES=3 WAVE=1 DUAL=0 NEW_BEST=0
    setup_wave
    STATE=ready NOTICE='FS4 start wave' DIRTY=1
}

next_wave() {
    SCORE=$(( SCORE + 150 ))
    WAVE=$(( WAVE + 1 ))
    record_best
    setup_wave
    STATE=ready NOTICE="WAVE CLEARED! FS4 start wave $WAVE" DIRTY=1
}

lose_fighter() {
    if (( GRACE )); then return; fi
    if (( DUAL )); then
        DUAL=0 GRACE=28
        NOTICE='WINGMAN LOST' NOTICE_T=30 DIRTY=1
    else
        LIVES=$(( LIVES - 1 ))
        STATE=hit HIT_T=16 DIRTY=1 NOTICE='FIGHTER HIT'
    fi
}

fire() {
    local i=0
    (( SHOT_CD || ${#LX[@]} >= 6 )) && return
    while [[ -v LX[i] ]]; do i=$(( i + 1 )); done
    LX[i]=$SX LY[i]=$(( SHIP_Y - 1 ))
    if (( DUAL )); then
        i=$(( i + 1 ))
        while [[ -v LX[i] ]]; do i=$(( i + 1 )); done
        LX[i]=$(( SX + 1 )) LY[i]=$(( SHIP_Y - 1 ))
    fi
    SHOT_CD=6 DIRTY=1
}

laser_hits() {
    local k i
    for k in "${!LX[@]}"; do
        for (( i=0; i<N; i++ )); do
            if (( HP[i] && LX[k] == AX[i] && LY[k] == AY[i] )); then
                unset 'LX[k]' 'LY[k]'
                HP[i]=$(( HP[i] - 1 ))
                DIRTY=1
                if (( HP[i] == 0 )); then
                    SCORE=$(( SCORE + VALUE[i/COLS] * (1 + (AGE[i] > 0)) ))
                    REMAIN=$(( REMAIN - 1 ))
                    if (( i == BEAM_BOSS )); then BEAM_BOSS=-1 BEAM_X=-1; fi
                    if (( i == CAPTIVE )); then
                        CAPTIVE=-1 DUAL=1 GRACE=24
                        (( SX == GW - 1 )) && SX=$(( GW - 2 ))
                        SCORE=$(( SCORE + 200 ))
                        NOTICE='FIGHTER RESCUED! DUAL CANNONS' NOTICE_T=48
                    fi
                    if (( REMAIN == 0 )); then next_wave; return; fi
                fi
                break
            fi
        done
    done
}

spawn_bolt() {
    local i=0
    (( ${#BX[@]} >= 2 + MODE || $2 >= SHIP_Y )) && return
    while [[ -v BX[i] ]]; do i=$(( i + 1 )); done
    BX[i]=$1 BY[i]=$2
    DIRTY=1
}

check_fighter() {
    local i
    if (( GRACE )); then return; fi
    for i in "${!BX[@]}"; do
        if (( BY[i] == SHIP_Y && BX[i] >= SX && BX[i] <= SX + DUAL )); then
            unset 'BX[i]' 'BY[i]'
            lose_fighter
            return
        fi
    done
    for (( i=0; i<N; i++ )); do
        if (( HP[i] && AY[i] == SHIP_Y && AX[i] >= SX && AX[i] <= SX + DUAL )); then
            lose_fighter
            return
        fi
    done
}

launch_diver() {
    local i=$1
    AGE[i]=1
    OX[i]=${AX[i]}
    OY[i]=${AY[i]}
    TARGET[i]=$SX
    TURN[i]=$(( AX[i] < GW / 2 ? -1 : 1 ))
}

select_diver() {
    local i active=0 limit=${DIVE_LIMIT[MODE]}
    local -a pool=() bosses=()
    (( WAVE >= 3 && limit < 3 )) && limit=$(( limit + 1 ))
    for (( i=0; i<N; i++ )); do
        (( HP[i] )) || continue
        if (( AGE[i] )); then active=$(( active + 1 ))
        else
            pool+=("$i")
            (( i < COLS )) && bosses+=("$i")
        fi
    done
    (( active < limit && ${#pool[@]} )) || return
    if (( BEAM_WAIT == 0 && CAPTIVE < 0 && BEAM_BOSS < 0 && LIVES > 1 && ! DUAL && ${#bosses[@]} )); then
        i=${bosses[RANDOM % ${#bosses[@]}]}
        BEAM_BOSS=$i BEAM_WAIT=$(( 200 + RANDOM % 80 ))
    else
        i=${pool[RANDOM % ${#pool[@]}]}
    fi
    launch_diver "$i"
}

fly_diver() {
    local i=$1 a x y s tx=$(( FORM_X + ($1 % COLS) * 4 )) ty=$(( 2 + $1 / COLS ))
    AGE[i]=$(( AGE[i] + 1 )); a=${AGE[i]}
    if (( i == BEAM_BOSS )); then
        if (( a <= 7 )); then
            x=$(( OX[i] + (TARGET[i] - OX[i]) * a / 7 ))
            y=$(( OY[i] + (7 - OY[i]) * a / 7 ))
        elif (( a <= 18 )); then
            x=${TARGET[i]} y=7
            BEAM_X=$x BEAM_Y=$a
            (( BEAM_Y > SHIP_Y )) && BEAM_Y=$SHIP_Y
        else
            BEAM_X=-1 BEAM_BOSS=-1
            AGE[i]=0; dock "$i"; return
        fi
    elif (( a <= 4 )); then
        x=$(( OX[i] + TURN[i] * a ))
        y=$(( OY[i] + a ))
    elif (( a <= 12 )); then
        s=$(( a - 4 ))
        x=$(( OX[i] + 4 * TURN[i] + (TARGET[i] - OX[i] - 4 * TURN[i]) * s / 8 ))
        y=$(( OY[i] + 4 + (SHIP_Y - OY[i] - 4) * s / 8 ))
    elif (( a <= 17 )); then
        x=$(( TARGET[i] + (tx - TARGET[i]) * (a - 13) / 5 ))
        y=$(( ty * (a - 13) / 5 ))
    else
        AGE[i]=0; dock "$i"; return
    fi
    (( x < 0 )) && x=0
    (( x >= GW )) && x=$(( GW - 1 ))
    AX[i]=$x AY[i]=$y
    if (( i != BEAM_BOSS && (a == 6 || (MODE == 2 && a == 9)) )); then
        spawn_bolt "$x" "$(( y + 1 ))"
    fi
}

tractor_check() {
    if (( BEAM_X >= 0 && BEAM_Y == SHIP_Y && SX >= BEAM_X - 1 && SX <= BEAM_X + 1 && ! GRACE )); then
        CAPTIVE=$BEAM_BOSS
        AGE[CAPTIVE]=0; dock "$CAPTIVE"
        BEAM_BOSS=-1 BEAM_X=-1
        LIVES=$(( LIVES - 1 ))
        STATE=hit HIT_T=20 NOTICE='FIGHTER CAPTURED! SHOOT THE GOLD CARRIER' DIRTY=1
    fi
}

tick() {
    local i interval
    case $STATE in
        hit)
            HIT_T=$(( HIT_T - 1 ))
            if (( HIT_T == 0 )); then
                record_best
                if (( LIVES == 0 )); then STATE=over OVER_AT=$now
                else
                    reset_fighter
                    STATE=ready
                    if (( CAPTIVE >= 0 )); then NOTICE='FS4 launch and rescue your fighter'
                    else NOTICE='FS4 launch next fighter'
                    fi
                fi
                DIRTY=1
            fi ;;
        play)
            T=$(( T + 1 ))
            (( SHOT_CD > 0 )) && SHOT_CD=$(( SHOT_CD - 1 ))
            (( GRACE > 0 )) && { GRACE=$(( GRACE - 1 )); DIRTY=1; }
            (( NOTICE_T > 0 )) && { NOTICE_T=$(( NOTICE_T - 1 )); DIRTY=1; }
            (( BEAM_WAIT > 0 )) && BEAM_WAIT=$(( BEAM_WAIT - 1 ))
            laser_hits
            [[ $STATE == play ]] || return
            if (( T % 2 == 0 )); then
                for i in "${!LX[@]}"; do
                    LY[i]=$(( LY[i] - 1 ))
                    (( LY[i] < 0 )) && unset 'LX[i]' 'LY[i]'
                    DIRTY=1
                done
                laser_hits
                [[ $STATE == play ]] || return
                for (( i=0; i<N; i++ )); do
                    (( HP[i] && AGE[i] )) || continue
                    fly_diver "$i"
                    DIRTY=1
                done
            fi
            if (( T % 10 == 0 )); then
                FORM_X=$(( FORM_X + FORM_D ))
                (( FORM_X == 2 || FORM_X == 6 )) && FORM_D=$(( -FORM_D ))
                for (( i=0; i<N; i++ )); do
                    if (( HP[i] && ! AGE[i] )); then dock "$i"; fi
                done
                DIRTY=1
            fi
            laser_hits
            [[ $STATE == play ]] || return
            tractor_check
            [[ $STATE == play ]] || return
            if (( T % BOLT_PACE[MODE] == 0 )); then
                for i in "${!BX[@]}"; do
                    BY[i]=$(( BY[i] + 1 ))
                    (( BY[i] >= GH )) && unset 'BX[i]' 'BY[i]'
                    DIRTY=1
                done
            fi
            check_fighter
            [[ $STATE == play ]] || return
            DIVE_T=$(( DIVE_T - 1 ))
            if (( DIVE_T == 0 )); then
                interval=$(( DIVE_INTERVAL[MODE] - 2 * (WAVE - 1) ))
                (( interval < 14 )) && interval=14
                DIVE_T=$(( interval + RANDOM % 8 ))
                select_diver
            fi ;;
    esac
}

move_ship() {
    local x=$(( SX + $1 ))
    if (( x >= 0 && x < GW - DUAL )); then
        SX=$x DIRTY=1
        if [[ $STATE == play ]]; then tractor_check; fi
        if [[ $STATE == play ]]; then check_fighter; fi
    fi
}

handle_key() {
    if [[ $KEY == quit ]]; then
        [[ $STATE != title && $STATE != over ]] && record_best
        exit 0
    fi
    (( SMALL )) && return
    case $STATE in
        title|over)
            case $KEY in
                left) MODE=$(( (MODE + 2) % 3 )); DIRTY=1 NEW_BEST=0 ;;
                right) MODE=$(( (MODE + 1) % 3 )); DIRTY=1 NEW_BEST=0 ;;
                enter|space)
                    if [[ $STATE == title ]] || (( now - OVER_AT >= 450000 )); then start_run; fi ;;
            esac ;;
        ready)
            case $KEY in
                left) move_ship -1 ;;
                right) move_ship 1 ;;
                enter|space)
                    STATE=play LAST=$now DIRTY=1 NOTICE_T=0
                    [[ $KEY == space ]] && fire ;;
            esac ;;
        play)
            case $KEY in
                left) move_ship -1 ;;
                right) move_ship 1 ;;
                space) fire ;;
                pause) STATE=pause DIRTY=1 ;;
            esac ;;
        pause)
            case $KEY in pause|enter) STATE=play LAST=$now DIRTY=1 ;; esac ;;
    esac
}

read_key() {
    local REPLY
    read_game_key 0.025 || return 1
    KEY=''
    case $REPLY in
        left|right) KEY=$REPLY ;;
        a|A) KEY=left ;; d|D) KEY=right ;;
        p|P) KEY=pause ;; q|Q) KEY=quit ;;
        ' ') KEY=space ;; $'\r'|$'\n') KEY=enter ;;
    esac
    [[ -n $KEY ]]
}

build_field() {
    local x y i idx t prev glyph fill line
    local -a actors=()
    if (( BEAM_X >= 0 )); then
        for (( y=8; y<=BEAM_Y; y++ )); do
            for (( x=BEAM_X-1; x<=BEAM_X+1; x++ )); do
                if (( x >= 0 && x < GW )); then actors[y*GW+x]=9; fi
            done
        done
    fi
    for (( i=0; i<N; i++ )); do
        (( HP[i] )) || continue
        idx=$(( AY[i]*GW+AX[i] ))
        if (( i == CAPTIVE )); then actors[idx]=8
        elif (( i < COLS )); then actors[idx]=$(( 3 - HP[i] ))
        else actors[idx]=$(( 2 + i / COLS ))
        fi
    done
    for i in "${!BX[@]}"; do
        idx=$(( BY[i]*GW+BX[i] )); actors[idx]=7
    done
    for i in "${!LX[@]}"; do
        idx=$(( LY[i]*GW+LX[i] )); actors[idx]=6
    done
    local inset=$(( (CELL_W - 2) / 2 ))
    for (( y=0; y<GH; y++ )); do
        line='' fill='' prev=-1
        for (( x=0; x<GW; x++ )); do
            idx=$(( y*GW+x )); t=${actors[idx]:-0} glyph='  '
            case $t in
                1) glyph='WW' ;;
                2) glyph='ww' ;;
                3) if (( T / 6 % 2 )); then glyph='}{'; else glyph='{}'; fi ;;
                4) if (( T / 6 % 2 )); then glyph='><'; else glyph='<>'; fi ;;
                6) glyph=$LASER_G ;;
                7) glyph=$BOLT_G ;;
                8) glyph='W^' ;;
                9) glyph='::' ;;
                0) (( (x*7 + y*23 + 9) % 41 < 3 )) && glyph=$STAR ;;
            esac
            if (( y == SHIP_Y && x >= SX && x <= SX + DUAL )); then
                t=5 glyph='^^'
                if [[ $STATE == hit || $STATE == over ]]; then t=10 glyph='XX'
                elif [[ $STATE == play ]] && (( GRACE > 0 && GRACE % 6 >= 3 )); then glyph='++'
                fi
            fi
            if (( t != prev )); then
                line+=${PALETTE[t]}
                fill+=${PALETTE[t]}
                prev=$t
            fi
            line+="${CELL_BLANK:0:inset}$glyph${CELL_BLANK:inset+2}"
            fill+=$CELL_BLANK
        done
        field_row "$y" "$line" "$fill"
    done
    case $STATE in
        title)
            ovl 3 'G A L A G A' "$TITLE"
            ovl 4 "FS3 <  ${MODES[MODE]}  > FS5" "$GOLD"
            ovl 6 'Watch for diving fighters and tractor beams.' "$LABEL"
            ovl 7 'Shoot the gold carrier to rescue your ship.' "$LABEL"
            ovl 8 'FS3 left  FS5 right  FS4 fire' "$LABEL"
            ovl 10 'FS4 start' "$GOOD" ;;
        pause)
            ovl 6 'P A U S E D' "$GOLD"
            ovl 7 'PRESS FS4 resume' "$LABEL" ;;
        over)
            ovl 3 'G A M E   O V E R' "$BAD"
            ovl 4 "SCORE $SCORE   BEST ${TOPS[MODE]}" "$LABEL"
            ovl 5 "FS3 <  ${MODES[MODE]}  > FS5" "$GOLD"
            (( NEW_BEST )) && ovl 6 'NEW BEST!' "$GOOD"
            ovl 8 'FS4 retry' "$GOOD" ;;
    esac
}

build_hud() {
    hud=" SCORE $SCORE | SHIPS $LIVES | WAVE $WAVE | ALIENS $REMAIN"
    case $STATE in
        ready) hud="$NOTICE | $hud" ;;
        hit) hud="$NOTICE | $hud" ;;
        play)
            if (( NOTICE_T )); then hud="$NOTICE | $hud"
            elif (( BEAM_X >= 0 )); then hud="TRACTOR BEAM! | $hud"
            elif (( DUAL )); then hud+=" | DUAL"
            elif (( CAPTIVE >= 0 )); then hud+=" | CAPTURED"
            fi ;;
    esac
    hud+=" | ${MODES[MODE]} | BEST ${TOPS[MODE]}"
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

MODE=1 SCORE=0 LIVES=3 WAVE=1 DUAL=0 NEW_BEST=0 NOTICE_T=0
STATE=title DIRTY=1 RESIZE=0
setup_wave
layout 1 52
now=${EPOCHREALTIME/[.,]/}
LAST=$now
while :; do
    if (( RESIZE )); then
        RESIZE=0
        layout 1 52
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
    if (( SMALL )) || [[ $STATE != play && $STATE != hit ]]; then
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
