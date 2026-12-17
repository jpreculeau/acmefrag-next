#!/usr/bin/env bash
################################################################################
# ACMEFRAG - Défragmenteur intelligent XFS + EXT4
# Analyse la fragmentation fichier par fichier, ne traite que ce qui gêne vraiment
# la lecture, protège les SSD et surveille le disque (SMART / températures).
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# bash >= 4.4 requis. Ce contrôle est la première commande du fichier, avant tout
#     chargement, en syntaxe lisible par bash 3.2 : un vieux bash reçoit une ligne claire
#     (français et anglais, le catalogue n'est pas encore chargé) et le code 3 (dépendance
#     absente ; les constantes EXIT_* n'existent pas encore). ACMEFRAG_TEST_BASH_VERSION=
#     "MAJEUR MINEUR" sert aux essais seulement : le vrai BASH_VERSINFO est TOUJOURS
#     contrôlé d'abord ; la valeur d'essai ne peut qu'ajouter un refus, jamais sauver un
#     vieux bash ; une valeur qui n'est pas deux nombres est ignorée.
_bv_exit=3                    # = EXIT_DEPENDENCY (lib/common.sh)
_bv_found=""
# Version $1.$2 trop ancienne (< 4.4) ou illisible ? 0 = oui.
_bash_too_old() {
    case "$1" in ''|*[!0-9]*) return 0 ;; esac
    case "$2" in ''|*[!0-9]*) return 0 ;; esac
    [ "${#1}" -gt 4 ] && return 1
    [ "$1" -lt 4 ] || { [ "$1" -eq 4 ] && [ "$2" -lt 4 ]; }
}
# $1 $2 = vraie version, $3 = valeur d'essai (« MAJEUR MINEUR », ou vide). 0 = refusé ;
# _bv_found reçoit la version qui a causé le refus.
_bash_version_refused() {
    local tmaj tmin
    if _bash_too_old "$1" "$2"; then _bv_found="$1.$2"; return 0; fi
    [ -n "$3" ] || return 1
    tmaj="${3%% *}"; tmin="${3#* }"
    case "$tmaj$tmin" in *[!0-9]*) return 1 ;; esac          # pas deux nombres : ignorée
    case "$3" in *" "*" "*) return 1 ;; *" "*) ;; *) return 1 ;; esac
    if _bash_too_old "$tmaj" "$tmin"; then _bv_found="$tmaj.$tmin"; return 0; fi
    return 1
}
if _bash_version_refused "${BASH_VERSINFO[0]:-0}" "${BASH_VERSINFO[1]:-0}" "${ACMEFRAG_TEST_BASH_VERSION:-}"; then
    echo "AcmeFrag: bash 4.4 ou plus récent requis (trouvé ${_bv_found}) / bash 4.4 or newer required (found ${_bv_found})" >&2
    exit "$_bv_exit"
fi
unset _bv_found _bv_exit

set -Eeuo pipefail

# PATH explicite, avant tout contrôle d'outil. Les outils de défragmentation et de
# santé (filefrag, xfs_fsr, e4defrag, smartctl, xfs_db, e2freefrag) sont dans
# /usr/sbin sous Debian ; or le PATH d'un crontab de root est /usr/bin:/bin, et celui
# d'un utilisateur peut ne pas contenir sbin.
#  - root : PATH fixe, celui de l'appelant est ignoré (un PATH hostile ne désigne
#    jamais un outil lancé en root) ;
#  - autre compte : PATH de l'appelant gardé, /usr/local/sbin, /usr/sbin et /sbin
#    ajoutés à la fin s'ils manquent (sudo, lui, utilise son secure_path).
# $1 = EUID, $2 = PATH de l'appelant, $3 = dossiers à ajouter (ACMEFRAG_TEST_SBIN,
# essais seulement : il ne change jamais le PATH de root).
compute_safe_path() {
    local out="$2" d
    local -a dirs=()
    if [[ "$1" == 0 ]]; then
        printf '%s\n' "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
        return 0
    fi
    IFS=: read -ra dirs <<< "$3"
    for d in "${dirs[@]}"; do
        case ":${out}:" in *":${d}:"*) ;; *) out="${out:+${out}:}${d}" ;; esac
    done
    printf '%s\n' "$out"
}
PATH=$(compute_safe_path "$EUID" "${PATH:-}" "${ACMEFRAG_TEST_SBIN-/usr/local/sbin:/usr/sbin:/sbin}")
export PATH

# Locale : on ne force plus LC_ALL (la langue des messages se lit dans --lang,
# ACMEFRAG_LANG, LC_ALL, LC_MESSAGES, LANG : voir lib/i18n.sh). Les étapes dont la
# sortie est lue ou triée (filefrag, xfs_fsr, tri du CSV) posent elles-mêmes LC_ALL=C.

readonly ACMEFRAG_VERSION="5.0.0"
# readlink -f : fonctionne aussi via un lien symbolique (/usr/local/bin/acmefrag)
ACMEFRAG_HOME="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
readonly ACMEFRAG_HOME
readonly ACMEFRAG_SELF="${ACMEFRAG_HOME}/AcmeFrag.sh"

