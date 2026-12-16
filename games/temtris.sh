#!/usr/bin/env bash
# ============================================================================
#  TARTIS.sh  -  NES Tetris, rotated 90 degrees, for the terminal
#  Screen : sized like ARTEMIS_SHELL (1560x720, 20 terminal lines, full width
#           double-line frame). Block width is derived from the terminal's
#           column count so that every block looks square on that screen.
#  Input  : arrow keys only (plus P / Space = pause, Q = quit)
#
#  The playfield is the classic 10x20 well turned on its side: pieces spawn on
#  the LEFT and fall to the RIGHT. Controls (true Tetris direction in quotes):
#
#     UP     move the piece 'right'
#     DOWN   move the piece 'left'
#     LEFT   rotate the piece to its next orientation   (NES: A button)
#     RIGHT  accelerate the piece                       (NES: soft drop)
#
#  Faithful NES (NTSC, A-TYPE) rules: Nintendo Rotation System with no wall
#  kicks, 2/4-state rotations, NES piece shapes, the NES re-roll randomiser,
#  the 60 Hz gravity table, entry delay (ARE) by lock height, line-clear
#  animation from the centre outwards, screen flash on a Tetris, 1 point per
#  soft-dropped row, 40/100/300/1200 x (level+1), level-up thresholds that
#  depend on the starting level, and the ten NES level colour palettes.
# ============================================================================

[[ -t 0 && -t 1 ]] || { echo "TARTIS must be run from an interactive terminal." >&2; exit 1; }
(( BASH_VERSINFO[0] >= 5 )) || { echo "TARTIS needs bash 5 or newer." >&2; exit 1; }

