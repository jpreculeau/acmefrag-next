# shellcheck shell=bash
################################################################################
# VÉRIFICATIONS DE SÉCURITÉ - AcmeFrag (XFS + EXT4 + protection SSD)
# Chaque check renvoie 0 (OK) ou 1 (refus) et explique pourquoi.
# run_security_checks renvoie en plus EXIT_DEPENDENCY si un outil du FS manque.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

readonly SUPPORTED_FS_TYPES=(xfs ext4)

is_supported_fs() {
    local fs="$1" s
    for s in "${SUPPORTED_FS_TYPES[@]}"; do [[ "$fs" == "$s" ]] && return 0; done
    return 1
}

# Outils nécessaires selon le FS ("xfs" ou "ext4")
required_tools_for() {
    case "$1" in
        xfs)  echo "filefrag findmnt lsblk flock xfs_fsr" ;;
        ext4) echo "filefrag findmnt lsblk flock e4defrag" ;;
    esac
}

check_directory_exists() {
    [[ -d "$1" ]] && return 0
    err "$(t err_dir_missing "$1")" "$(t todo_dir_missing)"
    return 1
}

# Première vérification qui interroge findmnt : s'il ne répond pas dans TIMEOUT_FINDMNT,
# aucune décision de sécurité n'est possible : refus (fermeture par défaut, jamais « tout va bien »).
check_mount_query() {
    local rc=0
    run_with_timeout "$TIMEOUT_FINDMNT" findmnt -no FSTYPE -T "$1" >/dev/null 2>&1 || rc=$?
    (( rc != 124 )) && return 0
    err "$(t err_probe_timeout findmnt "$TIMEOUT_FINDMNT")" "$(t todo_probe_timeout)" "$(t why_probe_timeout)"
    return 1
}

check_filesystem_type() {
    local fs
    fs=$(fs_type "$1")
    if is_supported_fs "$fs"; then
        ok "$(t ok_fs "${fs^^}" "$(fs_source "$1")" "$(fs_target "$1")")"
        return 0
    fi
    err "$(t err_fs_unsupported "${fs:-$(t fs_unknown)}")" "$(t todo_fs_unsupported)" "$(t why_fs_supported "${SUPPORTED_FS_TYPES[*]}")"
    return 1
}

# Protège le disque système : si le disque est absent ou démonté, son point de montage devient
# un simple dossier de la racine — on ne doit surtout pas le « défragmenter ».
check_not_root_fs() {
    # Comparaison par numéro de périphérique : un bind mount du FS racine est refusé aussi.
    # Une valeur vide (findmnt en échec ou expiré) n'est jamais « différente » : refus.
    local dev root
    dev=$(fs_devno "$1"); root=$(fs_devno /)
    if [[ -z "$dev" || -z "$root" ]]; then
        err "$(t err_probe_timeout findmnt "$TIMEOUT_FINDMNT")" "$(t todo_probe_timeout)" "$(t why_probe_timeout)"
        return 1
    fi
    [[ "$dev" != "$root" ]] && return 0
    if is_true "$ALLOW_ROOT_FS"; then
        warn "$(t warn_root_fs_allowed)"
        return 0
    fi
    err "$(t err_root_fs "$1")" "$(t todo_root_fs)" "$(t why_root_fs)"
    return 1
}

check_mounted_rw() {
    local opts
    opts=$(fs_options "$1")
    [[ ",$opts," == *",rw,"* ]] && return 0
    err "$(t err_ro "$(fs_target "$1")")" "$(t todo_ro)"
    return 1
}

check_ssd_warning() {
    local kind rc=0
    kind=$(disk_kind "$1") || rc=$?
    if (( rc != 0 )); then      # 124 : lsblk expiré ; 1 : source du montage inconnue (findmnt)
        local probe=FINDMNT; (( rc == 124 )) && probe=LSBLK
        err "$(t err_probe_timeout "${probe,,}" "$TIMEOUT_FINDMNT")" "$(t todo_probe_timeout)" "$(t why_probe_timeout)"
        return 1
    fi
    case "$kind" in
        hdd) ok "$(t ok_hdd)"; return 0 ;;
        ssd) warn "$(t warn_ssd)" ;;
        *)   warn "$(t warn_disk_unknown)" ;;
    esac
    if is_true "$ALLOW_SSD_DEFRAG" || is_true "$FORCE_SSD"; then
        warn "$(t warn_ssd_forced)"
        return 0
    fi
    err "$(t err_ssd_refused)" "$(t todo_ssd)" "$(t why_ssd)"
    return 1
}

check_required_tools() {
    local fs tool missing=()
    fs=$(fs_type "$1")
    for tool in $(required_tools_for "$fs"); do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    if (( ${#missing[@]} > 0 )); then
        err "$(t err_tools_missing "${missing[*]}")" "$(t todo_tools_missing)"
        return 1
    fi
    ok "$(t ok_tools)"
    for tool in smartctl ionice; do
        command -v "$tool" >/dev/null 2>&1 || warn "$(t warn_optional_missing "$tool")"
    done
    return 0
}

run_security_checks() {
    local target="$1"
    title "$(t step_security)"
    # Refus de sécurité : retour 1 (main sort en EXIT_REFUSED) ; outil du FS absent :
    # EXIT_DEPENDENCY (main le reprend tel quel)
    { check_directory_exists "$target" &&
      check_mount_query "$target" &&
      check_filesystem_type "$target" &&
      check_not_root_fs "$target" &&
      check_mounted_rw "$target" &&
      check_ssd_warning "$target"; } || return 1
    check_required_tools "$target" || return "$EXIT_DEPENDENCY"
    check_disk_health "$target" || return 1
    ok "$(t ok_all_checks)"
}

# Montages XFS/EXT4 candidats (hors racine), un par ligne
detect_available_disks() {
    local root_dev devno target
    root_dev=$(fs_devno /)
    while read -r devno target; do
        [[ "$devno" == "$root_dev" ]] && continue      # racine et ses bind mounts
        printf '%b\n' "$target"                        # findmnt -r échappe les espaces (\x20)
    done < <(run_with_timeout "$TIMEOUT_FINDMNT" findmnt -rn -t xfs,ext4 -o MAJ:MIN,TARGET 2>/dev/null)
}

# Menu de sélection : affichage sur stderr, résultat (chemin) sur stdout.
prompt_target_directory() {
    local -a disks=() ; local choice path
    mapfile -t disks < <(detect_available_disks)
    {
        echo ""
        if (( ${#disks[@]} > 0 )); then
            printf '%s\n' "$(t menu_mounts_found)"
            for i in "${!disks[@]}"; do printf '   %d. %s\n' "$((i + 1))" "$(printable "${disks[$i]}")"; done
        else
            printf '%s\n' "$(t menu_no_mounts)"
        fi
        printf '   %s\n' "$(t menu_enter_path)"
    } >&2
    read -rp "$(t prompt_choice) " choice
    if is_uint "$choice" && (( choice >= 1 && choice <= ${#disks[@]} )); then
        printf '%s\n' "${disks[$((choice - 1))]}"
    elif [[ "$choice" == [Cc] ]]; then
        read -rp "   $(t prompt_path) " path
        [[ -d "$path" ]] || { err "$(t err_path_missing "$path")"; return 1; }
        printf '%s\n' "$path"
    else
        err "$(t err_bad_choice)"; return 1
    fi
}
