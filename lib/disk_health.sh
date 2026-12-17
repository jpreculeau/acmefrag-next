# shellcheck shell=bash
################################################################################
# SANTÉ DU DISQUE (SMART) - AcmeFrag
# Lecture SMART strictement passive (jamais d'auto-test), historique par numéro
# de série, alertes sur dégradation (--sante) et garde-fou avant défragmentation.
# Toute sortie de smartctl est traitée comme hostile : seuls des entiers et des
# mots alphabétiques en sont retenus.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# Attributs SMART suivis, dans l'ordre des colonnes de l'historique
readonly HEALTH_ATTRS=(1 5 9 187 188 194 196 197 198 199)
# Colonnes d'un état : bilan global, attributs, nombre d'erreurs ATA journalisées
readonly HEALTH_COLS=(bilan "${HEALTH_ATTRS[@]}" ata)
# Toute hausse de ces colonnes est une alerte
readonly HEALTH_RISE_ALERT=(5 196 197 198 199 ata)
# Les libellés des colonnes sont dans le catalogue : clés hl_1, hl_5, … hl_ata.
# Clés du bilan JSON (--format json), une par colonne de HEALTH_COLS, dans le même
# ordre : noms anglais en snake_case, documentés dans docs/json.md.
readonly HEALTH_JSON_KEYS=(overall_assessment raw_read_error_rate reallocated_sectors power_on_hours
    reported_uncorrectable command_timeout temperature_celsius reallocation_events pending_sectors
    offline_uncorrectable crc_errors ata_error_count)

# Dernière mesure de run_health_check (numéro de série assaini et état tel que
# enregistré), lue par le bilan JSON ; vides tant qu'aucune mesure n'a abouti.
HEALTH_LAST_SERIAL="" HEALTH_LAST_STATE=""

HEALTH_ALERTS=()

# Position de la colonne $1 (ex: 5, 197, ata) dans un état
_col() {
    local i
    for i in "${!HEALTH_COLS[@]}"; do [[ "${HEALTH_COLS[$i]}" == "$1" ]] && { echo "$i"; return 0; }; done
    return 1
}

# Type d'accès qui fait répondre le disque : "" (détection automatique) ou
# "-d sat" (boîtier externe non reconnu). $1 = disque, puis options smartctl en plus
# (ex: -n standby pour ne pas réveiller un disque en veille).
# Retour : 0 (arguments sur stdout), 1 SMART indisponible, 2 disque en veille,
# 3 smartctl n'a pas répondu dans TIMEOUT_SMART.
smart_args() {
    local dev="$1" t out rc; shift
    command -v smartctl >/dev/null 2>&1 || return 1
    for t in "" "-d sat"; do
        rc=0
        # shellcheck disable=SC2086
        out=$(run_with_timeout "$TIMEOUT_SMART" smartctl "$@" -i $t "$dev" 2>&1) || rc=$?
        (( rc == 124 )) && return 3                      # muet : inutile d'essayer l'autre accès
        [[ "$out" == *" in STANDBY"* || "$out" == *" in SLEEP"* ]] && return 2
        # Bits 0-1 du code de smartctl : ligne de commande ou ouverture en échec.
        # Les autres décrivent l'état du disque (8 = bilan FAILED), pas l'accès.
        (( (rc & 3) == 0 )) && { printf '%s\n' "$t"; return 0; }
    done
    return 1
}

# Texte smartctl (stdin) -> "série<TAB>bilan<TAB>attributs…<TAB>erreurs ATA"
# NA pour toute valeur absente ou non numérique ; série réduite à [A-Za-z0-9._-]
# (une tabulation ou une séquence de terminal ne doit ni décaler les colonnes ni
# atteindre l'affichage). Température : attribut 194, à défaut 190, à défaut NVMe.
_health_parse() {
    LC_ALL=C awk -v ids="${HEALTH_ATTRS[*]}" '
        BEGIN { n = split(ids, id, " ") }
        /^Serial [Nn]umber:/ { s = $0; sub(/^Serial [Nn]umber:[ \t]*/, "", s); serial = substr(s, 1, 64) }
        /self-assessment test result:/ { health = $NF }
        /^SMART Health Status:/ { health = ($4 == "OK") ? "PASSED" : $4 }
        /^ATA Error Count:/ { ata = $4 }
        /^Temperature:/ { nvme_temp = $2 }                      # NVMe : « Temperature: 45 Celsius »
        /^No Errors Logged/ { ata = 0 }
        /^ID# +ATTRIBUTE_NAME/ { inattr = 1; next }
        inattr && NF == 0 { inattr = 0 }
        # RAW_VALUE : premier nombre ("40 (Min/Max 15/50)", "12345h+12m")
        inattr && $1 ~ /^[0-9]+$/ && NF >= 10 { v = $10; sub(/[^0-9].*/, "", v); if (v != "") raw[$1 + 0] = v }
        END {
            gsub(/[^A-Za-z0-9._-]/, "_", serial)
            gsub(/[^A-Za-z]/, "", health); health = substr(health, 1, 32)
            if (!(194 in raw) && (190 in raw)) raw[194] = raw[190]
            if (!(194 in raw) && nvme_temp ~ /^[0-9]+$/) raw[194] = nvme_temp
            if (ata !~ /^[0-9]+$/) ata = ""
            printf "%s\t%s", (serial == "" ? "NA" : serial), (health == "" ? "NA" : health)
            for (i = 1; i <= n; i++) printf "\t%s", (((id[i] + 0) in raw) ? raw[id[i] + 0] : "NA")
            printf "\t%s\n", (ata == "" ? "NA" : ata)
        }'
}

