#!/usr/bin/env bash
# =============================================================================
#  hist-plus.sh — improved, unified shell history for bash (and zsh)
#
#  Format:   ID DAY DD/MM/YY HH:MM:SS COMMAND [PTY] ($?)
#  Example:  331 MON 25/12/02 13:37:32 cat file.txt [TTY 1] (0)
#
#  Every shell (any terminal, tty, pty, ssh session) writes to the SAME file,
#  following bash's own history rules:
#    - HISTCONTROL  (ignorespace, ignoredups, ignoreboth, erasedups)
#    - HISTIGNORE   (ignored patterns)
#    - HISTSIZE     (how many entries are shown by default)
#    - HISTFILESIZE (maximum number of entries kept in the file)
#
#  INSTALL: add this as the LAST line of ~/.bashrc (or ~/.zshrc)
#      source /path/to/hist-plus.sh
#
#  USAGE:
#      hist                 show the last $HISTSIZE entries
#      hist 20              show the last 20
#      hist -a              show every entry
#      hist -g ssh          filter commands matching "ssh" (extended regex)
#      hist -t "PTS 3"      filter by terminal
#      hist -d 25/12/02     filter by date
#      hist -e              only commands that failed ($? != 0)
#      hist -n              no colors
#      hist !N              run entry N (like bash's !)
#      hist !-N / hist !!   Nth entry from the end / the last one
#      hist !text           last entry starting with "text"
#      hist !?text          last entry containing "text"
#      hist !N:p            print only, do not run
#      hist --import        import the old $HISTFILE
#      hist --diag          check that recording is working
#      hist --clear         erase the unified history
#      hist -h              help
#
#  It also works when executed directly:  ./hist-plus.sh 20
# =============================================================================

