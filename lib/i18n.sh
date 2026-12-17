# shellcheck shell=bash
################################################################################
# MESSAGE CATALOGUE / CATALOGUE DE MESSAGES - AcmeFrag
#
# EN: Every sentence the user reads comes from a catalogue: locale/fr.msg or
#     locale/en.msg, one "key=format" line each, read with kv_parse_line (the
#     reader of the configuration) into an associative array. The files are
#     DATA: never sourced, never evaluated.
#       t KEY ARGS...          prints the message (use it as "$(t KEY ARGS...)")
#       t_to VAR KEY ARGS...   same, into variable VAR (no fork)
#       t_fr_to VAR KEY ARGS.. same, always in French (machine contracts: the
#                              "BILAN SANTÉ : ..." line of --health, which an
#                              external wrapper parses, stays in French in both
#                              languages)
#     Formats are printf formats with only %s, %d and %%; arguments are always
#     printf arguments, never pasted into the format, and extra arguments are
#     dropped (the format is never repeated). A missing key prints the key
#     itself and writes one WARN to the log per key.
#     Language: --lang, then ACMEFRAG_LANG, LC_ALL, LC_MESSAGES, LANG (first
#     non-empty value): a value starting with "en" gives English, anything else
#     (fr, C, POSIX, de_DE, nothing) gives French. ACMEFRAG_LANG is an environment
#     variable, not a configuration key. sudo may reset the environment, so the
#     relaunch under sudo passes the language resolved in the user's process as
#     "--lang fr|en" (unless --lang was given).
#     The catalogue is loaded once per run, at the start of parse_args (after a
#     pre-scan of --lang), so even a usage error is written in the right language.
#     As root, the catalogue and help files go through the same trust check as
#     the code (exit 8). Bootstrap texts that cannot use the catalogue (untrusted
#     or missing catalogue) are in French.
#
# FR: Chaque phrase lue par l'utilisateur vient d'un catalogue : locale/fr.msg
#     ou locale/en.msg, une ligne « clé=format » chacun, lues avec kv_parse_line
#     (le lecteur de la configuration) dans un tableau associatif. Ces fichiers
#     sont des DONNÉES : jamais sourcés, jamais évalués.
#       t CLÉ ARGS...          affiche le message (à utiliser en « $(t CLÉ ARGS...) »)
#       t_to VAR CLÉ ARGS...   idem, dans la variable VAR (sans fork)
#       t_fr_to VAR CLÉ ARGS.. idem, toujours en français (contrats machine : la
#                              ligne « BILAN SANTÉ : … » de --health, lue par une
#                              enveloppe externe, reste en français dans les deux
#                              langues)
#     Les formats sont des formats printf avec %s, %d et %% seulement ; les
#     arguments sont toujours des arguments de printf, jamais collés dans le
#     format, et les arguments en trop sont ignorés (le format n'est jamais
#     répété). Une clé absente affiche la clé et écrit un WARN au journal, une
#     fois par clé.
#     Langue : --lang, puis ACMEFRAG_LANG, LC_ALL, LC_MESSAGES, LANG (première
#     valeur non vide) : une valeur qui commence par « en » donne l'anglais, tout
#     le reste (fr, C, POSIX, de_DE, rien) le français. ACMEFRAG_LANG est une
#     variable d'environnement, pas une clé de configuration. sudo peut remettre
#     l'environnement à zéro : la relance sous sudo transmet donc la langue
#     résolue dans le processus de l'utilisateur en « --lang fr|en » (sauf si
#     --lang était donné).
#     Le catalogue est chargé une fois par exécution, au début de parse_args
#     (après une lecture préalable de --lang) : une erreur d'usage est déjà dans
#     la bonne langue. En root, le catalogue et les fichiers d'aide passent le
#     même contrôle de confiance que le code (code 8). Les textes d'amorçage qui
#     ne peuvent pas utiliser le catalogue (catalogue non fiable ou absent) sont
#     en français.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# EN: kv_parse_line (also used by the catalogue reader) lives in the config reader.
# FR: kv_parse_line (aussi utilisé par le lecteur de catalogue) vit dans le lecteur de configuration.
# shellcheck source=lib/config.sh
source "${BASH_SOURCE[0]%/*}/config.sh"

