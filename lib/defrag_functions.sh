# shellcheck shell=bash
################################################################################
# DÉFRAGMENTATION - AcmeFrag (XFS : xfs_fsr, EXT4 : e4defrag)
# Le résultat est mesuré (extents avant/après via filefrag) plutôt que déduit du
# texte des outils : même logique et même affichage pour les deux FS.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# Compteurs de session
STAT_OK=0 STAT_ALREADY=0 STAT_SKIPPED=0 STAT_FAILED=0 STAT_SIMULATED=0
STOPPED_BY_MONITOR=false
CHILD_PID=""     # outil en cours (arrêté par on_interrupt : il ignore SIGINT en arrière-plan)

# Lance "$@" en arrière-plan, sortie dans le fichier $1, et l'arrête si la
# surveillance le demande (un xfs_fsr peut durer des heures). Retour : code de
# l'outil. xfs_fsr et e4defrag tolèrent l'interruption (échange atomique).
run_watched() {
    local out="$1" rc=0; shift
    "$@" > "$out" 2>&1 &
    CHILD_PID=$!
    while kill -0 "$CHILD_PID" 2>/dev/null; do
        if monitor_should_stop; then
            STOPPED_BY_MONITOR=true
            kill -TERM "$CHILD_PID" 2>/dev/null || true
            break
        fi
        # Attente interruptible par les signaux ; sleep sans le fd du verrou. L'outil,
        # lui, le garde : s'il survit au script, aucune autre instance ne démarre.
        if [[ -n "${LOCK_FD:-}" ]]; then sleep 1 {LOCK_FD}<&- & else sleep 1 & fi
        wait $! || true
    done
    wait "$CHILD_PID" || rc=$?
    CHILD_PID=""
    return "$rc"
}

# Code de sortie d'après les compteurs de session (hors arrêt par la surveillance,
# traité par l'appelant) : aucun échec -> OK ; échecs et au moins un fichier traité
# (défragmenté, déjà optimal ou simulé) -> PARTIAL ; que des échecs -> ERROR.
# Rien d'éligible (aucun compteur) donne OK.
session_exit_code() {
    (( STAT_FAILED > 0 )) || return "$EXIT_OK"
    (( STAT_OK + STAT_ALREADY + STAT_SIMULATED > 0 )) || return "$EXIT_ERROR"
    return "$EXIT_PARTIAL"
}

# Éligibilité au filtre intelligent. $1 = octets, $2 = extents.
# Éligible si taille moyenne d'un extent < INTEL_THRESHOLD_MO (0 = toujours).
is_eligible() {
    local bytes="$1" extents="$2"
    (( INTEL_THRESHOLD_MO == 0 )) && return 0
    (( extents < 1 )) && return 0
    (( bytes / extents / MIB < INTEL_THRESHOLD_MO ))
}

# Commande de défragmentation d'un fichier pour ce FS (tableau via stdout NUL)
_defrag_cmd() {
    case "$1" in
        xfs)  printf '%s\0' xfs_fsr -v "$2" ;;
        ext4) printf '%s\0' e4defrag "$2" ;;
        *)    return 1 ;;
    esac
}

