#!/usr/bin/env bash
[[ -t 0 && -t 1 ]] || { echo "Calculator needs an interactive terminal." >&2; exit 1; }
game_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../games" && pwd) || exit 1
source "$game_dir/lib/scores.sh"
source "$game_dir/lib/controls.sh"

games=(flappytemis snaketemis minetemis 2048temis dashtemis pactemis breakoutemis froggertemis galagatemis invadertemis supertemisbros temtris)
titles=('Flappy Temis' 'Snake Temis' 'Mine Temis' '2048 Temis' 'Dash Temis' 'Pac Temis' 'Breakout Temis' 'Frogger Temis' 'Galaga Temis' 'Invader Temis' 'Super Temis Bros' 'Temtris')
wordmarks=(FLAPPY SNAKE MINE 2048 DASH PAC BREAKOUT FROGGER GALAGA INVADER SUPER TEMTRIS)
short_marks=(FLAP COIL MINE 2048 DASH PAC BRK FROG FLEET WAVE BROS TRIS)
# Five wordmark rows, sampled from each game's sprites, tiles or HUD.
border='0;38;2;186;135;255'
declare -A palettes=(
    [2048temis]='246;224;187 248;201;129 247;159;91 247;122;82 251;220;78'
    [breakoutemis]='255;200;197 255;215;162 233;220;255 188;255;213 182;254;255'
    [dashtemis]='162;255;82 163;238;69 107;235;255 101;151;232 255;124;220'
    [flappytemis]='112;198;238 250;252;255 250;220;60 150;222;64 116;190;40'
    [froggertemis]='172;255;89 159;236;72 146;239;176 78;165;207 255;203;128'
    [galagatemis]='122;246;255 160;255;244 185;151;255 248;210;255 255;172;79'
    [invadertemis]='243;215;255 198;229;255 195;255;170 148;255;159 139;255;245'
    [minetemis]='96;165;250 74;222;128 248;113;113 167;139;250 251;146;60'
    [pactemis]='255;211;51 236;55;65 244;137;190 59;218;233 251;150;52'
    [snaketemis]='150;255;90 36;190;56 28;160;48 255;240;80 255;80;80'
    [supertemisbros]='106;175;245 237;249;255 255;231;65 255;182;114 149;240;116'
    [temtris]='76;154;236 252;252;252 228;84;236 116;196;0 56;204;108'
)
if [[ $(locale charmap 2>/dev/null) == UTF-8 ]]; then
    tl='╔' tr='╗' bl='╚' br='╝' hz='═' vt='║' ml='╠' mr='╣'
else
    tl='+' tr='+' bl='+' br='+' hz='-' vt='|' ml='+' mr='+'
fi
captions=(
    'One more flap to clear the pipe.'
    'Each bite leaves less room to turn.'
    'Count the neighbours. Choose a square.'
    'Two makes four. Keep a corner free.'
    'One cube. A runway full of spikes.'
    'One power pellet turns the chase around.'
    'Bank the ball behind the bricks.'
    'Dodge the traffic. Catch a log home.'
    'Formation breaking. Watch for the dive.'
    'Take cover. The next wave is closing in.'
    'Over the pipes. Onward to the flag.'
    'Save a gap for the long piece.'
)

# Position whole rows explicitly so a full-width bottom edge never scrolls.
rule() {
    printf '\e[%d;1H\e[%sm%s%s%s\e[0m' "$((++y))" "$border" "$1" "$bar" "$2"
}

row() {
    local line=${1:0:content} style=${2:-37}
    printf -v line '%-*s' "$content" "$line"
    colour_controls "$line" $'\e['"$style"m
    printf '\e[%d;1H\e[%sm%s \e[%sm%s\e[%sm %s\e[0m' \
        "$((++y))" "$border" "$vt" "$style" "$CONTROL_TEXT" "$border" "$vt"
}

