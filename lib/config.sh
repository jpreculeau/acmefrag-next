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

# EN: Origin of each key: default|/etc|user|env|cli|--config
#     (-g: this file is sourced from inside a function)
# FR: Origine de chaque clé : default|/etc|user|env|cli|--config
#     (-g : ce fichier est sourcé depuis une fonction)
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

# EN: Configuration messages, on stderr (stdout stays clean for --print-config).
#     _config_warn [-s] MESSAGE follows the console rules of lib/output.sh: the
#     "!" mark (no emoji), a warning is hidden by -q unless it is safety-related
#     (-s: a file ignored because it is not trusted), and every message is also
#     written to the log, once the log is open (config_replay_log, called by
#     start_log: the configuration is read before the log exists).
#     config_log_only LEVEL MESSAGE: log line only, no console (a structural fact
#     that is not worth a warning on every run).
#     While CONFIG_QUIET is set (by main only: the process about to relaunch
#     itself, under sudo or, as root, under nice/ionice), console lines are
#     buffered, not printed: they are shown once, by the process that does the
#     work. If the process exits before the relaunch (exec skips the EXIT trap),
#     config_flush_warnings prints them; when no relaunch follows, apply_qos
#     flushes them and clears CONFIG_QUIET.
# FR: Messages de configuration, sur stderr (stdout reste propre pour
#     --print-config). _config_warn [-s] MESSAGE suit les règles de lib/output.sh :
#     la marque « ! » (pas d'émoji), un avertissement est masqué par -q sauf s'il
#     touche à la sécurité (-s : un fichier ignoré car non fiable), et tout
#     message va aussi au journal dès qu'il est ouvert (config_replay_log, appelée
#     par start_log : la configuration est lue avant que le journal existe).
#     config_log_only NIVEAU MESSAGE : ligne de journal seulement, rien à la
#     console (un fait structurel qui ne vaut pas un avertissement à chaque passage).
#     Si CONFIG_QUIET (posé par main seulement : processus sur le point de se
#     relancer, sous sudo ou, en root, sous nice/ionice), les lignes de console
#     sont mises en tampon : affichées une fois par le processus qui travaille,
#     ou par config_flush_warnings si le processus sort avant la relance (exec
#     n'exécute pas le trap EXIT) ; sans relance, apply_qos les affiche et vide
#     CONFIG_QUIET.
CONFIG_WARN_BUF=() CONFIG_LOG_BUF=()
_config_warn() {
    local safety=false msg
    if [[ "${1:-}" == -s ]]; then safety=true; shift; fi
    CONFIG_LOG_BUF+=("WARN $*")
    $safety || (( ${VERBOSITY:-1} >= 1 )) || return 0
    _out_status warn
    _out_paint 2 "$_OUT_COLOR" "$_OUT_MARK $*"
    msg="$_OUT_P"
    if [[ -n "${CONFIG_QUIET:-}" ]]; then CONFIG_WARN_BUF+=("$msg"); else printf '%s\n' "$msg" >&2; fi
}
config_log_only() { CONFIG_LOG_BUF+=("$1 $2"); }
config_flush_warnings() {
    (( ${#CONFIG_WARN_BUF[@]} == 0 )) || printf '%s\n' "${CONFIG_WARN_BUF[@]}" >&2
    CONFIG_WARN_BUF=()
}
# EN: Writes the buffered messages to the log (once: the buffer is emptied).
# FR: Écrit les messages en tampon au journal (une fois : le tampon est vidé).
config_replay_log() {
    local line
    for line in "${CONFIG_LOG_BUF[@]}"; do log_write "${line%% *}" "${line#* }"; done
    CONFIG_LOG_BUF=()
}

# Running as root? Isolated so tests can stub it. / Isolé pour que les tests puissent le remplacer.
is_root() { (( EUID == 0 )); }

_config_is_key() { local k; for k in "${CONFIG_KEYS[@]}"; do [[ "$k" == "$1" ]] && return 0; done; return 1; }
# EN: $1 = key, the rest = the list to search. / FR: $1 = clé, le reste = la liste où chercher.
_config_in_list() {
    local k="$1" x; shift
    for x in "$@"; do [[ "$x" == "$k" ]] && return 0; done; return 1
}

# EN: Is VALUE a "false" for DRY_RUN? The set the 5.0 boolean parser reads as false
#     (false, no, 0, any case), plus empty (nothing set). Used for the 4.x environment,
#     the 4.x config files and a DRY_RUN key: anything else is refused, because a
#     requested simulation must never become a real run.
# FR: VALEUR est-elle un « faux » pour DRY_RUN ? L'ensemble que l'analyseur de booléens
#     de la 5.0 lit comme faux (false, no, 0, casse ignorée), plus le vide (rien posé).
#     Sert à l'environnement 4.x, aux fichiers 4.x et à une clé DRY_RUN : tout le reste
#     est refusé, une simulation demandée ne devant jamais devenir une vraie passe.
_config_dry_run_false() {
    case "${1,,}" in ''|false|no|0) return 0 ;; *) return 1 ;; esac
}

# EN: Place shown in error messages, from the "where" argument of _config_assign.
# FR: Lieu cité dans les messages d'erreur, depuis l'argument « where » de _config_assign.
_config_where_text() {
    case "$1" in
        cli)   t where_cli ;;
        env:*) t where_env "${1#env:}" ;;
        *)     printf '%s\n' "$1" ;;
    esac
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
            *) w=$(_config_where_text "$where")
               err "$(t err_cfg_bool "$w" "$key" "$value")"
               exit "$EXIT_USAGE" ;;
        esac
    fi
    if _config_in_list "$key" "${CONFIG_LIST_KEYS[@]}"; then
        # EN: a 4.x bash array copied as is ("(...)" or quoted items) would become patterns
        #     that match nothing, silently: refused, with the 5.0 format. Only a value that
        #     starts with "(" or an item that starts with a quote is refused (a wrapped item,
        #     or what is left of one once the outer pair is removed). A quote or a ")" at the
        #     end of an item (/srv/data/Chris', /srv/Films(VO), *(1)) is a plain character.
        # FR: un tableau bash de 4.x recopié tel quel (« (...) » ou éléments entre
        #     guillemets) deviendrait des motifs qui ne correspondent à rien, sans bruit :
        #     refusé, avec le format de la 5.0. Seuls sont refusés une valeur qui commence
        #     par « ( » et un élément qui commence par un guillemet (élément entouré, ou ce
        #     qu'il en reste une fois la paire extérieure retirée). Un guillemet ou « ) » en
        #     fin d'élément (/srv/data/Chris', /srv/Films(VO), *(1)) est un caractère ordinaire.
        local -a _items=()
        local _it _bad=false
        read -ra _items <<< "$value"
        [[ "$value" == '('* ]] && _bad=true
        for _it in "${_items[@]}"; do
            case "$_it" in \'*|\"*) _bad=true ;; esac
        done
        if $_bad; then
            w=$(_config_where_text "$where")
            err "$(t err_cfg_list_format "$w" "$key")"
            exit "$EXIT_USAGE"
        fi
        # read -a splits on whitespace only: no glob expansion
        # read -a ne coupe que sur les espaces : aucune expansion de glob
        # shellcheck disable=SC2229  # name comes from the whitelist / nom issu de la liste blanche
        read -ra "$key" <<< "$value"
    else
        printf -v "$key" '%s' "$value"
    fi
    CONFIG_ORIGIN[$key]="$origin"
}