# ==============================================================================
# CONFIANCE (le script tourne en root) — définie ici, avant tout chargement : un
# module modifiable par un autre compte ne doit jamais être exécuté, et c'est ce
# fichier qui en décide. Le contrôle de AcmeFrag.sh lui-même est forcément après
# coup : au lanceur (sudoers, cron) de garantir le point d'entrée.
# ==============================================================================
# Chemin $1 sûr pour root : lui et chacun de ses parents jusqu'à / ne sont pas
# des liens symboliques, appartiennent à root ou à l'uid $2, ne sont inscriptibles
# par le groupe que si ce groupe est root ou le gid $3, et par les autres que s'il
# s'agit d'un parent « sticky » de root (/tmp), jamais du chemin lui-même (sauf
# $4 = parent : $1 est l'ancêtre d'un dossier à créer). Sinon un autre compte
# pourrait y substituer un fichier.
path_trusted() {
    local p="$1" uid_ok="${2:-0}" gid_ok="${3:-0}" uid gid mode final=true
    [[ "${4:-}" == parent ]] && final=false
    [[ "$p" == /* ]] || return 1
    while :; do
        [[ -L "$p" ]] && return 1
        read -r uid gid mode < <(stat -c '%u %g %a' -- "$p" 2>/dev/null) || return 1
        [[ "$uid" == 0 || "$uid" == "$uid_ok" ]] || return 1
        if (( 8#$mode & 8#020 )) && [[ "$gid" != 0 && "$gid" != "$gid_ok" ]]; then return 1; fi
        if (( 8#$mode & 8#002 )) && { $final || ! (( 8#$mode & 8#1000 )) || [[ "$uid" != 0 ]]; }; then
            return 1
        fi
        [[ "$p" == / ]] && return 0
        p="${p%/*}"; p="${p:-/}"; final=false
    done
}

# Toute consultation de l'annuaire (getent) passe par ce délai : un annuaire réseau
# qui ne répond pas ne doit jamais bloquer root.
_getent() { timeout --kill-after=5 10 getent "$@"; }

# Groupe $1 privé au compte $2 : aucun membre déclaré, et aucun autre compte
# ne l'a pour groupe principal (un groupe partagé comme « users » ne l'est pas).
# Sans getent, ou si la liste des comptes est illisible : groupe refusé.
_private_group() {
    local entry members others
    command -v getent >/dev/null 2>&1 || return 1
    # Annuaire muet ou groupe inconnu (délai, code 124 ; gid absent, code 2) : refusé,
    # jamais « sans membre » : root ne doit pas faire confiance sur un silence.
    entry=$(_getent group "$1" 2>/dev/null) || return 1
    members=$(cut -d: -f4 <<< "$entry")
    others=$(_getent passwd 2>/dev/null | awk -F: -v g="$1" -v u="$2" '$4 == g && $3 != u { n++ } END { print n + 0 }') \
        || return 1                                        # pipefail : échec de getent
    [[ -z "$members" && "$others" == 0 ]]
}

# Comptes de confiance en root : pose TRUSTED_UID et TRUSTED_GID. L'utilisateur
# sudo, et son groupe s'il lui est privé, seulement si AcmeFrag lui appartient (clone
# personnel lancé par sudo : il pourrait de toute façon tout faire en root) ; sinon
# root seul (installation root, cron, règle sudoers limitée à AcmeFrag). Calculé une
# fois par exécution (et par couple SUDO_UID/SUDO_GID) : l'énumération des comptes
# coûte cher et root_may_use est appelé une vingtaine de fois par passage.
TRUSTED_UID="" TRUSTED_GID="" _TRUSTED_KEY=""
_trusted_owner_load() {
    local key="${SUDO_UID:-}|${SUDO_GID:-}" gid
    [[ "$_TRUSTED_KEY" != "$key" ]] || return 0
    if [[ "${SUDO_UID:-}" =~ ^[0-9]+$ && "$(stat -c %u -- "$ACMEFRAG_SELF" 2>/dev/null)" == "$SUDO_UID" ]]; then
        gid="${SUDO_GID:-}"; [[ "$gid" =~ ^[0-9]+$ ]] && _private_group "$gid" "$SUDO_UID" || gid=0
        TRUSTED_UID="$SUDO_UID" TRUSTED_GID="$gid"
    else
        TRUSTED_UID=0 TRUSTED_GID=0
    fi
    _TRUSTED_KEY="$key"
}

# « uid gid » des comptes de confiance, sur la sortie standard
trusted_owner() { _trusted_owner_load; printf '%s %s\n' "$TRUSTED_UID" "$TRUSTED_GID"; }

# Root peut-il charger, lire ou écrire $1 sans risque ($2 = parent : voir
# path_trusted) ? Hors root : toujours.
root_may_use() {
    (( EUID == 0 )) || return 0
    _trusted_owner_load
    path_trusted "$1" "$TRUSTED_UID" "$TRUSTED_GID" "${2:-}"
}

# Raison d'un refus de confiance, pour le seul refus d'amorçage ci-dessous (avant
# tout chargement : le catalogue n'est pas encore lisible, donc en français). Les
# autres messages prennent la raison du catalogue : t untrusted_why.
readonly UNTRUSTED_WHY="n'appartient pas à un compte de confiance (root, ou l'utilisateur sudo si AcmeFrag lui appartient), est un lien symbolique ou est modifiable par un autre compte"

# Code 8, posé ici car lib/common.sh (qui reprend cette valeur) n'est pas encore chargé
readonly EXIT_UNTRUSTED=8

for _f in "$ACMEFRAG_SELF" "${ACMEFRAG_HOME}/lib/common.sh" "${ACMEFRAG_HOME}/lib/i18n.sh" \
          "${ACMEFRAG_HOME}/lib/config.sh" "${ACMEFRAG_HOME}/lib/output.sh"; do
    root_may_use "$_f" || {
        printf '   ✗ Refus : %s %s (voir docs/acmefrag.fr.md, « Sécurité »).\n' "$_f" "$UNTRUSTED_WHY" >&2
        exit "$EXIT_UNTRUSTED"
    }
done
unset _f

# shellcheck source=lib/common.sh
source "${ACMEFRAG_HOME}/lib/common.sh"

# ==============================================================================
# CHEMINS D'ÉTAT — journaux, rapports, historique santé et verrou vivent hors du
# dossier du code (qui peut être en lecture seule, ou appartenir à un autre compte).
# ==============================================================================
# Pose STATE_DIR (dossier d'état) et STATE_NOTE (raison d'un repli, sinon vide) :
#   - hors root : ${XDG_STATE_HOME:-~/.local/state}/acmefrag ;
#   - root sans SUDO_USER (cron, service) : /var/log/acmefrag ;
#   - root avec SUDO_USER : le dossier de cet utilisateur (dossier personnel lu
#     par getent : l'environnement de root après sudo n'est pas le sien), seulement
#     si root peut y écrire sans risque — même règle que pour les rapports
#     (l'ancêtre existant le plus proche est contrôlé AVANT toute création) ;
#     sinon repli sur /var/log/acmefrag, avec la raison dans STATE_NOTE.
# ACMEFRAG_STATE_DIR (essais seulement, comme ACMEFRAG_USER_CONF) impose le dossier ;
# les contrôles de confiance de require_state_dirs s'y appliquent quand même.
_state_resolve() {
    local home base d
    STATE_NOTE="" STATE_FATAL=""
    if [[ "${ACMEFRAG_STATE_DIR:-}" == /* ]]; then STATE_DIR="$ACMEFRAG_STATE_DIR"; return 0; fi
    if ! is_root; then
        if [[ "${XDG_STATE_HOME:-}" == /* ]]; then STATE_DIR="${XDG_STATE_HOME%/}/acmefrag"
        elif [[ "${HOME:-}" == /* ]]; then STATE_DIR="${HOME%/}/.local/state/acmefrag"
        else STATE_DIR=""; fi
        return 0
    fi
    _state_system_dir
    [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]] || return 0
    sudo_home_load
    home="$SUDO_HOME"
    if [[ "$home" != /* ]]; then
        STATE_NOTE=$(t state_home_missing "$SUDO_USER")
        return 0
    fi
    base="${home%/}/.local/state/acmefrag"
    d="$base"
    while [[ ! -e "$d" ]]; do d="${d%/*}"; d="${d:-/}"; done
    if [[ "$d" == "$base" ]]; then
        root_may_use "$d" && { STATE_DIR="$base"; return 0; }
    else
        root_may_use "$d" parent && { STATE_DIR="$base"; return 0; }
    fi
    STATE_NOTE=$(t state_not_used "$base" "$d" "$(t untrusted_why)")
}

# Dossier d'état système de root : /var/log/acmefrag si /var/log est sûr (sur
# certains systèmes, /var/log est inscriptible par un groupe : un de ses membres
# pourrait remplacer le dossier par un lien), sinon /var/lib/acmefrag (dossier
# d'état FHS, choix normal sans avertissement) ; si aucun des deux parents n'est
# sûr, STATE_DIR est vide et STATE_FATAL dit lequel et pourquoi (code 8).
_state_system_dir() {
    STATE_FATAL=""
    if root_may_use /var/log; then STATE_DIR=/var/log/acmefrag
    elif root_may_use /var/lib; then STATE_DIR=/var/lib/acmefrag
    else
        STATE_DIR=""
        STATE_FATAL=$(t state_fatal "$(t untrusted_why)" "$(t untrusted_why)")
    fi
}

# Dossier d'état, sur la sortie standard (aide des tests : le programme lit STATE_DIR)
state_dir() { local STATE_DIR STATE_NOTE STATE_FATAL; _state_resolve; printf '%s\n' "$STATE_DIR"; }

# Après la configuration : résout STATE_DIR et le défaut de REPORT_DIR
# (<état>/reports) ; avertit d'un repli et de l'ancien dossier reports du code.
resolve_state_paths() {
    # Barres finales retirées d'abord : « reports/ » et « reports » désignent le même dossier
    while (( ${#REPORT_DIR} > 1 )) && [[ "$REPORT_DIR" == */ ]]; do REPORT_DIR="${REPORT_DIR%/}"; done
    _state_resolve
    [[ -z "$STATE_FATAL" ]] || die "$EXIT_UNTRUSTED" "$(t state_refused "$STATE_FATAL")"
    # Repli structurel (AcmeFrag appartient à root, lancé par sudo : le cas normal d'une
    # installation root) : pas d'avertissement à chaque passage. Une ligne INFO au
    # journal ; le verdict final donne de toute façon l'emplacement du journal.
    [[ -z "$STATE_NOTE" ]] || config_log_only INFO "$(t state_fallback "$STATE_DIR" "$STATE_NOTE")"
    if [[ -z "$REPORT_DIR" && -n "$STATE_DIR" ]]; then
        REPORT_DIR="${STATE_DIR}/reports"
        CONFIG_ORIGIN[REPORT_DIR]=default
    fi
    if [[ -d "${ACMEFRAG_HOME}/reports" && "$REPORT_DIR" != "${ACMEFRAG_HOME}/reports" ]]; then
        _config_warn "$(t reports_old_unused "${ACMEFRAG_HOME}/reports" "${REPORT_DIR:-?}")"
    fi
    # Historique santé de 4.x : REPORT_DIR/sante, et l'ancien défaut <code>/reports/sante
    local d old_health=()
    [[ -z "$REPORT_DIR" ]] || old_health+=("$REPORT_DIR/sante")
    [[ "${old_health[0]:-}" == "${ACMEFRAG_HOME}/reports/sante" ]] || old_health+=("${ACMEFRAG_HOME}/reports/sante")
    for d in "${old_health[@]}"; do
        [[ ! -d "$d" ]] || _config_warn "$(t health_old_unused "$d" "${STATE_DIR}/health")"
    done
    return 0
}

