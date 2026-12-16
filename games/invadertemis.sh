#!/usr/bin/env bash
# ============================================================================
#  INVADERTEMIS.sh  -  Space Invaders in the ARTEMIS_SHELL style
#  Run: ./INVADERTEMIS.sh  |  Bash 5+, ANSI terminal, at least 52x20
#  Left / Right or A / D : move    Space : fire    P : pause    Q : quit
#  Left / Right on menus : difficulty             Enter / Space : start
#
#  Clear the formation before it lands. Bunkers block shots from either side.
#  The red saucer is worth 100 points. Best scores are saved per difficulty.
# ============================================================================

if (( BASH_VERSINFO[0] < 5 )); then
    printf '%s\n' 'INVADERTEMIS needs Bash 5 or newer.' >&2
    exit 1
fi
if [[ ! -t 0 || ! -t 1 || ${TERM:-dumb} == dumb ]]; then
    printf '%s\n' 'Run INVADERTEMIS in an interactive ANSI terminal.' >&2
    exit 1
fi

if [[ $(locale charmap 2>/dev/null) == UTF-8 ]]; then
    STAR=' ·' SHOT_G=' │' ENEMY_G=' ¦'
else
    STAR=' .' SHOT_G=' |' ENEMY_G=' :'
fi

RST=$'\e[0m'
LABEL=$'\e[1;37m'
GOLD=$'\e[1;33m'
GOOD=$'\e[1;32m'
BAD=$'\e[1;31m'
TITLE=$'\e[1;38;2;122;246;255m'
BAND=$'\e[48;2;18;25;54m'
PALETTE=(
    $'\e[48;2;9;12;29;38;2;87;107;154m'     # space and stars
    $'\e[48;2;82;45;140;38;2;243;215;255m'  # invader: top rank
    $'\e[48;2;36;79;142;38;2;198;229;255m'  # invader: middle rank
    $'\e[48;2;22;104;76;38;2;195;255;170m'  # invader: bottom rank
    $'\e[48;2;36;158;176;38;2;16;38;59m'    # player
    $'\e[48;2;9;12;29;38;2;139;255;245m'    # player shot
    $'\e[48;2;9;12;29;38;2;255;165;76m'     # invader shot
    $'\e[48;2;55;115;64;38;2;148;255;159m'  # bunker
    $'\e[48;2;50;70;56;38;2;148;195;123m'   # damaged bunker
    $'\e[48;2;169;53;67;38;2;255;228;157m'  # saucer / hit
)

GW=25 GH=14 SHIP_Y=13
ACOLS=6 AROWS=3 ASTEP=3
TICK_US=50000                        # 20 Hz game clock
MODES=(EASY NORMAL HARD)
MARCH_BASE=(16 13 10)
FIRE_BASE=(38 31 24)
SHOT_LIMIT=(1 2 3)
POINTS=(30 20 10)
TOPS=(0 0 0)
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
score_game=invadertemis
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

reset_ship() {
    SHIP_X=$(( GW / 2 ))
    LASER_X=0 LASER_Y=-1 LASER_T=0
    BX=() BY=()
    FIRE_T=0 BOLT_T=0
}

setup_wave() {
    local i center x drop=$(( (WAVE - 1) / 2 ))
    (( drop > 2 )) && drop=2
    ALIVE=() BUNKER=()
    LEFT=$(( AROWS * ACOLS ))
    for (( i=0; i<LEFT; i++ )); do ALIVE[i]=1; done
    AX=4 AY=$(( 2 + drop )) ADIR=1 MARCH_T=0 FRAME=0
    SAUCER_X=-1 SAUCER_D=1 SAUCER_T=$(( 180 + RANDOM % 100 )) SAUCER_STEP=0
    for center in 4 12 20; do
        for (( x=center-1; x<=center+1; x++ )); do
            BUNKER[10*GW+x]=2
            (( x != center )) && BUNKER[11*GW+x]=2
        done
    done
    reset_ship
}

start_run() {
    finish_score "${SCORE:-0}"
    SCORE=0 LIVES=3 WAVE=1 NEW_BEST=0
    setup_wave
    STATE=ready NOTICE='FS4 start wave' DIRTY=1
}

next_wave() {
    SCORE=$(( SCORE + 100 ))
    WAVE=$(( WAVE + 1 ))
    record_best
    setup_wave
    STATE=ready NOTICE="WAVE CLEARED! FS4 start wave $WAVE" DIRTY=1
}

damage_bunker() {                     # success only if this cell absorbed a shot
    local idx=$(( $2 * GW + $1 ))
    (( BUNKER[idx] > 0 )) || return 1
    BUNKER[idx]=$(( BUNKER[idx] - 1 ))
    DIRTY=1
    return 0
}

hit_ship() {
    LIVES=$(( LIVES - 1 ))
    STATE=hit HIT_T=15 DIRTY=1
    NOTICE='SHIP HIT'
}