# ---------------------------------------------------------------- glyphs ----
if [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then
    TL='╔' TR='╗' BL='╚' BR='╝' HZ='═' VT='║' ML='╠' MR='╣'
    G_RHALF='▐' G_LHALF='▌' G_FULL='█' G_TOP='▀'
else
    TL='+' TR='+' BL='+' BR='+' HZ='-' VT='|' ML='+' MR='+'
    G_RHALF='[' G_LHALF=']' G_FULL='=' G_TOP='"'
fi

# ---------------------------------------------------------------- colours ---
RST=$'\e[0m'
C_BORDER=$'\e[38;2;241;80;37m'
C_LABEL=$'\e[1;37m'
C_DIM=$'\e[0;36m'
C_NUM=$'\e[1;33m'
C_BAD=$'\e[1;31m'
C_GOOD=$'\e[1;32m'
C_WARN=$'\e[1;33m'
TITLE_C=''
_i=0
for _l in T A R T I S; do
    _c=("241;80;37" "255;104;31" "255;150;31" "255;47;31" "230;57;70" "241;80;37")
    TITLE_C+=$'\e[1;38;2;'"${_c[_i]}"'m'"$_l"
    (( _i < 5 )) && TITLE_C+=' '
    (( _i++ ))
done
unset _i _l _c

# NES level palettes (levels repeat every 10): colour A and colour B as r;g;b
WHITE='252;252;252'
PAL_A=('76;154;236' '116;196;0'  '228;84;236' '76;208;32'  '56;204;108'
       '120;124;236' '84;84;84'  '92;0;48'    '152;34;32'  '212;136;32')
PAL_B=('48;50;236'  '8;124;0'    '136;20;176' '48;50;236'  '160;20;100'
       '56;204;108' '152;34;32'  '92;30;228'  '48;50;236'  '152;34;32')

# ---------------------------------------------------------------- tables ----
# NES gravity: frames per row at 60 Hz, by level (29+ = 1).
GRAV=(48 43 38 33 28 23 18 13 8 6 5 5 5 4 4 4 3 3 3 2 2 2 2 2 2 2 2 2 2 1)
LINE_PTS=(0 40 100 300 1200)
FRAME_US=16639                      # one NTSC NES frame (60.0988 Hz)
POLL=0.016

# Piece types use NES order: 1=T 2=J 3=Z 4=O 5=S 6=L 7=I.
# Cells are "row col" pairs inside a 3x3 (4x4 for I) box, spawn orientation.
declare -a SHAPE NSTATE BOX
init_shapes() {
    local -a spawn=("" "1 0 1 1 1 2 2 1" "1 0 1 1 1 2 2 2" "1 0 1 1 2 1 2 2"
                    "1 1 1 2 2 1 2 2" "1 1 1 2 2 0 2 1" "1 0 1 1 1 2 2 0"
                    "1 0 1 1 1 2 1 3")
    NSTATE=(0 4 4 2 1 2 4 2)
    BOX=(0 3 3 3 3 3 3 4)
    local t s b cells new r c
    for t in 1 2 3 4 5 6 7; do
        cells=${spawn[t]}; b=${BOX[t]}
        for (( s = 0; s < NSTATE[t]; s++ )); do
            SHAPE[t*4+s]=$cells
            set -- $cells; new=''
            while (( $# )); do
                r=$1; c=$2; shift 2
                new+="$c $(( b - 1 - r )) "        # rotate clockwise
            done
            cells=${new% }
        done
    done
}

# ---------------------------------------------------------------- helpers ---
rep() {                             # rep COUNT STRING  ->  $REPLY
    local n=$1 s=$2 out
    if (( n <= 0 )); then REPLY=''; return; fi
    printf -v out '%*s' "$n" ''
    REPLY=${out// /$s}
}

layout() {
    W=$(tput cols 2>/dev/null || echo 80)
    H=$(tput lines 2>/dev/null || echo 20)
    INNER=$(( W - 2 ))
    # A cell on the 1560x720 / 20-line screen is 36px tall and 1560/W px wide.
    BW=$(( (36 * W + 780) / 1560 ))
    (( BW < 2 )) && BW=2
    (( BW > 5 )) && BW=5
    while (( 20 * BW + 2 + 3 + 30 > INNER && BW > 2 )); do (( BW-- )); done
    FW=$(( 20 * BW ))
    TOTAL=$(( FW + 2 + 3 + 30 ))
    MINW=$(( 20 * 2 + 2 + 3 + 30 + 2 ))
    TOO_SMALL=0
    (( INNER < TOTAL || H < 20 )) && TOO_SMALL=1
    local lp=$(( (INNER - TOTAL) / 2 ))
    (( lp < 0 )) && lp=0
    rep $lp ' ';            LPAD=$REPLY
    rep $(( INNER - TOTAL - lp )) ' '; RPAD=$REPLY
    rep "$INNER" "$HZ";     HR=$REPLY
    rep "$FW" "$HZ";        FHR=$REPLY
    rep 28 "$HZ";           PHR=$REPLY
    rep 11 "$HZ";           H11=$REPLY
    rep "$FW" ' ';          BLANKROW=$REPLY
    rep 28 ' ';             BLANKP=$REPLY
}

build_palette() {                   # build_palette LEVEL
    local lv=$(( $1 % 10 )) a b t
    a=${PAL_A[lv]}; b=${PAL_B[lv]}
    rep $(( BW - 2 )) "$G_FULL"; GW="${G_RHALF}${REPLY}${G_LHALF}"
    rep $(( BW - 1 )) ' ';       GC="${G_TOP}${REPLY}"
    rep "$BW" ' ';               GE=$REPLY
    for t in 1 4 7; do      # T O I : white block, coloured centre
        printf -v "CELLC[$t]" '\e[48;2;%sm\e[38;2;%sm' "$WHITE" "$a"; CELLG[t]=$GW
    done
    for t in 2 5; do        # J S : colour A
        printf -v "CELLC[$t]" '\e[48;2;%sm\e[38;2;%sm' "$a" "$WHITE"; CELLG[t]=$GC
    done
    for t in 3 6; do        # Z L : colour B
        printf -v "CELLC[$t]" '\e[48;2;%sm\e[38;2;%sm' "$b" "$WHITE"; CELLG[t]=$GC
    done
    CELLC[0]=$RST; CELLG[0]=$GE
}

# ---------------------------------------------------------------- pieces ----
collides() {                        # collides TYPE STATE ROW COL  (0 = blocked)
    local t=$1 s=$2 pr=$3 pc=$4 r c
    set -- ${SHAPE[t*4+s]}
    while (( $# )); do
        r=$(( pr + $1 )); c=$(( pc + $2 )); shift 2
        (( c < 0 || c > 9 || r > 19 )) && return 0
        (( r >= 0 && BOARD[r*10+c] )) && return 0
    done
    return 1
}

pick_next() {                       # NES randomiser: one re-roll on 7 / repeat
    local r=$(( RANDOM % 8 ))
    (( r == 7 || r + 1 == PT )) && r=$(( RANDOM % 7 ))
    NEXT=$(( r + 1 ))
}

build_next() {
    local t=$NEXT b i x y k r c tt prev s w h top yy left right
    local minx=9 maxx=-1 miny=9 maxy=-1
    local -a gx=() gy=()
    if (( t == 0 )); then
        NEXTL=("$BLANKP" "$BLANKP" "$BLANKP" "$BLANKP"); return
    fi
    b=${BOX[t]}
    set -- ${SHAPE[t*4]}
    while (( $# )); do
        r=$1; c=$2; shift 2
        x=$r; y=$(( b - 1 - c ))
        gx+=("$x"); gy+=("$y")
        (( x < minx )) && minx=$x; (( x > maxx )) && maxx=$x
        (( y < miny )) && miny=$y; (( y > maxy )) && maxy=$y
    done
    w=$(( maxx - minx + 1 )); h=$(( maxy - miny + 1 ))
    top=$(( (4 - h) / 2 ))
    left=$(( (28 - BW * w) / 2 )); right=$(( 28 - BW * w - left ))
    NEXTL=()
    for (( i = 0; i < 4; i++ )); do
        yy=$(( miny + i - top ))
        s=''; prev=-1
        for (( x = minx; x <= maxx; x++ )); do
            tt=0
            for k in "${!gx[@]}"; do
                (( gx[k] == x && gy[k] == yy )) && tt=$t
            done
            (( tt != prev )) && { s+=${CELLC[tt]}; prev=$tt; }
            s+=${CELLG[tt]}
        done
        rep $left ' '; NEXTL[i]="${REPLY}${s}${RST}"
        rep $right ' '; NEXTL[i]+=$REPLY
    done
}

spawn_piece() {
    PT=$NEXT; pick_next; build_next
    PS=0; PR=-1; PC=3; FALL=0; SOFT=0
    if collides "$PT" "$PS" "$PR" "$PC"; then
        game_over
    else
        STATE=play
    fi
    DIRTY=1
}

game_over() {
    STATE=over
    if (( SCORE > TOP )); then
        TOP=$SCORE
        printf '%s\n' "$TOP" > "$TOPFILE" 2>/dev/null
    fi
}

lock_piece() {
    local r c maxr=-1 full
    set -- ${SHAPE[PT*4+PS]}
    while (( $# )); do
        r=$(( PR + $1 )); c=$(( PC + $2 )); shift 2
        (( r >= 0 )) && BOARD[r*10+c]=$PT
        (( r > maxr )) && maxr=$r
    done
    SCORE=$(( SCORE + SOFT )); (( SCORE > 999999 )) && SCORE=999999
    CLEAR_ROWS=()
    for (( r = 0; r < 20; r++ )); do
        ISCLR[r]=0; full=1
        for (( c = 0; c < 10; c++ )); do
            (( BOARD[r*10+c] )) || { full=0; break; }
        done
        if (( full )); then ISCLR[r]=1; CLEAR_ROWS+=("$r"); fi
    done
    ARE=$(( 10 + 2 * ((19 - maxr + 2) / 4) ))     # entry delay grows with height
    (( now - LAST_RIGHT < 200000 )) && LOCKOUT=1  # a still-held key must not drag the next piece
    if (( ${#CLEAR_ROWS[@]} )); then
        STATE=clear; CLEARING=1; ANIM=0; CLR_STEP=0
    else
        STATE=are; TIMER=0
    fi
    DIRTY=1
}

collapse() {
    local -a nb=()
    local r c w=19
    for (( r = 0; r < 200; r++ )); do nb[r]=0; done
    for (( r = 19; r >= 0; r-- )); do
        (( ISCLR[r] )) && continue
        for (( c = 0; c < 10; c++ )); do nb[w*10+c]=${BOARD[r*10+c]}; done
        (( w-- ))
    done
    BOARD=("${nb[@]}")
    for (( r = 0; r < 20; r++ )); do ISCLR[r]=0; done
}

finish_clear() {
    local n=${#CLEAR_ROWS[@]}
    collapse
    SCORE=$(( SCORE + LINE_PTS[n] * (LEVEL + 1) )); (( SCORE > 999999 )) && SCORE=999999
    LINECNT=$(( LINECNT + n ))
    (( n == 4 )) && TETRISES=$(( TETRISES + 1 ))
    CLEARING=0; FLASH=0
    if (( LINECNT >= NEXT_LVL_AT )); then
        LEVEL=$(( LEVEL + 1 )); NEXT_LVL_AT=$(( NEXT_LVL_AT + 10 ))
        build_palette "$LEVEL"; build_next
    fi
    STATE=are; TIMER=0; DIRTY=1
}

new_game() {
    finish_score "${SCORE:-0}"
    local i a b
    BOARD=(); ISCLR=()
    for (( i = 0; i < 200; i++ )); do BOARD[i]=0; done
    for (( i = 0; i < 20; i++ )); do ISCLR[i]=0; done
    SCORE=0; LINECNT=0; TETRISES=0; CLEARING=0; FLASH=0; LOCKOUT=0
    LEVEL=$START_LVL
    a=$(( START_LVL * 10 + 10 )); b=$(( START_LVL * 10 - 50 ))
    (( b < 100 )) && b=100
    NEXT_LVL_AT=$(( a < b ? a : b ))
    build_palette "$LEVEL"
    PT=0; NEXT=0; pick_next
    spawn_piece
}

to_title() {
    finish_score "${SCORE:-0}"
    STATE=title; LEVEL=$START_LVL; NEXT=0; PT=0
    BOARD=(); for (( i = 0; i < 200; i++ )); do BOARD[i]=0; done
    SCORE=0; LINECNT=0; TETRISES=0
    build_palette "$LEVEL"; build_next; DIRTY=1
}

# ---------------------------------------------------------------- game loop -
tick() {
    case $STATE in
        play)
            if (( ++FALL >= ${GRAV[LEVEL]:-1} )); then
                FALL=0
                if collides "$PT" "$PS" $(( PR + 1 )) "$PC"; then
                    lock_piece
                else
                    PR=$(( PR + 1 )); DIRTY=1
                fi
            fi
            ;;
        clear)
            ANIM=$(( ANIM + 1 ))
            CLR_STEP=$(( ANIM / 4 ))                  # 4 frames per pair of blocks
            if (( ${#CLEAR_ROWS[@]} == 4 )); then
                (( (ANIM / 3) % 2 == 0 )) && FLASH=1 || FLASH=0
                DIRTY=1
            else
                (( ANIM % 4 == 0 )) && DIRTY=1
            fi
            (( ANIM >= 20 )) && finish_clear
            ;;
        are)
            (( ++TIMER >= ARE )) && spawn_piece
            ;;
    esac
}

handle_key() {
    local ns
    now=${EPOCHREALTIME/[.,]/}
    if [[ $KEY == RIGHT ]]; then PREV_RIGHT=$LAST_RIGHT; LAST_RIGHT=$now; fi
    [[ $KEY == QUIT ]] && exit 0
    case $STATE in
        title)
            case $KEY in
                UP)   LEVEL=$(( (LEVEL + 1) % 20 )); build_palette "$LEVEL"; build_next; DIRTY=1 ;;
                DOWN) LEVEL=$(( (LEVEL + 19) % 20 )); build_palette "$LEVEL"; build_next; DIRTY=1 ;;
                ENTER|SPACE) START_LVL=$LEVEL; new_game ;;
            esac
            ;;
        over)
            [[ $KEY == ENTER || $KEY == SPACE ]] && to_title
            ;;
        pause)
            if [[ $KEY == PAUSE || $KEY == SPACE || $KEY == ENTER ]]; then
                STATE=$PAUSE_PREV; LAST=$now; DIRTY=1
            fi
            ;;
        play|are|clear)
            if [[ $KEY == PAUSE || $KEY == SPACE ]]; then
                PAUSE_PREV=$STATE; STATE=pause; DIRTY=1; return
            fi
            [[ $STATE == play ]] || return
            case $KEY in
                UP)                                        # piece 'right'
                    collides "$PT" "$PS" "$PR" $(( PC + 1 )) || { PC=$(( PC + 1 )); DIRTY=1; } ;;
                DOWN)                                      # piece 'left'
                    collides "$PT" "$PS" "$PR" $(( PC - 1 )) || { PC=$(( PC - 1 )); DIRTY=1; } ;;
                LEFT)                                      # rotate (no wall kicks, like the NES)
                    ns=$(( (PS + 1) % NSTATE[PT] ))
                    collides "$PT" "$ns" "$PR" "$PC" || { PS=$ns; DIRTY=1; } ;;
                RIGHT)                                     # accelerate / soft drop
                    if (( LOCKOUT )); then
                        (( now - PREV_RIGHT < 150000 )) && return
                        LOCKOUT=0
                    fi
                    FALL=0
                    if collides "$PT" "$PS" $(( PR + 1 )) "$PC"; then
                        lock_piece
                    else
                        PR=$(( PR + 1 )); SOFT=$(( SOFT + 1 )); DIRTY=1
                    fi ;;
            esac
            ;;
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
ovl() {                             # ovl ROW TEXT COLOUR : centred text row in the well
    local l=$(( (FW - ${#2}) / 2 )) r
    r=$(( FW - ${#2} - l ))
    rep $l ' '; FL[$1]=$RST$REPLY
    colour_controls "$2" "$3"
    FL[$1]+="$3$CONTROL_TEXT$RST"
    rep $r ' '; FL[$1]+=$REPLY
}

build_field() {
    local sy sx c t prev s d r
    local -a VIEW=("${BOARD[@]}")
    if [[ $STATE == play ]]; then
        set -- ${SHAPE[PT*4+PS]}
        while (( $# )); do
            r=$(( PR + $1 )); c=$(( PC + $2 )); shift 2
            (( r >= 0 )) && VIEW[r*10+c]=$PT
        done
    fi
    CELLC[0]=$RST
    (( FLASH )) && CELLC[0]=$'\e[48;2;252;252;252m'
    # Screen row sy shows well column 9-sy; screen column sx shows well row sx.
    for (( sy = 0; sy < 10; sy++ )); do
        c=$(( 9 - sy )); s=''; prev=-1
        for (( sx = 0; sx < 20; sx++ )); do
            t=${VIEW[sx*10+c]}
            if (( t && CLEARING && ISCLR[sx] )); then
                (( c <= 4 )) && d=$(( 4 - c )) || d=$(( c - 5 ))
                (( d < CLR_STEP )) && t=0
            fi
            if (( t != prev )); then s+=${CELLC[t]}; prev=$t; fi
            s+=${CELLG[t]}
        done
        FL[sy]=$s$RST
    done
    case $STATE in
        title)
            for (( sy = 0; sy < 10; sy++ )); do FL[sy]=$BLANKROW; done
            ovl 2 'A - T Y P E' "$C_LABEL"
            ovl 4 "LEVEL   <  $(printf '%02d' "$LEVEL")  >" "$C_NUM"
            ovl 6 'FS1 / FS2 level' "$C_DIM"
            ovl 7 'FS4 start' "$C_DIM"
            ;;
        pause)
            for (( sy = 0; sy < 10; sy++ )); do FL[sy]=$BLANKROW; done
            ovl 4 'P A U S E D' "$C_WARN"
            ;;
        over)
            ovl 3 '' "$RST"
            ovl 4 'G A M E   O V E R' "$C_BAD"
            ovl 5 '' "$RST"
            ;;
    esac
}

box() { PB="${C_BORDER}${VT}${RST}$1${C_BORDER}${VT}${RST}"; }

pline() {                           # pline LABEL VALUE -> PL (28 visible columns)
    local lab
    printf -v lab '%-7s' "$1"
    rep $(( 19 - ${#2} )) ' '
    PL=" ${C_DIM}${lab}${RST} ${C_LABEL}$2${RST}${REPLY}"
}

build_panel() {
    local v i
    P[0]="${C_BORDER}${TL}${PHR}${TR}${RST}"
    printf -v v '%06d' "$TOP";      pline TOP "$v";     box "$PL"; P[1]=$PB
    printf -v v '%06d' "$SCORE";    pline SCORE "$v";   box "$PL"; P[2]=$PB
    printf -v v '%03d' "$LINECNT";    pline LINES "$v";   box "$PL"; P[3]=$PB
    printf -v v '%02d' "$LEVEL";    pline LEVEL "$v";   box "$PL"; P[4]=$PB
    P[5]="${C_BORDER}${ML}${H11}${RST}${C_LABEL} NEXT ${RST}${C_BORDER}${H11}${MR}${RST}"
    for (( i = 0; i < 4; i++ )); do box "${NEXTL[i]}"; P[6+i]=$PB; done
    printf -v v '%02d' "$TETRISES"; pline TETRIS "$v";  box "$PL"; P[10]=$PB
    P[11]="${C_BORDER}${BL}${PHR}${BR}${RST}"
}

crow() {                            # crow PLAIN COLOURED -> ROW (centred, framed)
    local plain=$1 col=$2 l r
    l=$(( (INNER - ${#plain}) / 2 )); r=$(( INNER - ${#plain} - l ))
    ROW="${C_BORDER}${VT}${RST}"
    rep $l ' '; ROW+=$REPLY
    ROW+="${col}${RST}"
    rep $r ' '; ROW+="${REPLY}${C_BORDER}${VT}${RST}"
}

hints() {                           # hints KEY TEXT KEY TEXT ...
    local plain='' col='' sep=''
    while (( $# )); do
        plain+="$sep$1 $2"
        colour_controls "$1" "$C_NUM"
        col+="$sep$C_NUM$CONTROL_TEXT$RST $C_DIM$2$RST"
        sep='    '; shift 2
    done
    crow "$plain" "$col"
}

draw() {
    DIRTY=0
    if (( TOO_SMALL )); then
        colour_controls 'TL quits.'
        printf '\e[0m\e[H\e[2JTARTIS needs a terminal of at least %dx20 (this one is %dx%d). %s' \
            "$MINW" "$W" "$H" "$CONTROL_TEXT"
        return
    fi
    local out='' fr f pos
    local -a FL=() P=()
    MSG=''; MSG_CLR=''
    case $STATE in
        title) MSG='FS4 start'; MSG_CLR=$C_GOOD ;;
        pause) MSG='PAUSED   FS4 resume'; MSG_CLR=$C_WARN ;;
        over)  MSG='GAME OVER   FS4 continue'; MSG_CLR=$C_BAD ;;
        clear) (( ${#CLEAR_ROWS[@]} == 4 )) && { MSG='T E T R I S !'; MSG_CLR=$C_NUM; } ;;
    esac
    build_field
    build_panel

    out=$'\e[H'"${C_BORDER}${TL}${HR}${TR}${RST}"
    crow 'T A R T I S' "$TITLE_C";                         out+=$'\e[2;1H'$ROW
    for (( fr = 0; fr < 12; fr++ )); do
        case $fr in
            0)  f="${C_BORDER}${TL}${FHR}${TR}${RST}" ;;
            11) f="${C_BORDER}${BL}${FHR}${BR}${RST}" ;;
            *)  f="${C_BORDER}${VT}${RST}${FL[fr-1]}${C_BORDER}${VT}${RST}" ;;
        esac
        printf -v pos '\e[%d;1H' $(( fr + 3 ))
        out+="${pos}${C_BORDER}${VT}${RST}${LPAD}${f}   ${P[fr]}${RPAD}${C_BORDER}${VT}${RST}"
    done
    crow '' '';                                            out+=$'\e[15;1H'$ROW
    hints FS1 up FS2 down FS3 rotate FS5 drop
    out+=$'\e[16;1H'$ROW
    hints FS4 pause TL quit
    out+=$'\e[17;1H'$ROW
    crow 'SINGLE 40  DOUBLE 100  TRIPLE 300  TETRIS 1200  x (LEVEL+1)' \
         "${C_DIM}SINGLE 40  DOUBLE 100  TRIPLE 300  TETRIS 1200  x (LEVEL+1)"
    out+=$'\e[18;1H'$ROW
    colour_controls "$MSG" "$MSG_CLR"
    crow "$MSG" "${MSG_CLR}$CONTROL_TEXT";                        out+=$'\e[19;1H'$ROW
    out+=$'\e[20;1H'"${C_BORDER}${BL}${HR}${BR}${RST}"
    printf '%s' "$out"
}

# ---------------------------------------------------------------- main ------
cleanup() {
    finish_score "${SCORE:-0}"
    printf '\e[0m\e[?25h\e[H\e[2J'
    [[ -n ${OLD_STTY:-} ]] && stty "$OLD_STTY" 2>/dev/null
}

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/scores.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib/input.sh"
score_game=temtris
TOPFILE=$(legacy_scores "$score_game")
save_score "$score_game"
TOP=10000
[[ -r $TOPFILE ]] && read -r TOP < "$TOPFILE"
[[ $TOP =~ ^[0-9]+$ ]] || TOP=10000

init_shapes
declare -a BOARD=() ISCLR=() CELLC=() CELLG=() NEXTL=() CLEAR_ROWS=()
START_LVL=0; LEVEL=0; SCORE=0; LINECNT=0; TETRISES=0
STATE=title; PAUSE_PREV=play; NEXT=0; PT=0
PS=0; PR=0; PC=0; FALL=0; SOFT=0; ARE=10; TIMER=0; ANIM=0; CLR_STEP=0
CLEARING=0; FLASH=0; LOCKOUT=0; LAST_RIGHT=0; PREV_RIGHT=0
RESIZE=0; DIRTY=1; KEY=''
now=${EPOCHREALTIME/[.,]/}

layout
to_title

OLD_STTY=$(stty -g 2>/dev/null)
trap cleanup EXIT
trap 'exit 130' INT TERM
trap 'RESIZE=1' WINCH
stty -echo 2>/dev/null
printf '\e[?25l\e[0m\e[H\e[2J'

LAST=${EPOCHREALTIME/[.,]/}
while true; do
    if (( RESIZE )); then
        RESIZE=0; layout; build_palette "$LEVEL"; build_next
        printf '\e[0m\e[H\e[2J'; DIRTY=1
    fi
    if read_key "$POLL"; then
        handle_key
        while read_key 0.002; do handle_key; done      # drain key-repeat bursts
    fi
    now=${EPOCHREALTIME/[.,]/}
    frames=$(( (now - LAST) / FRAME_US ))
    if (( frames > 0 )); then
        LAST=$(( LAST + frames * FRAME_US ))
        (( frames > 6 )) && frames=6
        for (( f = 0; f < frames; f++ )); do tick; done
    fi
    (( DIRTY )) && draw
done
