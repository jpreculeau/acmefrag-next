# shellcheck shell=bash
################################################################################
# CONSOLE AND LOG / CONSOLE ET JOURNAL - AcmeFrag
#
# EN: One place for everything the user reads and everything written to the log.
#     Console (human output) goes to the file descriptor OUT_FD (stdout by
#     default; with --format json it is stderr, so that stdout carries only the
#     JSON summary), errors always go to stderr. Every console message is also written to the log, whatever the
#     verbosity: the log is the full record, the console is the summary.
#       VERBOSITY 0 (-q)  : errors and the final verdict only
#       VERBOSITY 1       : steps, warnings, errors, verdict (default)
#       VERBOSITY >= 2 (-v): per-file lines, TOP list, monitor status, details
#     Colour only when the stream is a terminal and neither --no-color nor the
#     NO_COLOR environment variable (any non-empty value) is set. The marks
#     (check, bang, cross) are always shown; nothing else is decorative.
#     Log: <state>/acmefrag.log, one line per message,
#     "YYYY-MM-DDTHH:MM:SS+hh:mm LEVEL message", LEVEL in DEBUG|INFO|WARN|ERROR.
#     Rotation at 1 MiB, 5 files kept (.1 to .5), done by the main process only;
#     other processes (the monitor) only append one short line at a time.
#     If the log cannot be written, one warning goes to stderr and the run
#     continues: the log is not a safety mechanism.
#     Texts do not live here: callers pass messages already built with t (see
#     lib/i18n.sh). The few fixed words of this module (the labels of the
#     three-part error, the log note, the log-failure warning) are catalogue keys.
#     The "step:" and "verdict:" prefixes of log lines are structure, not text.
#     JSON strings: json_escape_to / json_str_to (below) escape in pure bash, with
#     no fork, byte by byte under LC_ALL=C: the result is always valid UTF-8 JSON
#     whatever the locale and the input (file names are hostile data).
#
# FR: Un seul endroit pour tout ce que l'utilisateur lit et tout ce qui va au
#     journal. La console (sortie pour humains) va sur le descripteur OUT_FD
#     (stdout par défaut ; avec --format json c'est stderr, pour que stdout ne
#     porte que le bilan JSON), les erreurs vont toujours sur stderr. Tout message de console va aussi au journal,
#     quelle que soit la verbosité : le journal est le récit complet, la console
#     le résumé.
#       VERBOSITY 0 (-q)  : erreurs et verdict final seulement
#       VERBOSITY 1       : étapes, avertissements, erreurs, verdict (défaut)
#       VERBOSITY >= 2 (-v) : lignes par fichier, TOP, surveillance, détails
#     Couleur seulement si le flux est un terminal et que ni --no-color ni la
#     variable NO_COLOR (toute valeur non vide) n'est posée. Les marques
#     (coche, point d'exclamation, croix) restent toujours ; rien d'autre
#     n'est décoratif.
#     Journal : <état>/acmefrag.log, une ligne par message,
#     "AAAA-MM-JJTHH:MM:SS+hh:mm NIVEAU message", NIVEAU parmi
#     DEBUG|INFO|WARN|ERROR. Rotation à 1 Mio, 5 fichiers gardés (.1 à .5),
#     faite par le processus principal seul ; les autres (la surveillance) ne
#     font qu'ajouter une ligne courte à la fois. Si le journal est
#     inscriptible nulle part : un avertissement sur stderr, l'exécution
#     continue (le journal n'est pas un mécanisme de sécurité).
#     Les textes ne vivent pas ici : les appelants passent des messages déjà
#     construits avec t (voir lib/i18n.sh). Les rares mots fixes de ce module
#     (libellés de l'erreur en trois parties, note du journal, avertissement de
#     journal indisponible) sont des clés du catalogue. Les préfixes « step: » et
#     « verdict: » des lignes du journal sont de la structure, pas du texte.
#     Chaînes JSON : json_escape_to / json_str_to (plus bas) échappent en bash
#     pur, sans fork, octet par octet sous LC_ALL=C : le résultat est toujours du
#     JSON en UTF-8 valide, quelles que soient la locale et l'entrée (les noms de
#     fichiers sont des données hostiles).
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# EN: Defaults that survive a second "source" of this file (tests do it).
# FR: Valeurs par défaut qui survivent à un second « source » (les tests le font).
# EN: VERBOSITY and CLI_NO_COLOR are set by the option parser. Everything else
#     is assigned unconditionally: a value inherited from the environment must
#     never open a log, divert the console or reach an arithmetic expansion.
# FR: VERBOSITY et CLI_NO_COLOR viennent de l'analyse des options. Tout le reste
#     est affecté sans condition : une valeur héritée de l'environnement ne doit
#     jamais ouvrir un journal, détourner la console ni atteindre un calcul.
: "${VERBOSITY:=1}" "${CLI_NO_COLOR:=}"
OUT_FD=1
LOG_FILE="" LOG_OK=false LOG_WARNED="" LOG_SIZE=-1 LOG_OWNER_PID="" LOG_WRITES=0
LOG_MAX_BYTES=1048576 LOG_KEEP=5 STEP_T0=$SECONDS VERDICT_DONE=""

