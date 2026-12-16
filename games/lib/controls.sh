# Match Launchpad's LED colours when running AppMan from a standalone shell.
control_hex=(E63946 F15025 00C46E 0EA5E9 FF00FF)
if [[ -n ${ARTEMIS_FOOTSWITCH_COLORS:-} ]]; then
    read -r -a control_hex <<< "$ARTEMIS_FOOTSWITCH_COLORS"
fi
control_labels=(FS1 FS2 FS3 FS4 FS5)
declare -A control_color=([TL]=$'\e[97m')
for control_index in "${!control_labels[@]}"; do
    control_rgb=${control_hex[control_index]:-}
    control_rgb=${control_rgb#\#}
    [[ $control_rgb =~ ^[0-9A-Fa-f]{6}$ ]] || continue
    printf -v "control_color[${control_labels[control_index]}]" '\e[38;2;%d;%d;%dm' \
        "$((16#${control_rgb:0:2}))" "$((16#${control_rgb:2:2}))" "$((16#${control_rgb:4:2}))"
done
unset control_hex control_index control_rgb

# Apply colours after measuring and positioning the plain text.
colour_controls() {
    local label style=${2:-$'\e[39m'}
    CONTROL_TEXT=$1
    if [[ $1 == *FS[1-5]* ]]; then
        for label in "${control_labels[@]}"; do
            CONTROL_TEXT=${CONTROL_TEXT//"$label"/"${control_color[$label]:-}$label$style"}
        done
    fi
    if [[ $1 == TL || $1 == *'TL '* || $1 == *'TL:'* ]]; then
        CONTROL_TEXT=${CONTROL_TEXT//TL/"${control_color[TL]}TL$style"}
    fi
}