# =============================================================================
#  ZSH SUPPORT
#  Under zsh this script only records commands (zshaddhistory + precmd hooks).
#  Display is done by running this same file with bash, available on any Linux.
#  zsh rules honored: HIST_IGNORE_SPACE, HIST_IGNORE_DUPS, HIST_IGNORE_ALL_DUPS,
#  HIST_SAVE_NO_DUPS, HIST_NO_STORE, HISTORY_IGNORE, SAVEHIST (file maximum)
#  and HISTSIZE (how many lines hist shows).
# =============================================================================
if [ -n "${ZSH_VERSION-}" ]; then
    autoload -Uz add-zsh-hook
    zmodload zsh/datetime 2>/dev/null
    zmodload zsh/system   2>/dev/null

    typeset -g HP_FILE="${HP_FILE:-${XDG_STATE_HOME:-$HOME/.local/state}/hist-plus/history}"
    typeset -g HP_SCRIPT="${${(%):-%x}:A}"
    typeset -g HP_SYNC_NATIVE="${HP_SYNC_NATIVE:-1}"
    mkdir -p "${HP_FILE%/*}" 2>/dev/null
    [ -e "$HP_FILE" ] || { : >> "$HP_FILE"; chmod 600 "$HP_FILE"; }

    case "$TTY" in
        /dev/pts/*)      typeset -g __hp_tty="PTS ${TTY#/dev/pts/}" ;;
        /dev/ttyS[0-9]*) typeset -g __hp_tty="SERIAL ${TTY#/dev/ttyS}" ;;
        /dev/tty[0-9]*)  typeset -g __hp_tty="TTY ${TTY#/dev/tty}" ;;
        /dev/console)    typeset -g __hp_tty="CONSOLE" ;;
        "")              typeset -g __hp_tty="NO TTY" ;;
        *)               typeset -g __hp_tty="${(U)TTY#/dev/}" ;;
    esac
    [ -n "${SSH_CONNECTION-}" ] && __hp_tty="$__hp_tty SSH"

    __hp_zaddhist() {
        emulate -L zsh
        local sep=$'\x1f' cmd="${1%$'\n'}"
        [[ -z "${cmd//[[:space:]]/}" ]] && return 0
        [[ -o histignorespace && "$cmd" == ' '* ]] && return 0
        if [[ -o histnostore ]]; then
            [[ "$cmd" == history || "$cmd" == history\ * || "$cmd" == fc || "$cmd" == fc\ * ]] && return 0
        fi
        [[ -n "${HISTORY_IGNORE-}" && "$cmd" == ${~HISTORY_IGNORE} ]] && return 0
        # keep it pending; precmd writes it once the exit status ($?) is known
        typeset -g __hp_pending="${EPOCHSECONDS:-$(date +%s)}$sep${cmd//$'\n'/$'\x1e'}"
        return 0
    }

    __hp_zprecmd() {
        local status_code=$?
        emulate -L zsh
        [[ -n "${__hp_pending-}" ]] || return $status_code
        local sep=$'\x1f' last limit count fd=''
        local ep="${__hp_pending%%$sep*}" cmd="${__hp_pending#*$sep}"
        unset __hp_pending

        zsystem flock -t 2 -f fd "$HP_FILE.lock" 2>/dev/null
        if [[ -o histignoredups && -s "$HP_FILE" ]]; then
            last="$(tail -n 1 "$HP_FILE")"
            last="${last#*$sep*$sep}"; last="${last%%$sep*}"
            if [[ "$last" == "$cmd" ]]; then
                [[ -n "$fd" ]] && exec {fd}>&-
                return $status_code
            fi
        fi
        if [[ ( -o histignorealldups || -o histsavenodups ) && -s "$HP_FILE" ]]; then
            HP_CMD="$cmd" awk -F"$sep" '$3 != ENVIRON["HP_CMD"]' "$HP_FILE" \
                > "$HP_FILE.tmp.$$" && mv -f "$HP_FILE.tmp.$$" "$HP_FILE"
        fi
        print -r -- "$ep$sep$__hp_tty$sep$cmd$sep$status_code" >> "$HP_FILE"
        limit="${SAVEHIST:-}"
        if [[ -n "$limit" && "$limit" != *[!0-9]* ]]; then
            count="$(wc -l < "$HP_FILE")"
            if (( count > limit )); then
                tail -n "$limit" "$HP_FILE" > "$HP_FILE.tmp.$$" && mv -f "$HP_FILE.tmp.$$" "$HP_FILE"
            fi
        fi
        [[ -n "$fd" ]] && exec {fd}>&-
        return $status_code
    }

    hist() {
        if [[ "${1-}" == '!'* ]]; then
            local c; c="$(HP_FILE="$HP_FILE" bash "$HP_SCRIPT" --resolve "${1#!}")" || return 1
            print -r -- "$c" >&2; print -s -- "$c"; eval "$c"; return
        fi
        HP_FILE="$HP_FILE" HISTSIZE="$HISTSIZE" HISTFILESIZE="${SAVEHIST:-$HISTSIZE}" \
        HISTFILE="${HISTFILE:-$HOME/.zsh_history}" \
            bash "$HP_SCRIPT" "$@"
    }

    if [[ -o interactive ]]; then
        add-zsh-hook zshaddhistory __hp_zaddhist
        add-zsh-hook precmd __hp_zprecmd
        [ "$HP_SYNC_NATIVE" = 1 ] && setopt share_history
    fi
    return 0
fi

# ------------------------------------------------------------------ settings
: "${HP_FILE:=${XDG_STATE_HOME:-$HOME/.local/state}/hist-plus/history}"
: "${HP_SYNC_NATIVE:=1}"   # 1 = also sync the native history (up arrow) across shells

HP_SEP=$'\x1f'             # field separator inside the file
HP_NL=$'\x1e'              # stands in for newlines of multi-line commands
HP_DAYS=(SUN MON TUE WED THU FRI SAT)

# ---------------------------------------------------------- internal helpers

# Label for the current terminal: [TTY 1], [PTS 3], [SERIAL 0], [NO TTY]...
__hp_tty_label() {
    local t
    t=$(tty 2>/dev/null) || { printf 'NO TTY'; return; }
    case $t in
        /dev/pts/*)          printf 'PTS %s'    "${t#/dev/pts/}" ;;
        /dev/ttyS[0-9]*)     printf 'SERIAL %s' "${t#/dev/ttyS}" ;;
        /dev/tty[0-9]*)      printf 'TTY %s'    "${t#/dev/tty}" ;;
        /dev/ttys[0-9]*)     printf 'PTS %s'    "${t#/dev/ttys}" ;;   # macOS
        /dev/console)        printf 'CONSOLE' ;;
        *)                   t=${t#/dev/}; printf '%s' "${t^^}" ;;
    esac
}

# Maximum entries in the file (bash rule: HISTFILESIZE, else HISTSIZE, default 500).
# A negative value means unlimited; prints nothing in that case.
__hp_file_limit() {
    local l=${HISTFILESIZE-${HISTSIZE-500}}
    [[ $l =~ ^[0-9]+$ ]] && printf '%s' "$l"
}

# Lock (flock) so several shells never write at the same time
__hp_lock() {
    command -v flock >/dev/null 2>&1 || return 0
    exec {__hp_fd}>>"$HP_FILE.lock" && flock -x -w 2 "$__hp_fd"
}
__hp_unlock() {
    [[ -n ${__hp_fd-} ]] && { exec {__hp_fd}>&-; unset __hp_fd; }
    return 0
}

# Trim the file down to the allowed maximum
__hp_truncate() {
    local limit count
    limit=$(__hp_file_limit)
    [[ -z $limit ]] && return 0
    count=$(wc -l < "$HP_FILE" 2>/dev/null) || return 0
    if (( count > limit )); then
        tail -n "$limit" "$HP_FILE" > "$HP_FILE.tmp.$$" && mv -f "$HP_FILE.tmp.$$" "$HP_FILE"
    fi
}

# Append one entry to the unified file
__hp_write() {   # $1=epoch $2=tty $3=command $4=exit status
    local ep=$1 tt=$2 cmd=$3 status_code=$4
    cmd=${cmd//$'\n'/$HP_NL}

    __hp_lock
    # erasedups: drop earlier occurrences of the same command
    if [[ :$HISTCONTROL: == *:erasedups:* && -s $HP_FILE ]]; then
        HP_CMD=$cmd awk -F"$HP_SEP" '$3 != ENVIRON["HP_CMD"]' "$HP_FILE" \
            > "$HP_FILE.tmp.$$" && mv -f "$HP_FILE.tmp.$$" "$HP_FILE"
    fi
    printf '%s%s%s%s%s%s%s\n' "$ep" "$HP_SEP" "$tt" "$HP_SEP" "$cmd" "$HP_SEP" "$status_code" >> "$HP_FILE"
    __hp_truncate
    __hp_unlock
}

# Hook run before every prompt
__hp_hook() {
    local ret=$? line num ep cmd
    local HISTTIMEFORMAT='%s '

    line=$(builtin history 1)
    # format: "  123* 1700000000 command"
    line=${line#"${line%%[![:space:]]*}"}
    num=${line%%[!0-9]*}
    line=${line#"$num"}; line=${line#\*}; line=${line#"${line%%[![:space:]]*}"}
    ep=${line%%[!0-9]*}
    cmd=${line#"$ep"}; cmd=${cmd# }
    [[ -z $ep ]] && printf -v ep '%(%s)T' -1

    # Only record when bash actually added something to its history.
    # If the number did not change, HISTCONTROL/HISTIGNORE discarded the command.
    if [[ -n ${__hp_last_num-} && -n $num && $num != "$__hp_last_num" && -n $cmd ]]; then
        __hp_write "$ep" "$__hp_tty" "$cmd" "$ret"
    fi

    # Sync the native history (up arrow) across every open shell
    if [[ $HP_SYNC_NATIVE == 1 ]]; then
        builtin history -a
        builtin history -c
        builtin history -r
    fi

    line=$(HISTTIMEFORMAT= builtin history 1)
    line=${line#"${line%%[![:space:]]*}"}
    __hp_last_num=${line%%[!0-9]*}
    __hp_last_num=${__hp_last_num:-0}
    return $ret
}

__hp_help() {
    cat <<'EOF'
hist — improved, unified shell history

  hist [N]             last N entries (default: $HISTSIZE)
  hist -a              every entry
  hist -g PATTERN      filter commands (extended regex)
  hist -t TERMINAL     filter by terminal, e.g. -t "PTS 3"  or  -t TTY
  hist -d DD/MM/YY     filter by date
  hist -e              only commands that failed ($? other than 0)
  hist -n              no colors
  hist !N              run entry N (like bash's !)
  hist !-N / hist !!   Nth entry from the end / the last one
  hist !text           last entry starting with "text"
  hist !?text          last entry containing "text"
  hist !N:p            print only, do not run
  hist --import        import the old $HISTFILE (with timestamps, if any)
  hist --diag          check that recording is working
  hist --clear         erase the whole unified history
  hist -h              this help

File: $HP_FILE
EOF
}

# Resolve a "!"-style expression and print the command (already decoded)
#   N    -> entry N         -N   -> Nth from the end      !    -> last one
#   ?txt -> last one CONTAINING txt      txt -> last one STARTING with txt
__hp_resolve() {
    local expr=$1 total n=''
    [[ -s $HP_FILE ]] || return 1
    total=$(wc -l < "$HP_FILE")
    case $expr in
        '!')          n=$total ;;
        -[0-9]*)      n=$(( total + expr + 1 )) ;;
        [0-9]*)       [[ $expr =~ ^[0-9]+$ ]] && n=$expr ;;
    esac
    local cmd
    if [[ -n $n ]]; then
        (( n >= 1 && n <= total )) || return 1
        cmd=$(sed -n "${n}p" "$HP_FILE")
        cmd=${cmd#*"$HP_SEP"*"$HP_SEP"}
        cmd=${cmd%%"$HP_SEP"*}
    elif [[ $expr == '?'* ]]; then
        cmd=$(HP_P=${expr#\?} awk -F"$HP_SEP" 'index($3, ENVIRON["HP_P"]) {c=$3} END {print c}' "$HP_FILE")
    else
        cmd=$(HP_P=$expr awk -F"$HP_SEP" 'index($3, ENVIRON["HP_P"]) == 1 {c=$3} END {print c}' "$HP_FILE")
    fi
    [[ -n $cmd ]] || return 1
    printf '%s' "${cmd//$HP_NL/$'\n'}"
}

# hist !N — same as bash's "!", but using hist's IDs
__hp_bang() {
    local expr=$1 print_only=0 cmd
    [[ $expr == *:p ]] && { print_only=1; expr=${expr%:p}; }
    if ! cmd=$(__hp_resolve "$expr"); then
        echo "hist: !$expr: event not found" >&2
        return 1
    fi
    printf '%s\n' "$cmd" >&2        # bash also echoes the expanded command

    # Replace the "hist !N" line in the history with the real command (as ! does)
    if [[ $- == *i* ]]; then
        # history -s removes the last entry ("hist !N") before adding the new one
        builtin history -s -- "$cmd"
    fi
    (( print_only )) && return 0
    eval -- "$cmd"
}

# Which command words get the "!" protection: "hist" plus any alias that calls
# hist / this script (so "y !N" works too). Add more with HP_BANG_CMDS="y foo".
__hp_bang_names() {
    local base=${BASH_SOURCE[0]##*/} name val line aliases extra
    local names=" hist "
    for extra in ${HP_BANG_CMDS-}; do names+="$extra "; done
    aliases=$(builtin alias 2>/dev/null)
    while IFS= read -r line; do
        [[ $line == alias\ * ]] || continue
        name=${line#alias }; name=${name%%=*}
        val=${line#*=}
        if [[ $val == *"$base"* ]] || \
           [[ $val =~ (^|[^[:alnum:]_])hist([^[:alnum:]_]|$) ]]; then
            [[ " $names " == *" $name "* ]] || names+="$name "
        fi
    done <<< "$aliases"
    printf '%s' "$names"
}

__hp_build_bang_re() {
    local n re='' esc
    for n in $(__hp_bang_names); do
        esc=${n//[^A-Za-z0-9_]/}
        [[ -n $esc ]] && re+="${re:+|}$esc"
    done
    printf '%s' "${re:-hist}"
}

# Enter key: on a hist command ("hist !N", or an alias like "y !N"), escape every
# "!" so bash does NOT expand it with its own (separate, much larger) history
# numbering — hist then receives "!N" untouched and resolves it with its own IDs.
__hp_rl_escape() {
    local re="^([[:space:]]*($(__hp_build_bang_re))[[:space:]]+)!(.*)$"
    if [[ $READLINE_LINE =~ $re ]]; then
        READLINE_LINE="${BASH_REMATCH[1]}\\!${BASH_REMATCH[3]//!/\\!}"
        READLINE_POINT=${#READLINE_LINE}
    fi
}

__hp_diag() {
    local ok=$'\e[32mOK\e[0m' fail=$'\e[31mFAIL\e[0m'
    echo "Shell     : ${BASH_VERSION:+bash $BASH_VERSION}"
    echo "File      : $HP_FILE ($(wc -l < "$HP_FILE" 2>/dev/null || echo 0) entries)"
    echo "Terminal  : ${__hp_tty:-?}"
    if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
        echo "Loaded    : $fail  the script was EXECUTED; use:  source $0"
        return 1
    fi
    if [[ " ${PROMPT_COMMAND[*]-} ${precmd_functions[*]-} " == *__hp_hook* ]]; then
        echo "Hook      : $ok"
    else
        echo "Hook      : $fail  something overwrote PROMPT_COMMAND after the source."
        echo "            Put the 'source' line LAST in ~/.bashrc."
        echo "            Current PROMPT_COMMAND: ${PROMPT_COMMAND[*]-<empty>}"
    fi
    [[ -w $HP_FILE ]] && echo "Writable  : $ok" || echo "Writable  : $fail no permission on $HP_FILE"
    echo "HISTSIZE=${HISTSIZE-} HISTFILESIZE=${HISTFILESIZE-} HISTCONTROL=${HISTCONTROL-} HISTIGNORE=${HISTIGNORE-}"
}

__hp_import() {
    local src=${HISTFILE:-$HOME/.bash_history} ep line tmp tt='IMPORTED'
    [[ -r $src ]] || { echo "hist: cannot read $src" >&2; return 1; }
    printf -v ep '%(%s)T' "$(stat -c %Y "$src" 2>/dev/null || date +%s)"
    tmp=$HP_FILE.imp.$$
    : > "$tmp"
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line =~ ^#([0-9]{9,})$ ]]; then ep=${BASH_REMATCH[1]}; continue; fi
        # zsh extended format  ": 1700000000:0;command"
        if [[ $line =~ ^:\ ([0-9]+):[0-9]+\;(.*)$ ]]; then
            ep=${BASH_REMATCH[1]}; line=${BASH_REMATCH[2]}
        fi
        [[ -z $line ]] && continue
        printf '%s%s%s%s%s\n' "$ep" "$HP_SEP" "$tt" "$HP_SEP" "$line" >> "$tmp"
    done < "$src"
    __hp_lock
    [[ -f $HP_FILE ]] && cat "$HP_FILE" >> "$tmp"
    mv -f "$tmp" "$HP_FILE"
    __hp_truncate
    __hp_unlock
    echo "hist: imported $(wc -l < "$src") lines from $src"
}

# ------------------------------------------------------------ public command
hist() {
    local errors_only=0 count='' show_all=0 color=1 pattern='' term='' date_filter=''
    [[ -t 1 && -z ${NO_COLOR-} ]] || color=0

    while (( $# )); do
        case $1 in
            '!')               __hp_bang "${2:-!}"; return ;;      # hist ! 4
            '!'*)              __hp_bang "${1#!}"; return ;;       # hist !4
            -h|--help)         __hp_help; return 0 ;;
            -a|--all)          show_all=1 ;;
            -n|--no-color)     color=0 ;;
            -g|--grep)         pattern=$2; shift ;;
            -t|--tty)          term=$2; shift ;;
            -d|--date)         date_filter=$2; shift ;;
            -e|--errors)       errors_only=1 ;;
            --import)          __hp_import; return ;;
            --resolve)         __hp_resolve "$2"; return ;;
            --diag)            __hp_diag; return ;;
            --clear)
                read -rp "Erase the WHOLE unified history? [y/N] " answer
                [[ $answer == [yY]* ]] && : > "$HP_FILE" && echo "hist: cleared."
                return 0 ;;
            [0-9]*)            count=$1 ;;
            *) echo "hist: invalid option: $1 (see -h)" >&2; return 2 ;;
        esac
        shift
    done

    [[ -s $HP_FILE ]] || { echo "hist: history is empty ($HP_FILE)"; return 0; }

    # By default show $HISTSIZE entries (bash's rule for the in-memory history)
    if [[ -z $count && $show_all == 0 ]]; then
        count=${HISTSIZE-500}
        [[ $count =~ ^[0-9]+$ ]] || show_all=1
    fi
    # With a filter, scan everything and apply the limit at the end
    local filtered=0
    [[ -n $pattern$term$date_filter || $errors_only == 1 ]] && filtered=1

    # Colors: id, day, date, time, command, terminal, exit status
    local C_OK='' C_ERR='' C_ID='' C_DAY='' C_WEEKEND='' C_DATE='' C_TIME='' C_CMD='' C_TTY='' R=''
    if (( color )); then
        C_ID=$'\e[1;33m'       # yellow
        C_DAY=$'\e[1;35m'      # magenta  (weekdays)
        C_WEEKEND=$'\e[1;31m'  # red      (Saturday/Sunday)
        C_DATE=$'\e[36m'       # cyan
        C_TIME=$'\e[34m'       # blue
        C_CMD=$'\e[1;37m'      # white
        C_TTY=$'\e[1;33m'      # orange
        C_OK=$'\e[1;32m'       # $? = 0   green
        C_ERR=$'\e[1;31m'      # $? != 0  red
        R=$'\e[0m'
    fi

    local total start=1
    total=$(wc -l < "$HP_FILE")
    if (( ! show_all && ! filtered && count < total )); then
        start=$(( total - count + 1 ))
    fi

    local id=0 ep tt cmd status_code buf wday dmy hms day_color status_txt output=()
    while IFS="$HP_SEP" read -r ep tt cmd status_code; do
        (( ++id < start )) && continue
        [[ -n $pattern ]] && ! [[ $cmd =~ $pattern ]] && continue
        (( errors_only )) && [[ -z $status_code || $status_code == 0 ]] && continue
        [[ -n $term ]] && [[ ${tt^^} != *"${term^^}"* ]] && continue
        printf -v buf '%(%w|%d/%m/%y|%H:%M:%S)T' "$ep"
        wday=${buf%%|*}; buf=${buf#*|}; dmy=${buf%%|*}; hms=${buf#*|}
        [[ -n $date_filter && $dmy != "$date_filter" ]] && continue
        (( wday == 0 || wday == 6 )) && day_color=$C_WEEKEND || day_color=$C_DAY
        cmd=${cmd//$HP_NL/ ⏎ }
        if [[ -z $status_code ]]; then status_txt=''          # old/imported entry
        elif [[ $status_code == 0 ]]; then status_txt=" ${C_OK}(0)${R}"
        else status_txt=" ${C_ERR}(${status_code})${R}"; fi
        printf -v buf '%s%5d%s %s%s%s %s%s%s %s%s%s %s%s%s %s[%s]%s%s' \
            "$C_ID" "$id" "$R" "$day_color" "${HP_DAYS[wday]}" "$R" \
            "$C_DATE" "$dmy" "$R" "$C_TIME" "$hms" "$R" \
            "$C_CMD" "$cmd" "$R" "$C_TTY" "$tt" "$R" "$status_txt"
        output+=("$buf")
    done < "$HP_FILE"

    (( filtered && ! show_all && ${#output[@]} > count )) && output=("${output[@]: -count}")
    (( ${#output[@]} )) && printf '%s\n' "${output[@]}"
}

# ------------------------------------------------------------------- startup
mkdir -p "${HP_FILE%/*}" 2>/dev/null
touch "$HP_FILE" 2>/dev/null && chmod 600 "$HP_FILE" 2>/dev/null

# Executed directly (./hist-plus.sh 20) → display only
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    hist "$@"
    exit
fi

# Sourced into an interactive shell → install the hook
if [[ $- == *i* ]]; then
    shopt -s histappend           # never overwrite HISTFILE, only append
    __hp_tty=$(__hp_tty_label)
    [[ -n ${SSH_CONNECTION-} ]] && __hp_tty+=" SSH"
    unset __hp_last_num

    __hp_install() {
        # bash-preexec (bash-it, oh-my-bash, atuin...) rewrites PROMPT_COMMAND;
        # in that case the right place is precmd_functions
        if declare -p precmd_functions >/dev/null 2>&1 || declare -F __bp_install >/dev/null; then
            [[ " ${precmd_functions[*]-} " == *" __hp_hook "* ]] || precmd_functions=(__hp_hook "${precmd_functions[@]}")
        fi
        if [[ $(declare -p PROMPT_COMMAND 2>/dev/null) == "declare -a"* ]]; then
            [[ " ${PROMPT_COMMAND[*]} " == *__hp_hook* ]] || PROMPT_COMMAND=("__hp_hook" "${PROMPT_COMMAND[@]}")
        elif [[ ${PROMPT_COMMAND-} != *__hp_hook* ]]; then
            PROMPT_COMMAND="__hp_hook${PROMPT_COMMAND:+; $PROMPT_COMMAND}"
        fi
    }
    __hp_install

    # Makes "hist !N" work without quotes. Disable with HP_BANG_ENTER=0
    if [[ ${HP_BANG_ENTER:-1} == 1 && -o histexpand ]] && (( BASH_VERSINFO[0] >= 4 )); then
        bind -x '"\C-x\C-h": __hp_rl_escape' 2>/dev/null
        bind '"\C-m": "\C-x\C-h\C-j"' 2>/dev/null
        bind -m vi-insert -x '"\C-x\C-h": __hp_rl_escape' 2>/dev/null
        bind -m vi-insert '"\C-m": "\C-x\C-h\C-j"' 2>/dev/null
    fi
fi
