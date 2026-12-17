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
    [[ "${3:-}" == show ]] && emit=out_info
    "$emit" "TOP ${limit} DES FICHIERS LES PLUS FRAGMENTÉS (extents, puis taille)"
    if (( INTEL_THRESHOLD_MO > 0 )); then
        "$emit" "NON* = extent moyen >= ${INTEL_THRESHOLD_MO} Mo : ignoré (-s 0 pour tout traiter)"
    fi
    printf -v line '%-4s| %-8s | %-7s | %-9s | %s' "N°" "EXTENTS" "TAILLE" "TRAITABLE" "NOM DU FICHIER"
    "$emit" "$line"
    "$emit" "-----|----------|---------|-----------|---------------"
    while IFS=$'\t' read -r bytes extents human path; do
        [[ "$extents" == Extents ]] && continue        # en-tête
        (( rank >= limit )) && break
        rank=$((rank + 1))
        if is_eligible "$bytes" "$extents"; then flag="OUI"; else flag="NON*"; fi
        printable_to name "${path##*/}"
        printf -v line '%-3s | %-8s | %-7s | %-9s | %s' "$rank" "$extents" "$human" "$flag" "$name"
        "$emit" "$line"
    done < "$csv"
    if (( rank == 0 )); then "$emit" "Aucun fichier fragmenté"; fi
    return 0
}

# Résumé d'éligibilité : évite la surprise de « 60 ignorés » après traitement.
# Une ligne du CSV = un inode : l'espace est compté une fois par fichier, quel
# que soit son nombre de noms (liens physiques). Une ligne par défaut, le détail
# à partir de -v.
display_eligibility_summary() {
    local csv="$1" bytes extents _h _p total=0 eligible=0 space=0
    while IFS=$'\t' read -r bytes extents _h _p; do
        [[ "$extents" == Extents ]] && continue        # en-tête
        total=$((total + 1)); space=$((space + bytes))
        is_eligible "$bytes" "$extents" && eligible=$((eligible + 1))
    done < "$csv"
    if (( INTEL_THRESHOLD_MO == 0 )); then
        out_info "Fichiers éligibles : $eligible / $total (filtre intelligent désactivé)"
    else
        out_info "Fichiers éligibles : $eligible / $total (seuil ${INTEL_THRESHOLD_MO} Mo/extent)"
        (( total > eligible )) && out_detail "Les $((total - eligible)) autres sont déjà assez contigus."
    fi
    (( total > 0 )) && out_detail "Espace des fichiers fragmentés : $(human_size "$space") (compté une fois par inode)"
    return 0
}

# Taille moyenne des zones libres en Mo (vide si indisponible)
_avg_free_extent_mo() {
    local target="$1" dev bs extents blocks kb
    dev=$(fs_source "$target")
    case "$(fs_type "$target")" in
        xfs)
            command -v xfs_db >/dev/null 2>&1 || return 1
            bs=$(stat -f -c %S "$target")
            # Totaux entiers, pas la moyenne : au-delà de 10^6 blocs, xfs_db l'écrit « 5.37553e+06 »
            read -r extents blocks < <(LC_ALL=C xfs_db -r -c "freesp -s" "$dev" 2>/dev/null \
                | awk '/^total free extents/ { e = $NF } /^total free blocks/ { b = $NF } END { print e, b }')
            is_uint "$extents" && is_uint "$blocks" && is_uint "$bs" && (( extents > 0 )) || return 1
            echo $(( blocks * bs / extents / MIB )) ;;
        ext4)
            command -v e2freefrag >/dev/null 2>&1 || return 1
            # "Avg. free extent: 52432 KB"
            kb=$(LC_ALL=C e2freefrag "$dev" 2>/dev/null | awk -F': *' '/^Avg\. free extent/ { print $2+0 }')
            is_uint "$kb" || return 1
            echo $(( kb / 1024 )) ;;
        *) return 1 ;;
    esac
}

# État de santé de l'espace libre (même critère pour XFS et EXT4) : une ligne
# d'étape, avec l'occupation et la taille moyenne des zones libres.
display_free_space_status() {
    local target="$1" avg pct msg status=ok
    step_begin
    out_title "État de santé de l'espace libre ($(fs_type "$target"))"
    pct=$(df --output=pcent "$target" | tail -n1 | tr -dc '0-9')
    msg="Espace libre : ${pct}% occupé sur $(fs_source "$target")"
    if avg=$(_avg_free_extent_mo "$target"); then
        msg+=", zones libres ~ ${avg} Mo"
        if   (( avg > 500 )); then msg+=" : excellent (sain et continu)"
        elif (( avg > 100 )); then msg+=" : correct (légèrement morcelé)"; status=warn
        else msg+=" : critique (très haché, la défragmentation échouera souvent)"; status=warn
        fi
    else
        msg+=" : analyse des zones libres indisponible (xfs_db / e2freefrag absent ou illisible)"; status=warn
    fi
    if is_uint "$pct" && (( pct > 90 )); then
        warn "Disque rempli à plus de 90 % : xfs_fsr/e4defrag manqueront de place contiguë."
    fi
    step_end "$msg" "$status"
}

display_session_summary() {
    out_title "RÉSUMÉ DE LA SESSION"
    out_detail "[OK]       Défragmentés          : $STAT_OK"
    out_detail "[DÉJÀ-OK]  Sans gain possible    : $STAT_ALREADY"
    out_detail "[IGNORÉ]   Filtre / récent / etc. : $STAT_SKIPPED"
    out_detail "[ÉCHEC]    Échecs                : $STAT_FAILED"
    out_detail "[LIENS]    Noms ignorés (inode)  : $SCAN_LINKS_SKIPPED"
    is_true "$DRY_RUN" && out_detail "[SIMULÉ]   Simulation            : $STAT_SIMULATED"
    return 0
}
