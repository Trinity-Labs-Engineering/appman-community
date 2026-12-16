#!/usr/bin/env bash
# ============================================================================
#  DASHTEMIS.sh  -  a single Geometry Dash level in the ARTEMIS_SHELL style
#  Run: ./DASHTEMIS.sh  |  Bash 5+, ANSI terminal, at least 50x20
#  Space / Up / W : jump              Enter : start / retry
#  R : restart      P : pause / resume       Q : quit
#
#  FIRST CIRCUIT: one auto-scrolling course. Jump over spikes, onto blocks
#  and across gaps. Timing is fixed at 25 Hz. Best completion is saved.
# ============================================================================

if (( BASH_VERSINFO[0] < 5 )); then
    printf '%s\n' 'DASHTEMIS needs Bash 5 or newer.' >&2
    exit 1
fi
if [[ ! -t 0 || ! -t 1 || ${TERM:-dumb} == dumb ]]; then
    printf '%s\n' 'Run DASHTEMIS in an interactive ANSI terminal.' >&2
    exit 1
fi

if [[ $(locale charmap 2>/dev/null) == UTF-8 ]]; then
    TL='╔' TR='╗' BL='╚' BR='╝' HZ='═' VT='║'
    SPIKE_G='▲ ' STAR=' ·'
else
    TL='+' TR='+' BL='+' BR='+' HZ='-' VT='|'
    SPIKE_G='/\' STAR=' .'
fi

RST=$'\e[0m'
BORDER=$'\e[38;2;241;80;37m'
LABEL=$'\e[1;37m'
DIM=$'\e[36m'
GOOD=$'\e[1;32m'
BAD=$'\e[1;31m'
TITLE=$'\e[1;38;2;162;255;82m'
BAND=$'\e[48;2;25;28;63m'
BG_RGB=('12;20;54' '34;15;57' '16;36;54')
PALETTE=(
    ''                                    # background, set per section
    $'\e[48;2;27;53;120;38;2;65;105;195m' # ground
    $'\e[48;2;31;66;147;38;2;101;151;232m' # beat accents
    $'\e[48;2;29;107;158;38;2;107;235;255m' # platform
    ''                                    # spike, set per section
    $'\e[48;2;163;238;69;38;2;20;58;28m'   # player
    ''                                    # trail, set per section
    $'\e[48;2;43;119;96;38;2;163;255;184m' # finish portal
    $'\e[48;2;205;53;75;38;2;255;237;221m' # crash
)