# Relevé SMART du disque $1 (options smartctl en plus) au format de _health_parse.
# Lectures seules : -H bilan, -i identité, -A attributs, -l error journal d'erreurs.
# Retour : 0, 1 (indisponible ou réponse inexploitable), 2 (veille), 3 (smartctl muet).
_health_read() {
    local dev="$1" args rec raw orc=0; shift
    args=$(smart_args "$dev" "$@") || return $?
    # shellcheck disable=SC2086
    raw=$(run_with_timeout "$TIMEOUT_SMART" smartctl "$@" -H -i -A -l error $args "$dev" 2>/dev/null) || orc=$?
    (( orc == 124 )) && return 3     # les autres codes de smartctl sont des bits d'état du disque, ignorés
    rec=$(_health_parse <<< "$raw")
    # Ni bilan ni attribut (SMART désactivé, pont SCSI muet) : mesure impossible
    local tab=$'\t'
    [[ "${rec#*"$tab"}" =~ ^NA(${tab}NA)*$ ]] && return 1
    printf '%s\n' "$rec"
}

# Historique du disque de numéro de série $1 (déjà assaini ; redit par défense)
_health_file() { printf '%s/health/%s.tsv\n' "$STATE_DIR" "${1//[^A-Za-z0-9._-]/_}"; }

# Le script tourne en root dans un dossier de l'utilisateur : refuser tout lien
# symbolique sur le chemin de l'historique (dossier d'état, health/, fichier).
_health_path_safe() {
    [[ ! -L "$STATE_DIR" && ! -L "${1%/*}" && ! -L "$1" ]]
}

# Dernier état enregistré (sans la date), vide s'il n'y en a pas
_health_last() {
    local line
    [[ -f "$1" && ! -L "$1" ]] || return 0
    line=$(tail -n 1 -- "$1")
    [[ "$line" == date$'\t'* ]] || printf '%s\n' "${line#*$'\t'}"
}

# État de référence du garde-fou : la plus ancienne mesure des SMART_GUARD_DAYS
# derniers jours, à défaut la dernière. Une hausse reste ainsi bloquante même
# quand un --sante quotidien l'a déjà enregistrée.
_health_baseline() {
    local since
    [[ -f "$1" ]] && _health_path_safe "$1" || return 0
    since=$(date -d "-${SMART_GUARD_DAYS} days" '+%Y-%m-%dT%H:%M:%S')
    awk -F '\t' -v since="$since" '
        NR == 1 { next }
        $1 >= since { found = $0; exit }
        { last = $0 }
        END { r = (found != "") ? found : last; if (r != "") { sub(/^[^\t]*\t/, "", r); print r } }' "$1"
}

# Ajoute l'état $2 à l'historique $1 (en-tête à la création)
_health_record() {
    local file="$1" state="$2" fd
    _health_path_safe "$file" && ( umask 077; mkdir -p -- "${file%/*}" ) && _health_path_safe "$file" || return 1
    # { } 2>/dev/null : le message d'erreur de bash nommerait le fichier (donc le numéro de série)
    { exec {fd}>>"$file"; } 2>/dev/null || return 1
    flock -w 10 "$fd" || { exec {fd}>&-; return 1; }
    if [[ ! -s "$file" ]]; then
        (IFS=$'\t'; printf 'date\t%s\n' "${HEALTH_COLS[*]}") >&"$fd"
    fi
    printf '%s\t%s\n' "$(date '+%Y-%m-%dT%H:%M:%S')" "$state" >&"$fd"
    exec {fd}>&-
}