# EN: Catalogue directory. Assigned unconditionally: an inherited value must not
#     redirect a root process to another directory.
# FR: Dossier des catalogues. Affecté sans condition : une valeur héritée ne doit
#     pas rediriger un processus root vers un autre dossier.
if [[ -n "${ACMEFRAG_HOME:-}" ]]; then I18N_DIR="${ACMEFRAG_HOME}/locale"
else I18N_DIR="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)/locale"; fi

declare -gA MSG=() MSG_FR=() I18N_MISSING=()
I18N_LANG="" I18N_LOADED="" I18N_FR_LOADED=""

# EN: Sets variable $1 to fr|en: UI_LANG (--lang), then the first non-empty of
#     ACMEFRAG_LANG, LC_ALL, LC_MESSAGES, LANG; "en..." gives en, anything else fr.
# FR: Pose la variable $1 à fr|en : UI_LANG (--lang), puis la première valeur non
#     vide de ACMEFRAG_LANG, LC_ALL, LC_MESSAGES, LANG ; « en… » donne en, le reste fr.
_i18n_lang_to() {
    local _il_v
    for _il_v in "${UI_LANG:-}" "${ACMEFRAG_LANG:-}" "${LC_ALL:-}" "${LC_MESSAGES:-}" "${LANG:-}"; do
        [[ -n "$_il_v" ]] || continue
        if [[ "$_il_v" == en* ]]; then printf -v "$1" '%s' en; else printf -v "$1" '%s' fr; fi
        return 0
    done
    printf -v "$1" '%s' fr
}

# EN: Prints fr or en (see _i18n_lang_to).
# FR: Affiche fr ou en (voir _i18n_lang_to).
detect_lang() { local _dl; _i18n_lang_to _dl; printf '%s\n' "$_dl"; }

# EN: Bootstrap refusal (the catalogue cannot be used): French, on stderr, exit 8.
# FR: Refus d'amorçage (le catalogue est inutilisable) : français, sur stderr, code 8.
_i18n_refuse() {
    local why="${UNTRUSTED_WHY:-}"
    [[ -n "$why" ]] || why=$'n\'est pas de confiance'

    printf '   ❌ Refus : %s %s (voir docs/acmefrag.fr.md, « Sécurité »).\n' "$1" "$why" >&2
    exit "${EXIT_UNTRUSTED:-8}"
}

# EN: Reads catalogue file $1 into the associative array named $2 (emptied first).
#     Returns 1 if the file cannot be read. As root, an untrusted file exits 8.
#     Malformed lines are skipped (the tests reject them).
# FR: Lit le catalogue $1 dans le tableau associatif nommé $2 (vidé d'abord).
#     Retour 1 si le fichier est illisible. En root, un fichier non fiable : code 8.
#     Les lignes mal formées sont sautées (les tests les refusent).
_i18n_read() {
    local file="$1" line rc
    local -n _ir_tbl="$2"
    _ir_tbl=()
    [[ -f "$file" && -r "$file" ]] || return 1
    if is_root && ! root_may_use "$file"; then _i18n_refuse "$file"; fi
    while IFS= read -r line || [[ -n "$line" ]]; do
        rc=0; kv_parse_line "$line" || rc=$?
        (( rc == 0 )) || continue
        # shellcheck disable=SC2004  # associative array: the key is text, not arithmetic
        _ir_tbl[$KV_KEY]="$KV_VALUE"
    done < "$file"
}

# EN: Loads the catalogue of language $1 (fr|en). An unreadable catalogue falls
#     back to French, then to an empty one (keys are printed): one French line on
#     stderr says so.
# FR: Charge le catalogue de la langue $1 (fr|en). Un catalogue illisible se
#     replie sur le français, puis sur un catalogue vide (les clés s'affichent) :
#     une ligne en français sur stderr le dit.
i18n_load() {
    local lang="$1"
    I18N_LOADED=1 I18N_LANG="$lang"
    _i18n_read "${I18N_DIR}/${lang}.msg" MSG && return 0
    printf '   ⚠️  Catalogue de messages illisible : %s/%s.msg\n' "$I18N_DIR" "$lang" >&2
    [[ "$lang" == fr ]] && return 0
    I18N_LANG=fr
    _i18n_read "${I18N_DIR}/fr.msg" MSG || true
}

# EN: Loads the catalogue once per run (the language is detected now).
# FR: Charge le catalogue une fois par exécution (la langue est détectée ici).
i18n_init() {
    [[ -z "$I18N_LOADED" ]] || return 0
    local lang
    _i18n_lang_to lang
    i18n_load "$lang"
}

