#!/usr/bin/env bash
# Tests d'intégration AcmeFrag sur des images XFS et EXT4 montées en loop.
# Requiert root, mkfs.xfs, mkfs.ext4. N'utilise AUCUN disque réel.
# Usage : sudo tests/integration.sh [xfs] [ext4]
set -Eeuo pipefail

SOURCE="$(cd "$(dirname "$0")/.." && pwd)"
(( EUID == 0 )) || { echo "root requis"; exit 1; }
# IT_TMPDIR : dossier des images (éviter un /tmp en RAM sur petite machine)
WORK=$(mktemp -d "${IT_TMPDIR:-/tmp}/acmefrag-it.XXXXXX")
# Copie du dépôt sans local.conf ni rapports, configuration système ignorée (comme
# run_tests.sh) : la configuration de la machine primerait sur celle du test.
mkdir "$WORK/acmefrag"
tar -C "$SOURCE" --exclude=./.git --exclude=./local.conf --exclude=./reports -cf - . | tar -C "$WORK/acmefrag" -xf -
# Dossier d'état d'essai : root écrirait sinon dans /var/log/acmefrag
export ACMEFRAG_SYSTEM_CONF=/nonexistent ACMEFRAG_USER_CONF=/nonexistent ACMEFRAG_LEGACY_SYSTEM_CONF=/nonexistent ACMEFRAG_STATE_DIR="$WORK/etat"
# Variables d'environnement sans préfixe de 4.x : jamais héritées de la machine
unset DEFAULT_TARGET ALLOW_ROOT_FS INTEL_THRESHOLD_MO DEFAULT_MIN_EXTENTS DEFAULT_TOP_LIMIT \
    MIN_FILE_AGE_MIN GLOBAL_FSR_TIMEOUT_SEC SCAN_EXCLUDES REPORT_DIR REPORT_MAX_AGE_DAYS \
    ALLOW_SSD_DEFRAG QOS_ENABLE QOS_NICE QOS_IO_CLASS MONITOR_ENABLE MONITOR_INTERVAL_SEC \
    SMART_BAD_SECTOR_THRESHOLD SMART_BAD_SECTOR_DRIFT_THRESHOLD DISK_TEMP_THRESHOLD_C \
    SYSTEM_TEMP_THRESHOLD_C AUTO_STOP_ON_ALERT SMART_TEMP_ALERT_C SMART_GUARD_DAYS \
    DRY_RUN FORCE_SSD FORCE_HEALTH
# Les contrôles ci-dessous lisent des messages français : langue imposée (AcmeFrag ne force plus LC_ALL).
export LC_ALL=C.UTF-8
ACME="$WORK/acmefrag/AcmeFrag.sh"
PASS=0 FAIL=0
MNT="" LOOP=""

cleanup() {
    if [[ -n "$MNT" ]]; then umount "$MNT" 2>/dev/null || true; fi
    if [[ -n "$LOOP" ]]; then losetup -d "$LOOP" 2>/dev/null || true; fi
    rm -rf "$WORK"
}
trap cleanup EXIT

check() {
    local desc="$1"; shift
    if "$@"; then PASS=$((PASS + 1)); echo "  ok   $desc"
    else FAIL=$((FAIL + 1)); echo "  FAIL $desc"; fi
}
not() { ! "$@"; }
extents() { filefrag "$1" | sed -E 's/.*: ([0-9]+) extents? found$/\1/'; }

# Deux fichiers écrits en alternance par blocs de 64 Kio avec fsync : fragmentés
make_fragmented() {
    local a="$1" b="$2" i
    for i in $(seq 1 80); do
        dd if=/dev/urandom of="$a" bs=64K count=1 oflag=append conv=notrunc,fsync status=none
        dd if=/dev/urandom of="$b" bs=64K count=1 oflag=append conv=notrunc,fsync status=none
    done
}

run_acme() {  # lance AcmeFrag comme le ferait cron : pas de TTY, pas de TERM
    env -u TERM ACMEFRAG_REPORT_DIR="$WORK/reports" ACMEFRAG_MIN_FILE_AGE_MIN=60 \
        "$ACME" -v "$@" < /dev/null > "$WORK/out.log" 2>&1
}