check_laser() {
    local i x y row
    if (( LASER_Y < 0 )); then return; fi
    if damage_bunker "$LASER_X" "$LASER_Y"; then LASER_Y=-1; return; fi
    for i in "${!BX[@]}"; do
        if (( LASER_X == BX[i] && LASER_Y == BY[i] )); then
            unset 'BX[i]' 'BY[i]'
            LASER_Y=-1 DIRTY=1
            return
        fi
    done
    if (( LASER_Y == 0 && LASER_X == SAUCER_X )); then
        SCORE=$(( SCORE + 100 ))
        SAUCER_X=-1 SAUCER_T=$(( 180 + RANDOM % 120 ))
        LASER_Y=-1 DIRTY=1
        return
    fi
    for i in "${!ALIVE[@]}"; do
        (( ALIVE[i] )) || continue
        row=$(( i / ACOLS ))
        x=$(( AX + (i % ACOLS) * ASTEP )) y=$(( AY + row ))
        if (( x == LASER_X && y == LASER_Y )); then
            ALIVE[i]=0 LEFT=$(( LEFT - 1 ))
            SCORE=$(( SCORE + POINTS[row] ))
            LASER_Y=-1 DIRTY=1
            if (( LEFT == 0 )); then next_wave; fi
            return
        fi
    done
}

shoot() {
    (( LASER_Y >= 0 )) && return
    LASER_X=$SHIP_X LASER_Y=$(( SHIP_Y - 1 )) LASER_T=0 DIRTY=1
    check_laser
}

check_ship_position() {
    local i
    for i in "${!BX[@]}"; do
        if (( BY[i] == SHIP_Y && BX[i] == SHIP_X )); then
            hit_ship
            return
        fi
    done
}

move_bolts() {
    local i x y
    for i in "${!BX[@]}"; do
        x=${BX[i]} y=$(( BY[i] + 1 ))
        if (( y == GH )) || damage_bunker "$x" "$y"; then
            unset 'BX[i]' 'BY[i]'
        elif (( y == LASER_Y && x == LASER_X )); then
            unset 'BX[i]' 'BY[i]'
            LASER_Y=-1
        else
            BY[i]=$y
        fi
        DIRTY=1
    done
    check_ship_position
}