# EN: Classify one line of a file with regard to DRY_RUN (a requested simulation must never
#     become a real run, so anything unclear is refused). Returns 0: the line is a blank,
#     a comment, or does not contain the word DRY_RUN. Returns 1: it is exactly one simple
#     assignment [export ]DRY_RUN=<value> (optionally quoted, optional trailing comment);
#     the value is left in CFG_DRY_VALUE. Returns 2: it contains the word DRY_RUN in any
#     other form (": "${DRY_RUN:=true}"", "export FOO=1 DRY_RUN=true", "declare -x",
#     "readonly", two assignments on a line...).
# FR: Classe une ligne de fichier au regard de DRY_RUN (une simulation demandée ne doit
#     jamais devenir une vraie passe : tout ce qui est flou est refusé). Retour 0 : ligne
#     vide, commentaire, ou sans le mot DRY_RUN. Retour 1 : exactement une affectation
#     simple [export ]DRY_RUN=<valeur> (guillemets facultatifs, commentaire final
#     facultatif) ; la valeur est laissée dans CFG_DRY_VALUE. Retour 2 : le mot DRY_RUN
#     figure sous une autre forme (« : "${DRY_RUN:=true}" », « export FOO=1 DRY_RUN=true »,
#     « declare -x », « readonly », deux affectations sur une ligne...).
CFG_DRY_VALUE=""
_config_dry_run_line() {  # line
    local line="${1-}" v q rest
    CFG_DRY_VALUE=""
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && return 0
    [[ "$line" =~ (^|[^A-Za-z0-9_])DRY_RUN([^A-Za-z0-9_]|$) ]] || return 0
    [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?DRY_RUN=(.*)$ ]] || return 2
    v="${BASH_REMATCH[2]}"
    case "${v:0:1}" in
        '"'|"'")
            q="${v:0:1}"; v="${v:1}"
            [[ "$v" == *"$q"* ]] || return 2                  # unterminated / non fermé
            rest="${v#*"$q"}"; v="${v%%"$q"*}" ;;
        *)  rest="${v#"${v%%[[:space:];]*}"}"; v="${v%%[[:space:];]*}" ;;
    esac
    [[ "$rest" =~ ^[[:space:]]*(#.*)?$ ]] || return 2
    CFG_DRY_VALUE="$v"
    return 1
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
        # EN: DRY_RUN was a 4.x setting: any line that mentions it, other than a simple
        #     assignment to a false value, is refused (not "unknown key", not "bad line").
        # FR: DRY_RUN était un réglage 4.x : toute ligne qui le mentionne, hors affectation
        #     simple à une valeur fausse, est refusée (ni « clé inconnue », ni « ligne mal formée »).
        # EN: Exception: a known 5.0 key is never sourced, so the word inside its value is plain
        #     text; any DRY_RUN assignment elsewhere on the line (=, :=, +=) is refused.
        # FR: Exception : une clé 5.0 connue n'est jamais sourcée : le mot dans sa valeur est du texte,
        #     toute affectation de DRY_RUN ailleurs sur la ligne (=, :=, +=) est refusée.
        rc=0; kv_parse_line "$line" || rc=$?
        if (( rc == 0 )) && _config_is_key "$KV_KEY" && [[ "$KV_KEY" != DRY_RUN ]]; then
            if [[ "$line" =~ (^|[^A-Za-z0-9_])DRY_RUN[[:space:]]*[:+]?= ]]; then
                die "$EXIT_USAGE" "$(t err_cfg_dry_run_key "$file:$lineno")"
            fi
        else
            local drc=0; _config_dry_run_line "$line" || drc=$?
            if (( drc == 2 )) || { (( drc == 1 )) && ! _config_dry_run_false "$CFG_DRY_VALUE"; }; then
                die "$EXIT_USAGE" "$(t err_cfg_dry_run_key "$file:$lineno")"
            fi
        fi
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

# EN: Home directory of SUDO_USER, looked up once per run (one getent, under a
#     timeout: a network directory that hangs must not block root). Sets
#     SUDO_HOME (empty if unknown). Call it in the main shell, not in $(...), so
#     that the cached answer survives. The only place that asks the directory.
# FR: Dossier personnel de SUDO_USER, cherché une fois par exécution (un seul
#     getent, sous délai : un annuaire réseau muet ne doit pas bloquer root). Pose
#     SUDO_HOME (vide si inconnu). À appeler dans le shell principal, pas dans
#     $(...), pour que la réponse gardée en mémoire survive. Seul endroit qui
#     interroge l'annuaire.
SUDO_HOME="" _SUDO_HOME_FOR=""
sudo_home_load() {
    local who="${SUDO_USER:-}"
    [[ "$_SUDO_HOME_FOR" != "$who" ]] || return 0
    SUDO_HOME=$(_getent passwd "$who" 2>/dev/null | cut -d: -f6) || SUDO_HOME=""
    _SUDO_HOME_FOR="$who"
}

# User file: the one of SUDO_USER under sudo, else XDG or ~/.config.
# ACMEFRAG_USER_CONF is for tests only (like ACMEFRAG_SYSTEM_CONF).
# Fichier utilisateur : celui de SUDO_USER sous sudo, sinon XDG ou ~/.config.
# ACMEFRAG_USER_CONF sert aux tests seulement (comme ACMEFRAG_SYSTEM_CONF).
config_user_file() {
    if [[ -n "${ACMEFRAG_USER_CONF:-}" ]]; then printf '%s\n' "$ACMEFRAG_USER_CONF"; return 0; fi
    if is_root && [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]]; then
        sudo_home_load       # no-op when config_load already did it / déjà fait par config_load
        [[ -n "$SUDO_HOME" ]] && printf '%s\n' "$SUDO_HOME/.config/acmefrag/acmefrag.conf"
        return 0
    fi
    if [[ -n "${XDG_CONFIG_HOME:-}" ]]; then
        printf '%s\n' "$XDG_CONFIG_HOME/acmefrag/acmefrag.conf"
    elif [[ -n "${HOME:-}" ]]; then
        printf '%s\n' "$HOME/.config/acmefrag/acmefrag.conf"
    fi
}

# EN: Unprefixed environment variables of 4.x. 4.1.2 read every setting (and the three
#     run options) from the environment when started directly as root; 5.0 reads only
#     ACMEFRAG_<KEY>. The list is that of the `: "${NAME:=default}"` lines of the 4.1.2
#     config.sh (plus SCAN_EXCLUDES) and is frozen: no 5.0 key is added to it, and
#     generic system variables (LANG, PATH, HOME, TMPDIR...) are not in it.
#     config_legacy_env_scan (before the defaults overwrite the values) records the
#     exported, non-empty ones and refuses DRY_RUN: a requested simulation must never
#     become a real run. config_legacy_env_warn tells about the others, once.
# FR: Variables d'environnement sans préfixe de 4.x. 4.1.2 lisait tous les réglages (et
#     les trois options d'exécution) dans l'environnement quand il était lancé
#     directement en root ; 5.0 ne lit que ACMEFRAG_<CLE>. La liste est celle des
#     lignes `: "${NOM:=défaut}"` du config.sh de 4.1.2 (plus SCAN_EXCLUDES), figée :
#     aucune clé de 5.0 n'y est ajoutée, et les variables système courantes (LANG,
#     PATH, HOME, TMPDIR...) n'y sont pas. config_legacy_env_scan (avant que les
#     défauts n'écrasent les valeurs) note celles qui sont exportées et non vides, et
#     refuse DRY_RUN : une simulation demandée ne doit jamais devenir une vraie passe.
#     config_legacy_env_warn avertit pour les autres, une fois.
CONFIG_LEGACY_ENV_KEYS=(
    DEFAULT_TARGET ALLOW_ROOT_FS INTEL_THRESHOLD_MO DEFAULT_MIN_EXTENTS DEFAULT_TOP_LIMIT
    MIN_FILE_AGE_MIN GLOBAL_FSR_TIMEOUT_SEC SCAN_EXCLUDES REPORT_DIR REPORT_MAX_AGE_DAYS
    ALLOW_SSD_DEFRAG QOS_ENABLE QOS_NICE QOS_IO_CLASS MONITOR_ENABLE MONITOR_INTERVAL_SEC
    SMART_BAD_SECTOR_THRESHOLD SMART_BAD_SECTOR_DRIFT_THRESHOLD DISK_TEMP_THRESHOLD_C
    SYSTEM_TEMP_THRESHOLD_C AUTO_STOP_ON_ALERT SMART_TEMP_ALERT_C SMART_GUARD_DAYS
    DRY_RUN FORCE_SSD FORCE_HEALTH
)
# EN: Prefixed names that look like settings but are not: never read, never silent.
# FR: Noms préfixés qui ressemblent à des réglages mais n'en sont pas : jamais lus, jamais en silence.
CONFIG_ENV_UNREAD_KEYS=(ACMEFRAG_DRY_RUN ACMEFRAG_FORCE_SSD ACMEFRAG_FORCE_HEALTH)
CONFIG_LEGACY_ENV_FOUND=()
# EN: Every exported 4.x name is also removed from the environment (export -n): 5.0 does
#     not need it exported, and it must not leak into the relaunched process (nice/ionice),
#     where DRY_RUN set by -n would be taken for a 4.x variable. The names found travel to
#     the relaunch in the internal option --legacy-env (CLI_LEGACY_ENV, comma-separated; only
#     names of the list are kept), so that the last process warns, once.
# FR: Tout nom 4.x exporté est aussi retiré de l'environnement (export -n) : la 5.0 n'a pas
#     besoin qu'il soit exporté, et il ne doit pas fuir dans le processus relancé
#     (nice/ionice), où DRY_RUN posé par -n passerait pour une variable 4.x. Les noms trouvés
#     voyagent vers la relance par l'option interne --legacy-env (CLI_LEGACY_ENV, séparés par
#     des virgules ; seuls les noms de la liste sont gardés), pour que le dernier processus
#     avertisse, une fois.
config_legacy_env_scan() {
    local k decl attrs given g found
    CONFIG_LEGACY_ENV_FOUND=()
    for k in "${CONFIG_LEGACY_ENV_KEYS[@]}" "${CONFIG_ENV_UNREAD_KEYS[@]}"; do
        decl=$(declare -p "$k" 2>/dev/null) || continue
        attrs="${decl#declare }"; attrs="${attrs%% *}"
        [[ "$attrs" == -*x* ]] || continue                     # exported / exportée
        # shellcheck disable=SC2163  # the name comes from the frozen list / nom issu de la liste figée
        export -n "$k" 2>/dev/null || true
        [[ -n "${!k:-}" ]] || continue                         # non-empty / non vide
        CONFIG_LEGACY_ENV_FOUND+=("$k")
        # 4.1.2 accepted true|false in any case: anything else was an error there too
        # 4.1.2 acceptait true|false, casse ignorée : le reste y était déjà une erreur
        if [[ "$k" == DRY_RUN || "$k" == ACMEFRAG_DRY_RUN ]] && ! _config_dry_run_false "${!k}"; then
            die "$EXIT_USAGE" "$(t err_legacy_dry_run "$k")"
        fi
    done
    # Relaunched process: the names found by the first one / Processus relancé : les noms du premier
    if [[ -n "${CLI_LEGACY_ENV:-}" ]]; then
        IFS=, read -ra given <<< "$CLI_LEGACY_ENV"
        for g in "${given[@]}"; do
            _config_in_list "$g" "${CONFIG_LEGACY_ENV_KEYS[@]}" "${CONFIG_ENV_UNREAD_KEYS[@]}" || continue
            found=false
            for k in "${CONFIG_LEGACY_ENV_FOUND[@]}"; do [[ "$k" == "$g" ]] && found=true; done
            $found || CONFIG_LEGACY_ENV_FOUND+=("$g")
        done
    fi
    return 0
}
config_legacy_env_warn() {
    local k repl list="" unread=""
    (( ${#CONFIG_LEGACY_ENV_FOUND[@]} > 0 )) || return 0
    for k in "${CONFIG_LEGACY_ENV_FOUND[@]}"; do
        case "$k" in
            ACMEFRAG_DRY_RUN)      unread+="${unread:+, }${k} -> --dry-run"; continue ;;
            ACMEFRAG_FORCE_SSD)    unread+="${unread:+, }${k} -> --force-ssd"; continue ;;
            ACMEFRAG_FORCE_HEALTH) unread+="${unread:+, }${k} -> --force-health"; continue ;;
            DRY_RUN)      repl="--dry-run" ;;
            FORCE_SSD)    repl="--force-ssd" ;;
            FORCE_HEALTH) repl="--force-health" ;;
            *)            repl="ACMEFRAG_${k}" ;;
        esac
        list+="${list:+, }${k} -> ${repl}"
    done
    [[ -z "$list" ]] || _config_warn -s "$(t warn_cfg_legacy_env "$list")"
    [[ -z "$unread" ]] || _config_warn -s "$(t warn_cfg_env_unread "$unread")"
}

