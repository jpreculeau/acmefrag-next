# shellcheck shell=bash
################################################################################
# MENU INTERACTIF - AcmeFrag (XFS + EXT4)
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# Demande un entier >= $2 (défaut $3). Affiche la valeur sur stdout.
_ask_uint() {
    local prompt="$1" min="$2" default="$3" value
    local p
    printf -v p '   %s [%s] : ' "$prompt" "$default"
    read -rp "$p" value
    value="${value:-$default}"
    if ! is_uint "$value" || (( value < min )); then
        err "$(t err_bad_value "$min")"; return 1
    fi
    printf '%s\n' "$value"
}

# Ligne du menu : toujours affichée (le menu n'existe que pour un humain devant un
# terminal), jamais au journal, quel que soit -q ; titre peint en bleu si la couleur est permise.
_menu()       { _out_line "$OUT_FD" "$*"; }
_menu_title() { _out_line "$OUT_FD" ""; _out_paint "$OUT_FD" blue "$*"; _out_line "$OUT_FD" "$_OUT_P"; }

run_maintenance() {
    local target="$1" csv="$2" choice n selection fs
    local -a nums=()
    fs=$(fs_type "$target")
    while true; do
        monitor_should_stop && { STOPPED_BY_MONITOR=true; err "$(t err_monitor_generic "$(monitor_stop_reason)")"; return 0; }
        if is_true "$DRY_RUN"; then _menu_title "$(t menu_title_on)"; else _menu_title "$(t menu_title_off)"; fi
        _menu "   $(t menu_1 "$DEFAULT_TOP_LIMIT")"
        _menu "   $(t menu_2)"
        _menu "   $(t menu_3)"
        _menu "   $(t menu_4)"
        _menu "   $(t menu_5)"
        _menu "   $(t menu_6)"
        [[ "$fs" == xfs ]] && _menu "   $(t menu_7 "$GLOBAL_FSR_TIMEOUT_SEC")"
        _menu "   $(t menu_d)"
        _menu "   $(t menu_q)"
        read -rp "   $(t prompt_menu) " choice || return 0     # EOF (Ctrl+D) = quitter
        case "$choice" in
            1) process_csv_rows "$DEFAULT_TOP_LIMIT" "$DEFAULT_MIN_EXTENTS" "$csv" "$target" ;;
            2) n=$(_ask_uint "$(t ask_min_extents)" 2 5) &&
                   process_csv_rows 0 "$n" "$csv" "$target" ;;
            3) display_top "$csv" 20 show
               read -rp "   $(t prompt_numbers) " selection
               read -ra nums <<< "$selection"
               (( ${#nums[@]} > 0 )) && process_selected_rows "$csv" "$target" "${nums[@]}" ;;
            4) display_top "$csv" 20 show ;;
            5) scan_filesystem "$target" "$csv" && display_top "$csv" "$DEFAULT_TOP_LIMIT" show ;;
            6) display_free_space_status "$target" ;;
            7) if [[ "$fs" == xfs ]]; then
                   read -rp "   $(t prompt_confirm_global) " n
                   [[ "$n" == [oOyY] ]] && defrag_global_xfs "$target"
               else
                   err "$(t err_bad_choice)"
               fi ;;
            # Le garde-fou santé ne fait qu'avertir en dry-run : le rejouer avant d'écrire
            d|D) if is_true "$DRY_RUN"; then
                     DRY_RUN=false
                     if check_disk_health "$target"; then warn "$(t warn_dryrun_off)"
                     else DRY_RUN=true; err "$(t err_dryrun_kept)"; fi
                 else DRY_RUN=true; out_mark ok "$(t ok_dryrun_on)"; fi ;;
            q|Q|'') log "$(t info_bye)"; return 0 ;;
            *) err "$(t err_bad_choice)" ;;
        esac || true
    done
}
