field_terminal_size() {
    local size
    size=$(stty size 2>/dev/null)
    read -r H W <<< "$size"
    [[ $H =~ ^[1-9][0-9]*$ ]] || H=20
    [[ $W =~ ^[1-9][0-9]*$ ]] || W=80
    SMALL=0
    (( W < MIN_WIDTH || H < 20 )) && { SMALL=1; return 1; }
    return 0
}

# Fit whole, identically sized cells and center the leftover terminal space.
layout() {
    local hud_rows=${1:-1}
    MIN_WIDTH=${2:-$(( 2 * GW ))}
    field_terminal_size || return

    CELL_W=$(( W / GW ))
    CELL_H=$(( (H - hud_rows - 1) / GH ))
    if [[ ${3:-} == square ]]; then fit_square_cells; fi
    FIELD_LEFT=$(( 1 + (W - CELL_W * GW) / 2 ))
    FIELD_TOP=$(( 1 + hud_rows + (H - hud_rows - CELL_H * GH) / 2 ))
    printf -v CELL_BLANK '%*s' "$CELL_W" ''
    layout_instructions "$(( FIELD_TOP + GH * CELL_H ))"
}

# Keep the pixel dimensions fixed while fitting more cells into the terminal.
layout_full_field() {
    CELL_W=$1 MIN_WIDTH=$2
    field_terminal_size || return
    CELL_H=1 FIELD_TOP=2 FIELD_LEFT=1
    VIEW_COLS=$(( W / CELL_W ))
    printf -v CELL_BLANK '%*s' "$CELL_W" ''
    layout_instructions
}

# Keep the focus visible if a live board is larger than the resized terminal.
field_view() {
    local cols=$1 rows=$2 focus_x=$3 focus_y=$4
    local row padding_cols row_fill pos
    DRAW_COLS=$(( cols < VIEW_COLS ? cols : VIEW_COLS ))
    DRAW_ROWS=$(( rows < VIEW_ROWS ? rows : VIEW_ROWS ))
    VIEW_X=$(( focus_x - DRAW_COLS / 2 ))
    VIEW_Y=$(( focus_y - DRAW_ROWS / 2 ))
    (( VIEW_X < 0 )) && VIEW_X=0
    (( VIEW_Y < 0 )) && VIEW_Y=0
    (( VIEW_X + DRAW_COLS > cols )) && VIEW_X=$(( cols - DRAW_COLS ))
    (( VIEW_Y + DRAW_ROWS > rows )) && VIEW_Y=$(( rows - DRAW_ROWS ))

    padding_cols=$(( W - DRAW_COLS * CELL_W ))
    FIELD_PADDING=''
    if (( padding_cols )); then
        printf -v FIELD_PADDING '%s%*s' "$FIELD_BACKGROUND" "$padding_cols" ''
    fi
    if (( DRAW_ROWS < VIEW_ROWS )); then
        printf -v row_fill '%s%*s' "$FIELD_BACKGROUND" "$W" ''
        for (( row = FIELD_TOP + DRAW_ROWS; row < FIELD_TOP + VIEW_ROWS; row++ )); do
            printf -v pos '\e[%d;1H' "$row"
            out+="$pos$row_fill"
        done
    fi
}

# Pack complete control hints below the board, or bottom-align them first
# when the board is sized to fill the remaining terminal rows.
layout_instructions() {
    local row=${1:-0}
    local hint line='' pos
    local -a lines=()
    INSTRUCTIONS=''
    for hint in "${CONTROLS[@]}" ''; do
        if [[ -n $line ]] && (( ${#line} + 3 + ${#hint} > W || ${#hint} == 0 )); then
            lines+=("$line")
            line=''
        fi
        (( ${#hint} <= W )) || continue
        line+=${line:+'   '}$hint
    done
    if (( ! row )); then
        row=$(( H - ${#lines[@]} + 1 ))
        VIEW_ROWS=$(( row - FIELD_TOP ))
    fi
    for line in "${lines[@]}"; do
        (( row <= H )) || break
        colour_controls "$line"
        printf -v pos '\e[%d;1H\e[2K\e[%dG' "$row" "$(( 1 + (W-${#line})/2 ))"
        INSTRUCTIONS+="$pos$CONTROL_TEXT$RST"
        (( row++ ))
    done
    return 0
}

# Append one logical row to the frame, drawing sprite details once.
field_row() {
    local first=$(( FIELD_TOP + $1 * CELL_H )) row pos
    local end=$(( first + CELL_H ))
    local middle=$(( (first + end - 1) / 2 ))
    for (( row=first; row<end; row++ )); do
        printf -v pos '\e[%d;%dH' "$row" "$FIELD_LEFT"
        if (( row == middle )); then out+="$pos$2"
        else out+="$pos$3"
        fi
        out+=${FIELD_PADDING:-}
    done
}

ovl() {
    local text=" $2 " pos height=${VIEW_ROWS:-$GH}
    text=${text:0:W}
    printf -v pos '\e[%d;%dH' "$(( H/2 + $1 - height/2 + 1 ))" "$(( (W-${#text})/2 + 1 ))"
    colour_controls "$text" "$3$BAND"
    out+="$pos$RST$3$BAND$CONTROL_TEXT$RST"
}

draw() {
    DIRTY=0
    if (( SMALL )); then
        colour_controls 'TL quits.'
        printf '\e[0m\e[H\e[2JResize to at least %dx20 to play. %s' "$MIN_WIDTH" "$CONTROL_TEXT"
        return
    fi
    local out='' hud=''
    build_hud
    printf -v hud '%-*.*s' "$W" "$W" "$hud"
    local hud_style=$'\e[48;2;17;29;42;38;2;244;248;250m'
    colour_controls "$hud" "$hud_style"
    printf -v out '\e[H%s%s%s%s' "$RST" "$hud_style" "$CONTROL_TEXT" "$RST"
    build_field
    printf '%s%s%s' "$out" "$RST" "$INSTRUCTIONS"
}
