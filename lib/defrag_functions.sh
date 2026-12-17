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
    local line
    t_to line file_line "$_DF_PREFIX" "$2"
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

# EN: Builds _DF_PREFIX = "[time] (size) name" for file $1 (size $2 bytes). The name
#     is cut by CHARACTER (45 at most, "..." after 42), never in the middle of a
#     UTF-8 sequence: in a non-UTF-8 locale it is cut under LC_ALL=C.UTF-8 when
#     that locale exists, otherwise left whole (it is only a display).
# FR: Construit _DF_PREFIX = « [heure] (taille) nom » pour le fichier $1 (taille
#     $2 octets). Le nom est coupé par CARACTÈRE (45 au plus, « ... » après 42),
#     jamais au milieu d'une séquence UTF-8 : hors locale UTF-8 il est coupé sous
#     LC_ALL=C.UTF-8 si cette locale existe, sinon laissé entier (simple affichage).
DF_UTF8=""
_df_prefix() {
    local path="$1" bytes="$2" name now cut=true
    if [[ -z "$DF_UTF8" ]]; then
        if [[ "$(locale charmap 2>/dev/null)" == UTF-8 ]]; then DF_UTF8=current
        elif [[ "$(LC_ALL=C.UTF-8 locale charmap 2>/dev/null)" == UTF-8 ]]; then DF_UTF8=forced
        else DF_UTF8=none; fi
    fi
    [[ "$DF_UTF8" == forced ]] && local LC_ALL=C.UTF-8
    [[ "$DF_UTF8" == none ]] && cut=false
    printable_to name "${path##*/}"
    if [[ "$cut" == true ]] && (( ${#name} > 45 )); then name="${name:0:42}..."; fi
    printf -v now '%(%H:%M:%S)T' -1
    printf -v _DF_PREFIX '[%s] (%6s) %-45s' "$now" "$(human_size "$bytes")" "$name"
}

# Défragmente un fichier. $1 = chemin, $2 = extents (scan), $3 = octets, $4 = FS,
# $5 = cible. Retour : 0 (traité, ignoré ou en échec : voir les compteurs STAT_*)
defrag_file() {
    local path="$1" extents="$2" bytes="$3" fs="$4" target="$5"
    local name age avail after rc output reason out shown msg
    local -a cmd=()
    _df_prefix "$path" "$bytes"

    if [[ ! -e "$path" && ! -L "$path" ]]; then
        _file_report warn "$(t file_vanished)"
        STAT_SKIPPED=$((STAT_SKIPPED + 1)); return 0
    fi
    if ! path_in_target "$path" "$target"; then
        _file_report warn "$(t file_outside)"
        STAT_SKIPPED=$((STAT_SKIPPED + 1)); return 0
    fi
    age=$(file_age_min "$path" || echo 0)
    if (( age < MIN_FILE_AGE_MIN )); then
        _file_report warn "$(t file_recent "$age")"
        STAT_SKIPPED=$((STAT_SKIPPED + 1)); return 0
    fi
    avail=$(fs_avail_bytes "$path")
    if is_uint "$avail" && (( avail < bytes )); then
        _file_report fail "$(t file_no_space "$(human_size "$bytes")")"
        STAT_FAILED=$((STAT_FAILED + 1)); return 0
    fi

    mapfile -d '' -t cmd < <(_defrag_cmd "$fs" "$path")
    if is_true "$DRY_RUN"; then
        printable_to shown "${cmd[*]}"
        _file_report info "$(t file_simulated "$shown" "$extents")"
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
        if (( rc == 0 )); then t_to msg log_tool_output "${cmd[0]}" "$reason"; out_detail "$msg" DEBUG
        else t_to msg log_tool_failed "${cmd[0]}" "$rc" "$reason"; log_write ERROR "$msg"; fi
    fi
    if is_true "$STOPPED_BY_MONITOR"; then
        _file_report fail "$(t file_stopped "$(monitor_stop_reason)")"
        STAT_FAILED=$((STAT_FAILED + 1)); return 0
    fi

    after=$(file_extents "$path")
    if is_uint "$after" && (( after < extents )); then
        _file_report info "$(t file_gain "$extents" "$after" "$((extents - after))")"
        STAT_OK=$((STAT_OK + 1))
    elif (( rc == 0 )); then
        _file_report info "$(t file_nogain "${after:-$extents}")"
        STAT_ALREADY=$((STAT_ALREADY + 1))
    else
        reason="${reason:0:70}"
        [[ -n "$reason" ]] || t_to reason file_no_message
        _file_report fail "$(t file_failed "$rc" "$reason")"
        STAT_FAILED=$((STAT_FAILED + 1))
    fi
    return 0
}

# Ligne d'étape « Défragmentation » d'après les compteurs de session : $1 à $5 =
# valeurs de STAT_OK, STAT_ALREADY, STAT_SKIPPED, STAT_FAILED, STAT_SIMULATED au
# début de l'étape (le menu enchaîne plusieurs étapes : seul ce qu'elle a fait compte).
_defrag_step() {
    local ok=$((STAT_OK - $1)) already=$((STAT_ALREADY - $2)) skipped=$((STAT_SKIPPED - $3))
    local failed=$((STAT_FAILED - $4)) sim=$((STAT_SIMULATED - $5)) status=ok msg part
    if (( ok + already + skipped + failed + sim == 0 )); then
        t_to msg step_defrag_none
    else
        t_to msg defrag_head
        # EN: the parts are joined by ", " (punctuation, the same in both languages).
        # FR: les parties sont jointes par « , » (ponctuation, la même dans les deux langues).
        local sep=" "
        if (( sim > 0 ));     then t_to part defrag_part_simulated "$sim";     msg+="${sep}${part}"; sep=", "; fi
        if (( ok > 0 ));      then t_to part defrag_part_ok "$ok";             msg+="${sep}${part}"; sep=", "; fi
        if (( already > 0 )); then t_to part defrag_part_already "$already";   msg+="${sep}${part}"; sep=", "; fi
        if (( skipped > 0 )); then t_to part defrag_part_skipped "$skipped";   msg+="${sep}${part}"; sep=", "; fi
        if (( failed > 0 ));  then t_to part defrag_part_failed "$failed";     msg+="${sep}${part}"; sep=", "; fi
        if (( DEFRAG_FAIL_HIDDEN > 0 )); then t_to part defrag_hidden "$DEFRAG_FAIL_HIDDEN"; msg+=" ${part}"; fi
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
            err "$(t err_monitor_requested_stop "$(monitor_stop_reason)")"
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
        if ! is_uint "$num" || (( num < 1 )); then warn "$(t warn_number_ignored "$num")"; continue; fi
        line=$(csv_row "$csv" "$num")
        [[ -n "$line" ]] || { warn "$(t warn_number_out "$num")"; continue; }
        IFS=$'\t' read -r bytes extents _h path <<< "$line"
        monitor_should_stop && { STOPPED_BY_MONITOR=true; err "$(t err_monitor_requested_stop_short)"; break; }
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
        log "$(t info_global_sim "$GLOBAL_FSR_TIMEOUT_SEC" "$dev")"; return 0
    fi
    log "$(t info_global_start "$dev" "$GLOBAL_FSR_TIMEOUT_SEC")"
    local out rc=0 done_n already_n
    out=$(mktemp); TMP_FILES+=("$out")
    run_watched "$out" env LC_ALL=C xfs_fsr -t "$GLOBAL_FSR_TIMEOUT_SEC" -v "$dev" || rc=$?
    out_detail "$(t detail_global_output "$(printable "$(tr '\n' ' ' < "$out" | tr -s ' ' | cut -c1-300)")")" DEBUG
    read -r done_n already_n < <(awk '/extents before/ { ok++ } /already fully/ { skip++ }
         END { print ok + 0, skip + 0 }' "$out")
    log "$(t info_global_result "$done_n" "$already_n")"
    rm -f -- "$out"
    if is_true "$STOPPED_BY_MONITOR"; then
        err "$(t err_global_stopped "$(monitor_stop_reason)")"
    elif (( rc != 0 )); then
        err "$(t err_global_failed "$rc")"
    fi
    return 0
}