draw() {
    local rows cols id=${games[index]} title=${titles[index]}
    local i value unit='' label='High scores' y=0 content bar line widest=0
    local status clock footer logo_pad
    local -a scores=() logo=() palette=()
    read -r -a palette <<< "${palettes[$id]}"
    local title_style="1;38;2;${palette[0]}" play_style="1;38;2;${palette[4]}"
    read -r rows cols < <(stty size)
    (( rows > 0 && cols > 0 )) || { rows=20; cols=80; }
    printf '\e[?25l\e[H\e[2J'
    clock_row=0
    if (( rows < 11 || cols < 30 )); then
        printf 'Resize to 30 x 11'
        return
    fi
    content=$((cols-4))
    printf -v bar '%*s' "$((cols-2))" ''
    bar=${bar// /$hz}
    local mark
    for mark in "${wordmarks[index]}" "${short_marks[index]}"; do
        mapfile -t logo < <(awk -v name="[$mark]" '
            /^\[/ { selected=($0 == name); next } selected
        ' "$game_dir/lib/wordmarks.txt")
        widest=0
        for line in "${logo[@]}"; do
            (( ${#line} > widest )) && widest=${#line}
        done
        (( widest <= content )) && break
    done
    mapfile -t scores < <(read_scores "$id")
    case $id in
        minetemis) label='Fastest clears'; unit=s ;;
        dashtemis) label='Best distance'; unit=% ;;
    esac

    rule "$tl" "$tr"
    if (( rows >= 19 && widest <= content )); then
        printf -v logo_pad '%*s' "$(( (content-widest)/2 ))" ''
        for i in "${!logo[@]}"; do row "$logo_pad${logo[i]}" "1;38;2;${palette[i]}"; done
        row ''
    fi
    row "$title" "$title_style"
    if (( rows >= 13 )); then
        # Wrap the caption on compact consoles without breaking words.
        while IFS= read -r line; do row "$line"; done < <(
            printf '%s\n' "${captions[index]}" | fold -s -w "$content"
        )
    fi
    row "$label" "1;38;2;${palette[2]}"
    for i in 0 1 2; do
        value=${scores[i]}
        if [[ -n $value ]]; then value+=$unit; else value='--'; fi
        row "  $((i+1))   $value" '1;37'
    done
    row "${notice:-> FS4 Play}" "$play_style"
    rule "$ml" "$mr"
    status="Calculator | $((index+1))/${#games[@]}"
    printf -v clock '%(%H:%M:%S)T' -1
    printf -v footer '%-*s%s' "$((content-8))" "$status" "$clock"
    row "$footer" "$border"
    clock_row=$y clock_col=$((cols-9))
    rule "$bl" "$br"
    footer='FS3 Prev   FS5 Next   FS1 Back'
    colour_controls "$footer" $'\e['"$play_style"m
    printf '\e[%d;%dH\e[%sm%s\e[0m' "$((y+1))" "$(( 1 + (cols-${#footer})/2 ))" "$play_style" "$CONTROL_TEXT"
}

saved_tty=$(stty -g) || exit 1
trap 'stty "$saved_tty"; printf "\e[0m\e[?25h\e[H\e[2J"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
trap 'dirty=1' WINCH
stty -echo
index=0 dirty=1 notice=''
while :; do
    if (( dirty )); then dirty=0; draw; fi
    IFS= read -rsn1 -t 1 key
    rc=$?
    if (( rc > 128 )); then
        if (( clock_row && ! dirty )); then
            printf '\e[%d;%dH\e[%sm%(%H:%M:%S)T\e[0m' "$clock_row" "$clock_col" "$border" -1
        fi
        continue
    fi
    (( rc == 0 )) || break
    if [[ $key == $'\e' ]]; then
        key=''
        while IFS= read -rsn1 -t 0.3 char; do
            key+=$char
            case $key in '['|O|'[2'|'[3'|'[25'|'[26'|'[28'|'[29'|'[31') ;; *) break ;; esac
        done
        [[ -n $key ]] || break
    fi
    notice=''
    case $key in
        '[D'|OD|'[28~') index=$(((index+${#games[@]}-1)%${#games[@]})) ;;
        '[C'|OC|'[31~') index=$(((index+1)%${#games[@]})) ;;
        ''|$'\r'|'[29~')
            stty "$saved_tty"
            printf '\e[0m\e[?25h\e[H\e[2J'
            python3 "$game_dir/lib/launch.py" "$game_dir/${games[index]}.sh" ||
                notice="Game closed ($?)   FS4 Retry"
            stty -echo ;;
        q|Q|'[25~') break ;;
        *) continue ;;
    esac
    dirty=1
done
exit 0