# EN: Formats message KEY of table $1 into variable $2. The table is MSG or
#     MSG_FR. A missing key gives the key and one WARN per key.
# FR: Met en forme le message CLÉ de la table $1 dans la variable $2. La table est
#     MSG ou MSG_FR. Une clé absente donne la clé et un WARN par clé.
_t_format() {
    local -n _tf_tbl="$1"
    local _tf_var="$2" _tf_key="$3" _tf_fmt _tf_s _tf_n _tf_pp='%%'
    shift 3
    if [[ -z "${_tf_tbl[$_tf_key]+x}" ]]; then
        if [[ -z "${I18N_MISSING[$_tf_key]+x}" ]]; then
            I18N_MISSING[$_tf_key]=1
            # EN: t often runs in a $(...) subshell, whose I18N_MISSING is lost: the
            #     log itself tells whether this run already reported the key.
            # FR: t tourne souvent dans un sous-shell $(...) dont I18N_MISSING est perdu :
            #     c'est le journal qui dit si cette exécution a déjà signalé la clé.
            _tf_s="missing key: ${_tf_key} (run ${LOG_OWNER_PID:-0})"
            grep -qF -- "$_tf_s" "${LOG_FILE:-/dev/null}" 2>/dev/null \
                || log_write WARN "message catalogue: $_tf_s"
        fi
        printf -v "$_tf_var" '%s' "$_tf_key"
        return 0
    fi
    _tf_fmt="${_tf_tbl[$_tf_key]}"
    # EN: number of marks = "%" left once "%%" is removed; extra arguments are dropped.
    # FR: nombre de marques = « % » restants une fois « %% » retiré ; arguments en trop jetés.
    _tf_s="${_tf_fmt//"$_tf_pp"/}"; _tf_s="${_tf_s//[^%]/}"; _tf_n=${#_tf_s}
    set -- "${@:1:_tf_n}"
    # shellcheck disable=SC2059  # the format comes from the trusted catalogue, never from data
    printf -v "$_tf_var" -- "$_tf_fmt" "$@" 2>/dev/null || true
}

# EN: t_to VAR KEY ARGS... : message into VAR, in the language of the run.
# FR: t_to VAR CLÉ ARGS... : message dans VAR, dans la langue de l'exécution.
t_to() {
    [[ -n "$I18N_LOADED" ]] || i18n_init
    _t_format MSG "$@"
}

# EN: t KEY ARGS... : prints the message, without a newline (for "$(t ...)").
# FR: t CLÉ ARGS... : affiche le message, sans retour à la ligne (pour « $(t ...) »).
t() {
    local _t_out
    t_to _t_out "$@"
    printf '%s' "$_t_out"
}

# EN: t_fr_to VAR KEY ARGS... : always French, whatever the language of the run.
#     The French catalogue is read on first use when the run is in English.
# FR: t_fr_to VAR CLÉ ARGS... : toujours en français, quelle que soit la langue de
#     l'exécution. Le catalogue français est lu au premier emploi si l'exécution
#     est en anglais.
t_fr_to() {
    [[ -n "$I18N_LOADED" ]] || i18n_init
    if [[ "$I18N_LANG" == fr ]]; then _t_format MSG "$@"; return 0; fi
    if [[ -z "$I18N_FR_LOADED" ]]; then
        I18N_FR_LOADED=1
        _i18n_read "${I18N_DIR}/fr.msg" MSG_FR || true
    fi
    _t_format MSG_FR "$@"
}

# EN: Prints the text file locale/$1.<lang>.txt as it is (the help), French if the
#     language has none. As root it goes through the trust check (exit 8).
# FR: Affiche tel quel le fichier locale/$1.<langue>.txt (l'aide), le français si la
#     langue n'en a pas. En root il passe le contrôle de confiance (code 8).
i18n_print_file() {
    local f="${I18N_DIR}/$1.${I18N_LANG:-fr}.txt" line
    [[ -r "$f" ]] || f="${I18N_DIR}/$1.fr.txt"
    [[ -r "$f" ]] || die "$EXIT_ERROR" "$(t err_help_missing "$f")"
    if is_root && ! root_may_use "$f"; then _i18n_refuse "$f"; fi
    while IFS= read -r line || [[ -n "$line" ]]; do printf '%s\n' "$line"; done < "$f"
}
