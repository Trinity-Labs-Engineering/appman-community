#!/usr/bin/env bash
# ============================================================================
#  PACTEMIS.sh  -  Pac-Man for the terminal, in the ARTEMIS_SHELL style
#  Run: ./PACTEMIS.sh  |  Bash 5+, ANSI terminal, at least 52x20
#  Arrows / WASD : steer      P : pause / resume       Q : quit
#  Left / Right : difficulty on menus                 Enter / Space : start
#
#  Clear the maze of dots. Power pellets let you eat ghosts for a short time.
#  The tunnel on the middle row wraps around. Three lives per game.
#  Best scores are saved separately for EASY, NORMAL, and HARD.
# ============================================================================

if (( BASH_VERSINFO[0] < 5 )); then
    printf '%s\n' 'PACTEMIS needs Bash 5 or newer.' >&2
    exit 1
fi
if [[ ! -t 0 || ! -t 1 || ${TERM:-dumb} == dumb ]]; then
    printf '%s\n' 'Run PACTEMIS in an interactive ANSI terminal.' >&2
    exit 1
fi

if [[ $(locale charmap 2>/dev/null) == UTF-8 ]]; then
    DOT='·' POWER_DOT='●'
    MOUTH=('ᗧ' 'v' 'ᗤ' '^') CLOSED='●' GHOST='••'
else
    DOT='.' POWER_DOT='o'
    MOUTH=('C' '^' ')' 'v') CLOSED='O' GHOST='oo'
fi

RST=$'\e[0m'
LABEL=$'\e[1;37m'
DIM=$'\e[36m'
GOLD=$'\e[1;33m'
GOOD=$'\e[1;32m'
BAD=$'\e[1;31m'
TITLE=$'\e[1;38;2;255;224;72m'
BAND=$'\e[48;2;16;24;54m'
PALETTE=(
    $'\e[48;2;7;10;25;38;2;255;199;151m'    # floor and pellets
    $'\e[48;2;26;49;161;38;2;72;105;242m'  # wall
    $'\e[48;2;255;211;51;38;2;38;25;12m'   # Pac-Man
    $'\e[48;2;236;55;65;38;2;29;12;20m'    # red ghost
    $'\e[48;2;244;137;190;38;2;52;17;49m'  # pink ghost
    $'\e[48;2;59;218;233;38;2;13;46;57m'   # cyan ghost
    $'\e[48;2;251;150;52;38;2;65;29;14m'   # orange ghost
    $'\e[48;2;49;81;220;38;2;245;249;255m' # powered ghost
    $'\e[48;2;222;230;255;38;2;34;56;175m' # powered ghost about to revert
    $'\e[48;2;157;73;20;38;2;255;229;167m' # collision
)

