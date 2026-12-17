# shellcheck shell=bash
################################################################################
# CONFIG READER - AcmeFrag
# EN: reads KEY=value files, never sources them. Values are stored with
#     `printf -v` / `read -a` into names taken from the whitelist CONFIG_KEYS
#     (config.sh): no eval, no source, no declare on untrusted names.
# FR: lit des fichiers CLE=valeur sans jamais les sourcer. Les valeurs sont
#     rangées par `printf -v` / `read -a` dans des noms pris dans la liste
#     blanche CONFIG_KEYS (config.sh) : ni eval, ni source, ni declare sur un
#     nom non fiable.
#
# Precedence / Priorité : defaults < /etc < user file < environment < CLI
#   (--config FILE replaces both files / remplace les deux fichiers).
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# Origin of each key: default|/etc|user|env|cli|--config
# Origine de chaque clé. (-g : ce fichier est sourcé depuis une fonction)
declare -gA CONFIG_ORIGIN=()

# Result of kv_parse_line / Résultat de kv_parse_line
KV_KEY="" KV_VALUE=""

# EN: Parse ONE line of a KEY=value file. Independent of any key whitelist
#     (also reused for message catalogs).
#     Return 0: KV_KEY / KV_VALUE set. 1: blank or comment line, skipped.
#     2: malformed (no "=", or key is not an identifier).
#     Stripped: trailing CR, surrounding whitespace, one level of matching
#     single or double quotes. The value is otherwise taken literally.
# FR: Analyse UNE ligne d'un fichier CLE=valeur, sans liste blanche. Retour 0 :
#     KV_KEY / KV_VALUE posés ; 1 : ligne vide ou commentaire ; 2 : mal formée.
kv_parse_line() {
    local line="${1-}" key value
    KV_KEY="" KV_VALUE=""
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"      # left trim / coupe à gauche
    line="${line%"${line##*[![:space:]]}"}"      # right trim / coupe à droite
    [[ -z "$line" || "$line" == '#'* ]] && return 1
    [[ "$line" == *=* ]] || return 2
    key="${line%%=*}"
    value="${line#*=}"
    key="${key%"${key##*[![:space:]]}"}"
    [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 2
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    if (( ${#value} >= 2 )); then
        case "${value:0:1}${value: -1}" in
            "''"|'""') value="${value:1:${#value}-2}" ;;
        esac
    fi
    KV_KEY="$key" KV_VALUE="$value"
}

# Warning on stderr (stdout stays clean for --print-config)
# Avertissement sur stderr (stdout reste propre pour --print-config)
# EN: While CONFIG_QUIET is set (by main only: the process about to relaunch
#     itself under sudo), warnings are buffered, not printed: they are shown
#     once, by the process that does the work. If the process exits before the
#     relaunch (exec skips the EXIT trap), config_flush_warnings prints them.
# FR: Si CONFIG_QUIET (posé par main seulement : processus sur le point de se
#     relancer sous sudo), les avertissements sont mis en tampon : affichés une
#     fois par le processus qui travaille, ou par config_flush_warnings si le
#     processus sort avant la relance (exec n'exécute pas le trap EXIT).
CONFIG_WARN_BUF=()
_config_warn() {
    local msg; printf -v msg '   ⚠️  %s' "$*"
    if [[ -n "${CONFIG_QUIET:-}" ]]; then CONFIG_WARN_BUF+=("$msg"); else printf '%s\n' "$msg" >&2; fi
}
config_flush_warnings() {
    (( ${#CONFIG_WARN_BUF[@]} == 0 )) || printf '%s\n' "${CONFIG_WARN_BUF[@]}" >&2
    CONFIG_WARN_BUF=()
}

# Running as root? Isolated so tests can stub it. / Isolé pour les tests.
is_root() { (( EUID == 0 )); }

_config_is_key() { local k; for k in "${CONFIG_KEYS[@]}"; do [[ "$k" == "$1" ]] && return 0; done; return 1; }
_config_in_list() {  # $1 = key, rest = list
    local k="$1" x; shift
    for x in "$@"; do [[ "$x" == "$k" ]] && return 0; done; return 1
}

# EN: Store VALUE into whitelisted KEY. Booleans are normalized; $4 is the
#     place shown in error messages: "file:line", "cli", or "env:VARIABLE" (the
#     words are built only on the error path).
# FR: Range VALEUR dans la clé KEY de la liste blanche. Les booléens sont
#     normalisés ; $4 = lieu cité dans le message d'erreur : « fichier:ligne »,
#     « cli » ou « env:VARIABLE » (les mots ne sont construits que sur le chemin d'erreur).
_config_assign() {  # key value origin where
    local key="$1" value="$2" origin="$3" where="$4" w
    if _config_in_list "$key" "${CONFIG_BOOL_KEYS[@]}"; then
        case "${value,,}" in
            true|yes|1)  value=true ;;
            false|no|0)  value=false ;;
            *) case "$where" in
                   cli)   w=$(t where_cli) ;;
                   env:*) w=$(t where_env "${where#env:}") ;;
                   *)     w="$where" ;;
               esac
               err "$(t err_cfg_bool "$w" "$key" "$value")"
               exit "$EXIT_USAGE" ;;
        esac
    fi
    if _config_in_list "$key" "${CONFIG_LIST_KEYS[@]}"; then
        # read -a splits on whitespace only: no glob expansion
        # read -a ne coupe que sur les espaces : aucune expansion de glob
        # shellcheck disable=SC2229  # name comes from the whitelist / nom issu de la liste blanche
        read -ra "$key" <<< "$value"
    else
        printf -v "$key" '%s' "$value"
    fi
    CONFIG_ORIGIN[$key]="$origin"
}

# EN: Read one file (must exist). Root only reads trusted files (exit 8).
# FR: Lit un fichier (existant). En root, fichier non fiable : code 8.
_config_read_file() {  # file origin
    local file="$1" origin="$2" line lineno=0 rc fname="$1"
    if is_root && ! root_may_use "$file"; then
        die "$EXIT_UNTRUSTED" "$(t err_refused_untrusted "$file" "$(t untrusted_why)")"
    fi
    while IFS= read -r line || [[ -n "$line" ]]; do
        lineno=$((lineno + 1))
        rc=0; kv_parse_line "$line" || rc=$?
        case "$rc" in
            1) continue ;;
            2) _config_warn "$(t warn_cfg_bad_line "$fname" "$lineno")"; continue ;;
        esac
        if ! _config_is_key "$KV_KEY"; then
            _config_warn "$(t warn_cfg_unknown_key "$fname" "$lineno" "$KV_KEY")"
            continue
        fi
        _config_assign "$KV_KEY" "$KV_VALUE" "$origin" "$file:$lineno"
    done < "$file"
}

