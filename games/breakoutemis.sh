#!/usr/bin/env bash
# ============================================================================
#  BREAKOUTTEMIS.sh  -  Breakout in the ARTEMIS_SHELL terminal style
#  Run: ./BREAKOUTTEMIS.sh  |  Bash 5+, ANSI terminal, at least 52x20
#  Left / Right or A / D : paddle      Space : serve
#  P : pause / resume                  Q : quit       Enter : start / retry
#
#  Clear the wall without losing all three balls. Paddle edges send the ball
#  off at a sharper angle. Marked bricks take two hits. The wall changes
#  between waves, and best scores are saved separately for each difficulty.
# ============================================================================

if (( BASH_VERSINFO[0] < 5 )); then
    printf '%s\n' 'BREAKOUTTEMIS needs Bash 5 or newer.' >&2
    exit 1
fi
if [[ ! -t 0 || ! -t 1 || ${TERM:-dumb} == dumb ]]; then
    printf '%s\n' 'Run BREAKOUTTEMIS in an interactive ANSI terminal.' >&2
    exit 1
fi

if [[ $(locale charmap 2>/dev/null) == UTF-8 ]]; then
    BALL_G='● ' STAR=' ·'
else
    BALL_G='o ' STAR=' .'
fi

RST=$'\e[0m'
LABEL=$'\e[1;37m'
GOLD=$'\e[1;33m'
GOOD=$'\e[1;32m'
BAD=$'\e[1;31m'
TITLE=$'\e[1;38;2;255;220;116m'
BAND=$'\e[48;2;29;32;60m'
PALETTE=(
    $'\e[48;2;11;15;37;38;2;86;109;158m'   # court
    $'\e[48;2;194;49;69;38;2;255;200;197m' # upper brick
    $'\e[48;2;191;93;42;38;2;255;215;162m' # orange brick
    $'\e[48;2;111;77;182;38;2;233;220;255m' # violet brick
    $'\e[48;2;28;127;101;38;2;188;255;213m' # green brick
    $'\e[48;2;36;142;174;38;2;182;254;255m' # paddle
    $'\e[48;2;11;15;37;1;38;2;255;248;190m' # ball
    $'\e[48;2;39;29;57;38;2;102;65;126m'  # floor line
    $'\e[48;2;11;15;37;1;38;2;255;94;96m' # lost ball
)

GW=25 GH=14 UNIT=1000
PAD_ROW=13 PAD_Y=13100
TICK_US=40000
COLS=6 ROWS=4
MODES=(EASY NORMAL HARD)
HALVES=(3000 2500 2050)
BASE_SPEED=(370 425 480)
VALUES=(40 30 20 10)
TOPS=(0 0 0)
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
score_game=breakoutemis
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
if [[ -f $TOPFILE && -r $TOPFILE ]]; then
    for i in 0 1 2; do
        IFS= read -r v || [[ -n $v ]] || break
        [[ $v =~ ^[0-9]{1,9}$ ]] && TOPS[i]=$((10#$v))
    done < "$TOPFILE"
fi

CONTROLS=('FS3 left  FS5 right' 'FS4 serve' 'TL quit' 'P pause')
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/playfield.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"

record_best() {
    if (( SCORE > TOPS[MODE] )); then
        TOPS[MODE]=$SCORE NEW_BEST=1
        { printf '%s\n' "${TOPS[@]}" > "$TOPFILE"; } 2>/dev/null || :
    fi
}

park_ball() {
    PAD=$(( GW * UNIT / 2 ))
    BX=$PAD BY=$(( PAD_Y - UNIT ))
    VX=0 VY=0 MOVE_T=0 MOVE_D=0
    SPEED=$(( BASE_SPEED[MODE] + (WAVE - 1) * 18 ))
    (( SPEED > 605 )) && SPEED=605
}

build_wall() {
    local r c x begin i pattern=$(( (WAVE - 1) % 3 ))
    HP=() MAP=() LEFT=0
    PAD_HALF=${HALVES[MODE]}
    for (( r=0; r<ROWS; r++ )); do
        for (( c=0; c<COLS; c++ )); do
            case $pattern in
                1) (( (r+c)%3 == 0 && r != 1 )) && continue ;;
                2) (( (r == 0 || r == 3) && (c == 0 || c == COLS-1) )) && continue ;;
            esac
            i=$(( r*COLS+c ))
            HP[i]=1
            if (( MODE > 0 && r == 0 || MODE == 2 && r == 1 || WAVE >= 2 && r == 0 )); then HP[i]=2; fi
            begin=$(( 1 + c*4 ))
            for (( x=begin; x<begin+3; x++ )); do MAP[(r+2)*GW+x]=$i; done
            LEFT=$(( LEFT + 1 ))
        done
    done
    park_ball
}