WORLD=167 FINISH=157 START=4 GH=14 FLOOR_ROW=13
UNIT=1000 SPEED=200
TICK_US=40000                        # 25 Hz, five tiles per second
JUMP_V=440 GRAVITY=28 MAX_FALL=560
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"
score_game=dashtemis
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
BEST=0
if [[ -f $TOPFILE && -r $TOPFILE ]]; then
    IFS= read -r v < "$TOPFILE" || :
    if [[ $v =~ ^[0-9]{1,3}$ ]] && (( 10#$v <= 100 )); then BEST=$((10#$v)); fi
fi

rep() {
    local n=$1 glyph=$2
    (( n < 0 )) && n=0
    printf -v REPLY '%*s' "$n" ''
    REPLY=${REPLY// /$glyph}
}

layout() {
    local size left
    size=$(stty size 2>/dev/null)
    read -r H W <<< "$size"
    [[ $H =~ ^[1-9][0-9]*$ ]] || H=20
    [[ $W =~ ^[1-9][0-9]*$ ]] || W=80
    INNER=$(( W - 2 ))
    SMALL=0
    (( W < 50 || H < 20 )) && { SMALL=1; return; }
    BW=$(( (36 * W + 780) / 1560 ))
    (( BW < 2 )) && BW=2
    (( BW > 5 )) && BW=5
    (( INNER / BW < 24 )) && BW=$(( INNER / 24 ))
    VIEW=$(( INNER / BW ))
    (( VIEW > 48 )) && VIEW=48
    FW=$(( VIEW * BW ))
    left=$(( (INNER - FW) / 2 ))
    rep "$left" ' '; LPAD=$REPLY
    rep "$(( INNER - FW - left ))" ' '; RPAD=$REPLY
    rep "$INNER" "$HZ"; OUT_RULE=$REPLY
    rep "$FW" "$HZ"; FIELD_RULE=$REPLY
    rep "$(( BW - 2 ))" ' '; CELL_PAD=$REPLY
}

platform() {
    local x
    for (( x=$1; x<=$2; x++ )); do BLOCK[x]=$3; done
}

gap() {
    local x
    for (( x=$1; x<=$2; x++ )); do PIT[x]=1; done
}

build_course() {
    local x
    BLOCK=() PIT=() SPIKE=()
    for x in 16 25 26 34 35 36 63 64 82 83 84 99 117 118 130 131 145 146 147; do
        SPIKE[x]=1
    done
    platform 44 47 1
    gap 55 57
    platform 72 76 2
    gap 91 93
    platform 106 108 1
    platform 109 111 2
    gap 122 124
    platform 137 140 1
}

record_best() {
    if (( PROGRESS > BEST )); then
        BEST=$PROGRESS
        { printf '%s\n' "$BEST" > "$TOPFILE"; } 2>/dev/null || :
    fi
}

reset_cube() {
    PX=$(( START * UNIT )) Z=0 VZ=0 GROUNDED=1
    JUMP_BUFFER=0 COYOTE=0 TICK=0 PROGRESS=0 ROT=0
    TAIL1_X=-1 TAIL2_X=-1 TAIL1_Y=0 TAIL2_Y=0
}

start_attempt() {
    finish_score "${PROGRESS:-0}"
    ATTEMPT=$(( ATTEMPT + 1 ))
    reset_cube
    STATE=play DIRTY=1
}

crash() {
    STATE=over DIRTY=1 OVER_AT=$now NOTICE=$1
    record_best
}

step() {
    local x oldcell=$(( PX / UNIT )) oldz=$Z support=0 top
    TICK=$(( TICK + 1 ))
    if (( GROUNDED )); then COYOTE=2
    elif (( COYOTE )); then COYOTE=$(( COYOTE - 1 ))
    fi
    if (( JUMP_BUFFER )); then
        JUMP_BUFFER=$(( JUMP_BUFFER - 1 ))
        if (( GROUNDED || COYOTE )); then
            VZ=$JUMP_V GROUNDED=0 COYOTE=0 JUMP_BUFFER=0 ROT=0
        fi
    fi
    PX=$(( PX + SPEED ))
    PROGRESS=$(( (PX - START * UNIT) * 100 / ((FINISH - START) * UNIT) ))
    x=$(( PX / UNIT ))
    if (( x >= FINISH )); then
        PROGRESS=100 STATE=clear DIRTY=1 OVER_AT=$now
        record_best
        return
    fi
    top=$(( BLOCK[x] * UNIT ))
    if (( PIT[x] )); then support=-3000; else support=$top; fi
    if (( GROUNDED && Z != support )); then GROUNDED=0; fi
    if (( ! GROUNDED )); then
        VZ=$(( VZ - GRAVITY ))
        (( VZ < -MAX_FALL )) && VZ=$(( -MAX_FALL ))
        Z=$(( Z + VZ ))
        if (( VZ <= 0 && oldz >= support && Z <= support )); then
            Z=$support VZ=0 GROUNDED=1 ROT=0
        else
            ROT=$(( ROT + 1 ))
        fi
    fi
    if (( top > 0 && Z < top )); then crash 'HIT A BLOCK'; return; fi
    if (( SPIKE[x] && Z < 750 && PX % UNIT >= 180 && PX % UNIT <= 820 )); then
        crash 'HIT A SPIKE'; return
    fi
    if (( Z < -1150 )); then crash 'MISSED THE GAP'; return; fi
    if (( x != oldcell )); then
        TAIL2_X=$TAIL1_X TAIL2_Y=$TAIL1_Y
        TAIL1_X=$oldcell TAIL1_Y=$(( FLOOR_ROW - 1 - oldz / UNIT ))
    fi
    DIRTY=1
}

handle_key() {
    if [[ $KEY == quit ]]; then
        [[ $STATE != title ]] && record_best
        exit 0
    fi
    (( SMALL )) && return
    case $STATE in
        title|over|clear)
            case $KEY in
                enter|jump|retry)
                    if [[ $STATE == title || $KEY == retry ]] || (( now - OVER_AT >= 400000 )); then
                        start_attempt; LAST=$now
                    fi ;;
            esac ;;
        play)
            case $KEY in
                jump) JUMP_BUFFER=4 ;;
                retry) record_best; start_attempt; LAST=$now ;;
                pause) STATE=pause DIRTY=1 ;;
            esac ;;
        pause)
            case $KEY in
                pause|enter) STATE=play LAST=$now DIRTY=1 ;;
                retry) record_best; start_attempt; LAST=$now ;;
            esac ;;
    esac
}