test_fs() {
    local fs="$1" rc
    echo "== $fs"
    truncate -s 400M "$WORK/$fs.img"
    "mkfs.$fs" -q "$WORK/$fs.img" >/dev/null 2>&1 || "mkfs.$fs" -q -F "$WORK/$fs.img"
    LOOP=$(losetup -f --show "$WORK/$fs.img")
    MNT="$WORK/mnt-$fs"; mkdir -p "$MNT"; mount "$LOOP" "$MNT"

    mkdir -p "$MNT/data"
    make_fragmented "$MNT/data/vieux A.bin" "$MNT/data/vieux: B.bin"
    touch -d '2 days ago' "$MNT/data/vieux A.bin" "$MNT/data/vieux: B.bin"
    make_fragmented "$MNT/data/recent.bin" "$MNT/data/recent2.bin"
    # Liens physiques : « vieux A » a un second nom ; « orphelin » n'existe
    # plus que par son lien sous copie/a (l'original a été supprimé)
    mkdir -p "$MNT/data/copie/a"
    ln "$MNT/data/vieux A.bin" "$MNT/data/copie/a/vieux A.bin"
    make_fragmented "$MNT/data/orphelin.bin" "$MNT/data/recent3.bin"
    touch -d '2 days ago' "$MNT/data/orphelin.bin"
    ln "$MNT/data/orphelin.bin" "$MNT/data/copie/a/orphelin.bin"; rm "$MNT/data/orphelin.bin"
    local a0 b0 r0 o0
    a0=$(extents "$MNT/data/vieux A.bin"); b0=$(extents "$MNT/data/vieux: B.bin")
    r0=$(extents "$MNT/data/recent.bin"); o0=$(extents "$MNT/data/copie/a/orphelin.bin")
    check "$fs : fichiers de test fragmentés ($a0/$b0/$r0/$o0 extents)" test "$a0" -gt 2 -a "$b0" -gt 2 -a "$r0" -gt 2 -a "$o0" -gt 2

    rc=0; run_acme "$MNT" --dry-run --no-monitor --force-ssd || rc=$?
    check "$fs : dry-run hors TTY -> code 0" test "$rc" -eq 0
    check "$fs : dry-run en mode auto" grep -q "Mode automatique" "$WORK/out.log"
    check "$fs : dry-run ne modifie rien" test "$(extents "$MNT/data/vieux A.bin")" -eq "$a0"
    local csv; csv="$WORK/reports/fragmentation_$(date +%Y-%m-%d).csv"
    check "$fs : CSV produit" test -s "$csv"
    check "$fs : liens physiques : 'vieux A' une seule fois au CSV" test "$(grep -c 'vieux A.bin' "$csv")" -eq 1
    check "$fs : liens physiques : second nom journalisé « déjà traité via »" grep -q "vieux A.bin : déjà traité via .*vieux A.bin" "$WORK/out.log"
    check "$fs : liens physiques : bilan multi-noms" grep -q "Fichiers multi-noms : 1 (.* partagés) · liens ignorés : 1" "$WORK/out.log"
    check "$fs : liens physiques : lien seul restant au CSV" grep -q 'copie/a/orphelin.bin' "$csv"

    rc=0; run_acme "$MNT/data" -s 0 --no-monitor --force-ssd || rc=$?
    check "$fs : défragmentation réelle -> code 0" test "$rc" -eq 0
    check "$fs : 'vieux A' défragmenté ($a0 -> $(extents "$MNT/data/vieux A.bin"))" test "$(extents "$MNT/data/vieux A.bin")" -lt "$a0"
    check "$fs : 'vieux A' traité une seule fois (deux noms)" test "$(grep -c '^\[[0-9:]\{8\}\] .*vieux A.bin' "$WORK/out.log")" -eq 1
    check "$fs : nom avec ': ' traité ($b0 -> $(extents "$MNT/data/vieux: B.bin"))" test "$(extents "$MNT/data/vieux: B.bin")" -lt "$b0"
    check "$fs : lien seul restant défragmenté ($o0 -> $(extents "$MNT/data/copie/a/orphelin.bin"))" \
        test "$(extents "$MNT/data/copie/a/orphelin.bin")" -lt "$o0"
    check "$fs : fichier récent protégé" test "$(extents "$MNT/data/recent.bin")" -eq "$r0"
    check "$fs : journal écrit" test -s "$WORK/etat/acmefrag.log"

    # Santé : un périphérique loop n'a pas de SMART -> mesure impossible (code 13), sans historique
    rc=0; run_acme "$MNT" --health || rc=$?
    check "$fs : --health sans SMART -> code 13" test "$rc" -eq 13
    check "$fs : --health : ligne de bilan" grep -q "BILAN SANTÉ : mesure impossible" "$WORK/out.log"
    check "$fs : --health : pas d'historique" test ! -e "$WORK/etat/health"

    # Menu interactif piloté par stdin : classement, bascule dry-run, TOP N, sélection, quitter
    rc=0
    printf '4\nd\n1\n3\n1 2\nq\n' | env -u TERM ACMEFRAG_REPORT_DIR="$WORK/reports" \
        "$ACME" "$MNT" --interactive --no-monitor --force-ssd > "$WORK/menu.log" 2>&1 || rc=$?
    check "$fs : menu interactif -> code 0" test "$rc" -eq 0
    check "$fs : menu affiché et dry-run basculé" grep -q "Dry-run ACTIVÉ" "$WORK/menu.log"

    # Deux lancements successifs AVEC surveillance : le verrou doit être libéré à la sortie
    rc=0
    env -u TERM ACMEFRAG_REPORT_DIR="$WORK/reports" ACMEFRAG_MONITOR_INTERVAL_SEC=30 "$ACME" "$MNT" --dry-run --auto --force-ssd </dev/null >/dev/null 2>&1 || rc=$?
    env -u TERM ACMEFRAG_REPORT_DIR="$WORK/reports" ACMEFRAG_MONITOR_INTERVAL_SEC=30 "$ACME" "$MNT" --dry-run --auto --force-ssd </dev/null >/dev/null 2>&1 || rc=$?
    check "$fs : verrou libéré entre deux lancements surveillés" test "$rc" -ne 4

    # Verrou : une seconde instance doit refuser (code 4) ; fichier /run/acmefrag.lock (root)
    exec {fd}>> /run/acmefrag.lock; flock "$fd"
    rc=0; run_acme "$MNT" --dry-run --no-monitor --force-ssd || rc=$?
    check "$fs : instance concurrente refusée (code 4)" test "$rc" -eq 4
    exec {fd}>&-

    # Garde-fous sans --force-ssd : un loop non rotatif est vu comme un SSD
    local rota="/sys/block/${LOOP#/dev/}/queue/rotational"
    if [[ "$(cat "$rota" 2>/dev/null)" == 0 ]] || { echo 0 > "$rota"; } 2>/dev/null; then
        rc=0; run_acme "$MNT" --dry-run --no-monitor || rc=$?
        check "$fs : SSD refusé sans --force-ssd (code 10)" test "$rc" -eq 10
    else
        echo "  --   $fs : refus SSD non testé (rotational du loop non modifiable)"
    fi
    mount -o remount,ro "$MNT"
    rc=0; run_acme "$MNT" --dry-run --no-monitor --force-ssd || rc=$?
    mount -o remount,rw "$MNT"
    check "$fs : montage en lecture seule refusé (code 10)" test "$rc" -eq 10

    # Code ou configuration modifiable par un autre compte : refus en root (code 8)
    chmod o+w "$WORK/acmefrag/lib/common.sh"
    rc=0; run_acme "$MNT" --dry-run --no-monitor --force-ssd || rc=$?
    chmod o-w "$WORK/acmefrag/lib/common.sh"
    check "$fs : module modifiable par tous refusé (code 8)" test "$rc" -eq 8
    echo 'DEFAULT_TARGET=/nulle-part' > "$WORK/acmefrag.conf"; chmod 666 "$WORK/acmefrag.conf"
    rc=0; run_acme "$MNT" --config "$WORK/acmefrag.conf" --dry-run --no-monitor --force-ssd || rc=$?
    rm -f "$WORK/acmefrag.conf"
    check "$fs : fichier de configuration modifiable par tous refusé (code 8)" test "$rc" -eq 8
    chmod o+w "$WORK/reports"
    rc=0; run_acme "$MNT" --dry-run --no-monitor --force-ssd || rc=$?
    rc2=0; run_acme "$MNT" --health || rc2=$?
    chmod o-w "$WORK/reports"
    check "$fs : dossier de rapports modifiable par tous refusé (code 8)" test "$rc" -eq 8
    check "$fs : --health : dossier de rapports modifiable par tous refusé (code 8)" test "$rc2" -eq 8
    mkdir -p "$WORK/ouvert"; chmod 777 "$WORK/ouvert"
    rc=0; env -u TERM ACMEFRAG_REPORT_DIR="$WORK/ouvert/x/reports" "$ACME" "$MNT" --dry-run --no-monitor --force-ssd </dev/null >/dev/null 2>&1 || rc=$?
    check "$fs : ancêtre modifiable par tous : refusé (code 8), rien créé dessous" test "$rc" -eq 8 -a ! -e "$WORK/ouvert/x"
    rm -rf "$WORK/ouvert"
    # common.sh modifiable par tous : refusé AVANT d'être exécuté (il définit les contrôles)
    cp "$WORK/acmefrag/lib/common.sh" "$WORK/common.sh.orig"
    printf 'touch %q\n' "$WORK/pwned" >> "$WORK/acmefrag/lib/common.sh"; chmod o+w "$WORK/acmefrag/lib/common.sh"
    rc=0; run_acme "$MNT" --dry-run --no-monitor --force-ssd || rc=$?
    cp "$WORK/common.sh.orig" "$WORK/acmefrag/lib/common.sh"; chmod o-w "$WORK/acmefrag/lib/common.sh"
    check "$fs : common.sh modifiable par tous : refusé (code 8)" test "$rc" -eq 8
    check "$fs : common.sh modifiable par tous : jamais exécuté" test ! -e "$WORK/pwned"
    if [[ -n "${SUDO_UID:-}" ]]; then   # lancé par sudo : rapports rendus à l'utilisateur
        # Clone neuf : dossier de rapports créé au nom de l'utilisateur sudo
        mkdir -p "$WORK/perso"; chown "$SUDO_UID" "$WORK/perso"
        env -u TERM ACMEFRAG_REPORT_DIR="$WORK/perso/reports" "$ACME" "$MNT" --dry-run --no-monitor --force-ssd </dev/null >/dev/null 2>&1 || true
        check "$fs : dossier de rapports neuf créé au nom de l'utilisateur sudo" \
            test "$(stat -c %u "$WORK/perso/reports" 2>/dev/null)" = "$SUDO_UID"
        check "$fs : rapport d'un dossier neuf rendu à l'utilisateur sudo" \
            test "$(stat -c %u "$WORK/perso/reports/fragmentation_$(date +%Y-%m-%d).csv" 2>/dev/null)" = "$SUDO_UID"
        # Installation appartenant à root : l'utilisateur sudo n'est plus de confiance
        local own; own=$(stat -c %u:%g "$WORK/acmefrag")
        chown -R 0:0 "$WORK/acmefrag"
        rc=0; env -u TERM ACMEFRAG_REPORT_DIR="$WORK/perso/reports" "$ACME" "$MNT" --dry-run --no-monitor --force-ssd </dev/null >/dev/null 2>&1 || rc=$?
        chown -R "$own" "$WORK/acmefrag"
        check "$fs : installation root + rapports de l'utilisateur sudo : refusé (code 8)" test "$rc" -eq 8
        rm -rf "$WORK/perso"
        chown "$SUDO_UID" "$WORK/reports"
        run_acme "$MNT" --dry-run --no-monitor --force-ssd || true
        check "$fs : rapports rendus à l'utilisateur sudo" \
            test "$(stat -c %u "$WORK/reports/fragmentation_$(date +%Y-%m-%d).csv")" -eq "$SUDO_UID"
        chown 0 "$WORK/reports"
    fi

    umount "$MNT"; losetup -d "$LOOP"; MNT="" LOOP=""
    check "$fs : aucune erreur inattendue" not grep -q "Erreur inattendue" "$WORK/etat/acmefrag.log"
}

# FS racine / non supporté : refus (code 8)
rc=0; run_acme / --dry-run --no-monitor --force-ssd || rc=$?
check "copie isolée : pas de local.conf de la machine" test ! -e "$(dirname "$ACME")/local.conf"
check "racine refusée (code 10)" test "$rc" -eq 10
rc=0; run_acme "$WORK/inexistant" --dry-run || rc=$?
check "dossier inexistant refusé (code 10)" test "$rc" -eq 10

for fs in "${@:-xfs ext4}"; do
    for f in $fs; do test_fs "$f"; done
done

printf '\n%d réussi(s), %d échec(s)\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
