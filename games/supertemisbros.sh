#!/usr/bin/env bash
# ============================================================================
#  MARIOTEMIS.sh  -  Super Mario Bros. in the ARTEMIS_SHELL terminal style
#  Run: ./MARIOTEMIS.sh  |  Bash 5+, ANSI terminal, at least 50x20
#  Left / Right or A / D : run        Up / W / Space : jump
#  P : pause / resume                 Q : quit       Enter : start / retry
#
#  A title screen and one scrolling World 1-1. Stomp Goombas, hit question
#  blocks from below, and reach the flagpole. The halfway sign is a checkpoint.
# ============================================================================

if (( BASH_VERSINFO[0] < 5 )); then
    printf '%s\n' 'MARIOTEMIS needs Bash 5 or newer.' >&2
    exit 1
fi
if [[ ! -t 0 || ! -t 1 || ${TERM:-dumb} == dumb ]]; then
    printf '%s\n' 'Run MARIOTEMIS in an interactive ANSI terminal.' >&2
    exit 1
fi

if [[ $(locale charmap 2>/dev/null) == UTF-8 ]]; then
    TL='╔' TR='╗' BL='╚' BR='╝' HZ='═' VT='║'
    COIN_G='()' POLE_G='│ ' FLAG_G='◄ '
else
    TL='+' TR='+' BL='+' BR='+' HZ='-' VT='|'
    COIN_G='()' POLE_G='| ' FLAG_G='< '
fi

RST=$'\e[0m'
BORDER=$'\e[38;2;241;80;37m'
LABEL=$'\e[1;37m'
DIM=$'\e[36m'
GOLD=$'\e[1;33m'
GOOD=$'\e[1;32m'
BAD=$'\e[1;31m'
TITLE=$'\e[1;38;2;255;219;80m'
BAND=$'\e[48;2;31;53;112m'
PALETTE=(
    $'\e[48;2;106;175;245;38;2;24;54;102m'  # sky
    $'\e[48;2;237;249;255;38;2;237;249;255m' # cloud
    $'\e[48;2;73;152;125;38;2;104;198;144m'  # hills
    $'\e[48;2;174;82;48;38;2;255;182;114m'   # ground
    $'\e[48;2;193;99;56;38;2;255;193;132m'   # brick
    $'\e[48;2;249;172;39;38;2;114;47;10m'   # question block
    $'\e[48;2;145;99;73;38;2;208;162;122m'  # spent block
    $'\e[48;2;35;152;73;38;2;149;240;116m'  # pipe
    $'\e[48;2;106;175;245;1;38;2;255;231;65m' # coin
    $'\e[48;2;128;66;40;38;2;255;222;166m'  # Goomba
    $'\e[48;2;210;49;42;38;2;255;227;164m'  # Mario / mushroom
    $'\e[48;2;106;175;245;1;38;2;25;105;55m' # flag and sign
    $'\e[48;2;156;74;54;38;2;244;172;126m'  # castle
)