read_key() {
    local REPLY
    read_game_key 0.02 || return 1
    KEY=''
    case $REPLY in
        up|w|W|' ') KEY=jump ;;
        r|R) KEY=retry ;;
        p|P) KEY=pause ;; q|Q) KEY=quit ;;
        $'\r'|$'\n') KEY=enter ;;
    esac
    [[ -n $KEY ]]
}

center() {
    local width=$1 text=$2 color=$3 left
    text=${text:0:width}
    left=$(( (width - ${#text}) / 2 ))
    rep "$left" ' '; ROW=$REPLY
    colour_controls "$text" "$color"
    ROW+="$color$CONTROL_TEXT$RST"
    rep "$(( width - left - ${#text} ))" ' '; ROW+=$REPLY
}

band() {
    center "$FW" "$2" "$3"
    FIELD[$1]="$BAND${ROW/$RST/}$RST"
}

build_field() {
    local x y vx t prev glyph line cam pct f bg
    local cx=$(( PX / UNIT )) cy=$(( FLOOR_ROW - 1 - Z / UNIT ))
    local -a shapes=('[]' '<>' '][' '><')
    (( cy >= GH )) && cy=$(( GH - 1 ))
    cam=$(( cx - VIEW / 5 ))
    (( cam < 0 )) && cam=0
    (( cam > WORLD-VIEW )) && cam=$(( WORLD-VIEW ))
    bg=${BG_RGB[cx / 55 % 3]}
    printf -v 'PALETTE[0]' '\e[48;2;%sm\e[38;2;104;114;163m' "$bg"
    printf -v 'PALETTE[4]' '\e[48;2;%sm\e[1;38;2;255;124;220m' "$bg"
    printf -v 'PALETTE[6]' '\e[48;2;%sm\e[38;2;121;191;137m' "$bg"
    for (( y=0; y<GH; y++ )); do
        line='' prev=-1
        for (( vx=0; vx<VIEW; vx++ )); do
            x=$(( cam + vx )); t=0 glyph='  '
            if (( (x*11 + y*23 + 7) % 49 < 3 )); then glyph=$STAR; fi
            if (( x == FINISH && y >= 6 && y < FLOOR_ROW )); then
                t=7 glyph='||'
                (( y == 6 || y == 12 )) && glyph='=='
            fi
            if (( (x == TAIL1_X && y == TAIL1_Y) || (x == TAIL2_X && y == TAIL2_Y) )); then
                t=6 glyph='..'
            fi
            if (( y == FLOOR_ROW && ! PIT[x] )); then
                t=1 glyph='::'
                (( (x + TICK / 10) % 8 < 2 )) && t=2
            elif (( y < FLOOR_ROW && y >= FLOOR_ROW - BLOCK[x] )); then
                t=3 glyph='##'
                (( y == FLOOR_ROW - BLOCK[x] )) && glyph='=='
            elif (( y == FLOOR_ROW - 1 && SPIKE[x] )); then
                t=4 glyph=$SPIKE_G
            fi
            if (( y == cy && x == cx )); then
                t=5 glyph=${shapes[ROT/4%4]}
                [[ $STATE == over ]] && { t=8; glyph='XX'; }
            fi
            if (( t != prev )); then line+=${PALETTE[t]}; prev=$t; fi
            line+="$glyph$CELL_PAD"
        done
        FIELD[y]=$line$RST
    done
    case $STATE in
        title)
            band 2 'G E O M E T R Y   D A S H' "$TITLE"
            band 4 'FIRST CIRCUIT' "$LABEL"
            band 6 'ONE LEVEL. ONE BUTTON.' "$LABEL"
            band 8 'FS4 start' "$GOOD"
            band 9 "BEST  $BEST%" "$DIM" ;;
        pause)
            band 5 'P A U S E D' "$TITLE"
            band 7 'FS4 resume   R restart' "$LABEL" ;;
        over)
            band 3 "$NOTICE" "$BAD"
            band 5 "PROGRESS $PROGRESS%   BEST $BEST%" "$LABEL"
            band 7 'FS4 retry' "$GOOD" ;;
        clear)
            band 3 'L E V E L   C O M P L E T E !' "$TITLE"
            band 5 "FIRST CIRCUIT   100%   ATTEMPT $ATTEMPT" "$LABEL"
            band 7 'FS4 play again' "$GOOD" ;;
        *)
            if (( TICK < 43 )); then band 2 "ATTEMPT $ATTEMPT" "$LABEL"; fi
            pct=$(( FW * PROGRESS / 100 ))
            rep "$pct" '='; f=$REPLY
            rep "$(( FW - pct ))" '-'
            FIELD[0]="$BAND$TITLE$f$DIM$REPLY$RST" ;;
    esac
}