start_run() {
    finish_score "${SCORE:-0}"
    SCORE=0 LIVES=3 WAVE=1 NEW_BEST=0
    build_wall
    STATE=ready NOTICE='FS4 serve' DIRTY=1
}

next_wave() {
    SCORE=$(( SCORE + 100 ))
    WAVE=$(( WAVE + 1 ))
    record_best
    build_wall
    STATE=ready NOTICE="WALL CLEARED! FS4 serve WAVE $WAVE" DIRTY=1
}

brick_at() {                         # brick_at fixed-point X Y -> BR (or -1)
    local x=$(( $1 / UNIT )) y=$(( $2 / UNIT )) i
    BR=-1
    (( x >= 0 && x < GW && y >= 2 && y < ROWS+2 )) || return
    i=${MAP[y*GW+x]:--1}
    if (( i >= 0 && HP[i] > 0 )); then BR=$i; fi
}

hit_brick() {
    local i=$1
    HP[i]=$(( HP[i] - 1 ))
    if (( HP[i] == 0 )); then
        SCORE=$(( SCORE + VALUES[i/COLS] ))
        LEFT=$(( LEFT - 1 ))
        if (( LEFT == 0 )); then next_wave; fi
    fi
    DIRTY=1
}

serve() {
    STATE=play BX=$PAD BY=$(( PAD_Y - UNIT ))
    VX=$(( (140 + RANDOM % 80) * (RANDOM % 2 ? 1 : -1) ))
    VY=$(( -SPEED )) DIRTY=1 LAST=$now
}

move_paddle() {
    if (( MOVE_T > 0 )); then
        MOVE_T=$(( MOVE_T - 1 ))
        PAD=$(( PAD + MOVE_D * 590 ))
        (( PAD < PAD_HALF )) && PAD=$PAD_HALF
        (( PAD > GW*UNIT - PAD_HALF - 1 )) && PAD=$(( GW*UNIT - PAD_HALF - 1 ))
        DIRTY=1
    fi
}

miss() {
    LIVES=$(( LIVES - 1 ))
    STATE=hit HIT_T=16 DIRTY=1
    BY=$(( GH*UNIT - 1 ))
}

bounce_from_paddle() {
    local offset=$1 olddir=$(( VX < 0 ? -1 : 1 )) ax
    (( SPEED < 640 )) && SPEED=$(( SPEED + 12 ))
    (( SPEED > 640 )) && SPEED=640
    # Keep the ball moving sideways even when it meets the paddle dead center.
    VX=$(( offset * SPEED * 4 / (5 * PAD_HALF) ))
    if (( VX > -85 && VX < 85 )); then VX=$(( (offset < 0 ? -1 : (offset > 0 ? 1 : olddir)) * 85 )); fi
    ax=$(( VX < 0 ? -VX : VX ))
    VY=$(( -SPEED + ax/4 ))
}

move_ball() {
    local nx=$(( BX + VX )) ny=$(( BY + VY )) limit=$(( GW*UNIT - 1 ))
    local contact offset side=-1 vert=-1 diagonal=-1 chosen=-1
    if (( VY > 0 && BY < PAD_Y && ny >= PAD_Y )); then
        contact=$(( BX + VX * (PAD_Y - BY) / VY ))
        if (( contact < 0 )); then contact=$(( -contact )); fi
        if (( contact > limit )); then contact=$(( 2*limit - contact )); fi
        offset=$(( contact - PAD ))
        if (( offset >= -PAD_HALF && offset <= PAD_HALF )); then
            BX=$contact BY=$(( PAD_Y - 1 ))
            bounce_from_paddle "$offset"
            DIRTY=1
            return
        fi
    fi
    if (( nx < 0 )); then nx=$(( -nx )); VX=$(( -VX ))
    elif (( nx > limit )); then nx=$(( 2*limit - nx )); VX=$(( -VX ))
    fi
    if (( ny < 0 )); then ny=$(( -ny )); VY=$(( -VY )); fi
    if (( ny >= GH*UNIT )); then BX=$nx; miss; return; fi
    if (( nx/UNIT != BX/UNIT )); then brick_at "$nx" "$BY"; side=$BR; fi
    if (( ny/UNIT != BY/UNIT )); then brick_at "$BX" "$ny"; vert=$BR; fi
    if (( side >= 0 )); then nx=$BX VX=$(( -VX )); chosen=$side; fi
    if (( vert >= 0 )); then ny=$BY VY=$(( -VY )); chosen=$vert; fi
    if (( chosen < 0 && nx/UNIT != BX/UNIT && ny/UNIT != BY/UNIT )); then
        brick_at "$nx" "$ny"; diagonal=$BR
        if (( diagonal >= 0 )); then
            nx=$BX ny=$BY VX=$(( -VX )) VY=$(( -VY ))
            chosen=$diagonal
        fi
    fi
    BX=$nx BY=$ny DIRTY=1
    if (( chosen >= 0 )); then hit_brick "$chosen"; fi
}

