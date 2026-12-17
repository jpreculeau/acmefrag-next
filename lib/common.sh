# shellcheck shell=bash
################################################################################
# OUTILS COMMUNS - AcmeFrag
# Journalisation, codes de sortie, détection FS / disque, mesure des extents.
# Source unique : aucune de ces fonctions ne doit être redéfinie ailleurs.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# --- Codes de sortie ---------------------------------------------------------
# Documentés dans docs/exit-codes.md (et .fr.md). Jamais de chiffre brut dans un
# `exit`, un `die` : toujours une de ces constantes.
readonly EXIT_OK=0
readonly EXIT_ERROR=1
readonly EXIT_USAGE=2
readonly EXIT_DEPENDENCY=3          # outil obligatoire absent
readonly EXIT_LOCKED=4              # une autre instance tourne déjà
readonly EXIT_PARTIAL=5             # au moins un fichier en échec, au moins un traité
# EXIT_UNTRUSTED (8) : root, code, configuration ou rapports modifiables par un autre
# compte. Déjà posé par AcmeFrag.sh (le contrôle de confiance précède ce chargement).
[[ -n "${EXIT_UNTRUSTED:-}" ]] || readonly EXIT_UNTRUSTED=8
readonly EXIT_REFUSED=10            # vérification de sécurité refusée
readonly EXIT_MONITOR_STOP=11       # arrêt demandé par le module de surveillance
readonly EXIT_HEALTH_ALERT=12       # --health : dégradation du disque détectée
readonly EXIT_HEALTH_UNAVAILABLE=13 # --health : mesure impossible (SMART absent, veille…)
readonly EXIT_INTERRUPTED=130       # Ctrl+C (SIGINT)
readonly EXIT_TERMINATED=143        # SIGTERM (orchestrateur, systemd, kill)

readonly MIB=1048576

# Fichiers temporaires supprimés à la sortie (cleanup), même après une interruption
TMP_FILES=()

# --- Console et journal ------------------------------------------------------
# Tout l'affichage et le journal vivent dans lib/output.sh (voir son en-tête) ;
# ces fonctions courtes en gardent les noms historiques.
# Les messages passent par le catalogue (lib/i18n.sh, qui charge le lecteur de
# lib/config.sh) ; l'affichage en dépend à l'exécution seulement.
# shellcheck source=lib/i18n.sh
source "${BASH_SOURCE[0]%/*}/i18n.sh"
# shellcheck source=lib/output.sh
source "${BASH_SOURCE[0]%/*}/output.sh"

log()   { out_info "$*"; }                            # information (niveau par défaut)
ok()    { out_ok "$*"; }                              # réussite (à partir de -v)
warn()  { out_warn "$*"; }                            # avertissement
err()   { out_error "$@"; }                           # erreur : quoi [, quoi faire [, pourquoi]]
die()   { local code="$1"; shift; out_error "$@"; exit "$code"; }
title() { out_title "$*"; }                           # titre de section (à partir de -v)