# --- Neutralising text / Neutralisation du texte -----------------------------

# EN: Sets variable $1 to text $2 with control characters replaced by "?": the
#     ASCII ones and the C1 ones coded in UTF-8 (CSI is a terminal sequence), in
#     any locale. No fork: safe on long lists. The locale is "C" until return.
# FR: Pose la variable $1 au texte $2 dont les caractères de contrôle sont
#     remplacés par « ? » : ceux de l'ASCII et les C1 codés en UTF-8 (CSI est une
#     séquence de terminal), quelle que soit la locale. Sans fork : sûr sur de
#     longues listes. La locale est « C » jusqu'au retour de la fonction.
printable_to() {
    local LC_ALL=C _pt="$2"
    _pt="${_pt//[[:cntrl:]]/?}"
    _pt="${_pt//$'\302'[$'\200'-$'\237']/?}"
    printf -v "$1" '%s' "$_pt"
}

# --- JSON strings / Chaînes JSON ----------------------------------------------

# EN: Sets variable $1 to text $2 escaped for the inside of a JSON string:
#     \" \\ \n \r \t, every other control U+0000-U+001F, DEL and the C1 controls
#     U+0080-U+009F as \u00xx; bytes that are not valid UTF-8 (stray, truncated or
#     overlong sequences, surrogates, above U+10FFFF) become U+FFFD, one per
#     rejected byte. Valid UTF-8 is kept as is. Pure bash, no fork, the locale is
#     "C" (bytes) until return. Text without any special byte takes a fast path.
# FR: Pose la variable $1 au texte $2 échappé pour l'intérieur d'une chaîne JSON :
#     \" \\ \n \r \t, tout autre contrôle U+0000-U+001F, DEL et les contrôles C1
#     U+0080-U+009F en \u00xx ; les octets qui ne sont pas de l'UTF-8 valide
#     (isolés, séquences tronquées ou trop longues, demi-substituts, au-delà de
#     U+10FFFF) deviennent U+FFFD, un par octet rejeté. L'UTF-8 valide est gardé
#     tel quel. Bash pur, sans fork, la locale est « C » (octets) jusqu'au retour.
#     Un texte sans octet spécial prend un chemin rapide.
json_escape_to() {
    local LC_ALL=C _s="$2" _o="" _i=0 _len _n _b _lo _hi _need _k _ok _e
    local _bs=$'\\' _dq='"'
    if [[ "$_s" != *[![:print:]]* && "$_s" != *"$_dq"* && "$_s" != *"$_bs"* ]]; then
        printf -v "$1" '%s' "$_s"
        return 0
    fi
    _len=${#_s}
    while (( _i < _len )); do
        printf -v _n '%d' "'${_s:_i:1}"
        if (( _n < 0x80 )); then
            case "$_n" in
                34) _o+='\"' ;;
                92) _o+=$'\\\\' ;;
                10) _o+='\n' ;;
                13) _o+='\r' ;;
                9)  _o+='\t' ;;
                *)  if (( _n < 0x20 || _n == 0x7f )); then printf -v _e '\\u%04x' "$_n"; _o+="$_e"
                    else _o+="${_s:_i:1}"; fi ;;
            esac
            _i=$((_i + 1)); continue
        fi
        # EN: lead byte: continuation count and range of the first continuation byte.
        # FR: octet de tête : nombre de continuations et plage de la première.
        _need=0 _lo=0x80 _hi=0xBF
        if   (( _n >= 0xC2 && _n <= 0xDF )); then _need=1
        elif (( _n == 0xE0 )); then _need=2 _lo=0xA0
        elif (( _n == 0xED )); then _need=2 _hi=0x9F
        elif (( _n >= 0xE1 && _n <= 0xEF )); then _need=2
        elif (( _n == 0xF0 )); then _need=3 _lo=0x90
        elif (( _n == 0xF4 )); then _need=3 _hi=0x8F
        elif (( _n >= 0xF1 && _n <= 0xF3 )); then _need=3
        fi
        _ok=0
        if (( _need > 0 && _i + _need < _len )); then
            _ok=1
            for (( _k = 1; _k <= _need; _k++ )); do
                printf -v _b '%d' "'${_s:_i + _k:1}"
                if (( _b < _lo || _b > _hi )); then _ok=0; break; fi
                _lo=0x80 _hi=0xBF
            done
        fi
        if (( _ok == 0 )); then
            _o+=$'\xef\xbf\xbd'; _i=$((_i + 1)); continue
        fi
        if (( _n == 0xC2 )); then
            printf -v _b '%d' "'${_s:_i + 1:1}"
            if (( _b < 0xA0 )); then printf -v _e '\\u%04x' "$_b"; _o+="$_e"; _i=$((_i + 2)); continue; fi
        fi
        _o+="${_s:_i:_need + 1}"
        _i=$((_i + _need + 1))
    done
    printf -v "$1" '%s' "$_o"
}