# User file: the one of SUDO_USER under sudo, else XDG or ~/.config.
# ACMEFRAG_USER_CONF is for tests only (like ACMEFRAG_SYSTEM_CONF).
# Fichier utilisateur : celui de SUDO_USER sous sudo, sinon XDG ou ~/.config.
# ACMEFRAG_USER_CONF sert aux tests seulement (comme ACMEFRAG_SYSTEM_CONF).
config_user_file() {
    local home
    if [[ -n "${ACMEFRAG_USER_CONF:-}" ]]; then printf '%s\n' "$ACMEFRAG_USER_CONF"; return 0; fi
    if is_root && [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]]; then
        # Même délai que dans AcmeFrag.sh : lib/common.sh (run_with_timeout) n'est pas encore chargé ici
        home=$(timeout --kill-after=5 10 getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6) || home=""
        [[ -n "$home" ]] && printf '%s\n' "$home/.config/acmefrag/acmefrag.conf"
        return 0
    fi
    if [[ -n "${XDG_CONFIG_HOME:-}" ]]; then
        printf '%s\n' "$XDG_CONFIG_HOME/acmefrag/acmefrag.conf"
    elif [[ -n "${HOME:-}" ]]; then
        printf '%s\n' "$HOME/.config/acmefrag/acmefrag.conf"
    fi
}

# EN: Load defaults, then files, then ACMEFRAG_<KEY> variables. The CLI layer
#     is applied afterwards by config_set_cli. $1 = --config FILE (optional).
# FR: Charge les défauts, les fichiers, puis les variables ACMEFRAG_<CLE>. La
#     couche CLI vient après (config_set_cli). $1 = FICHIER de --config.
config_load() {
    local flag_file="${1:-}" key var f userconf
    config_set_defaults
    for key in "${CONFIG_KEYS[@]}"; do CONFIG_ORIGIN[$key]=default; done

    if [[ -n "$flag_file" ]]; then
        [[ -f "$flag_file" && -r "$flag_file" ]] \
            || die "$EXIT_USAGE" "$(t err_cfg_missing "$flag_file")"
        _config_read_file "$flag_file" --config
    else
        f="${ACMEFRAG_SYSTEM_CONF:-/etc/acmefrag/acmefrag.conf}"
        # Unreadable before sudo (mode 0600): skipped, read again once root.
        # Illisible avant sudo (0600) : ignoré, relu une fois root.
        [[ -f "$f" && -r "$f" ]] && _config_read_file "$f" /etc
        userconf=$(config_user_file)
        if [[ -n "$userconf" && -f "$userconf" && -r "$userconf" ]]; then
            # EN: as root, an untrusted user file is skipped (a user could widen a
            #     fixed sudoers rule with it), never trusted; /etc and --config keep exit 8.
            # FR: en root, un fichier utilisateur non fiable est ignoré, jamais
            #     approuvé ; /etc et --config gardent le code 8.
            if is_root && ! root_may_use "$userconf"; then
                _config_warn "$(t warn_cfg_user_untrusted "$userconf")"
            else
                _config_read_file "$userconf" user
            fi
        fi
    fi

    for key in "${CONFIG_KEYS[@]}"; do
        var="ACMEFRAG_${key}"
        [[ -v "$var" ]] && _config_assign "$key" "${!var}" env "env:$var"
    done

    # Former sourced file: never read any more / Ancien fichier sourcé : plus lu
    if [[ -e "${ACMEFRAG_HOME}/local.conf" ]]; then
        _config_warn "$(t warn_cfg_localconf "${ACMEFRAG_HOME}/local.conf" "${userconf:-$(config_user_file)}")"
    fi
    return 0
}

# CLI layer: set KEY to VALUE with origin "cli". / Couche CLI.
config_set_cli() { _config_assign "$1" "$2" cli cli; }

# One line per key: KEY=value  # origin (lists: space-separated)
# Une ligne par clé : CLE=valeur  # origine (listes : séparées par des espaces)
config_print() {
    local key val ref
    for key in "${CONFIG_KEYS[@]}"; do
        if _config_in_list "$key" "${CONFIG_LIST_KEYS[@]}"; then
            local -n _arr="$key"       # nameref: an empty list is fine under set -u
            val="${_arr[*]-}"; unset -n _arr
        else
            val="${!key}"
        fi
        val=$(printable "$val")
        printf '%s=%s  # %s\n' "$key" "$val" "${CONFIG_ORIGIN[$key]:-default}"
    done
}
