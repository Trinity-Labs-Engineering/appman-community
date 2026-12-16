#!/usr/bin/env bash
# ============================================================================
#  appman.sh  -  terminal app manager for the Artemis
#  Target : Raspberry Pi OS Lite (Linux framebuffer console, TERM=linux)
#  Screen : 1560x720, max 20 terminal lines (the TUI uses at most 20)
#  Input  : single keypress in the TUI, no Enter required
#
#  appman                     open the TUI
#  appman version             print the version (read from README.md)
#  appman help                show the help page
#  appman add <app_name>      install app_name
#  appman update <app_name>   update app_name
#  appman remove <app_name>   remove app_name
#  appman run <app_name>      launch app_name
#
#  Install scripts live in REGISTRY.json next to this file.
# ============================================================================

set -u

SELF=$(readlink -f "${BASH_SOURCE[0]}")
APPMAN_DIR=$(dirname "$SELF")
export APPMAN_DIR
source "$APPMAN_DIR/bin/busy.sh"
REGISTRY="$APPMAN_DIR/REGISTRY.json"
README="$APPMAN_DIR/README.md"
# This partition survives an Artemis bundle update. Set APPMAN_STATE_DIR to
# use another persistent location, such as an attached drive.
export APPMAN_STATE_DIR="${APPMAN_STATE_DIR:-/data/artemis/settings/appman}"
export APPMAN_APPS_DIR="${APPMAN_APPS_DIR:-/data/artemis/applications}"
APPMAN_MANIFEST="$APPMAN_STATE_DIR/manifest.json"
PAGE_SIZE=7                 # programs per launcher page
BT_SCAN_SECS=10
ASSUME_YES=0