GW=25 GH=14 TUNNEL=6
START_X=12 START_Y=12
TICK_US=50000                        # 20 Hz game clock
MODES=(EASY NORMAL HARD)
GHOST_PACE=(7 6 5)
POWER_LENGTH=(160 130 105)
DX=(1 0 -1 0) DY=(0 1 0 -1)
SPAWN_X=(10 11 13 14)
SPAWN_Y=6
MAZE_LEFT=(
    '############'
    '#o....#.....'
    '#.##..#.###.'
    '#...........'
    '#.##.#.###.#'
    '#....#......'
    '...#...##...'
    '##.#.#......'
    '#....#.###.#'
    '#.##.......#'
    '#....#.###..'
    '#.##.#......'
    '#o..........'
    '############'
)
MAZE_CENTER=('#' '.' '#' '.' '.' '.' ' ' '.' '.' '.' '.' '.' ' ' '#')
GRID=() GX=() GY=() GD=() GSLEEP=() TOPS=(0 0 0)
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
score_game=pactemis
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
if [[ -f $TOPFILE && -r $TOPFILE ]]; then
    for i in 0 1 2; do
        IFS= read -r v || [[ -n $v ]] || break
        [[ $v =~ ^[0-9]{1,9}$ ]] && TOPS[i]=$((10#$v))
    done < "$TOPFILE"
fi

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/playfield.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"

reset_maze() {
    local y x row half cell i
    DOTS_LEFT=0
    for (( y=0; y<GH; y++ )); do
        half=${MAZE_LEFT[y]}
        row="$half${MAZE_CENTER[y]}"
        for (( x=11; x>=0; x-- )); do row+=${half:x:1}; done
        for (( x=0; x<GW; x++ )); do
            cell=${row:x:1}
            if (( y == SPAWN_Y )); then
                for i in "${SPAWN_X[@]}"; do
                    if (( x == i )); then cell=' '; break; fi
                done
            fi
            GRID[y*GW+x]=$cell
            [[ $cell == . || $cell == o ]] && DOTS_LEFT=$(( DOTS_LEFT + 1 ))
        done
    done
}

reset_positions() {
    local i
    PX=$START_X PY=$START_Y PD=2 WANT=-1 MOVING=0
    POWER=0 COMBO=0 PCLOCK=0 GCLOCK=0 PHASE=0
    for i in 0 1 2 3; do
        GX[i]=${SPAWN_X[i]} GY[i]=$SPAWN_Y GD[i]=$(( i < 2 ? 2 : 0 ))
        GSLEEP[i]=$(( 12 + 8 * i ))
    done
}

record_best() {
    if (( SCORE > TOPS[MODE] )); then
        TOPS[MODE]=$SCORE
        NEW_BEST=1
        { printf '%s\n' "${TOPS[@]}" > "$TOPFILE"; } 2>/dev/null || :
    fi
}

start_run() {
    finish_score "${SCORE:-0}"
    SCORE=0 LIVES=3 LEVEL=1 NEW_BEST=0
    reset_maze
    reset_positions
    STATE=ready NOTICE='FS1 / FS2 / FS3 / FS5 to move   TL quit' DIRTY=1
}

next_level() {
    SCORE=$(( SCORE + 500 ))
    LEVEL=$(( LEVEL + 1 ))
    record_best
    reset_maze
    reset_positions
    STATE=ready NOTICE="MAZE CLEARED! LEVEL $LEVEL" DIRTY=1
}

step_to() {                          # step_to X Y DIRECTION -> NX NY
    local x=$1 y=$2 d=$3
    NX=$(( x + DX[d] )) NY=$(( y + DY[d] ))
    if (( y == TUNNEL && NY == TUNNEL )); then
        NX=$(( (NX + GW) % GW ))
    fi
    (( NX >= 0 && NX < GW && NY >= 0 && NY < GH )) && [[ ${GRID[NY*GW+NX]} != '#' ]]
}

collide() {
    local i=$1
    (( GX[i] == PX && GY[i] == PY && GSLEEP[i] == 0 )) || return 0
    if (( POWER )); then
        SCORE=$(( SCORE + (200 << COMBO) ))
        (( COMBO < 3 )) && COMBO=$(( COMBO + 1 ))
        GX[i]=${SPAWN_X[i]} GY[i]=$SPAWN_Y GSLEEP[i]=38
    else
        LIVES=$(( LIVES - 1 ))
        STATE=hit HIT_T=15
    fi
    DIRTY=1
}

check_ghosts() {
    local i
    for i in 0 1 2 3; do
        collide "$i"
        [[ $STATE == play ]] || break
    done
}

move_pac() {
    local idx i
    if (( WANT >= 0 )) && step_to "$PX" "$PY" "$WANT"; then
        PD=$WANT WANT=-1
    elif (( ! MOVING )) || ! step_to "$PX" "$PY" "$PD"; then
        return
    fi
    PX=$NX PY=$NY MOVING=1 DIRTY=1
    idx=$(( PY * GW + PX ))
    case ${GRID[idx]} in
        .) SCORE=$(( SCORE + 10 )) ;;
        o)
            SCORE=$(( SCORE + 50 ))
            POWER=${POWER_LENGTH[MODE]} COMBO=0
            for i in 0 1 2 3; do GD[i]=$(( (GD[i] + 2) % 4 )); done
            ;;
        *) idx=-1 ;;
    esac
    if (( idx >= 0 )); then
        GRID[idx]=' '
        DOTS_LEFT=$(( DOTS_LEFT - 1 ))
    fi
}