# Outils sans lesquels rien ne marche (ceux du FS, xfs_fsr ou e4defrag, se contrôlent
# plus tard, une fois la cible connue : check_required_tools). Code 3 s'il en manque.
# $1 = « health » : --health ne scanne ni ne verrouille (ni filefrag ni flock).
REQUIRED_TOOLS=(findmnt lsblk filefrag flock timeout)
REQUIRED_TOOLS_HEALTH=(findmnt lsblk timeout)
check_dependencies() {
    local t missing=() list=("${REQUIRED_TOOLS[@]}")
    [[ "${1:-}" == health ]] && list=("${REQUIRED_TOOLS_HEALTH[@]}")
    for t in "${list[@]}"; do
        command -v "$t" >/dev/null 2>&1 || missing+=("$t")
    done
    (( ${#missing[@]} == 0 )) \
        || die "$EXIT_DEPENDENCY" "$(t err_missing_tools "${missing[*]}")"
}

# Entier positif sans zéro initial : « 08 » serait lu en octal par (( )) et échouerait
is_uint() { [[ "${1:-}" =~ ^(0|[1-9][0-9]*)$ ]]; }
is_true() { [[ "${1,,}" == "true" ]]; }

# Commande externe qui peut bloquer (disque en veille, boîtier muet) : jamais sans
# délai. run_with_timeout SECONDES COMMANDE… renvoie le code de la commande, ou 124
# si le délai est dépassé (aussi quand elle n'a cédé qu'au SIGKILL, 5 s après le
# SIGTERM : 137 devient 124). Le WARN du journal nomme la commande et le délai, jamais
# ses arguments (numéro de série, chemin). À réserver aux outils courts : xfs_fsr et
# e4defrag sont longs par nature et surveillés par ailleurs.
run_with_timeout() {
    local secs="$1" rc=0 name arg; shift
    # --foreground : la commande reste dans le groupe du terminal, donc Ctrl+C l'atteint
    # tout de suite (sans lui, le signal attendrait la fin du délai). Les outils enveloppés
    # n'ont pas d'enfants : la limite de --foreground est sans effet ici.
    timeout --foreground --kill-after=5 "$secs" "$@" || rc=$?
    # Limite connue : un vrai 137 de l'outil (tué par l'OOM) est compté comme un délai.
    if (( rc == 124 || rc == 137 )); then
        # « env VAR=valeur commande » : c'est la commande qu'on nomme
        name="$1"
        if [[ "$name" == env ]]; then
            for arg in "${@:2}"; do
                [[ "$arg" == -* || "$arg" == *=* ]] && continue
                name="$arg"; break
            done
        fi
        # RWT_QUIET=true : le journal a déjà reçu ce WARN (surveillance, un par exécution)
        [[ "${RWT_QUIET:-}" == true ]] || log_write WARN "$(t log_cmd_timeout "${name##*/}" "$secs")"
        return 124
    fi
    return "$rc"
}

# Texte d'un autre processus (nom de fichier…) sans caractère de contrôle : une
# séquence de terminal ne doit atteindre ni l'écran de root ni le journal.
printable() { local _p; printable_to _p "$1"; printf '%s\n' "$_p"; }

# Taille lisible (octets -> "2.4G", "7B"), en awk pour servir aussi au scan sans
# un processus par fichier. Locale C : toujours un point décimal.
readonly AWK_HUMAN='function human(b,   u, i) {
    if (b < 1024) return b "B"
    for (i = 0; b >= 1024 && i < 6; i++) b /= 1024
    return sprintf("%.1f%s", b, substr("KMGTPE", i, 1))
}'
human_size() { LC_ALL=C awk "$AWK_HUMAN"' BEGIN { print human(ARGV[1]) }' "$1"; }

# --- Système de fichiers -----------------------------------------------------
# Toutes ces fonctions acceptent n'importe quel chemin situé DANS le montage.
# Première ligne de la sortie de findmnt (vide si findmnt échoue) ; 124 si le délai
# TIMEOUT_FINDMNT est dépassé (sortie vide).
_findmnt_first() {
    local out rc=0
    out=$(run_with_timeout "$TIMEOUT_FINDMNT" findmnt "$@" 2>/dev/null) || rc=$?
    (( rc == 124 )) && return 124
    printf '%s\n' "${out%%$'\n'*}"
}
# Les accesseurs ci-dessous rendent une valeur vide si findmnt échoue ou expire : chaque
# vérification de sécurité refuse alors (fermeture par défaut), voir check_mount_query.
fs_type()   { _findmnt_first -no FSTYPE -T "$1" || true; }
# Source sans le sous-dossier d'un bind mount ("/dev/sda1[/data]" -> "/dev/sda1")
fs_source() { local s; s=$(_findmnt_first -no SOURCE -T "$1") || true; printf '%s\n' "${s%%\[*}"; }
# Numéro du périphérique monté (MAJ:MIN) : identique pour un bind mount et son origine
# (findmnt le complète par des espaces : retirés)
fs_devno()  { local d; d=$(_findmnt_first -no MAJ:MIN -T "$1") || true; printf '%s\n' "${d//[[:space:]]/}"; }
fs_target() { _findmnt_first -no TARGET -T "$1" || true; }
fs_options(){ _findmnt_first -no OPTIONS -T "$1" || true; }

# Espace disponible en octets sur le FS qui contient $1
fs_avail_bytes() { df -B1 --output=avail "$1" 2>/dev/null | tail -n1 | tr -d ' '; }

# Disque physique portant la source (ex: /dev/sda1 -> sda, nvme0n1p2 -> nvme0n1),
# en remontant LUKS et LVM jusqu'au TYPE « disk » ; à défaut (loop…), la source.
# Renvoie 124 (rien affiché) si lsblk dépasse TIMEOUT_FINDMNT.
parent_disk() {
    local src="$1" disk out rc=0
    out=$(run_with_timeout "$TIMEOUT_FINDMNT" lsblk -nslo NAME,TYPE -- "$src" 2>/dev/null) || rc=$?
    (( rc == 124 )) && return 124
    disk=$(awk '$2 == "disk" { print $1; exit }' <<< "$out")
    printf '%s\n' "${disk:-$(basename -- "$src")}"
}

# "0" (SSD), "1" (rotatif) ou vide, d'après le noyau
_disk_rotational() { cat "/sys/block/$1/queue/rotational" 2>/dev/null || true; }

# Périphérique du disque physique qui porte le dossier $1 (ex: /dev/sda) ;
# 1 si la source du montage reste inconnue (findmnt en échec ou expiré), 124 si lsblk expire.
disk_device() {
    local src disk
    src=$(fs_source "$1")
    [[ -n "$src" ]] || return 1
    disk=$(parent_disk "$src") || return 124
    printf '/dev/%s\n' "$disk"
}

# "ssd", "hdd" ou "unknown" ; 1 si la source du montage reste inconnue, 124 si lsblk expire
disk_kind() {
    local disk rota src
    src=$(fs_source "$1")
    [[ -n "$src" ]] || return 1
    disk=$(parent_disk "$src") || return 124
    [[ "$disk" == nvme* ]] && { echo ssd; return 0; }
    rota=$(_disk_rotational "$disk")
    case "$rota" in
        0) echo ssd ;;
        1) echo hdd ;;
        *) echo unknown ;;
    esac
}

# --- Fragmentation -----------------------------------------------------------
# Convertit la sortie de `filefrag` ("CHEMIN: N extents found") en "N<TAB>CHEMIN".
# Robuste aux ": " dans les noms (on ancre sur la fin de ligne).
parse_filefrag() {
    awk '{
        if (match($0, /: [0-9]+ extents? found$/)) {
            path = substr($0, 1, RSTART - 1)
            n = substr($0, RSTART + 2); sub(/ .*/, "", n)
            printf "%s\t%s\n", n, path
        }
    }'
}

# Nombre d'extents d'un fichier (vide si illisible)
file_extents() {
    LC_ALL=C filefrag "$1" 2>/dev/null | parse_filefrag | cut -f1
}

# Âge du fichier en minutes depuis la dernière modification
file_age_min() {
    local mtime
    mtime=$(stat -c %Y "$1" 2>/dev/null) || return 1
    echo $(( ( $(date +%s) - mtime ) / 60 ))
}