# EN: A 4.x file (local.conf, /etc/acmefrag.conf) is never read as settings, but it may
#     have set DRY_RUN: it is then read as text, line by line, never sourced (same trust
#     rule as the KEY=value reader: untrusted as root, exit 8). The last assignment
#     wins, as when sourced; the 4.x forms are accepted (optional "export ", single or
#     double quotes, trailing comment). A value that is not false (see
#     _config_dry_run_false) is refused: with the file ignored, the run would be real.
#     $1 = file, $2 = where its settings go now.
# FR: Un fichier 4.x (local.conf, /etc/acmefrag.conf) n'est jamais lu comme réglages, mais il
#     a pu poser DRY_RUN : il est alors lu comme du texte, ligne à ligne, jamais sourcé (même
#     règle de confiance que le lecteur CLE=valeur : non fiable en root, code 8). La dernière
#     affectation l'emporte, comme au sourçage ; les formes 4.x sont acceptées (« export »
#     facultatif, guillemets simples ou doubles, commentaire final). Une valeur qui n'est pas
#     fausse (voir _config_dry_run_false) est refusée : le fichier étant ignoré, la passe
#     serait réelle. $1 = fichier, $2 = où vont ses réglages maintenant.
_config_legacy_dry_run_check() {
    local file="$1" newpath="$2" line lineno=0 rc last="" lastline=0
    if is_root && ! root_may_use "$file"; then
        die "$EXIT_UNTRUSTED" "$(t err_refused_untrusted "$file" "$(t untrusted_why)")"
    fi
    while IFS= read -r line || [[ -n "$line" ]]; do
        lineno=$((lineno + 1))
        rc=0; _config_dry_run_line "$line" || rc=$?
        case "$rc" in
            0) ;;
            1) last="$CFG_DRY_VALUE"; lastline=$lineno ;;
            *) die "$EXIT_USAGE" "$(t err_legacy_dry_run_file "$file:$lineno" "$newpath")" ;;
        esac
    done < "$file"
    _config_dry_run_false "$last" || die "$EXIT_USAGE" "$(t err_legacy_dry_run_file "$file:$lastline" "$newpath")"
}

