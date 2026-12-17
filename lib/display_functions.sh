# shellcheck shell=bash
################################################################################
# AFFICHAGE ET RAPPORTS - AcmeFrag (XFS + EXT4)
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# Classement des N fichiers les plus fragmentés (N = $2, 10 par défaut). Par
# défaut il n'est pas affiché (journal et -v seulement) ; $3 = show l'affiche
# toujours (menu interactif : l'utilisateur l'a demandé).
display_top() {
    local csv="$1" limit="${2:-10}" bytes extents human path flag rank=0 emit=out_detail name line
    local c_rank c_ext c_size c_elig c_name f_yes f_no
    [[ "${3:-}" == show ]] && emit=out_info
    "$emit" "$(t top_title "$limit")"
    if (( INTEL_THRESHOLD_MO > 0 )); then
        "$emit" "$(t top_note "$INTEL_THRESHOLD_MO")"
    fi
    t_to c_rank top_col_rank; t_to c_ext top_col_extents; t_to c_size top_col_size
    t_to c_elig top_col_eligible; t_to c_name top_col_name; t_to f_yes top_yes; t_to f_no top_no
    printf -v line '%-4s| %-8s | %-7s | %-9s | %s' "$c_rank" "$c_ext" "$c_size" "$c_elig" "$c_name"
    "$emit" "$line"
    "$emit" "-----|----------|---------|-----------|---------------"
    while IFS=$'\t' read -r bytes extents human path; do
        [[ "$extents" == Extents ]] && continue        # en-tête
        (( rank >= limit )) && break
        rank=$((rank + 1))
        if is_eligible "$bytes" "$extents"; then flag="$f_yes"; else flag="$f_no"; fi
        printable_to name "${path##*/}"
        printf -v line '%-3s | %-8s | %-7s | %-9s | %s' "$rank" "$extents" "$human" "$flag" "$name"
        "$emit" "$line"
    done < "$csv"
    if (( rank == 0 )); then "$emit" "$(t top_none)"; fi
    return 0
}

# Fichiers éligibles du dernier résumé (bilan JSON)
SCAN_ELIGIBLE=0

# Résumé d'éligibilité : évite la surprise de « 60 ignorés » après traitement.
# Une ligne du CSV = un inode : l'espace est compté une fois par fichier, quel
# que soit son nombre de noms (liens physiques). Une ligne par défaut, le détail
# à partir de -v.
display_eligibility_summary() {
    local csv="$1" bytes extents _h _p total=0 eligible=0 space=0
    SCAN_ELIGIBLE=0
    while IFS=$'\t' read -r bytes extents _h _p; do
        [[ "$extents" == Extents ]] && continue        # en-tête
        total=$((total + 1)); space=$((space + bytes))
        is_eligible "$bytes" "$extents" && eligible=$((eligible + 1))
    done < "$csv"
    SCAN_ELIGIBLE=$eligible
    if (( INTEL_THRESHOLD_MO == 0 )); then
        out_info "$(t elig_off "$eligible" "$total")"
    else
        out_info "$(t elig_on "$eligible" "$total" "$INTEL_THRESHOLD_MO")"
        (( total > eligible )) && out_detail "$(t elig_others "$((total - eligible))")"
    fi
    (( total > 0 )) && out_detail "$(t elig_space "$(human_size "$space")")"
    return 0
}

# Taille moyenne des zones libres en Mo (vide si indisponible). Un xfs_db ou un
# e2freefrag qui dépasse son délai (TIMEOUT_XFS_DB, TIMEOUT_E2FREEFRAG) donne un
# avertissement et le même retour 1 qu'un outil absent : l'espace libre est « indisponible ».
_avg_free_extent_mo() {
    local target="$1" dev bs extents blocks kb raw rc=0
    dev=$(fs_source "$target")
    case "$(fs_type "$target")" in
        xfs)
            command -v xfs_db >/dev/null 2>&1 || return 1
            bs=$(stat -f -c %S "$target")
            # Totaux entiers, pas la moyenne : au-delà de 10^6 blocs, xfs_db l'écrit « 5.37553e+06 »
            raw=$(run_with_timeout "$TIMEOUT_XFS_DB" env LC_ALL=C xfs_db -r -c "freesp -s" "$dev" 2>/dev/null) || rc=$?
            if (( rc == 124 )); then warn "$(t warn_free_timeout xfs_db "$TIMEOUT_XFS_DB")"; return 1; fi
            read -r extents blocks < <(printf '%s\n' "$raw" \
                | awk '/^total free extents/ { e = $NF } /^total free blocks/ { b = $NF } END { print e, b }')
            is_uint "$extents" && is_uint "$blocks" && is_uint "$bs" && (( extents > 0 )) || return 1
            echo $(( blocks * bs / extents / MIB )) ;;
        ext4)
            command -v e2freefrag >/dev/null 2>&1 || return 1
            # "Avg. free extent: 52432 KB"
            raw=$(run_with_timeout "$TIMEOUT_E2FREEFRAG" env LC_ALL=C e2freefrag "$dev" 2>/dev/null) || rc=$?
            if (( rc == 124 )); then warn "$(t warn_free_timeout e2freefrag "$TIMEOUT_E2FREEFRAG")"; return 1; fi
            kb=$(awk -F': *' '/^Avg\. free extent/ { print $2+0 }' <<< "$raw")
            is_uint "$kb" || return 1
            echo $(( kb / 1024 )) ;;
        *) return 1 ;;
    esac
}