# Le fichier $1 est-il bien dans la cible $2 (canonique, cf. resolve_target) ?
# Chemin absolu sous la cible, sans « .. », sans lien symbolique (ni lui ni un
# dossier parent : readlink -f le laisse inchangé), sur le même FS. Un nom hostile
# (retour à la ligne) ou un fichier ou dossier remplacé par un lien entre le scan
# et la défragmentation ne doit pas faire traiter un fichier d'ailleurs.
path_in_target() {
    local path="$1" target="${2%/}"
    [[ "$path" == "$target"/* && "$path" != *"/../"* && -f "$path" ]] || return 1
    [[ "$(readlink -f -- "$path")" == "$path" ]] || return 1
    [[ "$(stat -c %d -- "$path")" == "$(stat -c %d -- "${target:-/}")" ]]
}

# Échecs par fichier : les premiers sont affichés (stderr) à toute verbosité, les
# suivants seulement au journal et dans le bilan, pour qu'une série d'échecs
# n'inonde pas la console. Remis à zéro par process_csv_rows / process_selected_rows.
DEFRAG_FAIL_SHOW_MAX=5
DEFRAG_FAIL_SHOWN=0 DEFRAG_FAIL_HIDDEN=0

# Ligne de résultat d'un fichier : $1 = info | warn | fail, $2 = message ; le
# préfixe « [heure] (taille) nom » est dans _DF_PREFIX. Réussite et fichier ignoré :
# à partir de -v (journal : INFO, WARN pour un ignoré). Échec : stderr, journal ERROR.
_file_report() {
    local line="${_DF_PREFIX} : $2"
    case "$1" in
        info) out_detail "$line" INFO ;;
        warn) out_detail "$line" WARN ;;
        *)    if (( DEFRAG_FAIL_SHOWN < DEFRAG_FAIL_SHOW_MAX || VERBOSITY >= 2 )); then
                  DEFRAG_FAIL_SHOWN=$((DEFRAG_FAIL_SHOWN + 1)); out_error "$line"
              else
                  DEFRAG_FAIL_HIDDEN=$((DEFRAG_FAIL_HIDDEN + 1)); log_write ERROR "$line"
              fi ;;
    esac
}

# Défragmente un fichier. $1 = chemin, $2 = extents (scan), $3 = octets, $4 = FS,
# $5 = cible. Retour : 0 (traité, ignoré ou en échec : voir les compteurs STAT_*)
defrag_file() {
    local path="$1" extents="$2" bytes="$3" fs="$4" target="$5"
    local name age avail after rc output reason out now shown
    local -a cmd=()
    printable_to name "${path##*/}"
    (( ${#name} > 45 )) && name="${name:0:42}..."
    printf -v now '%(%H:%M:%S)T' -1
    printf -v _DF_PREFIX '[%s] (%6s) %-45s' "$now" "$(human_size "$bytes")" "$name"

    if [[ ! -e "$path" && ! -L "$path" ]]; then
        _file_report warn "Disparu depuis le scan"
        STAT_SKIPPED=$((STAT_SKIPPED + 1)); return 0
    fi
    if ! path_in_target "$path" "$target"; then
        _file_report warn "Hors de la cible ou lien symbolique"
        STAT_SKIPPED=$((STAT_SKIPPED + 1)); return 0
    fi
    age=$(file_age_min "$path" || echo 0)
    if (( age < MIN_FILE_AGE_MIN )); then
        _file_report warn "Modifié il y a ${age} min (écriture en cours ?)"
        STAT_SKIPPED=$((STAT_SKIPPED + 1)); return 0
    fi
    avail=$(fs_avail_bytes "$path")
    if is_uint "$avail" && (( avail < bytes )); then
        _file_report fail "Espace libre insuffisant ($(human_size "$bytes") requis)"
        STAT_FAILED=$((STAT_FAILED + 1)); return 0
    fi

    mapfile -d '' -t cmd < <(_defrag_cmd "$fs" "$path")
    if is_true "$DRY_RUN"; then
        printable_to shown "${cmd[*]}"
        _file_report info "[SIMULATION] ${shown} (${extents} extents)"
        STAT_SIMULATED=$((STAT_SIMULATED + 1)); return 0
    fi

    out=$(mktemp); TMP_FILES+=("$out")
    rc=0
    run_watched "$out" "${cmd[@]}" || rc=$?
    output=$(<"$out"); rm -f -- "$out"
    # Messages de l'outil externe : au journal (DEBUG si tout va bien, ERROR sinon),
    # jamais à l'écran hors -v, sauf la raison courte de l'échec ci-dessous.
    reason=""
    if [[ -n "${output//[[:space:]]/}" ]]; then
        printable_to reason "${output//[[:space:]]/ }"
        while [[ "$reason" == *"  "* ]]; do reason="${reason//  / }"; done
        reason="${reason:0:300}"
        if (( rc == 0 )); then out_detail "${cmd[0]} : ${reason}" DEBUG
        else log_write ERROR "${cmd[0]} (code ${rc}) : ${reason}"; fi
    fi
    if is_true "$STOPPED_BY_MONITOR"; then
        _file_report fail "Arrêté par la surveillance : $(monitor_stop_reason)"
        STAT_FAILED=$((STAT_FAILED + 1)); return 0
    fi

    after=$(file_extents "$path")
    if is_uint "$after" && (( after < extents )); then
        _file_report info "${extents} → ${after} extents (-$((extents - after)))"
        STAT_OK=$((STAT_OK + 1))
    elif (( rc == 0 )); then
        _file_report info "Aucun gain possible (${after:-$extents} extents)"
        STAT_ALREADY=$((STAT_ALREADY + 1))
    else
        reason="${reason:0:70}"
        _file_report fail "Échec (code ${rc}) : ${reason:-sans message}"
        STAT_FAILED=$((STAT_FAILED + 1))
    fi
    return 0
}

# Ligne d'étape « Défragmentation » d'après les compteurs de session : $1 à $5 =
# valeurs de STAT_OK, STAT_ALREADY, STAT_SKIPPED, STAT_FAILED, STAT_SIMULATED au
# début de l'étape (le menu enchaîne plusieurs étapes : seul ce qu'elle a fait compte).
_defrag_step() {
    local ok=$((STAT_OK - $1)) already=$((STAT_ALREADY - $2)) skipped=$((STAT_SKIPPED - $3))
    local failed=$((STAT_FAILED - $4)) sim=$((STAT_SIMULATED - $5)) status=ok msg
    if (( ok + already + skipped + failed + sim == 0 )); then
        msg="Défragmentation : aucun fichier éligible"
    else
        msg="Défragmentation :"
        (( sim > 0 ))     && msg+=" ${sim} simulé(s),"
        (( ok > 0 ))      && msg+=" ${ok} défragmenté(s),"
        (( already > 0 )) && msg+=" ${already} sans gain,"
        (( skipped > 0 )) && msg+=" ${skipped} ignoré(s),"
        (( failed > 0 ))  && msg+=" ${failed} échec(s),"
        msg="${msg%,}"
        (( DEFRAG_FAIL_HIDDEN > 0 )) && msg+=" (${DEFRAG_FAIL_HIDDEN} échec(s) non affichés : voir le journal)"
    fi
    if is_true "$STOPPED_BY_MONITOR"; then status=fail
    elif (( failed > 0 )); then
        if (( ok + already + sim > 0 )); then status=warn; else status=fail; fi
    fi
    step_end "$msg" "$status"
}

# Traite les lignes du CSV. $1 = limite de fichiers éligibles (0 = tous),
# $2 = extents minimum, $3 = CSV, $4 = cible
process_csv_rows() {
    local limit="$1" min_extents="$2" csv="$3" target="$4"
    local fs bytes extents _h path count=0 skipped
    local ok0=$STAT_OK already0=$STAT_ALREADY skipped0=$STAT_SKIPPED failed0=$STAT_FAILED sim0=$STAT_SIMULATED
    step_begin; DEFRAG_FAIL_SHOWN=0 DEFRAG_FAIL_HIDDEN=0
    fs=$(fs_type "$target")
    exec 3< "$csv"
    read -r -u 3 _h || true                            # en-tête
    while IFS=$'\t' read -r -u 3 bytes extents _h path; do
        (( limit > 0 && count >= limit )) && break
        (( extents < min_extents )) && break          # CSV trié : les suivants sont plus petits
        if ! is_eligible "$bytes" "$extents"; then
            STAT_SKIPPED=$((STAT_SKIPPED + 1)); continue
        fi
        if monitor_should_stop; then
            STOPPED_BY_MONITOR=true
            err "Arrêt demandé par la surveillance : $(monitor_stop_reason)"
            break
        fi
        monitor_status_line
        skipped=$STAT_SKIPPED
        defrag_file "$path" "$extents" "$bytes" "$fs" "$target"
        (( STAT_SKIPPED > skipped )) || count=$((count + 1))   # ignoré : quota intact
        is_true "$STOPPED_BY_MONITOR" && break
    done
    exec 3<&-
    _defrag_step "$ok0" "$already0" "$skipped0" "$failed0" "$sim0"
    return 0
}

# Défragmente une sélection de lignes du CSV (numéros 1..N du classement)
process_selected_rows() {
    local csv="$1" target="$2"; shift 2
    local fs num line bytes extents _h path
    local ok0=$STAT_OK already0=$STAT_ALREADY skipped0=$STAT_SKIPPED failed0=$STAT_FAILED sim0=$STAT_SIMULATED
    step_begin; DEFRAG_FAIL_SHOWN=0 DEFRAG_FAIL_HIDDEN=0
    fs=$(fs_type "$target")
    for num in "$@"; do
        if ! is_uint "$num" || (( num < 1 )); then warn "Numéro ignoré : $num"; continue; fi
        line=$(csv_row "$csv" "$num")
        [[ -n "$line" ]] || { warn "Numéro hors classement : $num"; continue; }
        IFS=$'\t' read -r bytes extents _h path <<< "$line"
        monitor_should_stop && { STOPPED_BY_MONITOR=true; err "Arrêt demandé par la surveillance"; break; }
        defrag_file "$path" "$extents" "$bytes" "$fs" "$target"
        is_true "$STOPPED_BY_MONITOR" && break
    done
    _defrag_step "$ok0" "$already0" "$skipped0" "$failed0" "$sim0"
}

# Défragmentation globale XFS (xfs_fsr sur le périphérique, bornée dans le temps)
defrag_global_xfs() {
    local target="$1" dev
    dev=$(fs_source "$target")
    if is_true "$DRY_RUN"; then
        log "[SIMULATION] xfs_fsr -t $GLOBAL_FSR_TIMEOUT_SEC -v $dev"; return 0
    fi
    log "xfs_fsr global sur $dev (durée max ${GLOBAL_FSR_TIMEOUT_SEC}s, Ctrl+C pour arrêter)"
    local out rc=0
    out=$(mktemp); TMP_FILES+=("$out")
    run_watched "$out" xfs_fsr -t "$GLOBAL_FSR_TIMEOUT_SEC" -v "$dev" || rc=$?
    out_detail "xfs_fsr global : $(printable "$(tr '\n' ' ' < "$out" | tr -s ' ' | cut -c1-300)")" DEBUG
    log "xfs_fsr global : $(awk '/extents before/ { ok++ } /already fully/ { skip++ }
         END { printf "%d défragmenté(s), %d déjà optimal(aux)", ok, skip }' "$out")"
    rm -f -- "$out"
    if is_true "$STOPPED_BY_MONITOR"; then
        err "xfs_fsr global arrêté par la surveillance : $(monitor_stop_reason)"
    elif (( rc != 0 )); then
        err "xfs_fsr global en échec (code $rc)"
    fi
    return 0
}