# Fichier du verrou : dossier d'exécution (/run pour root, sinon
# ${XDG_RUNTIME_DIR:-/run/user/<uid>}) ; à défaut, le dossier d'état. Jamais /tmp.
lock_path() {
    local rt
    if is_root; then rt=/run
    elif [[ "${XDG_RUNTIME_DIR:-}" == /* ]]; then rt="${XDG_RUNTIME_DIR%/}"
    else rt="/run/user/${UID}"; fi
    if [[ -d "$rt" ]]; then printf '%s/acmefrag.lock\n' "$rt"
    else printf '%s/acmefrag.lock\n' "${STATE_DIR%/}"; fi
}

# ==============================================================================
# AIDE
# ==============================================================================
# Titre (avec la version) puis texte tel quel : locale/help.<langue>.txt, un écran
# (40 lignes, 80 colonnes), même contenu en français et en anglais.
print_help() {
    printf '%s\n' "$(t help_title "$ACMEFRAG_VERSION")"
    i18n_print_file help
}

# ==============================================================================
# ARGUMENTS
# ==============================================================================
CLI_TARGET="" CLI_MODE="" CLI_SEUIL="" CLI_TOP="" CLI_MIN_EXT=""
CLI_DRY_RUN="" CLI_FORCE_SSD="" CLI_NO_MONITOR="" CLI_NO_QOS=""
CLI_HEALTH="" CLI_FORCE_HEALTH="" CLI_CONFIG="" CLI_PRINT_CONFIG="" CLI_QOS_APPLIED="" CLI_LEGACY_ENV=""
# Options communes : lues et validées ici, leurs effets viennent avec la console
# (VERBOSITY, CLI_NO_COLOR), les messages (UI_LANG, vide = automatique) et le bilan
# (OUTPUT_FORMAT).
# shellcheck disable=SC2034  # variables lues par les modules d'affichage
VERBOSITY=1 CLI_NO_COLOR="" OUTPUT_FORMAT=text UI_LANG=""

_need_uint() {  # $1 = option, $2 = valeur
    is_uint "${2:-}" || die "$EXIT_USAGE" "$(t err_need_uint "$1" "${2:-}")"
}

_need_choice() {  # $1 = option, $2 = valeur, puis les valeurs permises
    local opt="$1" val="${2:-}" c; shift 2
    for c in "$@"; do [[ "$val" == "$c" ]] && return 0; done
    die "$EXIT_USAGE" "$(t err_need_choice "$opt" "$*" "$val")"
}

parse_args() {
    local quiet="" verbose="" prev="" vt="" a
    # La langue d'abord : lecture préalable de --lang (valeurs valides seulement ;
    # la boucle ci-dessous valide pour de bon), puis chargement unique du
    # catalogue. Toute erreur d'usage, même avant --lang sur la ligne, est ainsi
    # dans la langue demandée.
    for a in "$@"; do
        [[ "${prev:-}" == --lang && ( "$a" == fr || "$a" == en ) ]] && UI_LANG="$a"
        [[ "$a" == -- ]] && break
        # la valeur d'une autre option (--config --lang : un fichier nommé « --lang ») n'est pas une option
        case "$prev" in
            --config|--format|-s|--threshold|--seuil|-t|--top|-e|--min-extents|--legacy-env) prev=""; continue ;;
        esac
        prev="$a"
    done
    prev=""
    i18n_init
    while (( $# > 0 )); do
        case "$1" in
            -h|--help|--aide)   print_help; exit "$EXIT_OK" ;;
            -V|--version)       echo "acmefrag ${ACMEFRAG_VERSION}"; exit "$EXIT_OK" ;;
            --auto)             CLI_MODE=auto ;;
            --interactive)      CLI_MODE=interactive ;;
            -n|--dry-run)       CLI_DRY_RUN=true ;;
            --force-ssd)        CLI_FORCE_SSD=true ;;
            --health|--sante)   CLI_HEALTH=true ;;
            --force-health|--force-sante) CLI_FORCE_HEALTH=true ;;
            --no-monitor)       CLI_NO_MONITOR=true ;;
            --no-qos)           CLI_NO_QOS=true ;;
            --qos-applied)      CLI_QOS_APPLIED=true ;;   # interne : posé par apply_qos au relancement
            --legacy-env)       (( $# >= 2 )) || die "$EXIT_USAGE" "$(t err_unknown_option "$1")"
                                CLI_LEGACY_ENV="$2"; shift; vt=1 ;;   # interne : variables 4.x trouvées avant le relancement
            --config)           [[ -n "${2:-}" ]] || die "$EXIT_USAGE" "$(t err_config_needs_file)"
                                CLI_CONFIG="$2"; shift; vt=1 ;;
            --print-config)     CLI_PRINT_CONFIG=true ;;
            -q|--quiet)         quiet=true; VERBOSITY=0 ;;
            -v|--verbose)       verbose=true; VERBOSITY=$(( VERBOSITY < 1 ? 2 : VERBOSITY + 1 )) ;;
            --no-color)         CLI_NO_COLOR=true ;;
            --lang)             _need_choice "$1" "${2:-}" fr en; UI_LANG="$2"; shift; vt=1 ;;
            --format)           _need_choice "$1" "${2:-}" text json; OUTPUT_FORMAT="$2"; shift; vt=1 ;;
            -s|--threshold|--seuil) _need_uint "$1" "${2:-}"; CLI_SEUIL="$2"; shift; vt=1 ;;
            -t|--top)           _need_uint "$1" "${2:-}"; CLI_TOP="$2"; shift; vt=1 ;;
            -e|--min-extents)   _need_uint "$1" "${2:-}"; CLI_MIN_EXT="$2"; shift; vt=1 ;;
            --)                 shift; break ;;
            -*)                 die "$EXIT_USAGE" "$(t err_unknown_option "$1")" ;;
            *)  # -n vaut --dry-run depuis la 5.0 : l'ancien « -n 50 » (nombre de fichiers) est devenu -t
                if [[ "$prev" == -n ]] && is_uint "$1"; then
                    die "$EXIT_USAGE" "$(t err_n_is_dry_run "$1" "$1")"
                fi
                [[ -z "$CLI_TARGET" ]] || die "$EXIT_USAGE" "$(t err_one_target "$CLI_TARGET" "$1")"
                CLI_TARGET="$1" ;;
        esac
        # la valeur d'une option n'est pas une option : elle ne compte pas comme « précédent »
        if [[ -n "$vt" ]]; then prev=""; vt=""; else prev="$1"; fi
        shift
    done
    [[ -z "$quiet" || -z "$verbose" ]] || die "$EXIT_USAGE" "$(t err_q_v_exclusive)"
    # Le bilan JSON est fait pour être lu par un programme : jamais de menu ni de question
    [[ "$OUTPUT_FORMAT" != json || "$CLI_MODE" != interactive ]] || die "$EXIT_USAGE" "$(t err_json_interactive)"
    if (( $# > 0 )); then
        [[ -z "$CLI_TARGET" && $# -eq 1 ]] || die "$EXIT_USAGE" "$(t err_extra_args "$*")"
        CLI_TARGET="$1"
    fi
}

# Les options CLI priment sur la configuration
apply_cli_overrides() {
    [[ -n "$CLI_SEUIL" ]]      && config_set_cli INTEL_THRESHOLD_MO "$CLI_SEUIL"
    [[ -n "$CLI_TOP" ]]        && config_set_cli DEFAULT_TOP_LIMIT "$CLI_TOP"
    [[ -n "$CLI_MIN_EXT" ]]    && config_set_cli DEFAULT_MIN_EXTENTS "$CLI_MIN_EXT"
    [[ -n "$CLI_DRY_RUN" ]]    && DRY_RUN=true
    [[ -n "$CLI_FORCE_SSD" ]]  && FORCE_SSD=true
    [[ -n "$CLI_FORCE_HEALTH" ]] && FORCE_HEALTH=true
    [[ -n "$CLI_NO_MONITOR" ]] && config_set_cli MONITOR_ENABLE false
    [[ -n "$CLI_NO_QOS" ]]     && config_set_cli QOS_ENABLE false
    return 0
}

# Mode effectif : explicite, sinon interactif seulement si stdin est un terminal ;
# jamais interactif avec --format json (non interactif par construction)
resolve_mode() {
    if [[ -n "$CLI_MODE" ]]; then echo "$CLI_MODE"
    elif [[ "$OUTPUT_FORMAT" == json ]]; then echo auto
    elif [[ -t 0 ]]; then echo interactive
    else echo auto
    fi
}

# ==============================================================================
# PRIVILÈGES ET QUALITÉ DE SERVICE
# ==============================================================================
# Tout le script tourne en root (une seule élévation, plus de `sudo` épars) puis
# se relance sous nice/ionice : xfs_fsr et e4defrag héritent du bridage.
ensure_root() {
    (( EUID == 0 )) && return 0
    command -v sudo >/dev/null 2>&1 || die "$EXIT_DEPENDENCY" "$(t err_need_root_no_sudo)"
    # sudo remet l'environnement à zéro (env_reset) : la langue résolue ici, dans le
    # processus de l'utilisateur, voyage en --lang (sauf si l'utilisateur l'a donné).
    local -a lang_args=(--lang "$(detect_lang)") a
    for a in "$@"; do [[ "$a" == -- ]] && break; [[ "$a" == --lang ]] && lang_args=(); done
    # Les variables 4.x trouvées (retirées de l'environnement par le balayage) suivent aussi,
    # sous --legacy-env : le processus root, le dernier, avertit une fois.
    local -a legacy_args=()
    (( ${#CONFIG_LEGACY_ENV_FOUND[@]} == 0 )) || legacy_args=(--legacy-env "$(IFS=,; printf '%s' "${CONFIG_LEGACY_ENV_FOUND[*]}")")
    exec sudo -- "$ACMEFRAG_SELF" "${lang_args[@]}" "${legacy_args[@]}" "$@"
}

# Le relancement sous nice/ionice est signalé par l'argument interne --qos-applied
# (jamais par une variable d'environnement : un cron ou un script qui l'exporterait
# sauterait le bridage). Le bandeau, lui, ne se fie pas à ce marqueur : qos_describe
# lit les valeurs réellement en vigueur.
apply_qos() {
    # Pas de relance : ce processus est le dernier, il affiche les avertissements en tampon
    if ! is_true "$QOS_ENABLE" || [[ -n "$CLI_QOS_APPLIED" ]]; then
        config_flush_warnings; CONFIG_QUIET=""
        return 0
    fi
    local -a prio=(nice -n "$QOS_NICE")
    command -v ionice >/dev/null 2>&1 && prio+=(ionice -c "$QOS_IO_CLASS")
    # Les variables 4.x trouvées suivent la relance (retirées de l'environnement par le balayage)
    local -a legacy=()
    (( ${#CONFIG_LEGACY_ENV_FOUND[@]} == 0 )) || legacy=(--legacy-env "$(IFS=,; printf '%s' "${CONFIG_LEGACY_ENV_FOUND[*]}")")
    exec "${prio[@]}" "$ACMEFRAG_SELF" --qos-applied "${legacy[@]}" "$@"
}

# nice $1 en vigueur au moins égal à QOS_NICE ? `nice -n` ajoute à celui du parent
# (un service déjà à Nice=5 donne 15 pour QOS_NICE=10) : on compare au résultat réel.
_nice_enough() {
    is_uint "$1" && (( $1 >= QOS_NICE ))
}

# Texte du bandeau : le bridage tel qu'il est vraiment (nice du processus et classe
# d'E/S lue par ionice), pas tel qu'il a été demandé.
qos_describe() {
    local cur io cls=""
    is_true "$QOS_ENABLE" || { t qos_off; return 0; }
    cur=$(nice 2>/dev/null) || cur=""
    if command -v ionice >/dev/null 2>&1; then
        io=$(ionice -p "$$" 2>/dev/null) || io=""
        case "$io" in
            idle*) cls=3 ;; best-effort*) cls=2 ;; realtime*) cls=1 ;;
        esac
        if _nice_enough "$cur" && [[ "$cls" == "$QOS_IO_CLASS" ]]; then
            t qos_on "$cur" "$QOS_IO_CLASS"
        else
            t qos_not_applied "${cur:-?}" "${cls:-?}"
        fi
    elif _nice_enough "$cur"; then
        t qos_on_cpu "$cur"
    else
        t qos_not_applied "${cur:-?}" "-"
    fi
}

# ==============================================================================
# CYCLE DE VIE
# ==============================================================================
cleanup() {
    local rc=$?
    # Sortie en erreur sans verdict (refus, ERR, die) : le dire, avec le journal
    # (VERDICT_DONE évite tout doublon ; rien si le journal n'a pas été ouvert).
    if (( rc != 0 )) && [[ -z "$VERDICT_DONE" && -n "$LOG_FILE" ]]; then
        out_verdict fail "$(t verdict_failed_code "$rc" "$(log_note)")"
    fi
    stop_security_monitor 2>/dev/null || true
    (( ${#TMP_FILES[@]} == 0 )) || rm -f -- "${TMP_FILES[@]}"
    give_reports_back
    # Bilan JSON : ici, une seule fois, avec le vrai code de sortie (refus et erreurs compris)
    display_json_summary "$rc" 2>/dev/null || true
}

# --format json : stdout ne doit porter que le bilan. On met de côté la sortie
# standard d'origine (JSON_FD) et on envoie tout le reste de stdout vers stderr,
# y compris ce que des outils ou la surveillance écriraient. À appeler après les
# relances (sudo, nice), qui ne transmettent pas les descripteurs supplémentaires.
json_stdout_begin() {
    [[ "$OUTPUT_FORMAT" == json ]] || return 0
    exec {JSON_FD}>&1 1>&2
}

# Lancé via sudo : rendre à l'utilisateur ce que root a créé dans son dossier
# d'état (rapports, historique santé) et dans son dossier de rapports, seulement
# s'il est de confiance et dans un dossier qui est déjà le sien et que root a
# accepté (jamais récursif, jamais à travers un lien).
give_reports_back() {
    local uid d
    is_uint "${SUDO_UID:-}" || return 0
    read -r uid _ < <(trusted_owner)
    [[ "$uid" == "$SUDO_UID" ]] || return 0
    for d in "${STATE_DIR:-}" "${REPORT_DIR:-}"; do
        [[ -n "$d" && -d "$d" && ! -L "$d" && "$(stat -c %u -- "$d")" == "$SUDO_UID" ]] || continue
        root_may_use "$d" || continue
        find "$d" -maxdepth 2 ! -uid "$SUDO_UID" \( -type f -o -type d \) \
            -exec chown -h -- "${SUDO_UID}:${SUDO_GID:-$SUDO_UID}" {} + 2>/dev/null || true
    done
}

# Erreur non prévue (trap ERR) : la signaler et sortir en 1, quel que soit le code
# de la commande fautive (un 2 serait lu « usage »). $1 ligne, $2 code, $3 commande.
on_error() {
    err "$(t err_unexpected "$1" "$2" "$(printable "$3")")"
    exit "$EXIT_ERROR"
}

# $1 = code de sortie (130 Ctrl+C, 143 SIGTERM)
on_interrupt() {
    trap - INT TERM
    [[ -z "${CHILD_PID:-}" ]] || kill -TERM "$CHILD_PID" 2>/dev/null || true
    out_verdict warn "$(t verdict_interrupted "$(log_note)")"
    exit "$1"
}

# Verrou : une seule instance par session de travail (cron + manuel), pris sur
# lock_path (dossier d'exécution, 0600, jamais tronqué). Lien symbolique refusé :
# root y ouvrirait la cible.
acquire_lock() {
    local lock old_umask
    command -v flock >/dev/null 2>&1 || die "$EXIT_DEPENDENCY" "$(t err_no_flock)"
    lock=$(lock_path)
    [[ -L "$lock" || ( -e "$lock" && ! -f "$lock" ) ]] \
        && die "$EXIT_UNTRUSTED" "$(t err_lock_refused "$lock")"
    old_umask=$(umask); umask 077
    exec {LOCK_FD}>> "$lock" || { umask "$old_umask"; die "$EXIT_ERROR" "$(t err_lock_unreadable "$lock")"; }
    umask "$old_umask"
    flock -n "$LOCK_FD" || die "$EXIT_LOCKED" "$(t err_locked)"
}

# Journal persistant (<état>/acmefrag.log) : tout ce qui est affiché y est aussi
# écrit, avec les détails que la console cache (voir lib/output.sh). Refus d'un
# lien symbolique ou d'un fichier spécial : root ajouterait le journal à sa cible ;
# en root, le fichier existant et son dossier doivent être de confiance.
start_log() {
    local f="$1"
    [[ -L "$f" || ( -e "$f" && ! -f "$f" ) ]] && die "$EXIT_UNTRUSTED" "$(t err_log_refused_link "$f")"
    root_may_use "${f%/*}" || die "$EXIT_UNTRUSTED" "$(t err_log_refused_untrusted "${f%/*}" "$(t untrusted_why)")"
    if [[ -e "$f" ]]; then
        root_may_use "$f" || die "$EXIT_UNTRUSTED" "$(t err_log_refused_untrusted "$f" "$(t untrusted_why)")"
    fi
    log_init "$f"
    config_replay_log      # avertissements de la configuration, émis avant l'ouverture du journal
}

# En root, ne charger que du code qu'aucun autre compte (hors utilisateur sudo)
# ne peut modifier : il serait exécuté avec tous les droits.
load_modules() {
    local m f
    local -a files=("${ACMEFRAG_HOME}/config.sh" "${ACMEFRAG_HOME}"/lib/*.sh)
    # Les fichiers de configuration ne sont jamais sourcés : lib/config.sh les
    # lit (et contrôle leur confiance en root, code 8).
    for f in "${files[@]}"; do
        root_may_use "$f" || die "$EXIT_UNTRUSTED" \
            "$(t err_refused_untrusted "$f" "$(t untrusted_why)")"
    done
    # shellcheck source=config.sh
    source "${ACMEFRAG_HOME}/config.sh"
    for m in security_checks disk_health security_monitor scan_functions defrag_functions \
             display_functions maintenance_functions; do
        # shellcheck source=/dev/null
        source "${ACMEFRAG_HOME}/lib/${m}.sh"
    done
    config_set_defaults
}

# --health : mesure courte, sans verrou ni journal (compatible avec une
# défragmentation en cours, qui ne fait que lire l'historique).
run_health_mode() {
    local target="${CLI_TARGET:-$DEFAULT_TARGET}" rc=0
    local ignored=""
    # le bilan JSON est émis par cleanup, même quand la cible est introuvable
    JSON_KIND=health
    trap cleanup EXIT
    [[ -n "$CLI_DRY_RUN" ]] && ignored+=" --dry-run"
    [[ -n "$CLI_MODE" ]] && ignored+=" --$CLI_MODE"
    [[ -z "$ignored" ]] || warn "$(t warn_health_ignored "$ignored")"
    out_info "$(t health_banner "$ACMEFRAG_VERSION" "$(date '+%Y-%m-%d %H:%M:%S')")"
    if ! { check_directory_exists "$target" && check_not_root_fs "$target"; }; then
        _health_unavailable hu_target_missing "$target"
        exit "$EXIT_HEALTH_UNAVAILABLE"
    fi
    require_state_dirs
    run_health_check "$target" || rc=$?
    exit "$rc"
}

# Choix de la cible : CLI, sinon DEFAULT_TARGET ; en interactif, proposer les
# montages détectés si aucune cible n'est configurée ou si elle n'est pas montée.
resolve_target() {
    local mode="$1" target="${CLI_TARGET:-$DEFAULT_TARGET}" tdev rdev
    if [[ -z "$CLI_TARGET" && -n "$target" && -d "$target" ]]; then
        # findmnt muet ou en échec : on ne sait pas si la cible est sur le FS racine. Ce n'est
        # pas « aucune cible » : refus de sécurité, comme les vérifications qui suivront.
        tdev=$(fs_devno "$target"); rdev=$(fs_devno /)
        if [[ -z "$tdev" || -z "$rdev" ]]; then
            die "$EXIT_REFUSED" "$(t err_probe_timeout findmnt "$TIMEOUT_FINDMNT")" "$(t todo_probe_timeout)" "$(t why_probe_timeout)"
        fi
    fi
    if [[ -z "$CLI_TARGET" ]] \
       && [[ -z "$target" || ! -d "$target" || "${tdev:-}" == "${rdev:-}" ]]; then
        [[ "$mode" == interactive ]] || die "$EXIT_USAGE" "$(t err_no_target)"
        [[ -n "$target" ]] && warn "$(t warn_default_target_unavailable "$target")" >&2
        target=$(prompt_target_directory) || exit "$EXIT_USAGE"
    fi
    readlink -f -- "$target" 2>/dev/null || printf '%s\n' "$target"
}

# Crée le dossier $1 (et ses parents manquants) en 0700. Dans un dossier de
# l'utilisateur sudo, chaque dossier neuf lui est donné (root ne garde rien dans
# son dossier personnel : ses rapports et son historique lui seront rendus).
_make_private_dir() {
    local d="$1" top="$1" rest comp cur
    local -a own=() comps=()
    while [[ ! -e "$top" ]]; do top="${top%/*}"; top="${top:-/}"; done
    if is_uint "${SUDO_UID:-}" && [[ "$(stat -c %u -- "$top")" == "$SUDO_UID" ]]; then
        own=(-o "$SUDO_UID" -g "${SUDO_GID:-$SUDO_UID}")
    fi
    rest="${d#"$top"}"; rest="${rest#/}"; cur="${top%/}"
    IFS=/ read -ra comps <<< "$rest"
    for comp in "${comps[@]}"; do
        cur="$cur/$comp"
        install -d -m 0700 "${own[@]}" -- "$cur"
    done
}

# Dossier d'état et dossier des rapports, créés au besoin ; refusés si un autre
# compte peut y substituer des fichiers (root y écrit : verrou de repli, journal,
# CSV, historique). L'ancêtre existant est contrôlé AVANT de créer quoi que ce
# soit.
require_state_dirs() {
    local d top
    [[ -n "${STATE_DIR:-}" && -n "${REPORT_DIR:-}" ]] \
        || die "$EXIT_ERROR" "$(t err_state_unknown)"
    for d in "$STATE_DIR" "$REPORT_DIR"; do
        top="$d"
        while [[ ! -e "$top" ]]; do top="${top%/*}"; top="${top:-/}"; done
        if [[ "$top" != "$d" ]]; then
            root_may_use "$top" parent || die "$EXIT_UNTRUSTED" "$(t err_dir_refused "$top" "$(t untrusted_why)")"
            _make_private_dir "$d"
        fi
        root_may_use "$d" || die "$EXIT_UNTRUSTED" "$(t err_dir_refused "$d" "$(t untrusted_why)")"
    done
}

main() {
    local ORIGINAL_ARGS=("$@")
    parse_args "$@"
    [[ "$OUTPUT_FORMAT" != json ]] || OUT_FD=2     # la console passe sur stderr
    config_legacy_env_scan     # avant load_modules : les défauts écraseraient les valeurs
    load_modules
    # Avertissements une seule fois : pas avant la relance par sudo
    # (jamais héritée de l'environnement : remise à zéro puis décision)
    CONFIG_QUIET=""; export -n CONFIG_QUIET
    # Tampon tant qu'une relance est possible : par sudo (hors root) ou par nice/ionice
    # (root, sans le marqueur --qos-applied). Seul le dernier processus affiche.
    if [[ -z "$CLI_PRINT_CONFIG" ]] && { ! is_root || [[ -z "$CLI_QOS_APPLIED" ]]; }; then
        CONFIG_QUIET=1
        trap config_flush_warnings EXIT   # sortie avant la relance : tampon affiché
    fi
    config_legacy_env_warn
    config_load "$CLI_CONFIG"
    apply_cli_overrides
    resolve_state_paths
    validate_config || die "$EXIT_USAGE" "$(t err_cfg_invalid)"
    if [[ -n "$CLI_PRINT_CONFIG" ]]; then
        config_print
        # En root, le fichier utilisateur peut être ignoré (non fiable) et /etc (0600) n'est
        # lisible que par root : la vue d'un autre compte peut différer.
        is_root || (( VERBOSITY < 1 )) || _out_line 2 "$(t print_config_note)"
        exit "$EXIT_OK"
    fi

    # Échouer tôt (avant sudo) si le mode auto n'a aucune cible ; sauf si la
    # configuration système, illisible avant sudo (0600), peut en définir une
    local sysconf="${ACMEFRAG_SYSTEM_CONF:-/etc/acmefrag/acmefrag.conf}"
    if [[ -z "$CLI_TARGET" && -z "$DEFAULT_TARGET" ]] && ! [[ -z "$CLI_CONFIG" && -e "$sysconf" && ! -r "$sysconf" ]] \
       && [[ -n "$CLI_HEALTH" || "$(resolve_mode)" == auto ]]; then
        die "$EXIT_USAGE" "$(t err_no_target)"
    fi
    check_dependencies "${CLI_HEALTH:+health}"      # avant la relance par sudo : échouer ici, pas après le mot de passe
    ensure_root "${ORIGINAL_ARGS[@]}"
    apply_qos "${ORIGINAL_ARGS[@]}"
    json_stdout_begin
    [[ -n "$CLI_HEALTH" ]] && run_health_mode

    local mode target csv qos
    mode=$(resolve_mode)
    target=$(resolve_target "$mode")

    # Dès que la cible est connue, toute sortie (refus, verrou, erreur) donne son bilan JSON
    JSON_KIND=run JSON_TARGET="$target"
    trap cleanup EXIT
    require_state_dirs
    csv="${REPORT_DIR}/fragmentation_$(date +%Y-%m-%d).csv"
    # Verrou d'abord : une seconde instance refusée ne doit ni ouvrir ni faire tourner le journal de la première
    acquire_lock
    start_log "${STATE_DIR}/acmefrag.log"

    trap 'on_interrupt "$EXIT_INTERRUPTED"' INT
    trap 'on_interrupt "$EXIT_TERMINATED"' TERM
    trap 'on_error "${LINENO}" "$?" "${BASH_COMMAND}"' ERR

    if is_true "$DRY_RUN"; then out_info "$(t banner_dry_run "$ACMEFRAG_VERSION" "$mode" "$(printable "$target")")"
    else out_info "$(t banner "$ACMEFRAG_VERSION" "$mode" "$(printable "$target")")"; fi
    if (( INTEL_THRESHOLD_MO == 0 )); then out_detail "$(t detail_threshold_off)"
    else out_detail "$(t detail_threshold "$INTEL_THRESHOLD_MO")"; fi
    qos=$(qos_describe)
    out_detail "$(t detail_dryrun_qos "$DRY_RUN" "$qos")"

    local checks_rc=0 step_sec
    t_to step_sec step_security
    step_begin
    run_security_checks "$target" || checks_rc=$?
    case "$checks_rc" in
        "$EXIT_OK")         step_end "$step_sec" ok ;;
        "$EXIT_DEPENDENCY") step_end "$step_sec" fail; exit "$EXIT_DEPENDENCY" ;;   # outil du FS absent
        *)                  step_end "$step_sec" fail; exit "$EXIT_REFUSED" ;;
    esac

    if monitor_wanted "$mode"; then
        start_security_monitor "$target"
    fi

    clean_old_reports
    scan_filesystem "$target" "$csv"
    display_top "$csv" "$DEFAULT_TOP_LIMIT"
    display_eligibility_summary "$csv"

    if [[ "$mode" == auto ]]; then
        out_detail "$(t detail_auto_mode "$DEFAULT_TOP_LIMIT")"
        process_csv_rows "$DEFAULT_TOP_LIMIT" "$DEFAULT_MIN_EXTENTS" "$csv" "$target"
    else
        run_maintenance "$target" "$csv"
    fi

    display_session_summary
    display_free_space_status "$target"

    if is_true "$STOPPED_BY_MONITOR"; then
        out_error "$(t err_monitor_stop)" "$(t todo_monitor_stop)" "$(monitor_stop_reason)"
        out_verdict fail "$(t verdict_monitor_stop "$(log_note)")"
        exit "$EXIT_MONITOR_STOP"
    fi
    local rc=0
    session_exit_code || rc=$?
    if (( rc == EXIT_OK )); then
        if is_true "$DRY_RUN"; then
            out_verdict ok "$(t verdict_done_dry "$STAT_SIMULATED" "$STAT_SKIPPED" "$STAT_FAILED" "$(log_note)")"
        else
            out_verdict ok "$(t verdict_done "$STAT_OK" "$STAT_ALREADY" "$STAT_SKIPPED" "$STAT_FAILED" "$(log_note)")"
        fi
    elif (( rc == EXIT_PARTIAL )); then
        out_verdict warn "$(t verdict_partial "$STAT_OK" "$STAT_ALREADY" "$STAT_SIMULATED" "$STAT_FAILED" "$(log_note)")"
    else
        out_verdict fail "$(t verdict_failed "$STAT_FAILED" "$(log_note)")"
    fi
    exit "$rc"
}

# Exécution directe uniquement (le fichier reste « sourçable » pour les tests)
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