# État de santé de l'espace libre (même critère pour XFS et EXT4) : une ligne
# d'étape, avec l'occupation et la taille moyenne des zones libres.
display_free_space_status() {
    local target="$1" avg pct msg status=ok src
    step_begin
    out_title "$(t title_free "$(fs_type "$target")")"
    pct=$(df --output=pcent "$target" | tail -n1 | tr -dc '0-9')
    src=$(fs_source "$target")
    if avg=$(_avg_free_extent_mo "$target"); then
        if   (( avg > 500 )); then t_to msg free_line_excellent "$pct" "$src" "$avg"
        elif (( avg > 100 )); then t_to msg free_line_ok "$pct" "$src" "$avg"; status=warn
        else t_to msg free_line_bad "$pct" "$src" "$avg"; status=warn
        fi
    else
        t_to msg free_line_unknown "$pct" "$src"; status=warn
    fi
    if is_uint "$pct" && (( pct > 90 )); then
        warn "$(t warn_disk_full)"
    fi
    step_end "$msg" "$status"
}

display_session_summary() {
    out_title "$(t title_summary)"
    out_detail "$(t sum_ok "$STAT_OK")"
    out_detail "$(t sum_already "$STAT_ALREADY")"
    out_detail "$(t sum_skipped "$STAT_SKIPPED")"
    out_detail "$(t sum_failed "$STAT_FAILED")"
    out_detail "$(t sum_links "$SCAN_LINKS_SKIPPED")"
    is_true "$DRY_RUN" && out_detail "$(t sum_simulated "$STAT_SIMULATED")"
    return 0
}

# --- Bilan JSON (--format json) -----------------------------------------------
# Une seule ligne, un seul objet, sur JSON_FD (la sortie standard d'origine :
# main la met de côté et envoie tout le reste de stdout vers stderr). Aucun texte
# traduit : les clés et les valeurs énumérées sont en anglais, donc identiques
# dans les deux langues. Schéma : docs/json.md. Émis une seule fois, par cleanup,
# à chaque sortie dès que la cible est connue (JSON_KIND posé par main).
JSON_KIND="" JSON_DONE="" JSON_TARGET="" JSON_FD=1

# Écrit le bilan (genre dans JSON_KIND : run ou health ; $1 = code de sortie), une seule fois
display_json_summary() {
    [[ "$OUTPUT_FORMAT" == json && -n "$JSON_KIND" && -z "$JSON_DONE" ]] || return 0
    JSON_DONE=1
    case "$JSON_KIND" in
        run)    _json_run_line "$1" ;;
        health) _json_health_line "$1" ;;
        *)      return 0 ;;
    esac
    printf '%s\n' "$_JSON_LINE" >&"$JSON_FD" || true
}

# Pose _JSON_LINE : le bilan d'un passage, avec les compteurs connus à cet instant.
# $1 = code de sortie réel.
_json_run_line() {
    local mode=auto v t l k rc="$1"
    local scanned=$SCAN_TOTAL eligible=$SCAN_ELIGIBLE defragmented=$STAT_OK failed=$STAT_FAILED
    local links=$SCAN_LINKS_SKIPPED multi=$SCAN_MULTI
    is_true "$DRY_RUN" && mode=dry-run
    json_str_to v "$ACMEFRAG_VERSION"; json_str_to t "$JSON_TARGET"
    if [[ "$LOG_OK" == true && -n "$LOG_FILE" ]]; then json_str_to l "$LOG_FILE"; else l=null; fi
    # Un compteur illisible (jamais en pratique) vaut 0 : le JSON reste valide
    for k in scanned eligible defragmented failed links multi rc; do
        is_uint "${!k}" || printf -v "$k" 0
    done
    printf -v _JSON_LINE '{"version":%s,"mode":"%s","target":%s,"scanned":%s,"eligible":%s,"defragmented":%s,"failed":%s,"skipped_links":%s,"multi_name_files":%s,"exit":%s,"log":%s}' \
        "$v" "$mode" "$t" "$scanned" "$eligible" "$defragmented" "$failed" "$links" "$multi" "$rc" "$l"
}