tick() {
    case $STATE in
        ready)
            move_paddle
            BX=$PAD ;;
        play)
            move_paddle
            move_ball ;;
        hit)
            HIT_T=$(( HIT_T - 1 ))
            if (( HIT_T == 0 )); then
                record_best
                if (( LIVES == 0 )); then STATE=over OVER_AT=$now
                else park_ball; STATE=ready NOTICE='BALL LOST. FS4 serve'
                fi
                DIRTY=1
            fi ;;
    esac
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
                    if [[ $STATE == title ]] || (( now - OVER_AT >= 400000 )); then
                        start_run; LAST=$now
                    fi ;;
            esac ;;
        ready|play)
            case $KEY in
                left) MOVE_D=-1 MOVE_T=6 ;;
                right) MOVE_D=1 MOVE_T=6 ;;
                space|enter) [[ $STATE == ready ]] && serve ;;
                pause) [[ $STATE == play ]] && { STATE=pause; DIRTY=1; } ;;
            esac ;;
        pause)
            case $KEY in pause|enter) STATE=play LAST=$now DIRTY=1 ;; esac ;;
    esac
}

read_key() {
    local REPLY
    read_game_key 0.02 || return 1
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
    local x y i idx t prev glyph fill line mid
    local bx=$(( BX / UNIT )) by=$(( BY / UNIT ))
    local pad_left=$(( (PAD - PAD_HALF) / UNIT )) pad_right=$(( (PAD + PAD_HALF - 1) / UNIT ))
    local inset=$(( (CELL_W - 2) / 2 ))
    for (( y=0; y<GH; y++ )); do
        line='' fill='' prev=-1
        for (( x=0; x<GW; x++ )); do
            idx=$(( y*GW+x )); t=0 glyph='  '
            i=${MAP[idx]:--1}
            if (( y == PAD_ROW )); then
                t=7 glyph='--'
                if (( x >= pad_left && x <= pad_right )); then
                    t=5 glyph='=='
                    if (( x == pad_left )); then glyph='[='
                    elif (( x == pad_right )); then glyph='=]'
                    fi
                fi
            elif (( i >= 0 && HP[i] > 0 )); then
                t=$(( 1 + i/COLS )); mid=$(( x % 4 ))
                case $mid in 1) glyph='[=' ;; 2) glyph='==' ;; 3) glyph='=]' ;; esac
                if (( HP[i] > 1 && mid == 2 )); then glyph='##'; fi
            elif (( (x*13 + y*7 + 3) % 43 < 2 )); then
                glyph=$STAR
            fi
            if (( x == bx && y == by )) && [[ $STATE != over ]]; then
                t=6 glyph=$BALL_G
                [[ $STATE == hit ]] && { t=8; glyph='XX'; }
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
            ovl 2 'B R E A K O U T' "$TITLE"
            ovl 4 "FS3 <  ${MODES[MODE]}  > FS5" "$GOLD"
            ovl 6 'Clear the wall, one brick at a time.' "$LABEL"
            ovl 7 'Paddle edges change the angle.' "$LABEL"
            ovl 8 'FS3 left  FS5 right   FS4 serve' "$LABEL"
            ovl 10 'FS4 start' "$GOOD" ;;
        pause)
            ovl 6 'P A U S E D' "$TITLE"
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
    hud=" SCORE $SCORE | BALLS $LIVES | WAVE $WAVE | BRICKS $LEFT"
    case $STATE in
        ready) hud="$NOTICE | $hud" ;;
        hit) hud="BALL LOST | $hud" ;;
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
build_wall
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
    if (( SMALL )) || [[ $STATE == title || $STATE == over || $STATE == pause ]]; then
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