# Texte d'une alerte, dans la langue de l'affichage (t_to) ou en français (t_fr_to).
# $1 = t_to|t_fr_to, $2 = variable, $3 = genre, puis ses arguments :
#   verdict PRÉCÉDENT ACTUEL | rise COLONNE AVANT APRÈS | temp VALEUR SEUIL
_health_alert_text() {
    local tt="$1" var="$2" kind="$3" lab first; shift 3
    case "$kind" in
        verdict) first="${1:-}"
                 [[ -n "$first" ]] || "$tt" first health_first
                 "$tt" "$var" health_change "$first" "$2" ;;
        rise)    "$tt" lab "hl_$1"; "$tt" "$var" fmt_delta "$lab" "$2" "$3" ;;
        temp)    "$tt" "$var" health_temp_alert "$1" "$2" ;;
    esac
}

# Signale une alerte : affichée dans la langue de l'utilisateur, mais gardée en
# français dans HEALTH_ALERTS, qui alimente la ligne « BILAN SANTÉ : » (contrat
# lu par des enveloppes externes : identique dans les deux langues).
_health_alert() {
    local ui fr
    _health_alert_text t_to ui "$@"; _health_alert_text t_fr_to fr "$@"
    HEALTH_ALERTS+=("$fr")
    warn "$(t warn_alert "$ui")"
}