enemy_fire() {
    local i col shooter y slot=0 limit=${SHOT_LIMIT[MODE]}
    local -a bottom=() columns=()
    (( ${#BX[@]} >= limit )) && return
    for i in "${!ALIVE[@]}"; do
        (( ALIVE[i] )) && bottom[i%ACOLS]=$i
    done
    columns=("${!bottom[@]}")
    (( ${#columns[@]} )) || return
    col=${columns[RANDOM % ${#columns[@]}]}
    shooter=${bottom[col]}
    y=$(( AY + shooter / ACOLS ))
    while [[ -v BX[slot] ]]; do slot=$(( slot + 1 )); done
    BX[slot]=$(( AX + col * ASTEP )) BY[slot]=$y
    DIRTY=1
}

march() {
    local i x y
    for i in "${!ALIVE[@]}"; do
        (( ALIVE[i] )) || continue
        x=$(( AX + (i % ACOLS) * ASTEP + ADIR ))
        if (( x < 0 || x >= GW )); then
            ADIR=$(( -ADIR )) AY=$(( AY + 1 ))
            for i in "${!ALIVE[@]}"; do
                (( ALIVE[i] )) || continue
                x=$(( AX + (i % ACOLS) * ASTEP )) y=$(( AY + i / ACOLS ))
                if (( y >= SHIP_Y )); then
                    LIVES=0 STATE=hit HIT_T=18 NOTICE='THE INVADERS HAVE LANDED' DIRTY=1
                    return
                fi
                unset 'BUNKER[y*GW+x]'
            done
            FRAME=$(( 1 - FRAME )) DIRTY=1
            check_laser
            return
        fi
    done
    AX=$(( AX + ADIR )) FRAME=$(( 1 - FRAME )) DIRTY=1
    for i in "${!ALIVE[@]}"; do
        (( ALIVE[i] )) || continue
        x=$(( AX + (i % ACOLS) * ASTEP )) y=$(( AY + i / ACOLS ))
        unset 'BUNKER[y*GW+x]'
    done
    check_laser
}

tick_saucer() {
    if (( SAUCER_X < 0 )); then
        SAUCER_T=$(( SAUCER_T - 1 ))
        if (( SAUCER_T == 0 )); then
            if (( RANDOM % 2 )); then SAUCER_X=0 SAUCER_D=1
            else SAUCER_X=$(( GW - 1 )) SAUCER_D=-1
            fi
            SAUCER_STEP=0 DIRTY=1
            check_laser
        fi
    else
        SAUCER_STEP=$(( SAUCER_STEP + 1 ))
        if (( SAUCER_STEP == 3 )); then
            SAUCER_STEP=0 SAUCER_X=$(( SAUCER_X + SAUCER_D )) DIRTY=1
            if (( SAUCER_X < 0 || SAUCER_X >= GW )); then
                SAUCER_X=-1 SAUCER_T=$(( 180 + RANDOM % 120 ))
            fi
            check_laser
        fi
    fi
}

tick() {
    local pace fire_wait bolt_pace
    case $STATE in
        hit)
            HIT_T=$(( HIT_T - 1 ))
            if (( HIT_T == 0 )); then
                record_best
                if (( LIVES == 0 )); then
                    STATE=over OVER_AT=$now
                else
                    reset_ship
                    STATE=ready NOTICE='FS4 launch next ship'
                fi
                DIRTY=1
            fi ;;
        play)
            if (( LASER_Y >= 0 )); then
                LASER_T=$(( LASER_T + 1 ))
                if (( LASER_T >= 2 )); then
                    LASER_Y=$(( LASER_Y - 1 )) LASER_T=0 DIRTY=1
                    check_laser
                    [[ $STATE == play ]] || return
                fi
            fi
            pace=$(( MARCH_BASE[MODE] - (ACOLS * AROWS - LEFT) / 2 - (WAVE - 1) ))
            (( pace < 3 )) && pace=3
            MARCH_T=$(( MARCH_T + 1 ))
            if (( MARCH_T >= pace )); then
                MARCH_T=0
                march
                [[ $STATE == play ]] || return
            fi
            bolt_pace=$(( 5 - MODE ))
            BOLT_T=$(( BOLT_T + 1 ))
            if (( BOLT_T >= bolt_pace )); then
                BOLT_T=0
                move_bolts
                [[ $STATE == play ]] || return
            fi
            fire_wait=$(( FIRE_BASE[MODE] - (WAVE - 1) * 2 ))
            (( fire_wait < 14 )) && fire_wait=14
            FIRE_T=$(( FIRE_T + 1 ))
            if (( FIRE_T >= fire_wait )); then
                FIRE_T=$(( RANDOM % 8 ))
                enemy_fire
            fi
            tick_saucer ;;
    esac
}

slide() {
    local x=$(( SHIP_X + $1 ))
    if (( x >= 0 && x < GW )); then
        SHIP_X=$x DIRTY=1
        [[ $STATE == play ]] && check_ship_position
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
                left)  MODE=$(( (MODE + 2) % 3 )); DIRTY=1 NEW_BEST=0 ;;
                right) MODE=$(( (MODE + 1) % 3 )); DIRTY=1 NEW_BEST=0 ;;
                enter|space)
                    if [[ $STATE == title ]] || (( now - OVER_AT >= 450000 )); then start_run; fi ;;
            esac ;;
        ready)
            case $KEY in
                left) slide -1 ;;
                right) slide 1 ;;
                enter|space)
                    STATE=play LAST=$now DIRTY=1
                    [[ $KEY == space ]] && shoot ;;
            esac ;;
        play)
            case $KEY in
                left) slide -1 ;;
                right) slide 1 ;;
                space) shoot ;;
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
    local -a frames=('\/' '<>' '[]' '/\' '><' '{}')
    for i in "${!ALIVE[@]}"; do
        (( ALIVE[i] )) || continue
        x=$(( AX + (i % ACOLS) * ASTEP )) y=$(( AY + i / ACOLS ))
        actors[y*GW+x]=$(( 1 + i / ACOLS ))
    done
    for i in "${!BX[@]}"; do
        idx=$(( BY[i] * GW + BX[i] ))
        [[ -v actors[idx] ]] || actors[idx]=6
    done
    (( SAUCER_X >= 0 )) && actors[SAUCER_X]=9
    (( LASER_Y >= 0 )) && actors[LASER_Y*GW+LASER_X]=5
    local inset=$(( (CELL_W - 2) / 2 ))
    for (( y=0; y<GH; y++ )); do
        line='' fill='' prev=-1
        for (( x=0; x<GW; x++ )); do
            idx=$(( y*GW+x ))
            t=${actors[idx]:-0} glyph='  '
            case $t in
                1|2|3) glyph=${frames[3*FRAME+t-1]} ;;
                5) glyph=$SHOT_G ;;
                6) glyph=$ENEMY_G ;;
                9) glyph='==' ;;
                *)
                    if (( BUNKER[idx] >= 2 )); then t=7 glyph='##'
                    elif (( BUNKER[idx] == 1 )); then t=8 glyph='::'
                    elif (( (x*7 + y*23 + 9) % 41 < 3 )); then glyph=$STAR
                    fi ;;
            esac
            if (( y == SHIP_Y && x == SHIP_X )); then
                t=4 glyph='^^'
                [[ $STATE == hit || $STATE == over ]] && { t=9; glyph='XX'; }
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
            ovl 3 'S P A C E   I N V A D E R S' "$TITLE"
            ovl 4 "FS3 <  ${MODES[MODE]}  > FS5" "$GOLD"
            ovl 6 'Stop the formation before it lands.' "$LABEL"
            ovl 7 'Use bunkers for cover.' "$LABEL"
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
    hud=" SCORE $SCORE | SHIPS $LIVES | WAVE $WAVE | ALIENS $LEFT"
    case $STATE in
        ready) hud="$NOTICE | $hud" ;;
        hit) hud="$NOTICE | $hud" ;;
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

MODE=1 SCORE=0 LIVES=3 WAVE=1 NEW_BEST=0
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