WORLD=159 GH=14 FLAG_X=149 MID_X=80
TICK_US=40000                        # fixed 25 Hz physics
UNIT=1000 RUN_SPEED=284
GRAVITY=37 JUMP_V=-515 MAX_FALL=640
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"
score_game=supertemisbros
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
BEST=0
if [[ -f $TOPFILE && -r $TOPFILE ]]; then
    IFS= read -r v < "$TOPFILE" || :
    [[ $v =~ ^[0-9]{1,9}$ ]] && BEST=$((10#$v))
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
    (( VIEW > 50 )) && VIEW=50
    FW=$(( VIEW * BW ))
    left=$(( (INNER - FW) / 2 ))
    rep "$left" ' '; LPAD=$REPLY
    rep "$(( INNER - FW - left ))" ' '; RPAD=$REPLY
    rep "$INNER" "$HZ"; OUT_RULE=$REPLY
    rep "$FW" "$HZ"; FIELD_RULE=$REPLY
    rep "$(( BW - 2 ))" ' '; CELL_PAD=$REPLY
}

put() {                              # put X Y TILE
    TILE[$(( $2 * WORLD + $1 ))]=$3
}

pipe() {                             # pipe X HEIGHT
    local x=$1 top=$(( 13 - $2 )) y
    for (( y=top; y<13; y++ )); do
        if (( y==top )); then
            put "$x" "$y" p; put "$((x+1))" "$y" p
        else
            put "$x" "$y" P; put "$((x+1))" "$y" P
        fi
    done
}

coin() {
    COIN[$(( $2 * WORLD + $1 ))]=1
}

build_level() {
    local x y h
    TILE=() COIN=() GIFT=()
    for (( x=0; x<WORLD; x++ )); do
        if (( (x>=42 && x<=43) || (x>=65 && x<=67) || (x>=99 && x<=101) || (x>=124 && x<=126) )); then
            continue
        fi
        put "$x" 13 g
    done
    put 11 9 q; put 13 9 b; put 14 9 q; put 15 9 b
    put 16 9 q; put 17 9 b; put 15 5 q
    pipe 25 2; pipe 34 3; pipe 53 2; pipe 89 3; pipe 111 2
    put 47 9 b; put 48 9 m; put 49 9 b
    for x in 59 60 61 62; do put "$x" 9 b; done
    put 60 6 q; put 71 9 q; put 73 9 b; put 74 9 q
    put 75 9 b; put 76 9 q
    for x in 93 94 95 96; do put "$x" 9 b; done
    put 95 6 q
    put 106 9 q; put 107 9 b; put 116 9 m; put 118 9 q
    for x in 132 133 134; do put "$x" 9 b; done
    put 133 6 q
    for (( x=138; x<=144; x++ )); do
        h=$(( x - 137 ))
        (( h>4 )) && h=4
        for (( y=13-h; y<13; y++ )); do put "$x" "$y" b; done
    done
    for x in 19 20 21 39 40 41 44 45 63 64 68 69 97 98 102 103 121 122 123 127 128; do
        coin "$x" 10
    done
    for x in 28 29 30 57 84 85 86 109 114 130 136; do coin "$x" 11; done
    for x in 59 61 62 93 94 96 132 134; do coin "$x" 8; done
}

reset_enemies() {
    local i
    EX=(20 31 49 59 76 85 95 105 117 131 146)
    ELO=(18 28 45 56 70 82 92 103 114 128 145)
    EHI=(23 32 51 63 78 87 97 109 121 136 148)
    ELIVE=() ED=()
    for i in "${!EX[@]}"; do ELIVE[i]=1 ED[i]=-1; done
}

reset_mario() {
    local start=3
    (( CHECKPOINT )) && start=$MID_X
    PX=$(( start * UNIT + UNIT / 2 )) PY=$(( 12 * UNIT + UNIT / 2 ))
    VY=0 FACE=1 RUN_T=0 RUN_D=0 JUMP_T=0 COYOTE=0 GRACE=26
    CLOCK=0 TIME_T=3750 NOTICE_T=0
    reset_enemies
}

start_run() {
    finish_score "${SCORE:-0}"
    SCORE=0 COINS=0 LIVES=3 CHECKPOINT=0
    build_level
    reset_mario
    STATE=play DIRTY=1
}

record_best() {
    if (( SCORE > BEST )); then
        BEST=$SCORE
        { printf '%s\n' "$BEST" > "$TOPFILE"; } 2>/dev/null || :
    fi
}

solid() {
    local x=$1 y=$2
    (( x < 0 || x >= WORLD || y < 0 )) && return 0
    case ${TILE[y*WORLD+x]:-} in g|b|q|m|s|p|P) return 0 ;; esac
    return 1
}

award_coin() {
    COINS=$(( COINS + 1 ))
    SCORE=$(( SCORE + 100 ))
}