# EN: Sets variable $1 to text $2 as a quoted JSON string.
# FR: Pose la variable $1 au texte $2 sous forme de chaîne JSON entre guillemets.
json_str_to() {
    local _js
    json_escape_to _js "$2"
    printf -v "$1" '"%s"' "$_js"
}

# --- Colour / Couleur ---------------------------------------------------------

# EN: Is colour allowed on file descriptor $1? Terminal, no --no-color, no NO_COLOR.
# FR: La couleur est-elle permise sur le descripteur $1 ? Terminal, ni --no-color ni NO_COLOR.
_out_color() {
    [[ -t "$1" && -z "${CLI_NO_COLOR:-}" && -z "${NO_COLOR:-}" ]]
}

# EN: Sets _OUT_P to text $3, painted in colour $2 when allowed on descriptor $1.
# FR: Pose _OUT_P au texte $3, peint en couleur $2 si le descripteur $1 le permet.
_out_paint() {
    local code
    _OUT_P="$3"
    _out_color "$1" || return 0
    case "$2" in
        red) code=31 ;; green) code=32 ;; yellow) code=33 ;; blue) code=34 ;; *) return 0 ;;
    esac
    printf -v _OUT_P '\e[%sm%s\e[0m' "$code" "$3"
}

# EN: Writes one line to descriptor $1. A write error is not fatal here.
# FR: Écrit une ligne sur le descripteur $1. Une erreur d'écriture n'est pas fatale ici.
_out_line() {
    printf '%s\n' "$2" >&"$1" || true
}

# EN: Mark (check, bang, cross) and colour of a status ok|warn|fail.
# FR: Marque (coche, point d'exclamation, croix) et couleur d'un statut ok|warn|fail.
_out_status() {
    case "$1" in
        ok)   _OUT_MARK="✓" _OUT_COLOR=green ;;
        warn) _OUT_MARK="!" _OUT_COLOR=yellow ;;
        *)    _OUT_MARK="✗" _OUT_COLOR=red ;;
    esac
}

# EN: A mark line "<mark> message" on descriptor $2, painted by status $1.
# FR: Une ligne « <marque> message » sur le descripteur $2, peinte selon le statut $1.
_out_mark_line() {
    _out_status "$1"
    _out_paint "$2" "$_OUT_COLOR" "$_OUT_MARK $3"
    _out_line "$2" "$_OUT_P"
}

# --- Console ------------------------------------------------------------------