draw() {
    DIRTY=0
    if (( SMALL )); then
        colour_controls 'TL quits.'
        printf '\e[0m\e[H\e[2JResize to at least 50x20 to play (%dx%d). %s' "$W" "$H" "$CONTROL_TEXT"
        return
    fi
    local -a FIELD=()
    local y pos f footer caption='G E O M E T R Y   D A S H' out
    build_field
    if [[ $STATE != title ]]; then
        printf -v caption 'FIRST CIRCUIT  |  %3d%%  |  BEST %d%%' "$PROGRESS" "$BEST"
    fi
    case $STATE in
        title) footer='FS4 start   FS1 / FS4 jump   TL quit' ;;
        clear|over) footer='FS4 replay   R retry   TL quit' ;;
        pause) footer='FS4 resume   R restart   TL quit' ;;
        *) footer='FS1 / FS4 jump   P pause   TL quit' ;;
    esac
    out=$'\e[H'"$BORDER$TL$OUT_RULE$TR$RST"
    center "$INNER" "$caption" "$TITLE"
    out+=$'\e[2;1H'"$BORDER$VT$RST$ROW$BORDER$VT$RST"
    for (( y=-1; y<=GH; y++ )); do
        case $y in -1|"$GH") f="$BORDER$FIELD_RULE$RST" ;; *) f=${FIELD[y]} ;; esac
        printf -v pos '\e[%d;1H' "$(( y + 4 ))"
        out+="$pos$BORDER$VT$RST$LPAD$f$RPAD$BORDER$VT$RST"
    done
    center "$INNER" "$footer" "$DIM"
    out+=$'\e[19;1H'"$BORDER$VT$RST$ROW$BORDER$VT$RST"
    out+=$'\e[20;1H'"$BORDER$BL$OUT_RULE$BR$RST"
    printf '%s' "$out"
}

cleanup() {
    finish_score "${PROGRESS:-0}"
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

STATE=title ATTEMPT=0 DIRTY=1 RESIZE=0
build_course
reset_cube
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
    if (( SMALL )) || [[ $STATE != play ]]; then
        LAST=$now
        continue
    fi
    frames=$(( (now - LAST) / TICK_US ))
    if (( frames > 0 )); then
        LAST=$(( LAST + frames * TICK_US ))
        (( frames > 5 )) && frames=5
        for (( frame=0; frame<frames; frame++ )); do
            step
            [[ $STATE == play ]] || break
        done
    elif (( frames < 0 )); then
        LAST=$now
    fi
done