move_ghost() {
    local i=$1 d tx=$PX ty=$PY ax ay dist cost choice=-1 best=9999 rev gdist
    local -a valid=()
    (( GSLEEP[i] > 0 )) && return
    rev=$(( (GD[i] + 2) % 4 ))
    if (( PHASE % 420 < 90 )); then
        tx=$(( i % 2 ? GW - 2 : 1 ))
        ty=$(( i < 2 ? 1 : GH - 2 ))
    else
        case $i in
            1) tx=$(( PX + 3 * DX[PD] )); ty=$(( PY + 3 * DY[PD] )) ;;
            2) tx=$(( 2 * (PX + DX[PD]) - GX[0] ))
               ty=$(( 2 * (PY + DY[PD]) - GY[0] )) ;;
            3) ax=$(( PX - GX[i] )); ay=$(( PY - GY[i] )); gdist=$(( ax*ax + ay*ay ))
               if (( gdist < 25 )); then tx=$(( GW - 2 )); ty=$(( GH - 2 )); fi ;;
        esac
    fi
    for d in 0 1 2 3; do
        (( d == rev )) && continue
        step_to "${GX[i]}" "${GY[i]}" "$d" || continue
        valid+=("$d")
        ax=$(( NX - tx )); ay=$(( NY - ty ))
        dist=$(( ax*ax + ay*ay ))
        if (( GY[i] == TUNNEL && ty == TUNNEL )); then
            (( ax < 0 )) && ax=$(( -ax ))
            (( ax > GW / 2 )) && ax=$(( GW - ax ))
            dist=$(( ax*ax ))
        fi
        cost=$(( 4 * dist + RANDOM % 4 ))
        if (( cost < best )); then best=$cost choice=$d; fi
    done
    if (( ${#valid[@]} == 0 )); then choice=$rev
    elif (( POWER || RANDOM % 11 == 0 )); then choice=${valid[RANDOM % ${#valid[@]}]}
    fi
    if step_to "${GX[i]}" "${GY[i]}" "$choice"; then
        GX[i]=$NX GY[i]=$NY GD[i]=$choice
        DIRTY=1
    fi
}

tick() {
    local i pace
    case $STATE in
        hit)
            HIT_T=$(( HIT_T - 1 ))
            if (( HIT_T == 0 )); then
                record_best
                if (( LIVES == 0 )); then
                    STATE=over OVER_AT=$now
                elif (( DOTS_LEFT == 0 )); then
                    next_level
                else
                    reset_positions
                    STATE=ready NOTICE='FS1 / FS2 / FS3 / FS5 to move   TL quit'
                fi
                DIRTY=1
            fi ;;
        play)
            PHASE=$(( PHASE + 1 ))
            if (( POWER > 0 )); then
                POWER=$(( POWER - 1 ))
                (( POWER == 0 || POWER < 28 || POWER % 20 == 0 )) && DIRTY=1
            fi
            for i in 0 1 2 3; do
                if (( GSLEEP[i] > 0 )); then
                    GSLEEP[i]=$(( GSLEEP[i] - 1 ))
                    if (( GSLEEP[i] == 0 )); then
                        if (( GX[i] == PX && GY[i] == PY )); then GSLEEP[i]=1; fi
                        DIRTY=1
                    fi
                fi
            done
            PCLOCK=$(( PCLOCK + 1 ))
            if (( PCLOCK >= 3 )); then
                PCLOCK=0
                move_pac
                check_ghosts
                [[ $STATE == play ]] || return
                if (( DOTS_LEFT == 0 )); then next_level; return; fi
            fi
            pace=$(( GHOST_PACE[MODE] - (LEVEL - 1) / 2 ))
            (( pace < 3 )) && pace=3
            (( POWER > 0 )) && pace=$(( pace + 3 ))
            GCLOCK=$(( GCLOCK + 1 ))
            if (( GCLOCK >= pace )); then
                GCLOCK=0
                for i in 0 1 2 3; do
                    move_ghost "$i"
                    collide "$i"
                    [[ $STATE == play ]] || break
                done
            fi ;;
    esac
}

handle_key() {
    local direction=-1
    if [[ $KEY == quit ]]; then
        [[ $STATE != title && $STATE != over ]] && record_best
        exit 0
    fi
    (( SMALL )) && return
    case $KEY in right) direction=0 ;; down) direction=1 ;; left) direction=2 ;; up) direction=3 ;; esac
    case $STATE in
        title|over)
            case $KEY in
                left)  MODE=$(( (MODE + 2) % 3 )); DIRTY=1 NEW_BEST=0 ;;
                right) MODE=$(( (MODE + 1) % 3 )); DIRTY=1 NEW_BEST=0 ;;
                start|up)
                    if [[ $STATE == title ]] || (( now - OVER_AT >= 400000 )); then start_run; fi ;;
            esac ;;
        ready)
            if (( direction >= 0 )) && step_to "$PX" "$PY" "$direction"; then
                WANT=$direction PCLOCK=2 STATE=play LAST=$now DIRTY=1
            fi ;;
        play)
            if [[ $KEY == pause ]]; then STATE=pause DIRTY=1
            elif (( direction >= 0 )); then WANT=$direction
            fi ;;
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

# Overlay text on the maze. Menu row numbers are relative to its midpoint.
banner() {
    local row=$1 text=" $2 " color=$3 pos
    text=${text:0:W}
    printf -v pos '\e[%d;%dH' "$row" "$(( (W - ${#text}) / 2 + 1 ))"
    colour_controls "$text" "$color$BAND"
    out+="$pos$color$BAND$CONTROL_TEXT$RST"
}