# EN: Plain information, default level and above. Log: INFO.
# FR: Information simple, niveau par défaut et au-dessus. Journal : INFO.
out_info() {
    log_write INFO "$1"
    if (( VERBOSITY >= 1 )); then _out_line "$OUT_FD" "$1"; fi
    return 0
}

# EN: Detail, shown from -v only, always logged ($2 = log level, INFO by default;
#     DEBUG for the raw messages of external tools).
# FR: Détail, affiché à partir de -v seulement, toujours journalisé ($2 = niveau
#     du journal, INFO par défaut ; DEBUG pour les messages bruts des outils externes).
out_detail() {
    log_write "${2:-INFO}" "$1"
    if (( VERBOSITY >= 2 )); then _out_line "$OUT_FD" "$1"; fi
    return 0
}

# EN: Success note, shown from -v ("✓ message"). Log: INFO.
# FR: Note de réussite, affichée à partir de -v (« ✓ message »). Journal : INFO.
out_ok() {
    log_write INFO "$1"
    if (( VERBOSITY >= 2 )); then _out_mark_line ok "$OUT_FD" "$1"; fi
    return 0
}

# EN: Warning, default level and above, on the human stream. Log: WARN.
# FR: Avertissement, niveau par défaut et au-dessus, sur le flux humain. Journal : WARN.
out_warn() {
    log_write WARN "$1"
    if (( VERBOSITY >= 1 )); then _out_mark_line warn "$OUT_FD" "$1"; fi
    return 0
}

# EN: A mark line that must be visible at the default level ($1 = ok|warn|fail,
#     $2 = text): user feedback, such as the result of a menu action.
# FR: Une ligne à marque visible au niveau par défaut ($1 = ok|warn|fail,
#     $2 = texte) : retour à l'utilisateur, comme le résultat d'une action du menu.
out_mark() {
    case "$1" in ok) log_write INFO "$2" ;; warn) log_write WARN "$2" ;; *) log_write ERROR "$2" ;; esac
    if [[ "$1" == fail ]]; then _out_mark_line fail 2 "$2"
    elif (( VERBOSITY >= 1 )); then _out_mark_line "$1" "$OUT_FD" "$2"; fi
    return 0
}

# EN: Error on stderr at every verbosity, in up to three parts: what ($1),
#     what to do ($2, optional), why ($3, optional). Log: ERROR.
# FR: Erreur sur stderr à toute verbosité, en trois parties au plus : quoi ($1),
#     quoi faire ($2, facultatif), pourquoi ($3, facultatif). Journal : ERROR.
out_error() {
    local entry="$1" why="" todo=""
    [[ -z "${3:-}" ]] || t_to why out_why_fmt "$3"
    [[ -z "${2:-}" ]] || t_to todo out_todo_fmt "$2"
    [[ -z "$why" ]] || entry+=" — $why"
    [[ -z "$todo" ]] || entry+=" — $todo"
    log_write ERROR "$entry"
    _out_mark_line fail 2 "$1"
    [[ -z "$why" ]] || _out_line 2 "  $why"
    [[ -z "$todo" ]] || _out_line 2 "  $todo"
    return 0
}

# EN: Safety information: shown at every verbosity, on stderr like an error, but
#     it is a warning (log: WARN, mark "!").
# FR: Information de sécurité : affichée à toute verbosité, sur stderr comme une
#     erreur, mais c'est un avertissement (journal : WARN, marque « ! »).
out_alert() {
    log_write WARN "$1"
    _out_mark_line warn 2 "$1"
    return 0
}

# EN: Section title, shown from -v (blank line, then the text).
# FR: Titre de section, affiché à partir de -v (ligne vide, puis le texte).
out_title() {
    log_write INFO "$1"
    if (( VERBOSITY >= 2 )); then
        _out_line "$OUT_FD" ""
        _out_paint "$OUT_FD" blue "$1"
        _out_line "$OUT_FD" "$_OUT_P"
    fi
    return 0
}