bump() {
    local x=$1 y=$2 idx=$(( $2 * WORLD + $1 )) t
    t=${TILE[idx]:-}
    case $t in
        q) TILE[idx]=s; award_coin ;;
        m)
            TILE[idx]=s
            if ! solid "$x" "$(( y - 1 ))"; then
                GIFT[(y-1)*WORLD+x]=1
            else
                LIVES=$(( LIVES + 1 ))
                NOTICE='1-UP! EXTRA LIFE' NOTICE_T=45
            fi ;;
    esac
}

lose_life() {
    LIVES=$(( LIVES - 1 ))
    STATE=hit HIT_T=22 NOTICE=$1 DIRTY=1
}

finish_level() {
    local height=$(( 12 - PY / UNIT ))
    SCORE=$(( SCORE + 500 + height * 100 + (TIME_T / 25) * 10 ))
    STATE=clear DIRTY=1 OVER_AT=$now
    record_best
}

move_mario() {
    local nx ny oldx=$(( PX / UNIT )) oldy=$(( PY / UNIT )) x y push=0
    local grounded=0 before=$VY
    STOMP=0
    if solid "$oldx" "$(( oldy+1 ))" && (( VY >= 0 )); then
        grounded=1 COYOTE=3
    elif (( COYOTE > 0 )); then
        COYOTE=$(( COYOTE - 1 ))
    fi
    if (( JUMP_T > 0 )); then
        JUMP_T=$(( JUMP_T - 1 ))
        if (( COYOTE )); then
            VY=$JUMP_V JUMP_T=0 COYOTE=0 grounded=0
        fi
    fi
    if (( RUN_T > 0 )); then
        push=$(( RUN_D * RUN_SPEED ))
        RUN_T=$(( RUN_T - 1 ))
    fi
    nx=$(( PX + push ))
    (( nx < 0 )) && nx=0
    (( nx >= WORLD*UNIT )) && nx=$(( WORLD*UNIT - 1 ))
    x=$(( nx / UNIT ))
    if (( x != oldx )) && solid "$x" "$oldy"; then
        nx=$(( oldx*UNIT + (push>0 ? UNIT-1 : 0) ))
        x=$oldx
    fi
    PX=$nx
    if (( grounded && VY >= 0 )) && solid "$x" "$((oldy+1))"; then
        VY=0
        return
    fi
    VY=$(( VY + GRAVITY ))
    (( VY > MAX_FALL )) && VY=$MAX_FALL
    if (( VY > 0 )); then STOMP=1; fi
    ny=$(( PY + VY ))
    if (( ny < 0 )); then ny=0 VY=0; fi
    y=$(( ny / UNIT ))
    if (( y != oldy )) && solid "$x" "$y"; then
        if (( VY < 0 )); then
            bump "$x" "$y"
            ny=$(( oldy*UNIT ))
        else
            ny=$(( oldy*UNIT + UNIT-1 ))
        fi
        VY=0
    fi
    PY=$ny
}

check_enemy() {
    local x=$(( PX / UNIT )) y=$(( PY / UNIT )) i
    (( y != 12 )) && return
    for i in "${!EX[@]}"; do
        (( ELIVE[i] && x == EX[i] )) || continue
        if (( STOMP )); then
            ELIVE[i]=0
            SCORE=$(( SCORE + 200 ))
            VY=-340 STOMP=0
        elif (( ! GRACE )); then
            lose_life 'WATCH OUT FOR GOOMBAS'
            return
        fi
    done
}