band() {
    banner "$(( H / 2 + $1 - 6 ))" "$2" "$3"
}

build_field() {
    local x y i idx t prev glyph left line backdrop
    local -a actors=()
    for i in 0 1 2 3; do
        if (( GSLEEP[i] == 0 )) || [[ $STATE == ready || $STATE == title ]]; then
            actors[GY[i]*GW+GX[i]]=$(( 3 + i ))
        fi
    done
    for (( y=0; y<GH; y++ )); do
        line='' backdrop='' prev=-1
        for (( x=0; x<GW; x++ )); do
            idx=$(( y*GW + x ))
            t=0 glyph=''
            case ${GRID[idx]} in
                '#') t=1 ;;
                .) glyph=$DOT ;;
                o) glyph=$POWER_DOT ;;
            esac
            if (( t != prev )); then
                backdrop+=${PALETTE[t]}
                line+=${PALETTE[t]}
                prev=$t
            fi
            backdrop+=$CELL_BLANK
            if [[ -n ${actors[idx]} ]]; then
                t=${actors[idx]} glyph=$GHOST
                if (( POWER )); then
                    t=7
                    (( POWER < 28 && POWER % 8 < 4 )) && t=8
                fi
            fi
            if (( x == PX && y == PY )); then
                t=2 glyph=${MOUTH[PD]}
                (( PHASE % 6 < 3 )) && glyph=$CLOSED
                [[ $STATE == hit || $STATE == over ]] && { t=9; glyph='XX'; }
            fi
            left=$(( (CELL_W - ${#glyph}) / 2 ))
            line+=${CELL_BLANK:0:left}
            (( t != prev )) && line+=${PALETTE[t]}
            line+=$glyph
            (( t != prev )) && line+=${PALETTE[prev]}
            line+=${CELL_BLANK:left+${#glyph}}
        done
        field_row "$y" "$line" "$backdrop"
    done
    out+=$RST
    case $STATE in
        title)
            band 3 'P A C - M A N' "$TITLE"
            band 4 "FS3 <  ${MODES[MODE]}  > FS5" "$GOLD"
            band 6 'Eat the dots. Dodge the ghosts.' "$LABEL"
            band 7 'Power pellets turn the tables.' "$LABEL"
            band 9 'FS4 start' "$GOOD" ;;
        pause)
            band 6 'P A U S E D' "$GOLD"
            band 7 'FS4 resume' "$LABEL" ;;
        over)
            band 3 'G A M E   O V E R' "$BAD"
            band 4 "SCORE $SCORE   BEST ${TOPS[MODE]}" "$LABEL"
            band 5 "FS3 <  ${MODES[MODE]}  > FS5" "$GOLD"
            (( NEW_BEST )) && band 6 'NEW BEST!' "$GOOD"
            band 8 'FS4 retry' "$GOOD" ;;
    esac
}

draw() {
    DIRTY=0
    if (( SMALL )); then
        colour_controls 'TL quits.'
        printf '\e[0m\e[H\e[2JResize to at least 52x20 to play (%dx%d). %s' "$W" "$H" "$CONTROL_TEXT"
        return
    fi
    local footer tint=$DIM out='' caption
    printf -v out '\e[H\e[2K\e[%d;1H\e[2K' "$H"
    build_field
    printf -v caption 'SCORE %d | LIVES %d | LV %d | DOTS %d' "$SCORE" "$LIVES" "$LEVEL" "$DOTS_LEFT"
    if (( W >= ${#caption} + 30 )); then
        caption+=" | ${MODES[MODE]} | BEST ${TOPS[MODE]}"
    fi
    banner 1 "$caption" "$TITLE"
    case $STATE in
        title|over) footer='FS3 / FS5 mode   FS4 play   TL quit' ;;
        ready) footer=$NOTICE; tint=$GOOD ;;
        pause) footer='FS4 resume   TL quit'; tint=$GOLD ;;
        hit) footer='CAUGHT BY A GHOST'; tint=$BAD ;;
        *)
            if (( POWER )); then footer="POWER PLAY: $(( (POWER + 19) / 20 ))s"; tint=$GOOD
            else footer='FS1 up FS2 down FS3 left FS5 right   TL quit'
            fi ;;
    esac
    banner "$H" "$footer" "$tint"
    printf '%s' "$out"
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

MODE=1 SCORE=0 LIVES=3 LEVEL=1 NEW_BEST=0
STATE=title DIRTY=1 RESIZE=0
reset_maze
reset_positions
layout 0 52
now=${EPOCHREALTIME/[.,]/}
LAST=$now
while :; do
    if (( RESIZE )); then
        RESIZE=0
        layout 0 52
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