# EN: Seconds as 7s, 1m05s, 2h03m.
# FR: Secondes sous la forme 7s, 1m05s, 2h03m.
_out_duration() {
    local s="$1"
    if [[ ! "$s" =~ ^[0-9]+$ ]]; then _OUT_DUR="$s"
    elif (( s < 60 )); then _OUT_DUR="${s}s"
    elif (( s < 3600 )); then printf -v _OUT_DUR '%dm%02ds' $((s / 60)) $((s % 60))
    else printf -v _OUT_DUR '%dh%02dm' $((s / 3600)) $((s % 3600 / 60)); fi
}

# EN: One finished step: "<mark> name (duration)". $2 = ok|warn|fail, $3 = seconds.
#     A failed step goes to stderr at every verbosity, the others to the human
#     stream from the default level.
# FR: Une étape terminée : « <marque> nom (durée) ». $2 = ok|warn|fail, $3 = secondes.
#     Une étape en échec va sur stderr à toute verbosité, les autres sur le flux
#     humain dès le niveau par défaut.
out_step() {
    local level=INFO
    _out_duration "${3:-0}"
    [[ "$2" == warn ]] && level=WARN
    [[ "$2" == ok || "$2" == warn ]] || level=ERROR
    log_write "$level" "step: $1 ($_OUT_DUR) [$2]"
    if [[ "$2" == ok || "$2" == warn ]]; then
        if (( VERBOSITY >= 1 )); then _out_mark_line "$2" "$OUT_FD" "$1 ($_OUT_DUR)"; fi
    else
        _out_mark_line fail 2 "$1 ($_OUT_DUR)"
    fi
    return 0
}

# EN: Time a step: step_begin, then step_end NAME STATUS.
# FR: Chronométrer une étape : step_begin, puis step_end NOM STATUT.
step_begin() { STEP_T0=$SECONDS; }
step_end()   { out_step "$1" "$2" $((SECONDS - STEP_T0)); }

# EN: Final verdict line, shown at every verbosity ($1 = ok|warn|fail, $2 = text).
#     A failure goes to stderr, the others to the human stream.
# FR: Ligne de verdict final, affichée à toute verbosité ($1 = ok|warn|fail, $2 = texte).
#     Un échec va sur stderr, les autres sur le flux humain.
out_verdict() {
    VERDICT_DONE=1
    case "$1" in ok) log_write INFO "verdict: $2" ;; warn) log_write WARN "verdict: $2" ;; *) log_write ERROR "verdict: $2" ;; esac
    if [[ "$1" == ok || "$1" == warn ]]; then _out_mark_line "$1" "$OUT_FD" "$2"
    else _out_mark_line fail 2 "$2"; fi
    return 0
}

# EN: A line that must reach the human stream at every verbosity, unchanged
#     (the --health summary line, parsed by external wrappers). Log: INFO.
# FR: Une ligne qui doit atteindre le flux humain à toute verbosité, telle quelle
#     (la ligne de bilan de --health, lue par des enveloppes externes). Journal : INFO.
out_final() {
    log_write INFO "$1"
    _out_line "$OUT_FD" "$1"
    return 0
}

# EN: Where the log is, for the verdict line.
# FR: Où est le journal, pour la ligne de verdict.
log_note() {
    if [[ "$LOG_OK" == true ]]; then t log_note "$LOG_FILE"
    else t log_note_none; fi
    printf '\n'
}

# --- Log / Journal ------------------------------------------------------------

# EN: First failure to write the log: one warning on stderr, then silence.
#     $1 = reason. The run goes on.
# FR: Premier échec d'écriture du journal : un avertissement sur stderr, puis plus
#     rien. $1 = raison. L'exécution continue.
_log_unavailable() {
    LOG_OK=false
    [[ -z "$LOG_WARNED" ]] || return 0
    # EN: only the process that opened the log warns: once per run, not once per subshell.
    # FR: seul le processus qui a ouvert le journal avertit : une fois par exécution, pas par sous-shell.
    [[ "$BASHPID" == "$LOG_OWNER_PID" ]] || return 0
    LOG_WARNED=1
    local why="${1:-}" msg
    [[ -n "$why" ]] || t_to why log_err_write
    t_to msg warn_log_unavailable "$LOG_FILE" "$why"
    _out_mark_line warn 2 "$msg"
}