tick() {
    local x y idx i next
    case $STATE in
        hit)
            HIT_T=$(( HIT_T - 1 ))
            if (( HIT_T == 0 )); then
                record_best
                if (( LIVES == 0 )); then STATE=over OVER_AT=$now
                else reset_mario; STATE=play
                fi
                DIRTY=1
            fi ;;
        play)
            CLOCK=$(( CLOCK + 1 ))
            TIME_T=$(( TIME_T - 1 ))
            DIRTY=1
            if (( TIME_T <= 0 )); then lose_life 'TIME IS UP'; return; fi
            (( GRACE > 0 )) && GRACE=$(( GRACE - 1 ))
            (( NOTICE_T > 0 )) && NOTICE_T=$(( NOTICE_T - 1 ))
            move_mario
            x=$(( PX / UNIT )); y=$(( PY / UNIT ))
            if (( y >= GH )); then lose_life 'WATCH YOUR STEP'; return; fi
            idx=$(( y*WORLD+x ))
            if (( COIN[idx] )); then unset 'COIN[idx]'; award_coin; fi
            if (( GIFT[idx] )); then
                unset 'GIFT[idx]'
                LIVES=$(( LIVES + 1 ))
                SCORE=$(( SCORE + 500 ))
                NOTICE='1-UP! EXTRA LIFE' NOTICE_T=45
            fi
            if (( x >= FLAG_X )); then finish_level; return; fi
            if (( x >= MID_X && ! CHECKPOINT )); then
                CHECKPOINT=1 NOTICE='CHECKPOINT REACHED' NOTICE_T=48
            fi
            check_enemy
            [[ $STATE == play ]] || return
            if (( CLOCK % 8 == 0 )); then
                for i in "${!EX[@]}"; do
                    (( ELIVE[i] )) || continue
                    next=$(( EX[i] + ED[i] ))
                    if (( next<ELO[i] || next>EHI[i] )); then
                        ED[i]=$(( -ED[i] ))
                        next=$(( EX[i] + ED[i] ))
                    fi
                    EX[i]=$next
                done
                STOMP=0; check_enemy
            fi ;;
    esac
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
                enter|jump)
                    if [[ $STATE == title ]] || (( now - OVER_AT >= 500000 )); then
                        start_run
                        LAST=$now
                    fi ;;
            esac ;;
        play)
            case $KEY in
                left) RUN_D=-1 FACE=-1 RUN_T=8 ;;
                right) RUN_D=1 FACE=1 RUN_T=8 ;;
                jump) JUMP_T=4 ;;
                pause) STATE=pause DIRTY=1 ;;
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
        up|w|W|' ') KEY=jump ;;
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
    local x y i idx t prev glyph line cx vx cam h
    local mx=$(( PX / UNIT )) my=$(( PY / UNIT ))
    local -a enemies=()
    cam=$(( mx - VIEW / 3 ))
    (( cam < 0 )) && cam=0
    (( cam > WORLD-VIEW )) && cam=$(( WORLD-VIEW ))
    for i in "${!EX[@]}"; do
        (( ELIVE[i] )) && enemies[EX[i]]=1
    done
    for (( y=0; y<GH; y++ )); do
        line='' prev=-1
        for (( vx=0; vx<VIEW; vx++ )); do
            x=$(( cam + vx )); idx=$(( y*WORLD + x )); t=0 glyph='  '
            cx=$(( x % 23 ))
            if (( (y == 3 && cx >= 4 && cx < 10) || (y == 2 && cx >= 5 && cx < 8) )); then t=1; fi
            cx=$(( x % 31 ))
            h=$(( cx < 17 ? cx-10 : 23-cx ))
            if (( h > 0 && y >= 13 - (h+1)/2 )); then t=2 glyph='..'; fi
            if (( x >= 153 && x <= 157 && y >= 8 && y <= 12 )); then
                if (( y > 8 || x % 2 )); then t=12 glyph='::'; fi
                if (( x == 155 && y >= 11 )); then t=0 glyph='[]'; fi
            fi
            if (( x == FLAG_X && y >= 4 && y <= 12 )); then
                t=11 glyph=$POLE_G
                (( y == 4 )) && glyph=$FLAG_G
            elif (( x == MID_X && y == 11 )); then
                t=11 glyph='>>'
                (( CHECKPOINT )) && glyph='OK'
            fi
            case ${TILE[idx]:-} in
                g) t=3 glyph='##' ;;
                b) t=4 glyph='[]' ;;
                q|m) t=5 glyph='??' ;;
                s) t=6 glyph='[]' ;;
                p) t=7 glyph='==' ;;
                P) t=7 glyph='||' ;;
            esac
            if (( COIN[idx] )); then t=8 glyph=$COIN_G; fi
            if (( GIFT[idx] )); then t=10 glyph='1+'; fi
            if (( y == 12 && enemies[x] )); then t=9 glyph='oo'; fi
            if (( x == mx && y == my )); then
                t=10 glyph='M>'
                (( FACE < 0 )) && glyph='<M'
                if [[ $STATE == hit || $STATE == over ]]; then glyph='XX'; fi
            fi
            if (( t != prev )); then line+=${PALETTE[t]}; prev=$t; fi
            line+="$glyph$CELL_PAD"
        done
        FIELD[y]=$line$RST
    done
    case $STATE in
        title)
            band 2 'S U P E R  M A R I O  B R O S.' "$TITLE"
            band 4 'W O R L D   1 - 1' "$LABEL"
            band 6 'FS4 start' "$GOOD"
            band 8 'FS3 left   FS5 right' "$LABEL"
            band 9 'FS1 / FS4 jump' "$LABEL"
            band 10 "BEST  $BEST" "$TITLE" ;;
        pause)
            band 6 'P A U S E D' "$TITLE"
            band 7 'FS4 resume' "$LABEL" ;;
        clear)
            band 3 'W O R L D   1 - 1   C L E A R !' "$TITLE"
            band 5 "SCORE $SCORE   BEST $BEST" "$LABEL"
            band 6 "COINS $COINS   TIME LEFT $(( (TIME_T+24)/25 ))" "$LABEL"
            band 8 'FS4 play again' "$GOOD" ;;
        over)
            band 3 'G A M E   O V E R' "$BAD"
            band 5 "SCORE $SCORE   BEST $BEST" "$LABEL"
            band 8 'FS4 retry' "$GOOD" ;;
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
    local y pos f footer tint=$DIM caption='S U P E R   M A R I O   B R O S.' out
    build_field
    if [[ $STATE != title ]]; then
        printf -v caption 'SCORE %05d  COINS %02d  LIVES %d  TIME %03d' \
            "$SCORE" "$COINS" "$LIVES" "$(( (TIME_T+24)/25 ))"
    fi
    case $STATE in
        title) footer='WORLD 1-1   FS4 play   TL quit' ;;
        over|clear) footer='FS4 play again   TL quit'; tint=$GOOD ;;
        pause) footer='FS4 resume   TL quit'; tint=$GOLD ;;
        hit) footer=$NOTICE; tint=$BAD ;;
        *)
            if (( NOTICE_T )); then footer=$NOTICE; tint=$GOOD
            else footer='FS3 left FS5 right FS1 / FS4 jump TL quit'
            fi ;;
    esac
    out=$'\e[H'"$BORDER$TL$OUT_RULE$TR$RST"
    center "$INNER" "$caption" "$TITLE"
    out+=$'\e[2;1H'"$BORDER$VT$RST$ROW$BORDER$VT$RST"
    for (( y=-1; y<=GH; y++ )); do
        case $y in
            -1|"$GH") f="$BORDER$FIELD_RULE$RST" ;;
            *) f=${FIELD[y]} ;;
        esac
        printf -v pos '\e[%d;1H' "$(( y + 4 ))"
        out+="$pos$BORDER$VT$RST$LPAD$f$RPAD$BORDER$VT$RST"
    done
    center "$INNER" "$footer" "$tint"
    out+=$'\e[19;1H'"$BORDER$VT$RST$ROW$BORDER$VT$RST"
    out+=$'\e[20;1H'"$BORDER$BL$OUT_RULE$BR$RST"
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

SCORE=0 COINS=0 LIVES=3 CHECKPOINT=0
STATE=title DIRTY=1 RESIZE=0
build_level
reset_mario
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