# Affiche l'évolution entre l'état précédent $1 (vide : première mesure) et
# l'état actuel $2 ; remplit HEALTH_ALERTS.
_health_compare() {
    local -a p=() c=()
    local i key a b rise lab
    HEALTH_ALERTS=()
    IFS=$'\t' read -ra c <<< "$2"
    [[ -n "$1" ]] && IFS=$'\t' read -ra p <<< "$1"
    case "${c[0]}" in
        PASSED) if [[ -n "${p[0]:-}" ]]; then out_mark ok "$(t health_passed_prev "${p[0]}")"
                else out_mark ok "$(t health_passed)"; fi ;;
        NA)     warn "$(t health_na)" ;;
        *)  if [[ "${p[0]:-}" == "${c[0]}" ]]; then
                warn "$(t health_known "${c[0]}")"
            else
                _health_alert verdict "${p[0]:-}" "${c[0]}"
            fi ;;
    esac
    for (( i = 1; i < ${#HEALTH_COLS[@]}; i++ )); do
        key="${HEALTH_COLS[$i]}" a="${p[$i]:-NA}" b="${c[$i]:-NA}"
        rise=false
        if is_uint "$a" && is_uint "$b" && (( 10#$b > 10#$a )) && [[ " ${HEALTH_RISE_ALERT[*]} " == *" $key "* ]]; then
            rise=true
        fi
        t_to lab "hl_$key"
        if $rise; then
            _health_alert rise "$key" "$a" "$b"
        elif [[ "$a" != NA && "$a" != "$b" ]]; then
            log "   $(t fmt_delta "$lab" "$a" "$b")"
        else
            log "   $(t fmt_value "$lab" "$b")"
        fi
    done
    i=$(_col 194)
    if is_uint "${c[$i]:-}" && (( 10#${c[$i]} > SMART_TEMP_ALERT_C )); then
        _health_alert temp "${c[$i]}" "$SMART_TEMP_ALERT_C"
    fi
    return 0
}

# Mesure impossible : $1 = clé du motif, puis ses arguments. Le motif est affiché
# dans la langue de l'utilisateur ; la ligne « BILAN SANTÉ : » est toujours en français.
_health_unavailable() {
    local ui fr line
    t_to ui "$@"; t_fr_to fr "$@"
    warn "$ui"
    t_fr_to line bilan_unavailable "$fr"
    out_final "$line"
    return "$EXIT_HEALTH_UNAVAILABLE"
}

# --sante : relève le disque qui porte $1 sans le réveiller, compare à la mesure
# précédente et l'ajoute à l'historique. Termine par une ligne « BILAN SANTÉ : ».
# Retour : 0, EXIT_HEALTH_ALERT ou EXIT_HEALTH_UNAVAILABLE.
run_health_check() {
    local dev rec rc=0 serial state file written=true msg
    dev=$(disk_device "$1") || rc=$?
    case "$rc" in
        0) ;;
        124) _health_unavailable hu_mount_timeout "$1" "$TIMEOUT_FINDMNT"; return ;;
        *) _health_unavailable hu_device_unknown "$1"; return ;;
    esac
    rc=0
    title "$(t title_health "$dev")"
    rec=$(_health_read "$dev" -n standby) || rc=$?
    case "$rc" in
        0) ;;
        2) _health_unavailable hu_standby "$dev"; return ;;
        3) _health_unavailable hu_smart_timeout "$dev" "$TIMEOUT_SMART"; return ;;
        *) _health_unavailable smart_unavailable "$dev"; return ;;
    esac
    serial="${rec%%$'\t'*}" state="${rec#*$'\t'}"
    HEALTH_LAST_SERIAL="$serial" HEALTH_LAST_STATE="$state"
    if [[ "$serial" == NA ]]; then
        # Sans numéro de série, deux disques partageraient un historique : pas de comparaison
        warn "$(t warn_serial_unreadable)"
        _health_compare "" "$state"
    else
        file=$(_health_file "$serial")
        # Le numéro de série n'apparaît jamais dans les messages du niveau par défaut ni dans
        # la ligne BILAN (lue et envoyée par mail) : seul le DOSSIER de l'historique y figure.
        # Chemin complet (donc série) : -v et journal seulement.
        _health_path_safe "$file" || { out_detail "$(t detail_history_file "$file")"; _health_unavailable hu_history_link "${file%/*}/"; return; }
        out_detail "   $(t info_serial "$serial" "$file")"   # série : console à partir de -v seulement, journal toujours
        _health_compare "$(_health_last "$file")" "$state"
        _health_record "$file" "$state" || written=false
    fi
    if (( ${#HEALTH_ALERTS[@]} > 0 )); then
        $written || { out_detail "$(t detail_history_file "$file")"; warn "$(t warn_history_not_written "${file%/*}/")"; }
        local msg; printf -v msg '%s ; ' "${HEALTH_ALERTS[@]}"
        t_fr_to msg bilan_alerts "${msg% ; }"
        out_final "$msg"
        return "$EXIT_HEALTH_ALERT"
    fi
    $written || { out_detail "$(t detail_history_file "$file")"; _health_unavailable hu_history_unwritable "${file%/*}/"; return; }
    t_fr_to msg bilan_ok "${state%%$'\t'*}"
    out_final "$msg"
}

# Pose _JSON_LINE : le bilan de --health en JSON. $1 = code de sortie. Le numéro de
# série n'y figure jamais : seulement les 12 premiers caractères hexadécimaux de son
# SHA-256 (null s'il est inconnu ou si sha256sum manque). Une valeur absente est
# null, un nombre reste un nombre.
_json_health_line() {
    local rc="$1" status=unavailable hash=null h i key val attrs="" sep=""
    local -a st=()
    case "$rc" in
        "$EXIT_OK") status=ok ;;
        "$EXIT_HEALTH_ALERT") status=alert ;;
    esac
    if [[ -n "$HEALTH_LAST_SERIAL" && "$HEALTH_LAST_SERIAL" != NA ]] && command -v sha256sum >/dev/null 2>&1; then
        h=$(printf '%s' "$HEALTH_LAST_SERIAL" | sha256sum) || h=""
        h="${h:0:12}"
        [[ "$h" =~ ^[0-9a-f]{12}$ ]] && hash="\"$h\""
    fi
    [[ -z "$HEALTH_LAST_STATE" ]] || IFS=$'\t' read -ra st <<< "$HEALTH_LAST_STATE"
    for i in "${!HEALTH_COLS[@]}"; do
        key="${HEALTH_JSON_KEYS[$i]}" val="${st[$i]:-NA}"
        if (( i == 0 )); then
            if [[ "$val" == NA ]]; then val=null; else json_str_to val "$val"; fi
        elif [[ "$val" =~ ^[0-9]+$ ]]; then
            val="${val#"${val%%[!0]*}"}"; val="${val:-0}"       # pas de zéro initial en JSON
        else
            val=null
        fi
        attrs+="${sep}\"${key}\":${val}"; sep=","
    done
    is_uint "$rc" || rc=1
    printf -v _JSON_LINE '{"health":"%s","device_serial_hash":%s,"attributes":{%s},"exit":%s}' \
        "$status" "$hash" "$attrs" "$rc"
}

# Premier bilan autre que PASSED de l'historique $1, "date<TAB>bilan" (vide si
# aucun). Un bilan FAILED peut redevenir PASSED quand l'attribut fautif remonte
# au-dessus de son seuil (Raw_Read_Error_Rate fluctue) : le disque, lui, reste suspect.
_health_past_failure() {
    [[ -f "$1" ]] && _health_path_safe "$1" || return 0
    awk -F '\t' 'NR > 1 && $1 ~ /^[0-9][0-9T:-]+$/ && $2 ~ /^[A-Za-z]+$/ && $2 != "PASSED" && $2 != "NA" && $2 != "" { print $1 "\t" $2; exit }' "$1"
}

# Raison d'un refus de défragmenter (vide : rien de bloquant).
# $1 = état de référence (vide si aucun), $2 = état actuel,
# $3 = premier bilan non PASSED de l'historique ("date<TAB>bilan", vide si aucun).
_health_refusal() {
    local -a p=() c=() r=()
    local re pe one
    re=$(_col 5) pe=$(_col 197)
    IFS=$'\t' read -ra c <<< "$2"
    [[ -n "$1" ]] && IFS=$'\t' read -ra p <<< "$1"
    # Tout bilan autre que PASSED (FAILED, « IMPENDING FAILURE » en SAS…) bloque
    if [[ "${c[0]}" != PASSED && "${c[0]}" != NA ]]; then
        t_to one hr_verdict "${c[0]}"; r+=("$one")
    elif [[ -n "${3:-}" ]]; then                      # bilan redevenu PASSED : non fiable
        t_to one hr_past "${3#*$'\t'}" "${3%%T*}"; r+=("$one")
    fi
    if is_uint "${c[$pe]:-}" && (( 10#${c[$pe]} > 0 )); then t_to one hr_pending "${c[$pe]}"; r+=("$one"); fi
    # Même seuil absolu que la surveillance (SMART_BAD_SECTOR_THRESHOLD)
    if is_uint "${c[$re]:-}" && (( SMART_BAD_SECTOR_THRESHOLD > 0 && 10#${c[$re]} >= SMART_BAD_SECTOR_THRESHOLD )); then
        t_to one hr_realloc "${c[$re]}" "$SMART_BAD_SECTOR_THRESHOLD"; r+=("$one")
    fi
    if is_uint "${p[$re]:-}" && is_uint "${c[$re]:-}" && (( 10#${c[$re]} > 10#${p[$re]} )); then
        t_to one hr_rise "${p[$re]}" "${c[$re]}" "$SMART_GUARD_DAYS"; r+=("$one")
    fi
    (( ${#r[@]} > 0 )) || return 0
    local msg; printf -v msg '%s, ' "${r[@]}"
    printf '%s\n' "${msg%, }"
}

# Garde-fou : pas d'écritures massives sur un disque qui se dégrade. Compare à
# l'historique de --sante (_health_baseline) sans l'écrire : c'est --sante qui le tient.
check_disk_health() {
    local dev rec reason rc=0
    local -a opts=()
    dev=$(disk_device "$1") || rc=$?
    if (( rc == 124 )); then       # lsblk muet : la décision de sécurité ne peut pas être prise
        err "$(t err_probe_timeout lsblk "$TIMEOUT_FINDMNT")" "$(t todo_probe_timeout)" "$(t why_probe_timeout)"
        return 1
    elif (( rc != 0 )); then
        warn "$(t warn_smart_unverifiable "$1")"; return 0
    fi
    # Simulation : rien ne sera écrit, inutile de réveiller un disque en veille
    is_true "$DRY_RUN" && opts=(-n standby)
    rec=$(_health_read "$dev" "${opts[@]}") || rc=$?
    if (( rc == 2 )); then
        warn "$(t warn_standby_unchecked "$dev")"
        return 0
    elif (( rc != 0 )); then
        warn "$(t warn_smart_unverifiable "$dev")"
        return 0
    fi
    local serial="${rec%%$'\t'*}" ref="" past="" file
    local -a c=()
    # Sans numéro de série, pas d'historique propre à ce disque (comme --sante)
    if [[ "$serial" != NA ]]; then
        file=$(_health_file "$serial")
        ref=$(_health_baseline "$file"); past=$(_health_past_failure "$file")
    fi
    reason=$(_health_refusal "$ref" "${rec#*$'\t'}" "$past")
    IFS=$'\t' read -ra c <<< "${rec#*$'\t'}"
    if [[ -z "$reason" ]]; then
        # Les valeurs, pas seulement un verdict : un ✓ doit pouvoir être vérifié d'un coup d'œil
        ok "$(t ok_health "$dev" "${c[0]}" "${c[$(_col 5)]:-NA}" "${c[$(_col 197)]:-NA}" "${c[$(_col ata)]:-NA}")"
    elif is_true "$DRY_RUN"; then
        out_alert "$(t alert_bad_health_dry "$reason")"
    elif is_true "$FORCE_HEALTH"; then
        out_alert "$(t alert_bad_health_forced "$reason")"
    else
        err "$(t err_defrag_refused "$reason")" "$(t todo_defrag_refused)" "$(t why_defrag_refused)"
        return 1
    fi
    return 0
}
