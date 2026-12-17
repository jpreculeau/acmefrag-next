# shellcheck shell=bash
################################################################################
# SURVEILLANCE TEMPS RÉEL - AcmeFrag
# Tâche de fond qui relève SMART (secteurs réalloués, température disque) et la
# température système, et demande l'arrêt si un seuil est dépassé.
# Fichiers d'état dans un dossier privé (mktemp) : pas de chemins /tmp prévisibles.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

MONITOR_DIR=""
MONITOR_PID=""

# Affiche "secteurs_realloues temperature" (NA si indisponible), avec l'analyseur
# de --sante (_health_parse) : mêmes règles, valeurs numériques seulement.
# Renvoie 124 (en affichant « NA NA ») si smartctl ne répond pas dans TIMEOUT_SMART :
# le relevé est sauté, jamais traité comme une alerte.
_smart_read() {
    local dev="$1" args="$2" rec raw rc=0
    local -a f=()
    # shellcheck disable=SC2086
    raw=$(run_with_timeout "$TIMEOUT_SMART" smartctl -A $args "$dev" 2>/dev/null) || rc=$?
    if (( rc == 124 )); then printf 'NA NA\n'; return 124; fi
    rec=$(_health_parse <<< "$raw")
    IFS=$'\t' read -ra f <<< "$rec"          # série, puis les colonnes HEALTH_COLS
    printf '%s %s\n' "${f[$(( $(_col 5) + 1 ))]}" "${f[$(( $(_col 194) + 1 ))]}"
}

_system_temp() {
    local raw
    raw=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null) || { echo NA; return; }
    is_uint "$raw" && echo $((raw / 1000)) || echo NA
}

# Alertes pour un relevé : $1 secteurs réalloués, $2 valeur initiale, $3 température
# disque, $4 température système (NA si inconnue). Affiche les alertes séparées par
# des espaces (vide si aucune).
_monitor_alerts() {
    local bad="$1" initial="$2" temp="$3" sys="$4" drift alerts=""
    if is_uint "$bad" && is_uint "$initial"; then
        drift=$((bad - initial))
        (( SMART_BAD_SECTOR_THRESHOLD > 0 && bad >= SMART_BAD_SECTOR_THRESHOLD )) && alerts+="BAD_SECTORS:${bad} "
        (( drift >= SMART_BAD_SECTOR_DRIFT_THRESHOLD )) && alerts+="BAD_DRIFT:+${drift} "
    fi
    is_uint "$temp" && (( temp >= DISK_TEMP_THRESHOLD_C )) && alerts+="DISK_TEMP:${temp}C "
    is_uint "$sys" && (( sys >= SYSTEM_TEMP_THRESHOLD_C )) && alerts+="SYS_TEMP:${sys}C "
    printf '%s\n' "${alerts% }"
}

# Bilan des relevés SMART sautés (délai dépassé), au journal, en fin de surveillance
_monitor_summary() {
    (( $1 > 0 )) && log_write WARN "$(t log_monitor_smart_skipped "$1")"
    return 0
}