# ---------------------------------------------------------------- glyphs ----
if [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then
    TL='╔' TR='╗' BL='╚' BR='╝' HZ='═' VT='║' ML='╠' MR='╣'
else
    TL='+' TR='+' BL='+' BR='+' HZ='-' VT='|' ML='+' MR='+'
fi

# ---------------------------------------------------------------- colours ---
RST=$'\e[0m'
C_BORDER=$'\e[0;36m'
C_BACK=$'\e[38;2;241;80;37m'
C_NUM=$'\e[1;33m'
C_EXIT=$'\e[1;31m'
C_LABEL=$'\e[1;37m'
C_DIM=$'\e[0;36m'
C_WARN=$'\e[1;33m'
C_BAD=$'\e[1;31m'
C_GOOD=$'\e[1;32m'
C_PROMPT=$'\e[1;32m'
# APPMAN logo gradient (green -> yellow -> red), one colour per row
GRAD=($'\e[1;32m' $'\e[1;32m' $'\e[1;33m' $'\e[1;33m' $'\e[1;31m')

# ---------------------------------------------------------------- logo ------
LA=('    _    ' '   / \   ' '  / _ \  ' ' / ___ \ ' '/_/   \_\')
LP=(' ____  '   '|  _ \ '   '| |_) |'   '|  __/ '   '|_|    ')
LM=(' __  __ '  '|  \/  |'  '| |\/| |'  '| |  | |'  '|_|  |_|')
LN=(' _   _ '   '| \ | |'   '|  \| |'   '| |\  |'   '|_| \_|')

# CLI messages only use colour when writing to a terminal
if [[ -t 1 ]]; then
    O_OK=$C_GOOD O_ERR=$C_BAD O_WARN=$C_WARN O_STEP=$C_DIM O_HEAD=$C_LABEL O_RST=$RST
else
    O_OK='' O_ERR='' O_WARN='' O_STEP='' O_HEAD='' O_RST=''
fi
ok()   { printf '%s%s%s\n' "$O_OK"   "$*" "$O_RST"; }
warn() { printf '%s%s%s\n' "$O_WARN" "$*" "$O_RST"; }
err()  { printf '%s%s%s\n' "$O_ERR"  "$*" "$O_RST" >&2; }

# ---------------------------------------------------------------- registry --
# All JSON handling goes through python3 (always present on Raspberry Pi OS).
#   reg list                -> key<TAB>title<TAB>description per app
#   reg resolve NAME        -> canonical key (matches key or alias), exit 1 if unknown
#   reg get KEY FIELD       -> string field, or one line per list item
reg() {
    python3 - "$REGISTRY" "$@" <<'PY'
import json, sys
path, cmd = sys.argv[1], sys.argv[2]
try:
    with open(path) as f:
        reg = json.load(f)
except Exception as e:
    sys.stderr.write("appman: cannot read %s: %s\n" % (path, e))
    sys.exit(2)
if cmd == "list":
    for k, v in reg.items():
        print("%s\t%s\t%s" % (k, v.get("title", k), v.get("description", "")))
elif cmd == "resolve":
    n = sys.argv[3].lower()
    for k, v in reg.items():
        if n == k.lower() or n in [a.lower() for a in v.get("aliases", [])]:
            print(k)
            sys.exit(0)
    sys.exit(1)
elif cmd == "get":
    val = reg.get(sys.argv[3], {}).get(sys.argv[4], [])
    if isinstance(val, str):
        print(val)
    elif val:
        print("\n".join(val))
PY
}

# ------------------------------------------------------- persistent state --
# The manifest records apps deliberately installed through Appman. It contains
# no credentials; per-app secrets are stored in subdirectories by their own
# backup scripts.
state_dir() {
    mkdir -p "$APPMAN_STATE_DIR" || {
        err "Cannot create Appman storage: $APPMAN_STATE_DIR"
        return 1
    }
    chmod 700 "$APPMAN_STATE_DIR" 2>/dev/null || true
}

# manifest ACTION [KEY ...]
# Writes are atomic so a power loss cannot leave malformed JSON behind.
manifest() {
    local action=$1
    shift
    state_dir || return 1
    python3 - "$APPMAN_MANIFEST" "$action" "$@" <<'PY'
import json, os, sys, tempfile

path, action, *keys = sys.argv[1:]
data = {"schema_version": 1, "apps": []}
try:
    with open(path) as f:
        saved = json.load(f)
    if isinstance(saved, dict) and isinstance(saved.get("apps"), list):
        data["apps"] = [x for x in saved["apps"] if isinstance(x, str)]
except FileNotFoundError:
    pass
except (OSError, json.JSONDecodeError) as e:
    sys.stderr.write("appman: cannot read %s: %s\n" % (path, e))
    sys.exit(1)

apps = data["apps"]
if action == "list":
    print("\n".join(apps))
    sys.exit(0)
elif action == "add":
    for key in keys:
        if key not in apps:
            apps.append(key)
elif action == "remove":
    apps = data["apps"] = [key for key in apps if key not in keys]
elif action == "set":
    apps = data["apps"] = list(dict.fromkeys(keys))
else:
    sys.stderr.write("appman: unknown manifest action %s\n" % action)
    sys.exit(2)

data["apps"] = apps
directory = os.path.dirname(path)
fd, tmp = tempfile.mkstemp(prefix=".manifest.", dir=directory)
try:
    with os.fdopen(fd, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)
finally:
    if os.path.exists(tmp):
        os.unlink(tmp)
PY
}

record_install() {
    manifest add "$1" || warn "Installed, but could not update $APPMAN_MANIFEST"
}

record_removal() {
    manifest remove "$1" || {
        err "Package removed, but could not update $APPMAN_MANIFEST"
        return 1
    }
}

need_python() {
    command -v python3 >/dev/null 2>&1 || {
        err "appman needs python3 (sudo apt install python3)"
        exit 2
    }
}

# Resolve a user-supplied app name to its registry key (prints it).
resolve_app() {
    local key
    if key=$(reg resolve "$1" 2>/dev/null) && [[ -n $key ]]; then
        printf '%s' "$key"
        return 0
    fi
    err "Unknown app '$1'. Available: $(reg list | cut -f1 | paste -sd' ' -)"
    return 1
}

is_installed() {
    local chk
    chk=$(reg get "$1" check)
    [[ -n $chk ]] && bash -c "$chk" >/dev/null 2>&1
}

version() {
    local v
    v=$(grep -m1 -oE '[Vv][0-9]+(\.[0-9]+)*' "$README" 2>/dev/null)
    printf '%s\n' "${v:-unknown}"
}

# ---------------------------------------------------------------- actions ---
print_notes() {
    local notes
    notes=$(reg get "$1" notes)
    if [[ -n $notes ]]; then
        printf '\n%s%s%s\n%s\n' "$O_HEAD" "Setup notes" "$O_RST" "$notes"
    else
        echo "No extra setup notes for $1."
    fi
}

# Flatpak and AppImages also keep files below HOME outside the XDG directories.
prepare_data_home() {
    if (( EUID == 0 )) || ! mountpoint -q /data ||
       [[ $(realpath -m -- "$APPMAN_APPS_DIR") != /data/* ||
          $(realpath -m -- "$APPMAN_STATE_DIR") != /data/* ]]; then
        err "Use AppMan as the device user with the data partition mounted."
        return 1
    fi
    source "$APPMAN_DIR/bin/app-storage.sh" || return 1
    prepare_app_directory || return 1
    state_dir || return 1
    mkdir -p -- "$APPMAN_APPS_DIR/home" || return 1
    export HOME="$APPMAN_APPS_DIR/home"
}

# Run every step of the app's ACTION script in order; stop at the first failure.
run_steps() {
    local key=$1 action=$2 steps=() i n rc HOME="$HOME"
    if [[ $APPMAN_DATA_ONLY == 1 ]] || ! python3 -I "$APPMAN_DIR/bin/package_policy.py" --system; then
        prepare_data_home || return 1
        setpriv --no-new-privs python3 -I "$APPMAN_DIR/bin/package_policy.py" "$key" "$action"
        return $?
    fi
    mapfile -t steps < <(reg get "$key" "$action")
    n=${#steps[@]}
    if (( n == 0 )); then
        err "REGISTRY.json has no '$action' script for '$key'"
        return 1
    fi

    # Ask for the sudo password once, up front, so later steps (including
    # piped ones) never stall on a hidden prompt - works in the TUI too.
    if [[ "${steps[*]}" == *sudo* ]]; then
        printf '%sThis needs administrator rights (sudo).%s\n' "$O_WARN" "$O_RST"
        sudo -v || { err "sudo authentication failed"; return 1; }
    fi

    for ((i = 0; i < n; i++)); do
        printf '\n%s[%d/%d] $ %s%s\n' "$O_STEP" $((i + 1)) "$n" "${steps[i]}" "$O_RST"
        bash -c "${steps[i]}"
        rc=$?
        if (( rc != 0 )); then
            err "Step $((i + 1))/$n failed (exit $rc): ${steps[i]}"
            return "$rc"
        fi
    done
    return 0
}

# perform ACTION KEY  (ACTION = add | update | remove)
perform() {
    local action=$1 key=$2 title inst=0 verb ans
    title=$(reg get "$key" title)
    if [[ $key == calculator ]]; then
        ok "$title is included with AppMan."
        return 0
    fi
    is_installed "$key" && inst=1

    case $action in
        add)    verb=Installing
                if (( inst )); then
                    warn "$title is already installed (use: appman update $key)"
                    return 0
                fi ;;
        update) verb=Updating
                if (( ! inst )); then
                    err "$title is not installed (use: appman add $key)"
                    return 1
                fi ;;
        remove) verb=Removing
                # A failed install often leaves download data behind but does
                # not satisfy the normal install check.  Still run the
                # registry's removal steps in that case: they are written to
                # be safe when the package itself is already absent.
                if (( ! inst )); then
                    warn "$title is not installed; removing any incomplete"\
" download instead."
                fi
                if (( ! ASSUME_YES )) && [[ -t 0 ]]; then
                    printf 'Remove %s and any incomplete download? [y/FS4/N] ' "$title"
                    read_confirm; ans=$?
                    echo
                    (( ans == 0 )) || { echo "Cancelled."; return 1; }
                fi ;;
    esac

    printf '%s%s %s (%s)...%s\n' "$O_HEAD" "$verb" "$title" "$key" "$O_RST"
    run_steps "$key" "$action" || return 1

    if [[ $action == add || $action == update ]] && ! is_installed "$key"; then
        warn "Steps finished, but the install check for $title still fails."
        return 1
    fi
    if [[ $action == remove ]] && is_installed "$key"; then
        err "$title is still installed after removal. The saved manifest was preserved."
        return 1
    fi

    case $action in
        add)    record_install "$key"; ok "$title installed."; print_notes "$key" ;;
        update) ok "$title updated." ;;
        remove) record_removal "$key" || return 1
                if (( inst )); then
                    ok "$title removed."
                else
                    ok "$title incomplete-download cleanup finished."
                fi ;;
    esac
    return 0
}

# Launch an installed app using the "run" command from REGISTRY.json.
run_app() {
    local key=$1 title cmd HOME="$HOME" keyboard_wrapper="$APPMAN_DIR/../recovery/with_keyboard.sh"
    title=$(reg get "$key" title)
    is_installed "$key" || {
        err "$title is not installed (use: appman add $key)"
        return 1
    }
    if [[ $APPMAN_DATA_ONLY == 1 ]]; then
        prepare_data_home || return 1
    fi
    cmd=$(reg get "$key" run)
    [[ -n $cmd ]] || {
        err "REGISTRY.json has no 'run' command for '$key'"
        return 1
    }
    if [[ -f $keyboard_wrapper && $(reg get "$key" native_keyboard) == yes ]]; then
        bash "$keyboard_wrapper" bash -c "$cmd"
    else
        bash -c "$cmd"
    fi
}

cmd_run() {
    local key
    (( $# == 1 )) || { err "Usage: appman run <app_name>"; exit 1; }
    key=$(resolve_app "$1") || exit 1
    run_app "$key"
    exit $?
}

cmd_list() {
    local k t d s
    while IFS=$'\t' read -r k t d; do
        if is_installed "$k"; then
            s="${O_OK}installed    ${O_RST}"
        else
            s="not installed"
        fi
        printf '%-10s %s  %s\n' "$k" "$s" "$d"
    done < <(reg list)
}

cmd_manifest() {
    local sub=${1:-list} key keys=()
    case $sub in
        list|show)
            if [[ ! -f $APPMAN_MANIFEST ]]; then
                printf '%s\n' \
                    'No saved Appman manifest yet. It will be created after '\
'appman add.'
                return 0
            fi
            manifest list
            ;;
        sync)
            while IFS=$'\t' read -r key _; do
                [[ $key == calculator ]] && continue
                is_installed "$key" && keys+=("$key")
            done < <(reg list)
            manifest set "${keys[@]}" || return 1
            printf 'Saved %d installed app(s) to %s\n' \
                "${#keys[@]}" "$APPMAN_MANIFEST"
            ;;
        *)
            err "Usage: appman manifest [list|sync]"
            return 1
            ;;
    esac
}

cmd_restore() {
    local key rc=0 keys=()
    [[ $# -eq 0 ]] || { err "Usage: appman restore"; return 1; }
    if [[ ! -f $APPMAN_MANIFEST ]]; then
        err "No Appman manifest found at $APPMAN_MANIFEST"
        return 1
    fi
    mapfile -t keys < <(manifest list) || return 1
    (( ${#keys[@]} )) || {
        warn "The Appman manifest has no saved apps."
        return 0
    }
    for key in "${keys[@]}"; do
        if resolve_app "$key" >/dev/null; then
            perform add "$key" || rc=1
        else
            warn "Skipping '$key': it is not in this bundle's REGISTRY.json"
            rc=1
        fi
    done
    return "$rc"
}

# cmd_apps ACTION NAME...   (also handles -y/--yes)
cmd_apps() {
    local action=$1 name key rc=0 names=()
    shift
    for name in "$@"; do
        case $name in
            -y|--yes) ASSUME_YES=1 ;;
            *) names+=("$name") ;;
        esac
    done
    if (( ${#names[@]} == 0 )); then
        err "Usage: appman $action <app_name>"
        exit 1
    fi
    for name in "${names[@]}"; do
        key=$(resolve_app "$name") || { rc=1; continue; }
        if [[ $action == info ]]; then
            print_notes "$key"
        else
            perform "$action" "$key" || rc=1
        fi
    done
    exit "$rc"
}

cmd_alias() {
    local rc="$HOME/.bashrc"
    if grep -qs '^alias appman=' "$rc"; then
        ok "The appman alias is already in $rc"
    else
        printf "\n# AppMan\nalias appman='%s'\n" "$SELF" >> "$rc"
        ok "Added alias to $rc - run: source ~/.bashrc"
    fi
}

# ---------------------------------------------------------------- help ------
help_page() {
    local B=$O_HEAD R=$O_RST k t d
    {
        printf '%sAPPMAN%s %s - app manager for the Artemis\n\n' \
            "$B" "$R" "$(version)"
        printf '%sUSAGE%s\n  appman [command] [app_name]\n\n' "$B" "$R"
        printf '%sCOMMANDS%s\n' "$B" "$R"
        printf '  %-26s %s\n' \
            "appman"                   "Open the interactive TUI" \
            "appman version"           "Print the version number (from README.md)" \
            "appman help"              "Show this help page" \
            "appman list"              "List all apps and whether they are "\
"installed" \
            "appman add <app_name>"    "Install app_name (runs its install script)" \
            "appman update <app_name>" "Install updates for app_name" \
            "appman remove <app_name>" "Remove app_name or its incomplete "\
"download (asks first; -y skips)" \
            "appman run <app_name>"    "Launch an installed app" \
            "appman info <app_name>"   "Re-print the setup notes for app_name" \
            "appman manifest [sync]"   "Show saved apps, or import currently "\
"installed registry apps" \
            "appman restore"           "Reinstall apps listed in the saved manifest" \
            "appman alias"             "Add the 'appman' alias to ~/.bashrc" \
        printf '\n%sAPPS%s  (from REGISTRY.json)\n' "$B" "$R"
        if command -v python3 >/dev/null 2>&1; then
            while IFS=$'\t' read -r k t d; do
                printf '  %-10s %s\n' "$k" "$d"
            done < <(reg list 2>/dev/null)
        fi
        printf '\n%sTUI KEYS%s\n' "$B" "$R"
        printf '  %s\n' \
            "1-5   pick an app: a add / u update / r remove / l launch / "\
"i info / b back" \
            "n / p next / previous page      0   exit"
        printf '\n%sNOTES%s\n' "$B" "$R"
        printf '  Install steps may use sudo and will ask for your password.\n'
        printf '  Installed apps are saved in %s for bundle restoration.\n' \
            "$APPMAN_MANIFEST"
        printf '%s\n' \
            '  Set APPMAN_STATE_DIR to use a different persistent storage location.'
        printf '  Add apps by editing REGISTRY.json: title, description, aliases,\n'
        printf '  check, add, update, remove, run and notes. Remove steps must\n'
        printf '  also be safe when an install was interrupted.\n'
    } | if [[ -t 1 ]] && command -v less >/dev/null 2>&1; then
        less -RFX
    else
        cat
    fi
}

# ---------------------------------------------------------------- TUI -------
K=() T=() D=() INST=()
PAGE=0
MAIN_SELECTED=0
MSG='' MSG_CLR=''
DRAWN=0
GROUP=''
DOWNLOADED_ONLY=0
LAST_APP=''

read_menu_key() {
    local suffix=''
    IFS= read -rsn1 -t 1 key
    rc=$?
    if [[ $key != $'\e' ]]; then
        return
    fi
    # Read complete terminal sequences a byte at a time. Footswitch input can
    # arrive in fragments, especially while the display is being redrawn.
    local char
    while IFS= read -rsn1 -t 0.3 char; do
        suffix+=$char
        case $suffix in
            '['|'[2'|'[3'|'[25'|'[26'|'[28'|'[29'|'[31') ;;
            *) break ;;
        esac
    done
    case $suffix in
        '[25~') key=FS1 ;;
        '[26~') key=FS2 ;;
        '[28~') key=FS3 ;;
        '[29~') key=FS4 ;;
        '[31~') key=FS5 ;;
        '[A') key=UP ;;
        '[B') key=DOWN ;;
        *) key=ESC ;;
    esac
    rc=0
}

spaces() { printf '%*s' "$1" ''; }

repeat() {
    local i s=''
    for ((i = 0; i < $2; i++)); do s+=$1; done
    printf '%s' "$s"
}

hr() {
    printf '%s%s%s%s%s\n' "$(spaces "$MARGIN")" "$C_BORDER" "$1" \
        "$(repeat "$HZ" "$INNER")" "$2$RST"
}

lrow() {
    local l=$1 plain=$2 colored=$3 r
    r=$(( INNER - l - ${#plain} ))
    (( r < 0 )) && r=0
    printf '%s%s%s%s%s%s%s\n' "$(spaces "$MARGIN")" "$C_BORDER$VT$RST" \
        "$(spaces "$l")" "$colored" "$RST" "$(spaces "$r")" "$C_BORDER$VT$RST"
}

crow() {
    lrow 1 "$1" "$2"
}

load_apps() {
    (( DRAWN )) && busy_start "${STATUS_ROW:-0}" "${W:-0}" "${BUSY_POSITION:-right}"
    local k t d keys=()
    case $GROUP in
        Utility) keys=(btop files vnc calculator) ;;
        Music) keys=(musescore4 mixing-station) ;;
        Gaming) keys=(steam retroarch pc ps) ;;
        *) keys=(btop files vnc calculator musescore4 mixing-station steam retroarch pc ps) ;;
    esac
    K=() T=() D=() INST=()
    for k in "${keys[@]}"; do
        if (( DOWNLOADED_ONLY )) && ! is_installed "$k"; then continue; fi
        t=$(reg get "$k" title); d=$(reg get "$k" description)
        [[ -n $t ]] || continue
        K+=("$k") T+=("$t") D+=("$d")
    done
    refresh_status
    busy_stop
}

refresh_status() {
    local i
    INST=()
    for i in "${!K[@]}"; do
        if is_installed "${K[i]}"; then INST[i]=1; else INST[i]=0; fi
    done
}

# Items are groups at the root, or apps with a Back item in a group.
item_count() {
    if [[ -z $GROUP ]] && (( ! DOWNLOADED_ONLY )); then echo 3
    else echo $(( ${#K[@]} + 1 )); fi
}
page_count() { echo $(( ($(item_count) + PAGE_SIZE - 1) / PAGE_SIZE )); }
main_menu_count() { echo $(( $(item_count) + 6 )); }

storage_brief() {
    local data root
    data=$(df -P /data 2>/dev/null | awk 'NR == 2 {print $5}')
    root=$(df -P / 2>/dev/null | awk 'NR == 2 {print $5}')
    printf 'data %s  root %s' "${data:-?}" "${root:-?}"
}

storage_panel() {
    local mount label percent blocks empty bar rest
    STORAGE_PANEL=('' STORAGE)
    for mount in /data /; do
        [[ $mount == /data ]] && label=data || label=root
        percent=$(df -P "$mount" 2>/dev/null | awk 'NR == 2 {print $5}')
        percent=${percent:-?}
        percent=${percent%%%}
        if [[ $percent =~ ^[0-9]+$ ]]; then
            blocks=$(( percent * 8 / 100 ))
            empty=$(( 8 - blocks ))
            printf -v bar '%*s' "$blocks" ''; bar=${bar// /#}
            printf -v rest '%*s' "$empty" ''; rest=${rest// /-}
            STORAGE_PANEL+=("${label} ${percent}% [${bar}${rest}]")
        else
            STORAGE_PANEL+=("${label} unavailable")
        fi
    done
    STORAGE_PANEL+=('')
}

move_main_selection() {
    local count
    count=$(main_menu_count)
    MAIN_SELECTED=$(( MAIN_SELECTED + $1 ))
    if (( MAIN_SELECTED < 0 )); then
        MAIN_SELECTED=$(( count - 1 ))
    elif (( MAIN_SELECTED >= count )); then
        MAIN_SELECTED=0
    fi
    if (( MAIN_SELECTED >= 3 && MAIN_SELECTED < 3 + $(item_count) )); then
        PAGE=$(( (MAIN_SELECTED - 3) / PAGE_SIZE ))
    fi
}

geometry() {
    local cols
    cols=$(tput cols 2>/dev/null || echo 80)
    # The Launchpad terminal already sizes its PTY to its visible xterm grid.
    # Use that whole grid rather than retaining the old 72-column console cap.
    W=$cols
    INNER=$(( W - 2 ))
    MARGIN=0
}

logo_rows() {
    local i line right combined padding
    local left_col=56 right_col=$(( INNER - 58 ))
    storage_panel
    for i in 0 1 2 3 4; do
        line="${LA[i]}${LP[i]}${LP[i]}${LM[i]}${LA[i]}${LN[i]}"
        right=${STORAGE_PANEL[i]:0:right_col}
        printf -v combined '%-*s %s' "$left_col" "$line" "$right"
        padding=$(( left_col - ${#line} ))
        lrow 1 "$combined" "${GRAD[i]}${line}${RST}$(spaces "$padding") "\
"${C_DIM}${right}"
    done

}

# draw PROMPT_TEXT
draw() {
    local prompt=$1 i n start end status clock pages msg frame marker rowclr name desc idx
    local stat statclr plain colored available name_width=0
    local controls control_colored cell cell_width installed=0 msg_colored nameclr
    local highlight_start=${ACTION_HIGHLIGHT_START:--1} highlight_len=${ACTION_HIGHLIGHT_LEN:-0}
    geometry
    for i in "${!INST[@]}"; do (( installed += INST[i] )); done
    pages=$(page_count)
    status="${GROUP:-Apps} | ${installed} installed | $(storage_brief)"
    (( DOWNLOADED_ONLY )) && status="Downloaded only | ${installed} installed | $(storage_brief)"
    (( pages > 1 )) && status+=" | page $((PAGE + 1))/${pages}"
    clock=$(date +%H:%M:%S)
    status=${status:0:INNER-${#clock}-1}
    printf -v status '%-*s%s' "$((INNER - ${#clock} - 1))" "$status" "$clock"
    msg=${MSG:0:INNER-2}
    msg_colored="${MSG_CLR}${msg}"
    if (( highlight_start >= 0 && highlight_start < ${#msg} )); then
        msg_colored="${MSG_CLR}${msg:0:highlight_start}${C_PROMPT}\e[7m${msg:highlight_start:highlight_len}${RST}${MSG_CLR}${msg:highlight_start+highlight_len}"
        msg_colored=${msg_colored/\e[7m/$'\e[7m'}
    fi
    for i in "${!T[@]}"; do (( ${#T[i]} > name_width )) && name_width=${#T[i]}; done
    start=$(( PAGE * PAGE_SIZE )); end=$(( start + PAGE_SIZE ))
    (( end > $(item_count) )) && end=$(item_count)
    frame=$(
        hr "$TL" "$TR"
        logo_rows
        crow "" ""
        controls=''; control_colored=''; cell_width=$(( (INNER - 2) / 3 ))
        for n in 0 1 2; do
            marker=' '; rowclr=$C_LABEL
            (( MAIN_SELECTED == n )) && { marker='>'; rowclr=$C_PROMPT; }
            case $n in 0) name=Exit ;; 1) name=Help ;; 2) name=Clock ;; esac
            printf -v cell '%-*s' "$cell_width" "${marker} ${n}: ${name}"
            controls+=$cell; control_colored+="${rowclr}${cell}${RST}"
        done
        lrow 1 "$controls" "$control_colored"
        for ((i=start; i<end; i++)); do
            marker=' '; rowclr=$C_LABEL
            (( MAIN_SELECTED == i + 3 )) && { marker='>'; rowclr=$C_PROMPT; }
            n=$((i - start + 3))
            desc=''; stat=''; statclr=$C_DIM; nameclr=$C_LABEL
            if [[ -z $GROUP ]] && (( ! DOWNLOADED_ONLY )); then
                case $i in 0) name=Utility ;; 1) name=Music ;; 2) name=Gaming ;; esac
                desc='>'
            elif (( i == 0 )); then name=Back; nameclr=$C_BACK
            else
                idx=$((i-1)); printf -v name '%-*s' "$name_width" "${T[idx]}"
                if (( INST[idx] )); then stat='installed    '; statclr=$C_GOOD
                else stat='not installed'; fi
                desc=${D[idx]}
            fi
            plain="${marker} ${n}: ${name} ${stat} ${desc}"
            available=$(( INNER - 2 - ${#plain} + ${#desc} ))
            (( available < 0 )) && available=0
            desc=${desc:0:available}
            plain="${marker} ${n}: ${name} ${stat} ${desc}"
            colored="${rowclr}${marker}${RST} ${C_NUM}${n}${C_DIM}:${RST} ${nameclr}${name}${RST} ${statclr}${stat}${RST} ${C_DIM}${desc}"
            lrow 1 "$plain" "$colored"
        done
        controls=''; control_colored=''
        for n in 0 1 2; do
            marker=' '; rowclr=$C_LABEL
            (( MAIN_SELECTED == 3 + $(item_count) + n )) && { marker='>'; rowclr=$C_PROMPT; }
            case $n in 0) name='d: Downloaded Only'; (( DOWNLOADED_ONLY )) && name+=' [on]' ;; 1) name='r: Remove All' ;; 2) name='l: Launch' ;; esac
            printf -v cell '%-*s' "$cell_width" "${marker} ${name}"
            controls+=$cell; control_colored+="${rowclr}${cell}${RST}"
        done
        lrow 1 "$controls" "$control_colored"
        crow "$msg" "$msg_colored"
        hr "$ML" "$MR"
        crow "$status" "${C_DIM}${status}"
        hr "$BL" "$BR"
    )
    STATUS_ROW=$(($(printf '%s\n' "$frame" | wc -l) - 1))
    if (( DRAWN )); then printf '\e[H%s\n' "$frame"; else printf '\e[H\e[2J%s\n' "$frame"; DRAWN=1; fi
    printf '\e[J%s%s %s%s' "$(spaces "$MARGIN")" "$C_PROMPT" "$prompt" "$RST"
}

TUI_ACTION=''

choose_app_action() {
    local app_key=$1 title=$2 selected=0 key rc
    local -a labels=("Add" "Update" "Remove" "Launch" "Info" "Back")
    local -a actions=(add update remove launch info back)
    local ACTION_HIGHLIGHT_START ACTION_HIGHLIGHT_LEN i item
    if [[ $app_key == calculator ]]; then TUI_ACTION=launch; return 0; fi
    is_installed "$app_key" && selected=3

    while true; do
        MSG=''
        for i in "${!labels[@]}"; do
            item="$((i + 1)) ${labels[i]}"
            (( i == selected )) && { ACTION_HIGHLIGHT_START=${#MSG}; ACTION_HIGHLIGHT_LEN=${#item}; }
            MSG+="${item}  "
        done
        MSG+="| ${title}: ${labels[selected]}"
        MSG_CLR=$C_WARN
        draw '1-6 choose action  arrows move  Enter select  0 back: '
        read_menu_key
        (( rc > 128 )) && continue
        (( rc != 0 )) && quit
        case "$key" in
            FS1|FS3|UP)
                selected=$(( selected == 0 ? ${#labels[@]} - 1 : selected - 1 ))
                ;;
            FS2|FS5|DOWN) selected=$(( (selected + 1) % ${#labels[@]} )) ;;
            FS4|$'\r'|'')
                TUI_ACTION=${actions[selected]}
                [[ $TUI_ACTION == back ]] && return 1
                return 0
                ;;
            [1-6])
                TUI_ACTION=${actions[key-1]}
                [[ $TUI_ACTION == back ]] && return 1
                return 0
                ;;
            0|b|B) return 1 ;;
            ESC) ;;
        esac
    done
}

quit() {
    printf '\e[0m\e[H\e[2J'
    exit 0
}

read_confirm() {
    local key rc
    while true; do
        read_menu_key
        (( rc > 128 )) && continue
        (( rc != 0 )) && return 1
        case $key in FS4|y|Y) return 0 ;; *) return 1 ;; esac
    done
}

wait_key() {
    printf '\n%sPress any key to return...%s ' "$C_PROMPT" "$RST"
    local key rc
    while true; do
        read_menu_key
        (( rc > 128 )) && continue
        break
    done
}

# Leave the menu, run something on the plain terminal, then come back.
tui_run() {   # tui_run ACTION KEY
    local action=$1 key=$2 title
    title=$(reg get "$key" title)
    printf '\e[0m\e[H\e[2J'
    if [[ $action == info ]]; then
        printf '%s%s%s\n' "$C_LABEL" "$title" "$RST"
        print_notes "$key"
    elif perform "$action" "$key"; then
        MSG="${title}: ${action} finished"; MSG_CLR=$C_GOOD
    else
        MSG="${title}: ${action} did not complete"; MSG_CLR=$C_BAD
    fi
    wait_key
    refresh_status
}

tui_launch() {   # tui_launch KEY
    local key=$1 title rc
    title=$(reg get "$key" title)
    printf '\e[0m\e[H\e[2J'
    run_app "$key"
    rc=$?
    stty sane 2>/dev/null
    printf '\e[0m\e[?25h'
    if (( rc != 0 )); then
        MSG="${title} exited with code ${rc}"; MSG_CLR=$C_BAD
        wait_key
    else
        MSG="${title} closed"; MSG_CLR=$C_GOOD
    fi
}

# Stop Guitarix and prevent its Artemis services from restarting this boot.
tui_kill_guitarix() {
    printf '\e[0m\e[H\e[2J'
    if bash "$APPMAN_DIR/bin/mask_guitarix.sh"; then
        MSG='Guitarix stopped and runtime-masked'; MSG_CLR=$C_GOOD
    else
        MSG='Could not stop Guitarix'; MSG_CLR=$C_BAD
    fi
    wait_key
}

clock_glyph() { # GLYPH ROW
    case "$1:$2" in
        0:0) printf ' ███ ' ;; 0:1|0:2|0:3) printf '█   █' ;; 0:4) printf ' ███ ' ;;
        1:0) printf '  █  ' ;; 1:1|1:2|1:3|1:4) printf '  █  ' ;;
        2:0|2:2|2:4) printf ' ███ ' ;; 2:1) printf '    █' ;; 2:3) printf '█    ' ;;
        3:0|3:2|3:4) printf ' ███ ' ;; 3:1|3:3) printf '    █' ;;
        4:0|4:2) printf '█   █' ;; 4:1) printf ' ████' ;; 4:3|4:4) printf '    █' ;;
        5:0|5:2|5:4) printf ' ███ ' ;; 5:1) printf '█    ' ;; 5:3) printf '    █' ;;
        6:0|6:2|6:4) printf ' ███ ' ;; 6:1|6:3) printf '█    ' ;; 6:4) printf ' ███ ' ;;
        7:0) printf '█████' ;; 7:1|7:2|7:3|7:4) printf '    █' ;;
        8:0|8:2|8:4) printf ' ███ ' ;; 8:1|8:3) printf '█   █' ;;
        9:0|9:2|9:4) printf ' ███ ' ;; 9:1) printf '█   █' ;; 9:3) printf '    █' ;;
        ::1|::3) printf '  █  ' ;; ::*) printf '     ' ;;
    esac
}

clock_tui() (
    local key rc clock_tty
    local -a clock_args=()
    clock_tty=$(stty -g 2>/dev/null) || clock_tty=''
    # read -s only suppresses echo while waiting for input. Keep echo off
    # during rendering too, so typing can never draw over the clock.
    [[ -z $clock_tty ]] || stty -echo
    trap '[[ -z $clock_tty ]] || stty "$clock_tty" 2>/dev/null; printf "\e[?25h"' EXIT
    trap 'exit 130' INT TERM
    printf '\e[?25l'
    while true; do
        APPMAN_STATE_DIR="$APPMAN_STATE_DIR" python3 "$APPMAN_DIR/bin/clock.py" "${clock_args[@]}"
        clock_args=()
        read_menu_key
        (( rc > 128 )) && continue
        (( rc != 0 )) && return
        case $key in
            FS1) clock_args=(--cycle top) ;;
            FS2) clock_args=(--cycle bottom) ;;
            FS3|FS4|FS5|ESC) return 0 ;;
        esac
    done
)


toggle_downloaded() {
    DOWNLOADED_ONLY=$((1-DOWNLOADED_ONLY)); GROUP=''; PAGE=0; MAIN_SELECTED=3; LAST_APP=''
    load_apps; DRAWN=0
}

selected_app() {
    local idx=$((MAIN_SELECTED-4))
    [[ -n $GROUP || $DOWNLOADED_ONLY == 1 ]] && (( idx >= 0 && idx < ${#K[@]} )) || return 1
    app_key=${K[idx]}
    LAST_APP=$app_key
}

tui_remove_all() {
    local key answer failed=0 keys=()
    while IFS=$'\t' read -r key _; do
        [[ -n $(reg get "$key" remove) ]] && is_installed "$key" && keys+=("$key")
    done < <(reg list)
    if (( ! ${#keys[@]} )); then MSG='No installed apps to remove'; MSG_CLR=$C_WARN; return; fi
    printf '\e[0m\e[H\e[2JRemove all %d installed apps? [y/FS4/N] ' "${#keys[@]}"
    read_confirm; answer=$?; echo
    (( answer == 0 )) || { MSG='Remove All cancelled'; MSG_CLR=$C_WARN; return; }
    for key in "${keys[@]}"; do ASSUME_YES=1 perform remove "$key" || failed=1; done
    if (( failed )); then MSG='Some apps could not be removed'; MSG_CLR=$C_BAD
    else MSG='Installed apps removed'; MSG_CLR=$C_GOOD; fi
    wait_key; load_apps; DRAWN=0
}

tui() {
    local key idx pages count rc app_key item
    [[ -t 0 && -t 1 ]] || { err "appman's TUI must be run from an interactive terminal."; exit 1; }
    reg list >/dev/null || exit 2
    geometry
    printf '\e[H\e[2J'
    hr "$TL" "$TR"
    crow 'Loading AppMan...' "${C_DIM}Loading AppMan..."
    crow '' ''
    hr "$BL" "$BR"
    STATUS_ROW=3 DRAWN=1 BUSY_POSITION=center
    load_apps
    BUSY_POSITION=right DRAWN=0
    trap 'busy_stop; printf "\e[0m\e[?25h"' EXIT
    trap 'exit 130' INT TERM
    trap ':' WINCH
    printf '\e[?25h'
    while true; do
        pages=$(page_count); (( PAGE >= pages )) && PAGE=$(( pages > 0 ? pages - 1 : 0 ))
        count=$(main_menu_count); (( MAIN_SELECTED >= count )) && MAIN_SELECTED=$((count-1))
        selected_app || true
        draw '0-9 choose  n/p page  d downloaded  r remove all  l launch: '
        read_menu_key
        if (( rc > 128 )); then continue; elif (( rc != 0 )); then quit; fi
        MSG=''; MSG_CLR=''
        # Numbers address the visible page, just as they did in the original
        # launcher. Translate them into the same selection path as FS4.
        case $key in
            1|2) MAIN_SELECTED=$key; key=$'\r' ;;
            [3-9])
                idx=$(( PAGE * PAGE_SIZE + key - 3 ))
                if (( idx < $(item_count) )); then
                    MAIN_SELECTED=$((idx + 3)); key=$'\r'
                else continue; fi ;;
            d|D) MAIN_SELECTED=$((3 + $(item_count))); key=$'\r' ;;
            r|R) MAIN_SELECTED=$((4 + $(item_count))); key=$'\r' ;;
            l|L) MAIN_SELECTED=$((5 + $(item_count))); key=$'\r' ;;
            n|N) if (( PAGE + 1 < pages )); then PAGE=$((PAGE + 1)); MAIN_SELECTED=$((3 + PAGE * PAGE_SIZE)); fi; continue ;;
            p|P) if (( PAGE > 0 )); then PAGE=$((PAGE - 1)); MAIN_SELECTED=$((3 + PAGE * PAGE_SIZE)); fi; continue ;;
        esac
        case "$key" in
            0) if [[ -n $GROUP ]] || (( DOWNLOADED_ONLY )); then GROUP=''; DOWNLOADED_ONLY=0; PAGE=0; MAIN_SELECTED=3; load_apps; DRAWN=0; else quit; fi ;;
            FS1|UP) move_main_selection -1 ;;
            FS2|DOWN) move_main_selection 1 ;;
            FS3) toggle_downloaded ;;
            FS5) if selected_app; then tui_launch "$app_key"; DRAWN=0; else MSG='Select an app to launch'; MSG_CLR=$C_WARN; fi ;;
            FS4|$'\r'|'')
                item=$(( MAIN_SELECTED - 3 ))
                if (( MAIN_SELECTED == 0 )); then quit
                elif (( MAIN_SELECTED == 1 )); then help_page; wait_key; DRAWN=0
                elif (( MAIN_SELECTED == 2 )); then clock_tui; DRAWN=0
                elif (( item >= $(item_count) )); then
                    case $(( item - $(item_count) )) in
                        0) toggle_downloaded ;;
                        1) tui_remove_all ;;
                        2) if [[ -n $LAST_APP ]]; then tui_launch "$LAST_APP"; DRAWN=0; else MSG='Select an app first'; MSG_CLR=$C_WARN; fi ;;
                    esac
                elif [[ -z $GROUP ]] && (( ! DOWNLOADED_ONLY )); then
                    case $item in 0) GROUP=Utility ;; 1) GROUP=Music ;; 2) GROUP=Gaming ;; esac
                    PAGE=0; MAIN_SELECTED=3; LAST_APP=''; load_apps; DRAWN=0
                elif (( item == 0 )); then
                    GROUP=''; DOWNLOADED_ONLY=0; PAGE=0; MAIN_SELECTED=3; load_apps; DRAWN=0
                elif selected_app && choose_app_action "$app_key" "${T[item-1]}"; then
                    case $TUI_ACTION in add|update|remove|info) tui_run "$TUI_ACTION" "$app_key" ;; launch) tui_launch "$app_key" ;; esac
                    load_apps; DRAWN=0
                fi ;;
            ESC) ;;
        esac
    done
}

# ---------------------------------------------------------------- main ------
main() {
    local cmd=${1:-}
    [[ $# -gt 0 ]] && shift

    case "$cmd" in
        version|-v|--version) version; exit 0 ;;
        help|-h|--help)       help_page; exit 0 ;;
    esac


    need_python
    export APPMAN_DATA_ONLY=0
    if ! python3 -I "$APPMAN_DIR/bin/package_policy.py" --system; then
        export APPMAN_DATA_ONLY=1
    fi

    case "$cmd" in
        '')                     tui ;;
        run)                    cmd_run "$@" ;;
        list)                   cmd_list ;;
        manifest)               cmd_manifest "$@" ;;
        restore)                cmd_restore "$@" ;;
        alias)                  cmd_alias ;;
        add|update|remove|info) cmd_apps "$cmd" "$@" ;;
        *)
            err "Unknown command '$cmd'. Try: appman help"
            exit 1
            ;;
    esac
}

main "$@"