# EN: Opens the log (creates it with mode 0600) and rotates it if it is already
#     too big. $1 = file. The caller has checked the trust of the path.
# FR: Ouvre le journal (le crée en 0600) et le fait tourner s'il est déjà trop
#     gros. $1 = fichier. L'appelant a contrôlé la confiance du chemin.
log_init() {
    local reason
    LOG_FILE="$1" LOG_OK=true LOG_WARNED="" LOG_SIZE=-1 LOG_OWNER_PID="$BASHPID"
    if ! reason=$( { ( umask 077; : >> "$LOG_FILE" ) 2>&1; } ); then
        _log_unavailable "${reason##*: }"
        return 0
    fi
    LOG_SIZE=$(stat -c %s -- "$LOG_FILE" 2>/dev/null) || LOG_SIZE=0
    if (( LOG_SIZE >= LOG_MAX_BYTES )); then _log_rotate; fi
    return 0
}

# EN: .4 becomes .5 ... the log becomes .1 (the oldest, .5, is dropped), then a new
#     empty log is created with mode 0600.
# FR: .4 devient .5 ... le journal devient .1 (le plus ancien, .5, est supprimé),
#     puis un journal vide est recréé en 0600.
_log_rotate() {
    local i
    {
        rm -f -- "${LOG_FILE}.${LOG_KEEP}"
        for (( i = LOG_KEEP - 1; i >= 1; i-- )); do
            if [[ -e "${LOG_FILE}.${i}" ]]; then mv -f -- "${LOG_FILE}.${i}" "${LOG_FILE}.$((i + 1))"; fi
        done
        mv -f -- "$LOG_FILE" "${LOG_FILE}.1"
        ( umask 077; : >> "$LOG_FILE" )
    } 2>/dev/null || { local rwhy; t_to rwhy log_err_rotate; _log_unavailable "$rwhy"; return 0; }
    chmod 0600 -- "$LOG_FILE" 2>/dev/null || true
    LOG_SIZE=0
}

# EN: Writes one line "ISO-8601 LEVEL message" to the log. $1 = LEVEL, $2 = message.
#     Control characters become "?" (one message, one line; no terminal sequence in
#     the file). No-op until log_init succeeded. Only the process that opened the
#     log rotates it; any other one just appends.
# FR: Écrit une ligne « ISO-8601 NIVEAU message » au journal. $1 = NIVEAU, $2 = message.
#     Les caractères de contrôle deviennent « ? » (un message, une ligne ; aucune
#     séquence de terminal dans le fichier). Sans effet tant que log_init n'a pas
#     réussi. Seul le processus qui a ouvert le journal le fait tourner ; les
#     autres ajoutent seulement.
log_write() {
    [[ "$LOG_OK" == true ]] || return 0
    # EN: from here to the return the locale is "C": lengths are in bytes.
    # FR: d'ici au retour la locale est « C » : les longueurs sont en octets.
    local LC_ALL=C ts z msg line bytes
    printf -v ts '%(%Y-%m-%dT%H:%M:%S)T' -1
    printf -v z '%(%z)T' -1
    printable_to msg "$2"
    line="${ts}${z:0:3}:${z:3:2} ${1} ${msg}"
    bytes=$(( ${#line} + 1 ))
    if [[ "$BASHPID" == "$LOG_OWNER_PID" ]]; then
        # EN: the counter does not see the lines other processes append: measure
        #     for real now and then. / FR : le compteur ne voit pas les lignes
        #     ajoutées par d'autres processus : mesurer pour de bon de temps à autre.
        LOG_WRITES=$((LOG_WRITES + 1))
        if (( LOG_SIZE < 0 || LOG_WRITES % 64 == 0 )); then
            LOG_SIZE=$(stat -c %s -- "$LOG_FILE" 2>/dev/null) || LOG_SIZE=0
        fi
        if (( LOG_SIZE >= LOG_MAX_BYTES )); then _log_rotate; [[ "$LOG_OK" == true ]] || return 0; fi
    fi
    if printf '%s\n' "$line" >> "$LOG_FILE" 2>/dev/null; then
        if [[ "$BASHPID" == "$LOG_OWNER_PID" ]]; then LOG_SIZE=$((LOG_SIZE + bytes)); fi
    else
        local wwhy; t_to wwhy log_err_write2; _log_unavailable "$wwhy"
    fi
    return 0
}