# EN: Load defaults, then files, then ACMEFRAG_<KEY> variables. The CLI layer
#     is applied afterwards by config_set_cli. $1 = --config FILE (optional).
# FR: Charge les défauts, les fichiers, puis les variables ACMEFRAG_<CLE>. La
#     couche CLI vient après (config_set_cli). $1 = FICHIER de --config.
config_load() {
    local flag_file="${1:-}" key var f userconf
    config_set_defaults
    for key in "${CONFIG_KEYS[@]}"; do CONFIG_ORIGIN[$key]=default; done
    # one lookup in this shell: the $(config_user_file) subshell below reuses it
    # une recherche dans ce shell : le sous-shell $(config_user_file) ci-dessous la réutilise
    if is_root && [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]]; then sudo_home_load; fi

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
                _config_warn -s "$(t warn_cfg_user_untrusted "$userconf")"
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
        [[ -f "${ACMEFRAG_HOME}/local.conf" && -r "${ACMEFRAG_HOME}/local.conf" ]] \
            && _config_legacy_dry_run_check "${ACMEFRAG_HOME}/local.conf" "${userconf:-$(config_user_file)}"
        _config_warn "$(t warn_cfg_localconf "${ACMEFRAG_HOME}/local.conf" "${userconf:-$(config_user_file)}")"
    fi
    # Former system file of 4.x: never read any more / Ancien fichier système 4.x : plus lu
    # ACMEFRAG_LEGACY_SYSTEM_CONF is for tests only / sert aux tests seulement
    f="${ACMEFRAG_LEGACY_SYSTEM_CONF:-/etc/acmefrag.conf}"
    if [[ -e "$f" ]]; then
        [[ -f "$f" && -r "$f" ]] \
            && _config_legacy_dry_run_check "$f" "${ACMEFRAG_SYSTEM_CONF:-/etc/acmefrag/acmefrag.conf}"
        _config_warn "$(t warn_cfg_legacy_etc "$f" "${ACMEFRAG_SYSTEM_CONF:-/etc/acmefrag/acmefrag.conf}")"
    fi
    return 0
}

# CLI layer: set KEY to VALUE with origin "cli". / Couche CLI : pose CLÉ à VALEUR, origine « cli ».
config_set_cli() { _config_assign "$1" "$2" cli cli; }

# One line per key: KEY=value  # origin (lists: space-separated)
# Une ligne par clé : CLE=valeur  # origine (listes : séparées par des espaces)
config_print() {
    local key val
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