# Boucle de surveillance (exécutée en arrière-plan)
_monitor_loop() {
    local dev="$1" args="$2" smart="$3" parent="$4"
    local initial_bad="NA" bad temp sys drift alerts last_alerts="" reading rc missed=0 sleeper=""
    # Ne pas hériter du verrou ni du fd du bilan JSON : un `sleep` orphelin les garderait
    # après la fin du script (un tube ou un cron attendrait l'intervalle entier)
    if [[ -n "${LOCK_FD:-}" ]]; then exec {LOCK_FD}>&-; fi
    if [[ "${JSON_FD:-}" =~ ^[0-9]+$ ]] && (( JSON_FD > 2 )); then exec {JSON_FD}>&-; fi
    # Un smartctl muet : un seul WARN au journal et un seul avertissement affiché par
    # exécution (le premier délai dépassé) ; ensuite RWT_QUIET=true et on ne fait que
    # compter, le bilan est écrit à la fin (arrêt par SIGTERM compris).
    trap '[[ -z "$sleeper" ]] || kill "$sleeper" 2>/dev/null; _monitor_summary "$missed"; exit "$EXIT_OK"' TERM
    if [[ "$smart" == true ]]; then
        rc=0; reading=$(_smart_read "$dev" "$args") || rc=$?
        read -r initial_bad _ <<< "$reading"
        if (( rc == 124 )); then
            missed=$((missed + 1)); RWT_QUIET=true
            out_warn "$(t warn_monitor_smart_timeout "$TIMEOUT_SMART" "$MONITOR_INTERVAL_SEC")"
        fi
    fi
    while kill -0 "$parent" 2>/dev/null; do
        bad=NA temp=NA drift=0
        if [[ "$smart" == true ]]; then
            # Un smartctl muet saute ce relevé (valeurs NA, donc ni alerte ni arrêt) et la
            # boucle continue.
            rc=0; reading=$(_smart_read "$dev" "$args") || rc=$?
            read -r bad temp <<< "$reading"
            if (( rc == 124 )); then
                missed=$((missed + 1))
                if [[ "${RWT_QUIET:-}" != true ]]; then
                    RWT_QUIET=true
                    out_warn "$(t warn_monitor_smart_timeout "$TIMEOUT_SMART" "$MONITOR_INTERVAL_SEC")"
                fi
            else
                # Premier relevé manqué : la référence de la dérive est le premier relevé réussi
                [[ "$initial_bad" == NA ]] && initial_bad="$bad"
            fi
        fi
        sys=$(_system_temp)
        is_uint "$bad" && is_uint "$initial_bad" && drift=$((bad - initial_bad))
        alerts=$(_monitor_alerts "$bad" "$initial_bad" "$temp" "$sys")
        # Écriture atomique : le lecteur ne voit jamais un fichier à moitié écrit
        printf 'bad_sectors=%s\nbad_drift=%s\ndisk_temp=%s\nsystem_temp=%s\nalerts=%s\n' \
            "$bad" "$drift" "$temp" "$sys" "${alerts:-none}" > "$MONITOR_DIR/status.tmp"
        mv -f "$MONITOR_DIR/status.tmp" "$MONITOR_DIR/status"
        if [[ -n "$alerts" ]]; then
            # Une seule ligne courte, ajoutée au journal (la rotation reste au processus principal)
            [[ "$alerts" == "$last_alerts" ]] || log_write WARN "$(t log_monitor_alerts "$alerts")"
            is_true "$AUTO_STOP_ON_ALERT" && printf '%s\n' "$alerts" > "$MONITOR_DIR/stop"
        fi
        last_alerts="$alerts"
        # Sortie et erreur du sommeil détachées : jamais le tube du parent
        sleep "$MONITOR_INTERVAL_SEC" >/dev/null 2>&1 & sleeper=$!
        wait "$sleeper" || true
        sleeper=""
    done
    _monitor_summary "$missed"
}

# Surveillance utile ? Pas en simulation automatique (rien n'est écrit) ; en
# interactif oui, le dry-run pouvant être désactivé depuis le menu. $1 = mode.
monitor_wanted() {
    is_true "$MONITOR_ENABLE" || return 1
    ! is_true "$DRY_RUN" || [[ "$1" == interactive ]]
}

start_security_monitor() {
    local target="$1" dev args="" smart=false
    dev=$(disk_device "$target") || dev=""       # inconnu : SMART indisponible, la surveillance continue
    if args=$(smart_args "$dev"); then
        smart=true
    else
        warn "$(t smart_unavailable "$dev")"
    fi
    MONITOR_DIR=$(mktemp -d "${TMPDIR:-/tmp}/acmefrag.XXXXXX")
    _monitor_loop "$dev" "$args" "$smart" "$$" &
    MONITOR_PID=$!
    ok "$(t ok_monitor_started "$dev" "$MONITOR_INTERVAL_SEC")"
}

stop_security_monitor() {
    if [[ -n "$MONITOR_PID" ]]; then
        kill "$MONITOR_PID" 2>/dev/null || true
        wait "$MONITOR_PID" 2>/dev/null || true
        MONITOR_PID=""
    fi
    [[ -n "$MONITOR_DIR" && -d "$MONITOR_DIR" ]] && rm -rf -- "$MONITOR_DIR"
    MONITOR_DIR=""
}

monitor_should_stop() {
    [[ -n "$MONITOR_DIR" && -f "$MONITOR_DIR/stop" ]]
}

monitor_stop_reason() {
    if [[ -n "$MONITOR_DIR" ]]; then cat "$MONITOR_DIR/stop" 2>/dev/null || true; fi
}

# Ligne compacte avant chaque fichier : à partir de -v (et au journal) ; une
# alerte, elle, est un avertissement visible dès le niveau par défaut.
monitor_status_line() {
    [[ -n "$MONITOR_DIR" && -f "$MONITOR_DIR/status" ]] || return 0
    local k v bad=NA drift=0 dt=NA st=NA alerts=none line
    while IFS='=' read -r k v; do
        case "$k" in
            bad_sectors) bad="$v" ;; bad_drift) drift="$v" ;;
            disk_temp) dt="$v" ;; system_temp) st="$v" ;; alerts) alerts="$v" ;;
        esac
    done < "$MONITOR_DIR/status"
    is_uint "$dt" && dt="${dt}°C"
    is_uint "$st" && st="${st}°C"
    line=$(t monitor_status "$bad" "$drift" "$dt" "$st" "$alerts")
    if [[ "$alerts" == none ]]; then out_detail "$line"; else out_warn "$line"; fi
}
