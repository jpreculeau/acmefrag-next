#!/usr/bin/env bash
# Tests unitaires AcmeFrag — sans root, sans disque. Usage : tests/run_tests.sh
# shellcheck disable=SC2030,SC2031  # PATH et variables modifiés dans des sous-shells voulus
set -uo pipefail

SOURCE="$(cd "$(dirname "$0")/.." && pwd)"
# Copie du dépôt sans local.conf ni rapports, configuration système et utilisateur ignorées : un test
# qui lance AcmeFrag ne doit jamais viser le vrai DEFAULT_TARGET de la machine.
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
tar -C "$SOURCE" --exclude=./.git --exclude=./local.conf --exclude=./reports -cf - . | tar -C "$ROOT" -xf -
export ACMEFRAG_SYSTEM_CONF=/nonexistent ACMEFRAG_USER_CONF=/nonexistent ACMEFRAG_LEGACY_SYSTEM_CONF=/nonexistent LC_ALL=C.UTF-8
# Variables d'environnement sans préfixe de 4.x : ni héritées de la machine, ni exportées par la suite
unset DEFAULT_TARGET ALLOW_ROOT_FS INTEL_THRESHOLD_MO DEFAULT_MIN_EXTENTS DEFAULT_TOP_LIMIT \
    MIN_FILE_AGE_MIN GLOBAL_FSR_TIMEOUT_SEC SCAN_EXCLUDES REPORT_DIR REPORT_MAX_AGE_DAYS \
    ALLOW_SSD_DEFRAG QOS_ENABLE QOS_NICE QOS_IO_CLASS MONITOR_ENABLE MONITOR_INTERVAL_SEC \
    SMART_BAD_SECTOR_THRESHOLD SMART_BAD_SECTOR_DRIFT_THRESHOLD DISK_TEMP_THRESHOLD_C \
    SYSTEM_TEMP_THRESHOLD_C AUTO_STOP_ON_ALERT SMART_TEMP_ALERT_C SMART_GUARD_DAYS \
    DRY_RUN FORCE_SSD FORCE_HEALTH
# Aucun dossier sbin ajouté au PATH par AcmeFrag.sh pendant les essais : un outil retiré du PATH reste absent
export ACMEFRAG_TEST_SBIN=
# Faux sudo en tête du PATH : un lancement qui atteindrait `exec sudo` ne doit
# jamais devenir root (sudo effacerait ACMEFRAG_SYSTEM_CONF). Appels notés.
SUDO_LOG="$ROOT/.faux-sudo/appels"; mkdir -p "$ROOT/.faux-sudo"; : > "$SUDO_LOG"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\nexit 97\n' "$SUDO_LOG" > "$ROOT/.faux-sudo/sudo"
chmod +x "$ROOT/.faux-sudo/sudo"
export PATH="$ROOT/.faux-sudo:$PATH"
PASS=0 FAIL=0

check() {  # check "description" commande...
    local desc="$1"; shift
    if "$@"; then PASS=$((PASS + 1)); printf '  ok   %s\n' "$desc"
    else FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$desc"; fi
}
not() { ! "$@"; }
eq() { [[ "$1" == "$2" ]] || { printf '       attendu [%s] obtenu [%s]\n' "$2" "$1"; return 1; }; }

export NO_COLOR=1
# shellcheck source=../AcmeFrag.sh
source "$ROOT/AcmeFrag.sh"
set +e +E; trap - ERR
load_modules
# Dossier d'état d'essai (sous $ROOT : nettoyé par le trap) : journaux, rapports et historique santé
XDG_STATE_HOME=$(mktemp -d "$ROOT/etat.XXXXXX"); export XDG_STATE_HOME
REPORT_DIR=""; resolve_state_paths; mkdir -p "$REPORT_DIR"
# Les tests historiques lisent les détails (lignes par fichier, résumés) : ils tournent en -v.
# Les tests de la console (« console et journal ») fixent VERBOSITY eux-mêmes.
VERBOSITY=2

echo "parse_filefrag"
out=$(printf '%s\n' \
    '/m/Exemple: la suite.bin: 12 extents found' \
    '/m/a.txt: 1 extent found' \
    'filefrag: /m/x: Permission denied' | parse_filefrag)
check "nom contenant ': '" eq "$(sed -n 1p <<< "$out")" $'12\t/m/Exemple: la suite.bin'
check "singulier 'extent'" eq "$(sed -n 2p <<< "$out")" $'1\t/m/a.txt'
check "lignes d'erreur ignorées" eq "$(wc -l <<< "$out")" "2"

echo "is_eligible"
INTEL_THRESHOLD_MO=4096
check "8 Gio en 1 extent : non éligible"   not is_eligible $((8 * 1024 * MIB)) 1
check "8 Gio en 4 extents : éligible"      is_eligible $((8 * 1024 * MIB)) 4
INTEL_THRESHOLD_MO=0
check "seuil 0 : toujours éligible"        is_eligible 99999999999 1
INTEL_THRESHOLD_MO=4096

echo "validate_config"
check "config par défaut valide" validate_config
check "seuil non numérique refusé" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; INTEL_THRESHOLD_MO=abc; ! validate_config 2>/dev/null"
check "booléen normalisé (TRUE -> true)" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; DRY_RUN=TRUE; validate_config && [[ \$DRY_RUN == true ]]"
check "REPORT_DIR relatif refusé" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; REPORT_DIR=reports; ! validate_config 2>/dev/null"
check "min-extents < 2 refusé" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; DEFAULT_MIN_EXTENTS=1; ! validate_config 2>/dev/null"

echo "configuration (lecteur CLE=valeur)"
CF="$ROOT/.cfg"; mkdir -p "$CF"
# Valeur d'une clé après config_load ; l'environnement du test fixe les fichiers
cfgval() ( config_load "${@:2}" 2>/dev/null; printf '%s' "${!1}" )
# shellcheck disable=SC2016  # valeurs hostiles littérales
printf '%s\n' 'DEFAULT_TARGET=$(touch '"$CF"'/PWNED)' 'SCAN_EXCLUDES=`touch '"$CF"'/PWNED2`' \
    'REPORT_DIR=/x;touch '"$CF"'/PWNED3' > "$CF/hostile.conf"
( cd "$CF" && config_load "$CF/hostile.conf" ) >/dev/null 2>&1
check "config_hostile_value_not_executed : aucun fichier créé" bash -c "! ls '$CF'/PWNED* >/dev/null 2>&1"
check "config_hostile_value_not_executed : valeur prise littéralement" \
    eq "$(cfgval DEFAULT_TARGET "$CF/hostile.conf")" "\$(touch $CF/PWNED)"
printf 'DEFAULT_MIN_EXTENTS=3\nDEFAULT_TOP_LIMIT=7\nINTEL_THRESHOLD_MO=100\n' > "$CF/sys.conf"
printf 'DEFAULT_TOP_LIMIT=8\nINTEL_THRESHOLD_MO=200\n' > "$CF/user.conf"
export_files() { ACMEFRAG_SYSTEM_CONF="$CF/sys.conf" ACMEFRAG_USER_CONF="$CF/user.conf" "$@"; }
check "config_precedence : /etc sur défaut" eq "$(export_files cfgval DEFAULT_MIN_EXTENTS)" 3
check "config_precedence : fichier utilisateur sur /etc" eq "$(export_files cfgval DEFAULT_TOP_LIMIT)" 8
check "config_precedence : environnement sur fichiers" \
    eq "$(ACMEFRAG_INTEL_THRESHOLD_MO=300 export_files cfgval INTEL_THRESHOLD_MO)" 300
check "config_precedence : CLI sur environnement" \
    eq "$( ( ACMEFRAG_INTEL_THRESHOLD_MO=300 export_files config_load; CLI_SEUIL=400 apply_cli_overrides; echo "$INTEL_THRESHOLD_MO" ) 2>/dev/null )" 400
check "config_precedence : ancienne variable sans préfixe ignorée" \
    eq "$(INTEL_THRESHOLD_MO=999 cfgval INTEL_THRESHOLD_MO)" 4096
printf 'X=1\nDEFAULT_TOP_LIMIT=5\nligne sans egal\n\n# note\nQOS_NICE=2\n' > "$CF/unk.conf"
unk=$(config_load "$CF/unk.conf" 2>&1 >/dev/null)
check "config_unknown_key_warns : fichier et ligne cités" grep -q "unk.conf:1 : clé inconnue ignorée : X" <<< "$unk"
check "config_unknown_key_warns : ligne sans = signalée avec son numéro" grep -q "unk.conf:3 : ligne ignorée" <<< "$unk"
check "config_unknown_key_warns : les clés valides sont gardées" eq "$(cfgval QOS_NICE "$CF/unk.conf")" 2
printf 'SCAN_EXCLUDES=*.tmp *.part\n' > "$CF/list.conf"
check "config_list_on_one_line : 2 éléments" eq "$( (config_load "$CF/list.conf"; echo "${#SCAN_EXCLUDES[@]}") 2>/dev/null )" 2
touch "$CF/glob-a.tmp"
check "config_list_on_one_line : pas d'expansion de glob" \
    eq "$( (cd "$CF"; config_load "$CF/list.conf"; echo "${SCAN_EXCLUDES[0]}") 2>/dev/null )" '*.tmp'
printf 'DEFAULT_TARGET="a b"\r\nREPORT_DIR='"'"'/x y'"'"'\r\nQOS_NICE=4\r\n' > "$CF/crlf.conf"
check "config_crlf_and_quotes : guillemets doubles et CR" eq "$(cfgval DEFAULT_TARGET "$CF/crlf.conf")" "a b"
check "config_crlf_and_quotes : guillemets simples" eq "$(cfgval REPORT_DIR "$CF/crlf.conf")" "/x y"
check "config_crlf_and_quotes : valeur nue + CR" eq "$(cfgval QOS_NICE "$CF/crlf.conf")" 4
printf 'QOS_NICE=1\nQOS_NICE=9\n' > "$CF/dup.conf"
check "config_duplicate_last_wins" eq "$(cfgval QOS_NICE "$CF/dup.conf")" 9
check "config_flag_replaces_files : --config ignore /etc et utilisateur" \
    eq "$(export_files cfgval DEFAULT_MIN_EXTENTS "$CF/dup.conf")" 2
check "config_flag_replaces_files : fichier absent -> code 2" \
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; (config_load '$CF/absent.conf') >/dev/null 2>&1; [[ \$? -eq 2 ]]"
printf 'QOS_ENABLE=no\nALLOW_ROOT_FS=Yes\nAUTO_STOP_ON_ALERT=0\nMONITOR_ENABLE=1\n' > "$CF/bool.conf"
check "booléens yes/no/1/0 normalisés" eq "$(for k in QOS_ENABLE ALLOW_ROOT_FS AUTO_STOP_ON_ALERT MONITOR_ENABLE; do cfgval $k "$CF/bool.conf"; done)" "falsetruefalsetrue"
printf 'x=1\nQOS_ENABLE=maybe\n' > "$CF/badbool.conf"
check "booléen invalide -> code 2, clé et fichier:ligne cités" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; out=\$(config_load '$CF/badbool.conf' 2>&1); rc=\$?; [[ \$rc -eq 2 ]] && grep -q 'badbool.conf:2 : QOS_ENABLE' <<< \"\$out\""
check "environnement : booléen invalide -> code 2" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; ACMEFRAG_QOS_ENABLE=oui; (config_load) >/dev/null 2>&1; [[ \$? -eq 2 ]]"
check "XDG_CONFIG_HOME désigne le fichier utilisateur" \
    eq "$(ACMEFRAG_USER_CONF='' XDG_CONFIG_HOME=/xdg config_user_file)" /xdg/acmefrag/acmefrag.conf
check "kv_parse_line : indépendant de la liste blanche" bash -c "source '$ROOT/lib/config.sh'; kv_parse_line '  ZZZ = \"v w\"  ' && [[ \$KV_KEY == ZZZ && \$KV_VALUE == 'v w' ]]"
check "kv_parse_line : commentaire et ligne vide ignorés (1)" bash -c "source '$ROOT/lib/config.sh'; kv_parse_line '# a=b'; r1=\$?; kv_parse_line '   '; [[ \$r1 -eq 1 && \$? -eq 1 ]]"
check "kv_parse_line : ligne sans = mal formée (2)" bash -c "source '$ROOT/lib/config.sh'; kv_parse_line 'abc'; [[ \$? -eq 2 ]]"
echo "configuration : root, commentaires, avertissements uniques"
printf 'ALLOW_ROOT_FS=true\n' > "$CF/ru.conf"; printf 'QOS_NICE=5\n' > "$CF/re.conf"
rootsrc() { printf "source '%s/AcmeFrag.sh'; load_modules; set +e; is_root() { return 0; }; root_may_use() { [[ \$1 != *%s ]]; } " "$ROOT" "$1"; }
check "root : fichier utilisateur non fiable ignoré avec avertissement, sans code 8" bash -c "$(rootsrc ru.conf); out=\$(ACMEFRAG_SYSTEM_CONF=/nonexistent ACMEFRAG_USER_CONF='$CF/ru.conf' config_load 2>&1); rc=\$?; [[ \$rc -eq 0 && \$out == *'ru.conf ignoré'* ]]"
check "root : fichier utilisateur non fiable : valeur non appliquée" bash -c "$(rootsrc ru.conf); ACMEFRAG_SYSTEM_CONF=/nonexistent ACMEFRAG_USER_CONF='$CF/ru.conf' config_load 2>/dev/null; [[ \$ALLOW_ROOT_FS == false ]]"
check "root : fichier utilisateur fiable lu" bash -c "$(rootsrc zzz); ACMEFRAG_SYSTEM_CONF=/nonexistent ACMEFRAG_USER_CONF='$CF/ru.conf' config_load 2>/dev/null; [[ \$ALLOW_ROOT_FS == true ]]"
check "root : /etc non fiable -> code 8" bash -c "$(rootsrc re.conf); (ACMEFRAG_SYSTEM_CONF='$CF/re.conf' ACMEFRAG_USER_CONF=/nonexistent config_load) >/dev/null 2>&1; [[ \$? -eq 8 ]]"
check "root : --config non fiable -> code 8" bash -c "$(rootsrc re.conf); (config_load '$CF/re.conf') >/dev/null 2>&1; [[ \$? -eq 8 ]]"
mkdir -p "$CF/bin"; printf '#!/usr/bin/env bash\necho "sudo:x:1000:1000::/home/faux:/bin/sh"\n' > "$CF/bin/getent"; chmod +x "$CF/bin/getent"
check "SUDO_USER : le fichier utilisateur est celui de son dossier personnel (getent)" bash -c "$(rootsrc zzz); unset ACMEFRAG_USER_CONF; PATH='$CF/bin':\$PATH SUDO_USER=sudo XDG_CONFIG_HOME=/ignore; [[ \$(config_user_file) == /home/faux/.config/acmefrag/acmefrag.conf ]]"
printf 'DEFAULT_TARGET=/a # b\n' > "$CF/hash.conf"
check "« # » après une valeur fait partie de la valeur" eq "$(cfgval DEFAULT_TARGET "$CF/hash.conf")" "/a # b"
mkdir -p "$CF/sudo"; printf '#!/usr/bin/env bash\nexit 0\n' > "$CF/sudo/sudo"; chmod +x "$CF/sudo/sudo"
printf 'INCONNUE=1\n' > "$CF/warn.conf"
w=$(PATH="$CF/sudo:$PATH" ACMEFRAG_USER_CONF="$CF/warn.conf" "$ROOT/AcmeFrag.sh" /x --auto --dry-run </dev/null 2>&1)
check "avertissement absent avant la relance par sudo (affiché une fois, par le processus root)" eq "$(grep -c 'clé inconnue' <<< "$w")" 0
check "CONFIG_QUIET hérité de l'environnement : n'étouffe pas les avertissements" eq "$(CONFIG_QUIET=1 ACMEFRAG_USER_CONF="$CF/warn.conf" "$ROOT/AcmeFrag.sh" --print-config 2>&1 >/dev/null | grep -c 'clé inconnue')" 1
printf 'DEFAULT_TARGE=/srv/data\n' > "$CF/typo.conf"
typo=$(PATH="$CF/sudo:$PATH" ACMEFRAG_USER_CONF="$CF/typo.conf" "$ROOT/AcmeFrag.sh" --auto --dry-run </dev/null 2>&1); typo_rc=$?
check "sortie avant la relance : l'avertissement qui l'explique est affiché" eq "$(grep -c 'clé inconnue ignorée : DEFAULT_TARGE' <<< "$typo")" 1
check "sortie avant la relance : code 2 conservé" eq "$typo_rc" 2
check "CONFIG_QUIET : muet" eq "$(CONFIG_QUIET=1 config_load "$CF/warn.conf" 2>&1 >/dev/null)" ""
check "hors relance : avertissement affiché une fois" eq "$(config_load "$CF/warn.conf" 2>&1 >/dev/null | grep -c 'clé inconnue')" 1
pcv=$(ACMEFRAG_DEFAULT_TARGET=$'a\e[2Jb' "$ROOT/AcmeFrag.sh" --print-config 2>&1)
check "--print-config : octets de contrôle neutralisés" not grep -q $'\e' <<< "$pcv"
check "--print-config : valeur neutralisée lisible" grep -qx 'DEFAULT_TARGET=a?\[2Jb  # env' <<< "$pcv"
echo "--print-config"
printf 'DEFAULT_TARGET=/srv/data\nQOS_NICE=5\n' > "$CF/pc-user.conf"
pc=$(ACMEFRAG_USER_CONF="$CF/pc-user.conf" ACMEFRAG_SYSTEM_CONF="$CF/sys.conf" ACMEFRAG_QOS_IO_CLASS=2 "$ROOT/AcmeFrag.sh" --print-config -s 7 2>&1); pc_rc=$?
check "print_config_origin : code 0" eq "$pc_rc" 0
check "print_config_origin : fichier utilisateur" grep -qx 'DEFAULT_TARGET=/srv/data  # user' <<< "$pc"
check "print_config_origin : /etc" grep -qx 'DEFAULT_MIN_EXTENTS=3  # /etc' <<< "$pc"
check "print_config_origin : défaut" grep -qx 'MIN_FILE_AGE_MIN=60  # default' <<< "$pc"
check "print_config_origin : env" grep -qx 'QOS_IO_CLASS=2  # env' <<< "$pc"
check "print_config_origin : cli" grep -qx 'INTEL_THRESHOLD_MO=7  # cli' <<< "$pc"
check "print_config_origin : liste sur une ligne" grep -qx 'SCAN_EXCLUDES=\*.tmp \*.part \*.parts \*.crdownload \*~  # default' <<< "$pc"
check "print_config_origin : --config" bash -c "'$ROOT/AcmeFrag.sh' --print-config --config '$CF/dup.conf' 2>&1 | grep -qx 'QOS_NICE=9  # --config'"
check "--print-config : --config absent -> code 2" bash -c "'$ROOT/AcmeFrag.sh' --print-config --config '$CF/absent.conf' >/dev/null 2>&1; [[ \$? -eq 2 ]]"
check "--config sans argument -> code 2" bash -c "'$ROOT/AcmeFrag.sh' --config >/dev/null 2>&1; [[ \$? -eq 2 ]]"
echo "ancien local.conf"
printf 'DEFAULT_TARGET=/ne/doit/pas/etre/lu\n' > "$ROOT/local.conf"
lc=$("$ROOT/AcmeFrag.sh" --print-config 2>&1)
rm -f "$ROOT/local.conf"
check "local.conf : avertissement d'une ligne avec le nouveau chemin" eq "$(grep -c 'local.conf n.est plus lu' <<< "$lc")" 1
check "local.conf : jamais lu" grep -qx 'DEFAULT_TARGET=  # default' <<< "$lc"
echo "ancien fichier système 4.x"
printf 'DEFAULT_TARGET=/ne/doit/pas/etre/lu\n' > "$CF/old-etc.conf"
oe=$(ACMEFRAG_LEGACY_SYSTEM_CONF="$CF/old-etc.conf" ACMEFRAG_SYSTEM_CONF="$CF/new-etc.conf" "$ROOT/AcmeFrag.sh" --print-config 2>&1)
check "ancien /etc/acmefrag.conf : avertissement qui nomme l'ancien et le nouveau chemin" eq "$(grep -c "old-etc.conf n.est plus lu.*new-etc.conf" <<< "$oe")" 1
check "ancien /etc/acmefrag.conf : jamais lu" grep -qx 'DEFAULT_TARGET=  # default' <<< "$oe"
oe=$(ACMEFRAG_LEGACY_SYSTEM_CONF="$CF/absent-old.conf" "$ROOT/AcmeFrag.sh" --print-config 2>&1)
check "ancien /etc/acmefrag.conf absent : aucun avertissement" eq "$(grep -c "n.est plus lu" <<< "$oe")" 0
echo "variables d'environnement sans préfixe de 4.x"
ue=$(INTEL_THRESHOLD_MO=999 FORCE_SSD=true "$ROOT/AcmeFrag.sh" --print-config 2>&1)
check "env 4.x : réglage sans préfixe avertit et cite ACMEFRAG_<CLE>" grep -q "INTEL_THRESHOLD_MO.*ACMEFRAG_INTEL_THRESHOLD_MO" <<< "$ue"
check "env 4.x : option d'exécution renvoie à l'option" grep -q "FORCE_SSD.*--force-ssd" <<< "$ue"
check "env 4.x : un seul avertissement pour toutes les variables" eq "$(grep -c "ACMEFRAG_INTEL_THRESHOLD_MO" <<< "$ue")" 1
check "env 4.x : valeur jamais lue" grep -qx 'INTEL_THRESHOLD_MO=4096  # default' <<< "$ue"
check "env 4.x : avertissement visible malgré -q" bash -c "INTEL_THRESHOLD_MO=999 '$ROOT/AcmeFrag.sh' --print-config -q 2>&1 >/dev/null | grep -q ACMEFRAG_INTEL_THRESHOLD_MO"
ue=$(HOME=/h TMPDIR=/t LANG=C "$ROOT/AcmeFrag.sh" --print-config 2>&1)
check "env 4.x : variables système (LANG, HOME, TMPDIR) : aucun avertissement" eq "$(grep -c "ACMEFRAG_" <<< "$ue")" 0
ue=$(ACMEFRAG_INTEL_THRESHOLD_MO=999 "$ROOT/AcmeFrag.sh" --print-config 2>&1)
check "env 4.x : variable préfixée : aucun avertissement" eq "$(grep -c "n.est plus lue" <<< "$ue")" 0
DRY_RUN=true "$ROOT/AcmeFrag.sh" --print-config >"$CF/dr.out" 2>"$CF/dr.err"; dr_rc=$?
check "DRY_RUN=true dans l'environnement : refus code 2" eq "$dr_rc" 2
check "DRY_RUN=true : message qui renvoie à --dry-run" grep -q -- '--dry-run' "$CF/dr.err"
check "DRY_RUN=true : rien n'est lancé (pas de sortie)" test ! -s "$CF/dr.out"
DRY_RUN=TRUE "$ROOT/AcmeFrag.sh" --print-config >/dev/null 2>&1; dr_rc=$?
check "DRY_RUN=TRUE (casse ignorée comme en 4.x) : refus code 2" eq "$dr_rc" 2
DRY_RUN=false "$ROOT/AcmeFrag.sh" --print-config >/dev/null 2>&1; dr_rc=$?
check "DRY_RUN=false : pas de refus" eq "$dr_rc" 0
DRY_RUN='' "$ROOT/AcmeFrag.sh" --print-config >/dev/null 2>&1; dr_rc=$?
check "DRY_RUN vide : pas de refus" eq "$dr_rc" 0
echo "DRY_RUN : valeurs fausses de la 5.0 (false, no, 0), casse ignorée"
for dv in false no 0 FALSE No; do
    DRY_RUN=$dv "$ROOT/AcmeFrag.sh" --print-config >"$CF/dr.out" 2>"$CF/dr.err"; dr_rc=$?
    check "DRY_RUN=$dv dans l'environnement : pas de refus, avertissement seul" eq "$dr_rc/$(grep -c 'DRY_RUN -> --dry-run' "$CF/dr.err")" "0/1"
done
for dv in true yes 1 maybe; do
    DRY_RUN=$dv "$ROOT/AcmeFrag.sh" --print-config >/dev/null 2>&1; dr_rc=$?
    check "DRY_RUN=$dv dans l'environnement : refus code 2" eq "$dr_rc" 2
done
echo "DRY_RUN dans les fichiers de configuration (une simulation demandée ne devient jamais une vraie passe)"
legacy_rc() {   # contenu de l'ancien fichier système 4.x (printf) ; code de sortie, stderr dans $CF/lg.err
    # shellcheck disable=SC2059  # le contenu est le format (\n voulus)
    printf "$1" > "$CF/legacy-dry.conf"
    ACMEFRAG_LEGACY_SYSTEM_CONF="$CF/legacy-dry.conf" "$ROOT/AcmeFrag.sh" --print-config >"$CF/lg.out" 2>"$CF/lg.err"; return $?
}
legacy_rc 'DRY_RUN=true\n'; lg_rc=$?
check "ancien /etc/acmefrag.conf avec DRY_RUN=true : refus code 2" eq "$lg_rc" 2
check "ancien /etc/acmefrag.conf : le message nomme le fichier et renvoie à --dry-run" eq "$(grep -c "legacy-dry.conf.*--dry-run" "$CF/lg.err")" 1
check "ancien /etc/acmefrag.conf : rien n'est lancé" test ! -s "$CF/lg.out"
# shellcheck disable=SC2016  # contenus littéraux de fichiers 4.x
for form in 'export DRY_RUN=true' 'DRY_RUN="true"' "DRY_RUN='yes'" '  DRY_RUN=1   # simulation' 'DRY_RUN=true;' 'DRY_RUN=$(echo x)' 'DRY_RUN=false\nDRY_RUN=true' 'DRY_RUN=TRUE' \
    ': "${DRY_RUN:=true}"' ': "${DRY_RUN:=false}"' 'export FOO=1 DRY_RUN=true' 'declare -x DRY_RUN=true' 'readonly DRY_RUN=true' \
    'DRY_RUN=false; DRY_RUN=true' 'DRY_RUN=true DRY_RUN=false' 'DRY_RUN=false;' 'FOO=$DRY_RUN'; do
    legacy_rc "$form\n"; lg_rc=$?
    check "ancien fichier 4.x [$form] : refus code 2" eq "$lg_rc" 2
done
legacy_rc 'A=1\nexport FOO=1 DRY_RUN=true\n'
check "ancien fichier 4.x : le refus nomme le fichier et le numéro de ligne" eq "$(grep -c 'legacy-dry.conf:2 ' "$CF/lg.err")" 1
for form in 'DRY_RUN=false' 'DRY_RUN="false"' 'export DRY_RUN=no' 'DRY_RUN=0' 'DRY_RUN=' 'DRY_RUN=true\nDRY_RUN=false' '# DRY_RUN=true' 'X_DRY_RUN=true'; do
    legacy_rc "$form\n"; lg_rc=$?
    check "ancien fichier 4.x [$form] : pas de refus, avertissement ordinaire" eq "$lg_rc/$(grep -c 'legacy-dry.conf n.est plus lu' "$CF/lg.err")" "0/1"
done
printf 'DRY_RUN=true\n' > "$ROOT/local.conf"
"$ROOT/AcmeFrag.sh" --print-config >"$CF/lg.out" 2>"$CF/lg.err"; lg_rc=$?
rm -f "$ROOT/local.conf"
check "ancien local.conf avec DRY_RUN=true : refus code 2, fichier nommé" eq "$lg_rc/$(grep -c 'local.conf.*--dry-run' "$CF/lg.err")" "2/1"
printf 'DRY_RUN=false\n' > "$ROOT/local.conf"
"$ROOT/AcmeFrag.sh" --print-config >"$CF/lg.out" 2>"$CF/lg.err"; lg_rc=$?
rm -f "$ROOT/local.conf"
check "ancien local.conf avec DRY_RUN=false : pas de refus" eq "$lg_rc" 0
printf 'DRY_RUN=true\n' > "$CF/new-dry.conf"
"$ROOT/AcmeFrag.sh" --print-config --config "$CF/new-dry.conf" >"$CF/lg.out" 2>"$CF/lg.err"; lg_rc=$?
check "clé DRY_RUN=true dans un fichier 5.0 : refus code 2" eq "$lg_rc" 2
check "clé DRY_RUN dans un fichier 5.0 : message avec fichier:ligne et -n/--dry-run" eq "$(grep -c "new-dry.conf:1.*--dry-run" "$CF/lg.err")" 1
check "clé DRY_RUN dans un fichier 5.0 : pas présentée comme une clé inconnue" eq "$(grep -c 'clé inconnue' "$CF/lg.err")" 0
printf 'DRY_RUN=false\n' > "$CF/new-dry.conf"
"$ROOT/AcmeFrag.sh" --print-config --config "$CF/new-dry.conf" >"$CF/lg.out" 2>"$CF/lg.err"; lg_rc=$?
check "clé DRY_RUN=false dans un fichier 5.0 : pas de refus" eq "$lg_rc" 0
printf 'DRY_RUN=true\n' > "$CF/new-dry.conf"
"$ROOT/AcmeFrag.sh" --lang en --print-config --config "$CF/new-dry.conf" >/dev/null 2>"$CF/lg.err"; lg_rc=$?
check "clé DRY_RUN dans un fichier 5.0 : message en anglais" eq "$lg_rc/$(grep -c 'no longer a setting.*--dry-run' "$CF/lg.err")" "2/1"
# shellcheck disable=SC2016  # contenus littéraux de fichiers
for form in 'export DRY_RUN=true' ': "${DRY_RUN:=true}"' 'export FOO=1 DRY_RUN=true' 'declare -x DRY_RUN=true' 'readonly DRY_RUN=true' 'DRY_RUN=false; DRY_RUN=true' 'FOO=1 DRY_RUN=true'; do
    printf 'A=1\n%s\n' "$form" > "$CF/new-dry.conf"
    "$ROOT/AcmeFrag.sh" --print-config --config "$CF/new-dry.conf" >"$CF/lg.out" 2>"$CF/lg.err"; lg_rc=$?
    check "fichier 5.0 [$form] : refus code 2, fichier:ligne, rien lancé" eq "$lg_rc/$(grep -c 'new-dry.conf:2.*--dry-run' "$CF/lg.err")/$(wc -c < "$CF/lg.out")" "2/1/0"
done
for form in 'DRY_RUN=false' 'DRY_RUN="no"' '# export DRY_RUN=true' 'X_DRY_RUN=true' 'DRY_RUN_X=true'; do
    printf '%s\n' "$form" > "$CF/new-dry.conf"
    "$ROOT/AcmeFrag.sh" --print-config --config "$CF/new-dry.conf" >/dev/null 2>&1; lg_rc=$?
    check "fichier 5.0 [$form] : pas de refus" eq "$lg_rc" 0
done
echo "listes en syntaxe de tableau bash de 4.x"
for form in "SCAN_EXCLUDES=('*.tmp' '*.part')" 'SCAN_EXCLUDES=(*.tmp *.part)' "SCAN_EXCLUDES='*.tmp' '*.part'" 'SCAN_EXCLUDES=*.tmp "*.part"' "LINK_DIRS=('a' 'b')"; do
    printf '%s\n' "$form" > "$CF/arr.conf"
    "$ROOT/AcmeFrag.sh" --print-config --config "$CF/arr.conf" >"$CF/lg.out" 2>"$CF/lg.err"; lg_rc=$?
    check "liste [$form] : refus code 2, message sur le format 5.0" eq "$lg_rc/$(grep -c 'arr.conf:1.*séparés par des espaces' "$CF/lg.err")" "2/1"
done
ACMEFRAG_SCAN_EXCLUDES="('*.tmp')" "$ROOT/AcmeFrag.sh" --print-config >/dev/null 2>"$CF/lg.err"; lg_rc=$?
check "liste en tableau bash dans ACMEFRAG_SCAN_EXCLUDES : refus code 2" eq "$lg_rc" 2
for form in 'SCAN_EXCLUDES=(*.tmp' "SCAN_EXCLUDES=*.tmp '*.part'" 'LINK_DIRS=/x "/y"'; do
    printf '%s\n' "$form" > "$CF/arr.conf"
    "$ROOT/AcmeFrag.sh" --print-config --config "$CF/arr.conf" >/dev/null 2>&1; lg_rc=$?
    check "liste [$form] : refus code 2" eq "$lg_rc" 2
done
echo "apostrophe dans un chemin (l'atelier) : acceptée"
printf "LINK_DIRS=/srv/data/l'atelier /srv/data/b\nSCAN_EXCLUDES=*l'a*\n" > "$CF/arr.conf"
lg_out=$("$ROOT/AcmeFrag.sh" --print-config --config "$CF/arr.conf" 2>"$CF/lg.err"); lg_rc=$?
check "apostrophe au milieu d'un élément : acceptée" eq "$lg_rc/$(grep -c "^LINK_DIRS=/srv/data/l'atelier /srv/data/b  # --config" <<< "$lg_out")/$(grep -c "^SCAN_EXCLUDES=\*l'a\*  # --config" <<< "$lg_out")" "0/1/1"
echo "noms légitimes qui finissent par une apostrophe ou une parenthèse : acceptés"
printf "LINK_DIRS=/srv/data/Chris' /srv/Films(VO)\nSCAN_EXCLUDES=*.tmp *(1)\n" > "$CF/arr.conf"
lg_out=$("$ROOT/AcmeFrag.sh" --print-config --config "$CF/arr.conf" 2>"$CF/lg.err"); lg_rc=$?
check "éléments finissant par ' ou ) : acceptés" eq "$lg_rc/$(grep -c "^LINK_DIRS=/srv/data/Chris' /srv/Films(VO)  # --config" <<< "$lg_out")/$(grep -c '^SCAN_EXCLUDES=\*.tmp \*(1)  # --config' <<< "$lg_out")" "0/1/1"
echo "mot DRY_RUN dans la valeur d'une clé 5.0 : accepté ; affectation en plus sur la ligne : refusée"
for form in 'LINK_DIRS=/srv/DRY_RUN' 'REPORT_DIR=/x/DRY_RUN-tests' 'SCAN_EXCLUDES=*.tmp *.DRY_RUN'; do
    printf '%s\n' "$form" > "$CF/new-dry.conf"
    "$ROOT/AcmeFrag.sh" --print-config --config "$CF/new-dry.conf" >/dev/null 2>&1; lg_rc=$?
    check "fichier 5.0 [$form] : pas de refus" eq "$lg_rc" 0
done
# shellcheck disable=SC2016  # contenus littéraux de fichiers
for form in 'REPORT_DIR=/x; DRY_RUN=true' 'LINK_DIRS=/srv DRY_RUN=true' 'REPORT_DIR=/x; : "${DRY_RUN:=true}"' 'REPORT_DIR=/x; DRY_RUN+=true'; do
    printf 'A=1\n%s\n' "$form" > "$CF/new-dry.conf"
    "$ROOT/AcmeFrag.sh" --print-config --config "$CF/new-dry.conf" >"$CF/lg.out" 2>"$CF/lg.err"; lg_rc=$?
    check "fichier 5.0 [$form] : refus code 2, fichier:ligne, rien lancé" eq "$lg_rc/$(grep -c 'new-dry.conf:2.*--dry-run' "$CF/lg.err")/$(wc -c < "$CF/lg.out")" "2/1/0"
done
echo "ACMEFRAG_DRY_RUN, ACMEFRAG_FORCE_SSD, ACMEFRAG_FORCE_HEALTH : jamais lues, jamais en silence"
for dv in true yes 1 maybe; do
    ACMEFRAG_DRY_RUN=$dv "$ROOT/AcmeFrag.sh" --print-config >"$CF/dr.out" 2>"$CF/dr.err"; dr_rc=$?
    check "ACMEFRAG_DRY_RUN=$dv : refus code 2, nom cité, rien lancé" eq "$dr_rc/$(grep -c 'ACMEFRAG_DRY_RUN.*--dry-run' "$CF/dr.err")/$(wc -c < "$CF/dr.out")" "2/1/0"
done
for dv in false no 0 FALSE; do
    ACMEFRAG_DRY_RUN=$dv "$ROOT/AcmeFrag.sh" --print-config >"$CF/dr.out" 2>"$CF/dr.err"; dr_rc=$?
    check "ACMEFRAG_DRY_RUN=$dv : pas de refus, un avertissement" eq "$dr_rc/$(grep -c 'ACMEFRAG_DRY_RUN -> --dry-run' "$CF/dr.err")" "0/1"
done
ACMEFRAG_FORCE_SSD=true ACMEFRAG_FORCE_HEALTH=true "$ROOT/AcmeFrag.sh" --print-config >"$CF/dr.out" 2>"$CF/dr.err"; dr_rc=$?
check "ACMEFRAG_FORCE_SSD et ACMEFRAG_FORCE_HEALTH : un seul avertissement, les deux options citées" eq "$dr_rc/$(grep -c '^! ' "$CF/dr.err")/$(grep -c 'ACMEFRAG_FORCE_SSD -> --force-ssd.*ACMEFRAG_FORCE_HEALTH -> --force-health' "$CF/dr.err")" "0/1/1"
ACMEFRAG_FORCE_SSD=true "$ROOT/AcmeFrag.sh" --lang en --print-config >/dev/null 2>"$CF/dr.err"
check "ACMEFRAG_FORCE_SSD : message en anglais" eq "$(grep -c 'not read.*ACMEFRAG_FORCE_SSD -> --force-ssd' "$CF/dr.err")" 1
printf 'SCAN_EXCLUDES="*.tmp *.part"\n' > "$CF/arr.conf"
lg_out=$("$ROOT/AcmeFrag.sh" --print-config --config "$CF/arr.conf" 2>&1)
check "liste entre guillemets englobants : acceptée (une seule paire retirée)" grep -qx 'SCAN_EXCLUDES=\*.tmp \*.part  # --config' <<< "$lg_out"
check "aucun source ni eval sur la configuration" bash -c "! grep -nE '^[^#]*(\beval\b|\bsource\b)' '$ROOT/lib/config.sh'"

echo "parse_args"
parse_args /mnt/X -s 0 --dry-run --auto -t 3
check "cible"   eq "$CLI_TARGET" /mnt/X
check "seuil 0" eq "$CLI_SEUIL" 0
check "top 3"   eq "$CLI_TOP" 3
check "mode"    eq "$CLI_MODE" auto
check "option inconnue -> code 2" bash -c "'$ROOT/AcmeFrag.sh' --nope >/dev/null 2>&1; [[ \$? -eq 2 ]]"
check "-s sans entier -> code 2"  bash -c "'$ROOT/AcmeFrag.sh' -s abc >/dev/null 2>&1; [[ \$? -eq 2 ]]"
check "deux cibles -> code 2"     bash -c "'$ROOT/AcmeFrag.sh' /a /b >/dev/null 2>&1; [[ \$? -eq 2 ]]"
check "auto sans cible ni DEFAULT_TARGET -> code 2" bash -c "DEFAULT_TARGET= '$ROOT/AcmeFrag.sh' --auto --dry-run --no-qos </dev/null >/dev/null 2>&1; [[ \$? -eq 2 ]]"
check "config par défaut sans chemin personnel" bash -c "! grep -q '^: \"\${DEFAULT_TARGET:=/' '$ROOT/config.sh'"
check "--help -> code 0"          bash -c "'$ROOT/AcmeFrag.sh' --help >/dev/null"
check "--help -> aide affichée"   bash -c "'$ROOT/AcmeFrag.sh' --help | grep -q ACMEFRAG"
CLI_MODE=""
check "hors terminal -> mode auto" eq "$(resolve_mode < /dev/null)" auto

echo "divers"
check "human_size" eq "$(human_size $((2621440 * 1024)))" "2.5G"
mapfile -d '' -t ex < <(_find_exclude_args)
check "exclusions find" eq "${ex[0]} ${ex[1]} ${ex[2]}" "! -name *.tmp"
MONITOR_DIR=$(mktemp -d)
printf 'bad_sectors=3\nbad_drift=1\ndisk_temp=41\nsystem_temp=55\nalerts=none\n' > "$MONITOR_DIR/status"
check "ligne monitor" eq "$(monitor_status_line)" "surveillance : bad_sectors=3 bad_drift=+1 disk_temp=41°C system_temp=55°C alerts=none"
check "pas d'arrêt sans fichier stop" not monitor_should_stop
echo "BAD" > "$MONITOR_DIR/stop"
check "arrêt demandé" monitor_should_stop
rm -rf "$MONITOR_DIR"; MONITOR_DIR=""
SMART_BAD_SECTOR_THRESHOLD=50 SMART_BAD_SECTOR_DRIFT_THRESHOLD=5 DISK_TEMP_THRESHOLD_C=60 SYSTEM_TEMP_THRESHOLD_C=85
check "surveillance : valeurs saines -> aucune alerte" eq "$(_monitor_alerts 10 10 40 50)" ""
check "surveillance : secteurs au seuil -> alerte" eq "$(_monitor_alerts 50 48 40 50)" "BAD_SECTORS:50"
check "surveillance : seuil 0 = critère désactivé (secteurs > 0, aucune alerte)" eq "$(SMART_BAD_SECTOR_THRESHOLD=0 _monitor_alerts 10 10 40 50)" ""
check "surveillance : seuil 0 : la dérive alerte toujours" eq "$(SMART_BAD_SECTOR_THRESHOLD=0 _monitor_alerts 15 10 40 50)" "BAD_DRIFT:+5"
check "surveillance : dérive au seuil -> alerte" eq "$(_monitor_alerts 15 10 40 50)" "BAD_DRIFT:+5"
check "surveillance : température disque au seuil -> alerte" eq "$(_monitor_alerts 10 10 60 50)" "DISK_TEMP:60C"
check "surveillance : température système au seuil -> alerte" eq "$(_monitor_alerts 10 10 40 85)" "SYS_TEMP:85C"
check "surveillance : valeurs absentes (NA) -> aucune alerte" eq "$(_monitor_alerts NA NA NA NA)" ""
check "surveillance : alertes cumulées" eq "$(_monitor_alerts 60 50 61 90)" "BAD_SECTORS:60 BAD_DRIFT:+10 DISK_TEMP:61C SYS_TEMP:90C"
ROT=$(mktemp -d "$ROOT/rot.XXXXXX")
touch -d '40 days ago' "$ROT/fragmentation_2026-01-01.csv" "$ROT/acmefrag_2026-01-01.log" "$ROT/autre.txt"
touch "$ROT/fragmentation_recent.csv"
REPORT_DIR="$ROT" REPORT_MAX_AGE_DAYS=30 clean_old_reports >/dev/null
check "rotation : vieux rapports supprimés, anciens journaux par jour et le reste gardés" eq "$(find "$ROT" -type f -printf '%f\n' | sort | tr '\n' ' ')" "acmefrag_2026-01-01.log autre.txt fragmentation_recent.csv "
rm -rf "$ROT"

echo "santé du disque (SMART)"
FIX="$ROOT/tests/fixtures/smartctl_ata.txt"
FAKE_BIN="$ROOT/.faux-bin"; mkdir -p "$FAKE_BIN"   # sous $ROOT : nettoyé par le trap
# Faux smartctl : FAKE_SMART_OUT (sortie), FAKE_SMART_RC (code), FAKE_SMART_SAT=1 (boîtier externe
# (passerelle SATA) qui exige -d sat), FAKE_SMART_STANDBY=1 (disque en veille) ; appels notés dans FAKE_SMART_LOG
cat > "$FAKE_BIN/smartctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_SMART_LOG:-/dev/null}"
if [[ -n "${FAKE_SMART_SAT:-}" && " $* " != *" -d sat "* ]]; then
    echo "/dev/x: Unknown external bridge [0x0000:0x0001 (0x100)]"; exit 1
fi
if [[ -n "${FAKE_SMART_STANDBY:-}" && " $* " == *" -n standby "* ]]; then
    echo "Device is in STANDBY mode, exit(2)"; exit 2
fi
cat "$FAKE_SMART_OUT"; exit "${FAKE_SMART_RC:-0}"
EOF
chmod +x "$FAKE_BIN/smartctl"
PATH_SANS_FAUX="$PATH"
export PATH="$FAKE_BIN:$PATH" FAKE_SMART_LOG="$FAKE_BIN/appels"
# shellcheck disable=SC2317,SC2329  # appelée indirectement par le code testé
disk_device() { echo /dev/fake; }     # pas de vrai disque dans les tests
HIST="$STATE_DIR/health/TEST123.tsv"
# Sortie dérivée de la fixture : smart_out 's/motif/remplacement/' ...
smart_out() {
    local f="$FAKE_BIN/sortie" e; cp "$FIX" "$f"
    for e in "$@"; do sed -i -E "$e" "$f"; done
    export FAKE_SMART_OUT="$f"
}
reset_smart() { rm -rf "$STATE_DIR/health"; : > "$FAKE_SMART_LOG"; unset FAKE_SMART_SAT FAKE_SMART_STANDBY FAKE_SMART_RC; smart_out; }
mesure() { HC_OUT=$(run_health_check /mnt/X 2>&1); HC_RC=$?; }

reset_smart
rec=$(_health_parse < "$FIX")
check "parse : série, bilan, 1 5 9 187 188 194 196 197 198 199, erreurs ATA" \
    eq "$rec" $'TEST123\tPASSED\t0\t40\t12345\tNA\tNA\t40\t7\t0\t0\t3\t4'
check "parse : bilan FAILED (point d'exclamation retiré)" \
    eq "$(sed 's/result: PASSED/result: FAILED!/' "$FIX" | _health_parse | cut -f2)" FAILED
check "parse : heures au format 12345h+12m" \
    eq "$(sed -E 's/12345$/12345h+12m+03.000s/' "$FIX" | _health_parse | cut -f5)" 12345
check "parse : température par l'attribut 190 à défaut du 194" \
    eq "$(sed -E 's/^194 Temperature_Celsius /190 Airflow_Temperature_Cel /' "$FIX" | _health_parse | cut -f8)" 40
check "parse : série hostile assainie (tabulation, échappement)" \
    eq "$(sed $'s/TEST123/AB\\tFAILED\\x1b[31m/' "$FIX" | _health_parse | cut -f1-2)" $'AB_FAILED__31m\tPASSED'
check "parse : « No Errors Logged » -> 0 erreur ATA" \
    eq "$(sed -E 's/^ATA Error Count.*/No Errors Logged/' "$FIX" | _health_parse | cut -f13)" 0

check "surveillance : secteurs réalloués et température" eq "$(_smart_read /dev/fake "")" "40 40"
smart_out 's/^(194 Temperature_Celsius.*)$/190 Airflow_Temperature_Cel 0x0022 059 045 045 Old_age Always - 41\n\1/'
check "surveillance : attribut 194 prioritaire sur 190 (comme --sante)" eq "$(_smart_read /dev/fake "")" "40 40"
check "surveillance : valeur brute non numérique ignorée" eq "$(sed -E 's/(Reallocated_Sector_Ct .*)40$/\1x/' "$FIX" | _health_parse | cut -f4)" NA
check "parse : température NVMe (« Temperature: 45 Celsius »)" \
    eq "$(printf 'Serial Number: N1\nSMART overall-health self-assessment test result: PASSED\nTemperature:                        45 Celsius\n' | _health_parse | cut -f8)" 45
reset_smart
mesure
check "1re mesure PASSED -> code 0" eq "$HC_RC" 0
check "historique créé (en-tête + 1 mesure)" eq "$(wc -l < "$HIST")" 2
check "ligne de bilan pour un orchestrateur" grep -q "BILAN SANTÉ : " <<< "$HC_OUT"
mesure
check "mesure identique -> code 0" eq "$HC_RC" 0
check "historique : 2 mesures" eq "$(wc -l < "$HIST")" 3

smart_out 's/(Reallocated_Sector_Ct .*)40$/\148/'; mesure
check "hausse des réalloués -> code 12" eq "$HC_RC" 12
check "évolution affichée 40 → 48" grep -q "40 → 48" <<< "$HC_OUT"
mesure
check "réalloués stables ensuite -> code 0" eq "$HC_RC" 0

for a in 196:7 197:0 198:0; do
    reset_smart; mesure
    smart_out "s/^(${a%%:*} .* )${a#*:}\$/\\1$(( ${a#*:} + 1 ))/"; mesure
    check "hausse de l'attribut ${a%%:*} -> code 12" eq "$HC_RC" 12
done
reset_smart; mesure; smart_out 's/^ATA Error Count: 4/ATA Error Count: 6/'; mesure
check "hausse des erreurs ATA -> code 12" eq "$HC_RC" 12
check "erreurs ATA 4 → 6" grep -q "4 → 6" <<< "$HC_OUT"
reset_smart; mesure; smart_out 's/(UDMA_CRC_Error_Count .*)3$/\14/'; mesure
check "hausse du CRC (199) -> code 12" eq "$HC_RC" 12
check "CRC : piste câble/boîtier" grep -qi "câble" <<< "$HC_OUT"
reset_smart; mesure; smart_out 's/(Raw_Read_Error_Rate .*)0$/\1999/'; mesure
check "attribut 1 suivi sans alerte -> code 0" eq "$HC_RC" 0

reset_smart; smart_out 's/- +40 \(Min/-       56 (Min/'; mesure
check "température 56 °C > 55 -> code 12" eq "$HC_RC" 12
SMART_TEMP_ALERT_C=60; mesure
check "seuil de température configurable (60)" eq "$HC_RC" 0
SMART_TEMP_ALERT_C=55

reset_smart; smart_out 's/result: PASSED/result: FAILED!/'; FAKE_SMART_RC=8 mesure
check "bilan FAILED, 1re fois -> code 12" eq "$HC_RC" 12
FAKE_SMART_RC=8 mesure
check "bilan FAILED déjà connu -> code 0" eq "$HC_RC" 0
check "FAILED connu rappelé au journal" grep -q "connu" <<< "$HC_OUT"
smart_out 's/result: PASSED/result: FAILED!/' 's/(Reallocated_Sector_Ct .*)40$/\141/'
FAKE_SMART_RC=8 mesure
check "FAILED connu + hausse des réalloués -> code 12" eq "$HC_RC" 12

reset_smart; export FAKE_SMART_SAT=1; mesure
check "boîtier externe (passerelle SATA) non reconnu : repli -d sat -> code 0" eq "$HC_RC" 0
check "boîtier externe (passerelle SATA) : -d sat utilisé" grep -q -- "-d sat" "$FAKE_SMART_LOG"
check "smart_args (surveillance) : -d sat détecté" eq "$(smart_args /dev/fake)" "-d sat"
reset_smart; smart_out; FAKE_SMART_RC=2 mesure
check "boîtier externe (passerelle SATA) illisible (sat compris) -> code 13" eq "$HC_RC" 13

reset_smart; export FAKE_SMART_STANDBY=1; mesure
check "disque en veille -> code 13 (mesure reportée)" eq "$HC_RC" 13
check "disque en veille : jamais réveillé" not grep -qv -- "-n standby" "$FAKE_SMART_LOG"
check "veille : pas d'historique" not test -e "$HIST"

reset_smart
PATH="$PATH_SANS_FAUX" mesure
check "smartctl absent -> code 13" eq "$HC_RC" 13

reset_smart; mesure; mesure; FAKE_SMART_SAT=1 mesure
check "lecture seule : aucun auto-test SMART lancé" not grep -qE -- '(^| )(-t|--test|-X|--abort|-s|--smart|-o|-S)( |=|$)' "$FAKE_SMART_LOG"

reset_smart; smart_out 's#TEST123#../../x y#'; mesure
check "n° de série assaini : fichier dans health/" test -f "$STATE_DIR/health/.._.._x_y.tsv"
reset_smart; mkdir -p "$STATE_DIR/health"; ln -s "$REPORT_DIR/cible" "$HIST"; mesure
check "historique en lien symbolique refusé -> code 13" eq "$HC_RC" 13
check "lien symbolique : cible non écrite" not test -e "$REPORT_DIR/cible"
reset_smart; AILLEURS="$ROOT/.ailleurs"; mkdir -p "$AILLEURS"; ln -s "$AILLEURS" "$STATE_DIR/health"; mesure
check "dossier health/ en lien symbolique refusé -> code 13" eq "$HC_RC" 13
check "dossier health/ en lien : rien écrit ailleurs" eq "$(ls -A "$AILLEURS")" ""
rm -rf "$AILLEURS" "$STATE_DIR/health"
# --- I2 : le numéro de série n'est jamais sur la console par défaut ni dans le BILAN
mesure_v1() { HC_OUT=$(VERBOSITY=1 run_health_check /mnt/X 2>&1); HC_RC=$?; }
reset_smart; mkdir -p "$STATE_DIR/health"; ln -s "$REPORT_DIR/cible" "$HIST"; mesure_v1
check "I2 historique en lien : code 13" eq "$HC_RC" 13
check "I2 historique en lien : numéro de série absent de la sortie par défaut" not grep -q TEST123 <<< "$HC_OUT"
check "I2 historique en lien : le dossier de l'historique est cité" grep -q "$STATE_DIR/health/" <<< "$HC_OUT"
HC_V2=$(VERBOSITY=2 run_health_check /mnt/X 2>&1)
check "I2 historique en lien : chemin complet à partir de -v" grep -q "$HIST" <<< "$HC_V2"
reset_smart; mkdir -p "$STATE_DIR/health"; chmod 500 "$STATE_DIR/health"; mesure_v1
check "I2 dossier non inscriptible : code 13" eq "$HC_RC" 13
check "I2 dossier non inscriptible : numéro de série absent de la sortie par défaut" not grep -q TEST123 <<< "$HC_OUT"
check "I2 dossier non inscriptible : ligne BILAN présente, sans numéro de série" eq "$(grep 'BILAN SANTÉ' <<< "$HC_OUT" | grep -vc TEST123)" 1
chmod 700 "$STATE_DIR/health"
reset_smart; mkdir -p "$STATE_DIR/health"; chmod 500 "$STATE_DIR/health"; smart_out 's/result: PASSED/result: FAILED!/'; FAKE_SMART_RC=8 mesure_v1
check "I2 alerte + historique non écrit : code 12" eq "$HC_RC" 12
check "I2 alerte + historique non écrit : avertissement présent" grep -q "$STATE_DIR/health/" <<< "$HC_OUT"
check "I2 alerte + historique non écrit : numéro de série absent" not grep -q TEST123 <<< "$HC_OUT"
chmod 700 "$STATE_DIR/health"; reset_smart; rm -rf "$STATE_DIR/health"

reset_smart; smart_out '/^Serial Number:/d'; mesure
check "série illisible : mesure sans historique -> code 0" eq "$HC_RC" 0
check "série illisible : aucun historique partagé" not test -e "$STATE_DIR/health"
reset_smart; smart_out '/self-assessment/d' '/^ *[0-9]+ [A-Z]/d' '/^ATA Error Count/d'; mesure
check "ni bilan ni attribut (SMART désactivé) -> code 13" eq "$HC_RC" 13
check "ni bilan ni attribut : pas d'historique" not test -e "$HIST"

echo "garde-fou santé avant défragmentation"
garde() { CD_OUT=$(check_disk_health /mnt/X 2>&1); CD_RC=$?; }
reset_smart; mesure; garde
check "disque sain -> défragmentation autorisée" eq "$CD_RC" 0
check "garde-fou : historique non modifié" eq "$(wc -l < "$HIST")" 2
smart_out 's/result: PASSED/result: FAILED!/'; garde
check "bilan FAILED -> refus" eq "$CD_RC" 1
check "refus expliqué (--force-sante)" grep -q -- "--force-health" <<< "$CD_OUT"
FORCE_HEALTH=true garde
check "--force-sante -> autorisé" eq "$CD_RC" 0
DRY_RUN=true garde
check "dry-run -> avertissement seulement" eq "$CD_RC" 0
: > "$FAKE_SMART_LOG"; DRY_RUN=true garde
check "dry-run : SMART lu sans réveiller le disque (-n standby)" not grep -qv -- "-n standby" "$FAKE_SMART_LOG"
smart_out 's/(Reallocated_Sector_Ct .*)40$/\141/'; garde
check "réalloués en hausse depuis la dernière mesure -> refus" eq "$CD_RC" 1
smart_out 's/result: PASSED/result: HARDWARE IMPENDING FAILURE!/'; garde
check "bilan autre que PASSED (SAS) -> refus" eq "$CD_RC" 1
# Fenêtre du garde-fou : une hausse déjà enregistrée par --sante reste bloquante
historique() {  # historique "jours:réalloués"... (du plus ancien au plus récent)
    local e; { printf 'date\tbilan\t1\t5\t9\t187\t188\t194\t196\t197\t198\t199\tata\n'
    for e in "$@"; do printf '%s\tPASSED\t0\t%s\t12345\tNA\tNA\t40\t7\t0\t0\t3\t4\n' \
        "$(date -d "-${e%%:*} days" '+%Y-%m-%dT%H:%M:%S')" "${e#*:}"; done; } > "$HIST"
}
smart_out
historique 10:38 1:40; garde
check "hausse enregistrée hier par --sante, sur 30 jours -> refus" eq "$CD_RC" 1
historique 40:38 10:40; garde
check "hausse hors de la fenêtre de 30 jours -> autorisé" eq "$CD_RC" 0
historique 40:38; garde
check "aucune mesure dans la fenêtre : comparaison à la dernière -> refus" eq "$CD_RC" 1
historique 10:38 1:40
SMART_GUARD_DAYS=5 garde
check "fenêtre configurable (SMART_GUARD_DAYS=5) -> autorisé" eq "$CD_RC" 0
historique 1:40; smart_out 's/(Current_Pending_Sector .*)0$/\13/'; garde
check "secteurs en attente > 0 -> refus" eq "$CD_RC" 1
check "refus motivé par les secteurs en attente" grep -q "3 secteur(s) en attente" <<< "$CD_OUT"
# Disque mourant redevenu PASSED (attribut fautif remonté au-dessus du seuil) : cas réel
historique 1:40; printf '%s\tFAILED\t0\t40\t12345\tNA\tNA\t40\t7\t0\t0\t3\t4\n' "$(date -d '-60 days' '+%Y-%m-%dT%H:%M:%S')" \
    | sed -i '1r /dev/stdin' "$HIST"; smart_out; garde
check "FAILED déjà enregistré (même hors fenêtre), PASSED aujourd'hui -> refus" eq "$CD_RC" 1
check "refus motivé par le FAILED enregistré, avec sa date" grep -q "bilan SMART FAILED enregistré le $(date -d '-60 days' +%Y-%m-%d)" <<< "$CD_OUT"
check "FAILED enregistré : jamais présenté comme sain" not grep -q "sous les seuils" <<< "$CD_OUT"
# Réalloués au-delà du seuil absolu, sans hausse récente (152 stables)
historique 10:152 1:152; smart_out 's/(Reallocated_Sector_Ct .*)40$/\1152/'; garde
check "152 réalloués stables, seuil 50 -> refus" eq "$CD_RC" 1
check "refus motivé par le seuil des réalloués" grep -q "152 secteurs réalloués (seuil 50)" <<< "$CD_OUT"
SMART_BAD_SECTOR_THRESHOLD=153 garde
check "réalloués sous le seuil configuré -> autorisé" eq "$CD_RC" 0
SMART_BAD_SECTOR_THRESHOLD=152 garde
check "réalloués au seuil (comme la surveillance : >=) -> refus" eq "$CD_RC" 1
SMART_BAD_SECTOR_THRESHOLD=0 garde
check "seuil 0 : critère désactivé" eq "$CD_RC" 0
historique 1:40; smart_out; garde
check "disque sain : valeurs affichées, pas seulement un verdict" grep -q "bilan PASSED, réalloués 40, en attente 0, erreurs ATA 4" <<< "$CD_OUT"
PATH="$PATH_SANS_FAUX" garde
check "smartctl absent -> poursuite (avertissement)" eq "$CD_RC" 0
historique 1:1; cp "$HIST" "$STATE_DIR/health/NA.tsv"; smart_out '/^Serial Number:/d'; garde
check "série illisible : NA.tsv jamais pris pour référence" eq "$CD_RC" 0
# Menu interactif : sortir du dry-run rejoue le garde-fou
menu_d() { run_maintenance /mnt/X /dev/null <<< $'d\nq' >/dev/null 2>&1; echo "$DRY_RUN"; }
smart_out 's/result: PASSED/result: FAILED!/'
check "menu « d » sur disque FAILED : dry-run maintenu" eq "$(DRY_RUN=true; menu_d)" true
check "menu « d » sur disque FAILED avec --force-sante : dry-run désactivé" eq "$(DRY_RUN=true FORCE_HEALTH=true; menu_d)" false
smart_out; rm -f "$STATE_DIR/health/NA.tsv"; historique 1:40
check "menu « d » sur disque sain : dry-run désactivé" eq "$(DRY_RUN=true; menu_d)" false
unset -f disk_device
export PATH="$PATH_SANS_FAUX"; unset FAKE_SMART_LOG FAKE_SMART_OUT
rm -rf "$FAKE_BIN"

echo "options santé"
CLI_TARGET="" CLI_HEALTH="" CLI_FORCE_HEALTH=""
parse_args --sante /mnt/Y --force-sante
check "--sante" eq "$CLI_HEALTH" true
check "--force-sante" eq "$CLI_FORCE_HEALTH" true
check "--sante sans cible ni DEFAULT_TARGET -> code 2" bash -c "DEFAULT_TARGET= '$ROOT/AcmeFrag.sh' --sante </dev/null >/dev/null 2>&1; [[ \$? -eq 2 ]]"
check "SMART_GUARD_DAYS=3651 refusé" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; SMART_GUARD_DAYS=3651; ! validate_config 2>/dev/null"
check "SMART_GUARD_DAYS=3650 accepté" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; SMART_GUARD_DAYS=3650; validate_config"
check "SMART_GUARD_DAYS=0 refusé" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; SMART_GUARD_DAYS=0; ! validate_config 2>/dev/null"
check "SMART_GUARD_DAYS non numérique refusé" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; SMART_GUARD_DAYS=x; ! validate_config 2>/dev/null"
check "SMART_TEMP_ALERT_C non numérique refusé" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; SMART_TEMP_ALERT_C=x; ! validate_config 2>/dev/null"
rm -rf "$REPORT_DIR"

echo "garde-fous disque (montages et périphériques simulés)"
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh" 2>/dev/null   # restaure disk_device (readonly : erreurs ignorées)
# shellcheck disable=SC2317,SC2329  # fonctions appelées indirectement par le code testé
{
findmnt() {
    local champ="" chemin="" a
    while (( $# )); do case "$1" in -o|-no) champ="$2"; shift ;; -T) chemin="$2"; shift ;; esac; shift; done
    if [[ -z "$chemin" ]]; then                     # liste des montages XFS/EXT4
        printf '259:2 /\n259:2 /srv/lie\n8:1 /srv/data\n8:1 /mnt/mon\\x20disque\n'; return
    fi
    local src mm opts=rw,noatime
    case "$chemin" in
        /mnt/lie*)   src='/dev/sdx2[/srv/bind]' mm=259:2 ;;
        /srv/data-nv*) src=/dev/nvme9n1p1 mm=8:50 ;;
        /srv/data*)   src=/dev/sda1 mm=8:1 ;;
        /mnt/crypt*) src=/dev/mapper/crypt mm=254:0 ;;
        /mnt/ro*)    src=/dev/sda1 mm=8:1 opts=ro,noatime ;;
        /mnt/inc*)   src=/dev/sdz1 mm=8:99 ;;
        *)           src=/dev/sdx2 mm=259:2 ;;
    esac
    # findmnt -no MAJ:MIN complète par des espaces («   8:1  »), comme le vrai
    case "$champ" in SOURCE) echo "$src" ;; MAJ:MIN) printf "  %-6s\\n" "$mm" ;; OPTIONS) echo "$opts" ;; FSTYPE) echo ext4 ;; TARGET) echo "$chemin" ;; esac
}
lsblk() {
    case "${*: -1}" in
        /dev/sda1)         printf 'sda1 part\nsda disk\n' ;;
        /dev/mapper/crypt) printf 'crypt crypt\nsda1 part\nsda disk\n' ;;
        /dev/sdx2)    printf 'sdx2 part\nsdx disk\n' ;;
        /dev/sdz1)         printf 'sdz1 part\nsdz disk\n' ;;
        /dev/nvme9n1p1)    printf 'nvme9n1p1 part\nnvme9n1 disk\n' ;;
    esac
}
_disk_rotational() { case "$1" in sda) echo 1 ;; sdz) echo "" ;; nvme9n1) echo 1 ;; *) echo 0 ;; esac; }
}
# findmnt et lsblk passent par `timeout` (un programme, pas une fonction) : les faux deviennent des scripts
MNB="$ROOT/.faux-montages"; mkdir -p "$MNB"
for outil in findmnt lsblk; do
    { echo '#!/usr/bin/env bash'; declare -f "$outil"; echo "$outil \"\$@\""; } > "$MNB/$outil"; chmod +x "$MNB/$outil"
    unset -f "$outil"
done
PATH_AVANT_MONTAGES="$PATH"; export PATH="$MNB:$PATH"
check "bind mount du FS racine -> refusé" not check_not_root_fs /mnt/lie/data
check "disque monté -> pas le FS racine" check_not_root_fs /srv/data/data
check "disque d'une partition -> /dev/sda" eq "$(disk_device /srv/data/data)" /dev/sda
check "disque sous LUKS/LVM -> /dev/sda" eq "$(disk_device /mnt/crypt/x)" /dev/sda
check "disque d'un bind mount -> /dev/sdx" eq "$(disk_device /mnt/lie/x)" /dev/sdx
check "bind mount sur SSD -> ssd" eq "$(disk_kind /mnt/lie/x)" ssd
# nvme* : SSD d'après le nom, même si le noyau annonçait « rotatif » (faux sysfs à 1)
check "disque nvme* (préfixe du nom) -> ssd" eq "$(disk_kind /srv/data-nv/x)" ssd
check "LUKS/LVM sur HDD -> hdd" eq "$(disk_kind /mnt/crypt/x)" hdd
check "type de disque inconnu -> refusé" not check_ssd_warning /mnt/inc/x
check "type inconnu + --force-ssd -> autorisé" eval 'FORCE_SSD=true check_ssd_warning /mnt/inc/x'
check "SSD -> refusé" not check_ssd_warning /mnt/lie/x
check "HDD -> autorisé" check_ssd_warning /srv/data/x
check "montage en lecture seule -> refusé" not check_mounted_rw /mnt/ro/x
check "montage en lecture-écriture -> autorisé" check_mounted_rw /srv/data/x
mapfile -t DISQUES < <(detect_available_disks)
check "montages détectés : racine et ses bind mounts exclus, espaces décodés" eq "${DISQUES[*]}" "/srv/data /mnt/mon disque"
unset -f findmnt lsblk _disk_rotational
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh" 2>/dev/null   # restaure _disk_rotational

echo "défragmentation d'un fichier (outils simulés)"
DF="$ROOT/.defrag"; mkdir -p "$DF/cible" "$DF/bin" "$DF/ailleurs"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\n' "$DF/appels" > "$DF/bin/xfs_fsr"; chmod +x "$DF/bin/xfs_fsr"
printf 'x' > "$DF/cible/vieux.bin"; touch -d '2 days ago' "$DF/cible/vieux.bin"
printf 'x' > "$DF/cible/recent.bin"
printf 'x' > "$DF/ailleurs/autre.bin"; touch -d '2 days ago' "$DF/ailleurs/autre.bin"
ln -s "$DF/ailleurs/autre.bin" "$DF/cible/lien.bin"; touch -h -d '2 days ago' "$DF/cible/lien.bin"
defrag() {  # defrag CHEMIN : lance defrag_file, note la sortie et les appels à l'outil
    : > "$DF/appels"; STAT_SKIPPED=0 STAT_FAILED=0 STAT_SIMULATED=0 STAT_OK=0 STAT_ALREADY=0
    PATH="$DF/bin:$PATH" defrag_file "$1" 5 1 xfs "$DF/cible" > "$DF/sortie" 2>&1
}
MIN_FILE_AGE_MIN=60 DRY_RUN=false
defrag "$DF/cible/vieux.bin"
check "fichier ancien : outil lancé" eq "$(cat "$DF/appels")" "-v $DF/cible/vieux.bin"
defrag "$DF/cible/recent.bin"
check "fichier récent : outil jamais lancé" eq "$(cat "$DF/appels")" ""
check "fichier récent : compté ignoré" eq "$STAT_SKIPPED" 1
defrag "$DF/cible/absent.bin"
check "fichier disparu : outil jamais lancé" eq "$(cat "$DF/appels")" ""
defrag "$DF/cible/lien.bin"
check "lien symbolique : outil jamais lancé" eq "$(cat "$DF/appels")" ""
defrag "$DF/ailleurs/autre.bin"
check "fichier hors de la cible : outil jamais lancé" eq "$(cat "$DF/appels")" ""
mkdir -p "$DF/hors"; printf 'x' > "$DF/hors/secret.bin"; touch -d '2 days ago' "$DF/hors/secret.bin"
ln -s ../hors "$DF/cible/dossier"
defrag "$DF/cible/dossier/secret.bin"
check "dossier parent remplacé par un lien : outil jamais lancé" eq "$(cat "$DF/appels")" ""
defrag "$DF/cible/../ailleurs/autre.bin"
check "chemin en « .. » : outil jamais lancé" eq "$(cat "$DF/appels")" ""
DRY_RUN=true defrag "$DF/cible/vieux.bin"
check "dry-run : outil jamais lancé" eq "$(cat "$DF/appels")" ""
check "dry-run : compté simulé" eq "$STAT_SIMULATED" 1
# shellcheck disable=SC2317,SC2329  # appelée par defrag_file
fs_avail_bytes() { echo 0; }
defrag "$DF/cible/vieux.bin"
check "espace libre insuffisant : outil jamais lancé" eq "$(cat "$DF/appels")" ""
check "espace libre insuffisant : compté en échec" eq "$STAT_FAILED" 1
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh" 2>/dev/null   # restaure fs_avail_bytes
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\nprintf "\\033]0;EVIL\\007 erreur sur %%s\\n" "$1"; exit 1\n' > "$DF/bin/e4defrag"; chmod +x "$DF/bin/e4defrag"
PATH="$DF/bin:$PATH" defrag_file "$DF/cible/vieux.bin" 1 1 ext4 "$DF/cible" > "$DF/sortie" 2>&1
check "échec de l'outil : raison affichée sans séquence de terminal" not grep -q $'\e' "$DF/sortie"
# Scan : un nom à retour à la ligne ne doit pas faire entrer un chemin relatif au CSV
# shellcheck disable=SC2016  # $f est développé par le faux filefrag
printf '#!/usr/bin/env bash\nfor f; do printf "%%s: 5 extents found\\n" "$f"; done\n' > "$DF/bin/filefrag"; chmod +x "$DF/bin/filefrag"
mkdir -p "$DF/scan"; printf 'x' > "$DF/scan/a"$'\n'"hors.txt"; printf 'x' > "$DF/hors.txt"
( cd "$DF" && PATH="$DF/bin:$PATH" scan_filesystem "$DF/scan" "$DF/f.csv" >/dev/null 2>&1 )
check "scan : chemin hors de la cible écarté du CSV" not grep -q 'hors.txt' "$DF/f.csv"
# Scan : CSV attendu, et coût constant en processus (pas de stat ni numfmt par fichier)
rm -rf "$DF/scan"; mkdir -p "$DF/scan/sous dossier"
head -c 1536 /dev/zero > "$DF/scan/a.bin"; head -c 3000000 /dev/zero > "$DF/scan/sous dossier/b c.bin"
printf 'x' > "$DF/scan/petit"; printf 'x' > "$DF/scan/x.part"
for outil in stat numfmt; do
    printf '#!/usr/bin/env bash\necho >> %q\nexec /usr/bin/%s "$@"\n' "$DF/$outil.n" "$outil" > "$DF/bin/$outil"; chmod +x "$DF/bin/$outil"
done
: > "$DF/stat.n"; : > "$DF/numfmt.n"
PATH="$DF/bin:$PATH" scan_filesystem "$DF/scan" "$DF/g.csv" > "$DF/scan.out" 2>&1
check "scan : CSV trié (extents puis taille), tailles lisibles, exclusions" eq "$(cat "$DF/g.csv")" "$CSV_HEADER"$'\n'"3000000"$'\t'"5"$'\t'"2.9M"$'\t'"$DF/scan/sous dossier/b c.bin"$'\n'"1536"$'\t'"5"$'\t'"1.5K"$'\t'"$DF/scan/a.bin"$'\n'"1"$'\t'"5"$'\t'"1B"$'\t'"$DF/scan/petit"
check "scan : nombre de fichiers analysés" grep -q "3 fichier(s) fragmenté(s) sur 3 analysé(s)" "$DF/scan.out"
check "scan : au plus 2 appels à stat pour 3 fichiers (par lots)" test "$(wc -l < "$DF/stat.n")" -le 2
check "scan : aucun appel à numfmt" eq "$(wc -l < "$DF/numfmt.n")" 0
mkdir -p "$DF/a\\b"; printf 'x' > "$DF/a\\b/f.bin"
PATH="$DF/bin:$PATH" scan_filesystem "$DF/a\\b" "$DF/h.csv" > /dev/null 2>&1
check "scan : cible contenant « \\ » analysée" grep -q 'f.bin' "$DF/h.csv"
# Liens physiques : un inode = une mesure, un seul nom au CSV, espace
# compté une fois ; le dossier copie n'est pas exclu par motif : un lien
# devenu le seul nom restant est traité comme n'importe quel fichier.
rm -rf "$DF/scan"; mkdir -p "$DF/scan/copie/a"
head -c 4096 /dev/zero > "$DF/scan/exemple-01.bin"
ln "$DF/scan/exemple-01.bin" "$DF/scan/copie/a/exemple-01.bin"
ln "$DF/scan/exemple-01.bin" "$DF/scan/exemple-01 (bis).bin"
head -c 2048 /dev/zero > "$DF/scan/exemple-02.bin"; ln "$DF/scan/exemple-02.bin" "$DF/scan/copie/a/exemple-02.bin"
rm "$DF/scan/exemple-02.bin"
# Faux filefrag (5 extents partout) qui note les noms reçus
# shellcheck disable=SC2016  # $f est développé par le faux filefrag
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >> %q\nfor f; do printf "%%s: 5 extents found\\n" "$f"; done\n' "$DF/filefrag.args" > "$DF/bin/filefrag"
: > "$DF/filefrag.args"
INTEL_THRESHOLD_MO=0
PATH="$DF/bin:$PATH" scan_filesystem "$DF/scan" "$DF/l.csv" > "$DF/scan.out" 2>&1
check "liens : un nom par inode passé à filefrag (2 inodes, 4 noms)" eq "$(sort "$DF/filefrag.args" | uniq | wc -l)" 2
check "liens : chaque nom mesuré une seule fois" eq "$(sort "$DF/filefrag.args" | uniq -d | wc -l)" 0
check "liens : exemple-01.bin mesuré sous un seul nom" eq "$(grep -c 'exemple-01' "$DF/filefrag.args")" 1
check "liens : les 2 noms ignorés journalisés" eq "$(grep -c ' : déjà traité via ' "$DF/scan.out")" 2
check "liens : journalisés avec le nom mesuré (ordre de parcours libre)" \
    eq "$(sed -n 's/.* : déjà traité via //p' "$DF/scan.out" | sort -u)" "$(grep exemple-01 "$DF/filefrag.args")"
check "liens : 2 inodes analysés" grep -q "sur 2 analysé(s)" "$DF/scan.out"
check "liens : bilan multi-noms et liens ignorés" grep -q "Fichiers multi-noms : 1 (4.0K partagés) · liens ignorés : 2" "$DF/scan.out"
check "liens : compteur de session" eq "$SCAN_LINKS_SKIPPED" 2
check "liens : lien seul restant (copie) traité normalement" eq "$(grep -c 'copie/a/exemple-02.bin' "$DF/filefrag.args")" 1
check "liens : copie non exclu du scan" grep -q 'exemple-02.bin' "$DF/filefrag.args"
check "liens : une seule ligne CSV par inode" eq "$(csv_count "$DF/l.csv")" 2
check "liens : espace des fichiers fragmentés compté une fois par inode" \
    grep -q "Espace des fichiers fragmentés : 6.0K" <<< "$(display_eligibility_summary "$DF/l.csv")"
check "liens : résumé de session avec les noms ignorés" grep -q "Noms ignorés (inode)  : 2" <<< "$(display_session_summary)"
STAT_SIMULATED=0 DRY_RUN=true
touch -d '2 days ago' "$DF/scan/exemple-01.bin" "$DF/scan/copie/a/exemple-02.bin"
process_csv_rows 0 2 "$DF/l.csv" "$DF/scan" > /dev/null 2>&1
check "liens : une seule passe de défragmentation par inode" eq "$STAT_SIMULATED" 2
# Un nom à tabulation (non représentable au CSV) ne doit pas devenir le « premier nom » :
# le nom propre du même inode doit être mesuré et figurer au CSV
rm -rf "$DF/scan"; mkdir -p "$DF/scan/copie"
printf 'x' > "$DF/scan/a"$'\t'"b.bin"; ln "$DF/scan/a"$'\t'"b.bin" "$DF/scan/copie/exemple-03.bin"
: > "$DF/filefrag.args"
PATH="$DF/bin:$PATH" scan_filesystem "$DF/scan" "$DF/t.csv" > "$DF/scan.out" 2>&1
check "liens : nom à tabulation écarté, nom propre du même inode mesuré" eq "$(cat "$DF/filefrag.args")" "$DF/scan/copie/exemple-03.bin"
check "liens : nom propre au CSV" grep -q 'copie/exemple-03.bin' "$DF/t.csv"
check "liens : nom à tabulation jamais « premier nom »" not grep -q 'déjà traité via' "$DF/scan.out"
# Idem pour un nom à retour à la ligne
rm -rf "$DF/scan"; mkdir -p "$DF/scan/copie"
printf 'x' > "$DF/scan/a"$'\n'"b.bin"; ln "$DF/scan/a"$'\n'"b.bin" "$DF/scan/copie/exemple-03.bin"
: > "$DF/filefrag.args"
PATH="$DF/bin:$PATH" scan_filesystem "$DF/scan" "$DF/t.csv" > "$DF/scan.out" 2>&1
check "liens : nom à retour à la ligne écarté, nom propre mesuré" eq "$(cat "$DF/filefrag.args")" "$DF/scan/copie/exemple-03.bin"
check "liens : nom à retour à la ligne jamais « premier nom »" not grep -q 'déjà traité via' "$DF/scan.out"
# Journal des liens sans caractère de contrôle, C0 (ESC) comme C1 en UTF-8 (CSI 8 bits) :
# les deux noms sont hostiles, l'ordre de parcours de find importe peu
rm -rf "$DF/scan"; mkdir -p "$DF/scan"
printf 'x' > "$DF/scan/e"$'\e'"[31m.bin"; ln "$DF/scan/e"$'\e'"[31m.bin" "$DF/scan/c"$'\xc2\x9b'"1m.bin"
PATH="$DF/bin:$PATH" scan_filesystem "$DF/scan" "$DF/t.csv" > "$DF/scan.out" 2>&1
check "liens : nom ignoré journalisé" grep -q ' : déjà traité via ' "$DF/scan.out"
check "liens : journal sans ESC ni CSI 8 bits" not grep -q $'\e\|\xc2\x9b' <<< "$(grep 'déjà traité via' "$DF/scan.out")"
check "liens : caractères de contrôle remplacés par « ? »" grep -q 'e?\[31m.bin' "$DF/scan.out"
check "liens : C1 remplacé par « ? »" grep -q 'c?1m\.bin' "$DF/scan.out"
# Lien créé pendant le scan (lien créé en cours de scan) : nlink passe de 2 à 3 entre deux noms.
# L'inode ne doit pas être oublié trop tôt, ni son troisième nom re-mesuré.
: > "$DF/race.links"; : > "$DF/race.stats"
printf '1:5 2 10 /t/x\0001:5 3 10 /t/y\0001:5 3 10 /t/z\000' \
    | _dedupe_inodes "$DF/race.links" "$DF/race.stats" | tr '\0' '\n' > "$DF/race.out"
check "liens : nlink qui augmente pendant le scan -> un seul nom mesuré" eq "$(cat "$DF/race.out")" "/t/x"
check "liens : nlink qui augmente -> un seul inode multi-noms" eq "$(scan_stat multi "$DF/race.stats")" 1
# Lien ajouté après que les deux noms connus ont été vus : l'inode n'est pas oublié
: > "$DF/race.stats"
printf '1:5 2 10 /t/x\0001:5 2 10 /t/y\0001:5 3 10 /t/z\000' \
    | _dedupe_inodes "$DF/race.links" "$DF/race.stats" | tr '\0' '\n' > "$DF/race.out"
check "liens : lien ajouté après tous les noms connus -> pas de re-mesure" eq "$(cat "$DF/race.out")" "/t/x"
check "liens : lien ajouté après -> espace partagé compté une fois" eq "$(scan_stat shared "$DF/race.stats")" 10
# Dossiers de liens (LINK_DIRS) : un inode est mesuré sous un nom HORS de ces dossiers
echo "link directories"
check "default_excludes : liste par défaut exacte" eq "$( ( config_set_defaults; echo "${SCAN_EXCLUDES[*]}" ) )" '*.tmp *.part *.parts *.crdownload *~'
check "link_dirs : vide par défaut" eq "$( ( config_set_defaults; echo "${#LINK_DIRS[@]}" ) )" 0
: > "$DF/o.links"; : > "$DF/o.stats"
printf '1:5 2 10 /t/links/x/f\0001:5 2 10 /t/data/f\0001:6 2 10 /t/links/a\0001:6 2 10 /t/links/b\0001:7 1 3 /t/links/single\000' \
    | SCAN_LINK_DIRS=$'/t/links/\n' _dedupe_inodes "$DF/o.links" "$DF/o.stats" | tr '\0' '\n' > "$DF/o.out"
check "link_dirs_name_order : le nom de donnée est mesuré même rencontré après le lien" \
    eq "$(head -1 "$DF/o.out")" "/t/data/f"
check "only_link_name_left : seul nom restant -> mesuré (le premier), nom unique aussi" \
    eq "$(tr '\n' , < "$DF/o.out")" "/t/data/f,/t/links/single,/t/links/a,"
check "link_dirs : noms de liens ignorés journalisés avec le nom mesuré" \
    eq "$(sort "$DF/o.links" | tr '\n\t' ',>')" "/t/links/b>/t/links/a,/t/links/x/f>/t/data/f,"
check "link_dirs : statistiques (2 inodes multi-noms, 20 octets, 2 noms ignorés)" \
    eq "$(scan_stat multi "$DF/o.stats")/$(scan_stat shared "$DF/o.stats")/$(scan_stat links "$DF/o.stats")" "2/20/2"
: > "$DF/o.links"; : > "$DF/o.stats"
printf '1:5 2 10 /t/links/x/f\0001:5 2 10 /t/data/f\000' | SCAN_LINK_DIRS="" _dedupe_inodes "$DF/o.links" "$DF/o.stats" | tr '\0' '\n' > "$DF/o.out"
check "empty_link_dirs_keeps_4_1_2_behaviour : premier nom rencontré" eq "$(tr '\n' , < "$DF/o.out")" "/t/links/x/f,"
# Préparation : entrées absolues ou relatives à la cible, normalisées
mkdir -p "$DF/lk/data" "$DF/lk/l1/sub" "$DF/lk/l2" "$DF/lk/dehors" "$DF/lk/inside/deep"
LINK_DIRS=(l1 "$DF/lk/l2/" ./l1/sub/../sub "$DF/lk/absent" "../dehors" "$DF/lk/data/../../x" /etc)
_scan_link_dirs_prepare "$DF/lk" > "$DF/prep.out" 2>&1
check "link_dirs : entrées relatives et absolues normalisées, dédoublonnées de fait" \
    eq "$(tr '\n' , <<< "${SCAN_LINK_DIRS%$'\n'}")" "$DF/lk/l1/,$DF/lk/l2/,$DF/lk/l1/sub/,"
check "link_dirs : entrée hors de la cible (« .. », absolue) ignorée avec un avertissement chacune" \
    eq "$(grep -c 'hors de la cible' "$DF/prep.out")" 3
check "link_dirs : entrée inexistante ignorée sans avertissement" not grep -q 'absent' "$DF/prep.out"
LINK_DIRS=("$DF"); _scan_link_dirs_prepare "$DF/lk" > "$DF/prep.out" 2>&1
check "target_inside_link_dir : dossier de liens contenant la cible -> ignoré avec avertissement" \
    eq "${SCAN_LINK_DIRS:-vide}/$(grep -c 'hors de la cible' "$DF/prep.out")" "vide/1"
LINK_DIRS=("$DF/lk"); _scan_link_dirs_prepare "$DF/lk" > "$DF/prep.out" 2>&1
check "target_inside_link_dir : dossier de liens égal à la cible -> ignoré" eq "${SCAN_LINK_DIRS:-vide}" vide
LINK_DIRS=(); _scan_link_dirs_prepare "$DF/lk" > "$DF/prep.out" 2>&1
check "link_dirs vide : rien à préparer, aucun message" eq "${SCAN_LINK_DIRS:-vide}/$(wc -c < "$DF/prep.out")" "vide/0"
# Scan complet
for i in 1 2 3; do printf 'x%s' "$i" > "$DF/lk/data/f$i"; ln "$DF/lk/data/f$i" "$DF/lk/l1/sub/f$i"; done
printf 'y' > "$DF/lk/l2/single"
LINK_DIRS=(l1 l2); PATH="$DF/bin:$PATH" scan_filesystem "$DF/lk" "$DF/lk.csv" > "$DF/scan.out" 2>&1
check "link_dirs : scan complet, seuls les noms de donnée (+ le lien seul restant) au CSV" \
    eq "$(cut -f4 "$DF/lk.csv" | tail -n +2 | sed "s|$DF/lk/||" | sort | tr '\n' ,)" "data/f1,data/f2,data/f3,l2/single,"
LINK_DIRS=(); PATH="$DF/bin:$PATH" scan_filesystem "$DF/lk" "$DF/lk.csv" > "$DF/scan.out" 2>&1
check "link_dirs vide : scan complet, le CSV compte le même nombre d'inodes" eq "$(csv_count "$DF/lk.csv")" 4
check "link_dirs : ACMEFRAG_LINK_DIRS lu et montré par --print-config" \
    grep -qx 'LINK_DIRS=a b  # env' <<< "$(ACMEFRAG_LINK_DIRS='a b' "$ROOT/AcmeFrag.sh" --print-config 2>&1)"
check "link_dirs : vide par défaut dans --print-config" \
    grep -qx 'LINK_DIRS=  # default' <<< "$("$ROOT/AcmeFrag.sh" --print-config 2>&1)"
LINK_DIRS=(); SCAN_LINK_DIRS=""
INTEL_THRESHOLD_MO=4096
rm -rf "$DF"; MIN_FILE_AGE_MIN=60 DRY_RUN=false

echo "surveillance : arrêt d'un outil en cours"
SV="$ROOT/.surv"; mkdir -p "$SV/bin" "$SV/cible"
printf '#!/usr/bin/env bash\nexec sleep 20\n' > "$SV/bin/xfs_fsr"; chmod +x "$SV/bin/xfs_fsr"
printf 'x' > "$SV/cible/f.bin"; touch -d '2 days ago' "$SV/cible/f.bin"
MONITOR_DIR="$SV/mon"; mkdir -p "$MONITOR_DIR"; STOPPED_BY_MONITOR=false DRY_RUN=false
( sleep 1; echo "DISK_TEMP:61C" > "$SV/mon/stop" ) &
debut=$SECONDS
PATH="$SV/bin:$PATH" defrag_file "$SV/cible/f.bin" 5 1 xfs "$SV/cible" > "$SV/sortie" 2>&1
check "fichier en cours : arrêté par la surveillance en moins de 10 s" test $((SECONDS - debut)) -lt 10
check "fichier en cours : arrêt signalé" eq "$STOPPED_BY_MONITOR" true
check "fichier en cours : arrêt expliqué" grep -q "surveillance" "$SV/sortie"
rm -f "$SV/mon/stop"; STOPPED_BY_MONITOR=false
( sleep 1; echo "DISK_TEMP:61C" > "$SV/mon/stop" ) &
debut=$SECONDS
# shellcheck disable=SC2317,SC2329  # appelée par defrag_global_xfs
fs_source() { echo /dev/faux; }
PATH="$SV/bin:$PATH" defrag_global_xfs "$SV/cible" > "$SV/sortie" 2>&1
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh" 2>/dev/null   # restaure fs_source
check "xfs_fsr global : arrêté par la surveillance en moins de 10 s" test $((SECONDS - debut)) -lt 10
check "xfs_fsr global : arrêt signalé" eq "$STOPPED_BY_MONITOR" true
# Arrêt (SIGTERM d'un orchestrateur, Ctrl+C) : l'outil, lancé en arrière-plan, doit
# être arrêté aussi. SIGTERM ici : un job d'arrière-plan d'un script ignore SIGINT.
printf '#!/usr/bin/env bash\necho $$ > %q\nexec sleep 20\n' "$SV/pid" > "$SV/bin/xfs_fsr"
PATH="$SV/bin:$PATH" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; trap 'on_interrupt 130' INT; \
    trap 'on_interrupt 143' TERM; MONITOR_DIR=''; defrag_file '$SV/cible/f.bin' 5 1 xfs '$SV/cible'" > /dev/null 2>&1 &
acme=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -s "$SV/pid" ]] && break; sleep 0.5; done
kill -TERM "$acme"; wait "$acme"; rc_term=$?
check "SIGTERM : code 143" eq "$rc_term" 143
# L'outil reçoit SIGTERM juste avant la sortie du script : lui laisser l'instant de mourir
for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$(cat "$SV/pid")" 2>/dev/null || break; sleep 0.2; done
check "SIGTERM : outil en cours arrêté" not kill -0 "$(cat "$SV/pid")" 2>/dev/null
rm -rf "$SV"; MONITOR_DIR="" STOPPED_BY_MONITOR=false

echo "sécurité root (fichiers et dossiers)"
MOI=$(id -u) MON_GID=$(id -g)
SEC_TMP=$(mktemp -d /tmp/acmefrag-test.XXXXXX); chmod 755 "$SEC_TMP"; : > "$SEC_TMP/f"; chmod 644 "$SEC_TMP/f"
SEC="$ROOT/.securite"; mkdir -p "$SEC/sain" "$SEC/ouvert"; chmod 755 "$ROOT" "$SEC" "$SEC/sain"
: > "$SEC/sain/f.sh"; chmod 644 "$SEC/sain/f.sh"
check "chemin à soi, propriétaire autorisé -> sûr" path_trusted "$SEC/sain/f.sh" "$MOI" "$MON_GID"
check "chemin à soi, propriétaire non autorisé -> refusé" not path_trusted "$SEC/sain/f.sh" 0 "$MON_GID"
chmod 664 "$SEC/sain/f.sh"
check "inscriptible par un groupe non autorisé -> refusé" not path_trusted "$SEC/sain/f.sh" "$MOI" 0
check "inscriptible par le groupe de l'utilisateur sudo -> sûr" path_trusted "$SEC/sain/f.sh" "$MOI" "$MON_GID"
chmod 644 "$SEC/sain/f.sh"; chmod 777 "$SEC/ouvert"; : > "$SEC/ouvert/f.sh"
check "dossier parent inscriptible par tous -> refusé" not path_trusted "$SEC/ouvert/f.sh" "$MOI" "$MON_GID"
ln -s "$SEC/sain" "$SEC/lien"
check "lien symbolique sur le chemin -> refusé" not path_trusted "$SEC/lien/f.sh" "$MOI"
check "chemin relatif -> refusé" not path_trusted "sain/f.sh" "$MOI"
check "dossier « sticky » de root (/tmp) comme parent -> sûr" path_trusted "$SEC_TMP/f" "$MOI" "$MON_GID"
check "dossier « sticky » de root comme dossier final -> refusé" not path_trusted /tmp "$MOI" "$MON_GID"
SUDO_UID=$MOI SUDO_GID=$MON_GID
check "confiance : clone de l'utilisateur sudo -> lui et son groupe" eq "$(trusted_owner)" "$MOI $MON_GID"
mkdir -p "$SEC/getent"
# shellcheck disable=SC2016  # développé par le faux getent
printf '#!/usr/bin/env bash\ncase "$1" in group) echo "partage:x:$2:autre" ;; passwd) echo "moi:x:%s:$2::/:/bin/sh" ;; esac\n' "$MOI" > "$SEC/getent/getent"
chmod +x "$SEC/getent/getent"
check "confiance : groupe sudo partagé avec un autre compte -> groupe refusé" eq "$(PATH="$SEC/getent:$PATH" trusted_owner)" "$MOI 0"
# Groupe sans membre déclaré mais principal d'un autre compte (cas « users »)
# shellcheck disable=SC2016  # développé par le faux getent
printf '#!/usr/bin/env bash\ncase "$1" in group) echo "users:x:$2:" ;; passwd) printf "moi:x:%s:%s::/:/bin/sh\\nautre:x:%s:%s::/:/bin/sh\\n" ;; esac\n' \
    "$MOI" "$MON_GID" "$((MOI + 1))" "$MON_GID" > "$SEC/getent/getent"
check "confiance : groupe principal d'un autre compte (« users ») -> groupe refusé" eq "$(PATH="$SEC/getent:$PATH" trusted_owner)" "$MOI 0"
mkdir -p "$SEC/sansgetent"; for o in stat awk cut; do ln -s "$(command -v "$o")" "$SEC/sansgetent/$o"; done
check "confiance : getent absent -> groupe refusé (dans le doute)" eq "$(PATH="$SEC/sansgetent" trusted_owner)" "$MOI 0"
# shellcheck disable=SC2016  # développé par le faux getent
printf '#!/usr/bin/env bash\ncase "$1" in group) echo "g:x:$2:" ;; passwd) exit 2 ;; esac\n' > "$SEC/getent/getent"
check "confiance : énumération des comptes en échec -> groupe refusé" eq "$(PATH="$SEC/getent:$PATH" trusted_owner)" "$MOI 0"
SUDO_UID=$((MOI + 1))
check "confiance : AcmeFrag n'appartient pas à l'utilisateur sudo -> root seul" eq "$(trusted_owner)" "0 0"
unset SUDO_UID SUDO_GID
# Verrou : voir « verrou » plus bas (fichier du dossier d'exécution, lien refusé)
echo "PRÉCIEUX" > "$SEC/victime"; mkdir -p "$SEC/rep"
ln -s "$SEC/victime" "$SEC/rep/journal.log"
check "journal en lien symbolique -> code 8" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; (start_log '$SEC/rep/journal.log') >/dev/null 2>&1; [[ \$? -eq 8 ]]"
check "journal en lien symbolique -> cible intacte" eq "$(cat "$SEC/victime")" "PRÉCIEUX"
# Rapports rendus à l'utilisateur sudo : jamais `chown -R`, jamais un dossier qui n'est pas le sien
mkdir -p "$SEC/bin"; printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\n' "$SEC/chown.log" > "$SEC/bin/chown"; chmod +x "$SEC/bin/chown"
: > "$SEC/chown.log"
PATH="$SEC/bin:$PATH" SUDO_UID=$((MOI + 1)) bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; REPORT_DIR='$SEC/rep'; cleanup"
check "chown : dossier de rapports d'un autre compte que l'utilisateur sudo -> rien" eq "$(cat "$SEC/chown.log")" ""
PATH="$SEC/bin:$PATH" SUDO_UID=$MOI bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; REPORT_DIR='$SEC/rep'; cleanup"
check "chown : jamais récursif" not grep -q -- '-R' "$SEC/chown.log"
printf '#!/usr/bin/env bash\necho "$*" >> %q\n' "$SEC/find.log" > "$SEC/bin/find"; chmod +x "$SEC/bin/find"; : > "$SEC/find.log"
PATH="$SEC/bin:$PATH" SUDO_UID=$MOI bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; trusted_owner() { echo '0 0'; }; REPORT_DIR='$SEC/rep'; cleanup"
check "chown : utilisateur sudo hors confiance (installation root) -> rien" eq "$(cat "$SEC/find.log")" ""
rm -f "$SEC/bin/find"
printf '#!/usr/bin/env bash\necho "$*" >> %q\n' "$SEC/find.log" > "$SEC/bin/find"; chmod +x "$SEC/bin/find"; : > "$SEC/find.log"; mkdir -p "$SEC/etat"
PATH="$SEC/bin:$PATH" SUDO_UID=$MOI bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; STATE_DIR='$SEC/etat'; REPORT_DIR='$SEC/rep'; cleanup"
check "chown : dossier d'état (historique santé compris) rendu en plus des rapports" eq "$(grep -c -e "^$SEC/etat " -e "^$SEC/rep " "$SEC/find.log")" 2
rm -f "$SEC/bin/find"
check "REPORT_DIR avec barre finale normalisé" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; REPORT_DIR=/x/rapports/; validate_config && [[ \$REPORT_DIR == /x/rapports ]]"
check "dossier « sticky » de root comme ancêtre à compléter -> sûr" path_trusted /tmp 0 0 parent
# Scan interrompu : aucun fichier temporaire laissé à côté du CSV
mkdir -p "$SEC/scan" "$SEC/scanrep" "$SEC/bin2"
printf 'x' > "$SEC/scan/a"
# Ctrl+C : SIGINT à tout le groupe de processus (pipeline compris), comme au terminal
TEMOIN="$SEC/temoin"; : > "$TEMOIN"; mkdir -p "$SEC/tmp"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\nfor f; do printf "%%s: 5 extents found\\n" "$f"; done\nkill -INT -- "-$ACME_TEST_PID"; sleep 2\n' > "$SEC/bin2/filefrag"; chmod +x "$SEC/bin2/filefrag"
TMPDIR="$SEC/tmp" PATH="$SEC/bin2:$PATH" setsid bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; export ACME_TEST_PID=\$\$; trap cleanup EXIT; trap 'exit 130' INT; REPORT_DIR='$SEC/scanrep'; scan_filesystem '$SEC/scan' '$SEC/scanrep/fragmentation_x.csv'" >/dev/null 2>&1
check "scan interrompu : aucun temporaire laissé" eq "$(ls -A "$SEC/scanrep")" ""
check "scan interrompu : aucun temporaire laissé dans TMPDIR" \
    eq "$(ls -A "$SEC/tmp")" ""
rm -rf "$SEC" "$SEC_TMP"

echo "mineurs : affichage, entiers, codes, quota, configuration"
check "nom avec séquence de terminal : neutralisé à l'affichage" eq "$(printable $'exemple\e]0;EVIL\a\e[2J.bin')" "exemple?]0;EVIL??[2J.bin"
MN="$ROOT/.mineurs"; mkdir -p "$MN"
printf '%s\n' "$CSV_HEADER" $'5\t3\t5B\t/m/exemple\e[2J.bin' > "$MN/f.csv"
check "classement : aucune séquence de terminal" not grep -q $'\e' <<< "$(display_top "$MN/f.csv" 5)"
check "entier à zéro initial refusé (08)" not is_uint 08
check "zéro seul accepté" is_uint 0
check "-s 08 -> code 2" bash -c "'$ROOT/AcmeFrag.sh' /x -s 08 >/dev/null 2>&1; [[ \$? -eq 2 ]]"
check "erreur inattendue -> code 1" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; (on_error 12 2 'sort x') 2>/dev/null; [[ \$? -eq 1 ]]"
check "flock absent -> code 3 (dépendance, pas « déjà en cours »)" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; REPORT_DIR='$MN'; (PATH=/nonexistent; acquire_lock) 2>/dev/null; [[ \$? -eq 3 ]]"
# Quota -t : un fichier ignoré (récent) ne consomme pas la place d'un fichier traitable
mkdir -p "$MN/cible"; for f in r1 r2 vieux; do printf 'x' > "$MN/cible/$f.bin"; done
touch -d '2 days ago' "$MN/cible/vieux.bin"
printf '%s\n' "$CSV_HEADER" $'1\t9\t1B\t'"$MN/cible/r1.bin" $'1\t8\t1B\t'"$MN/cible/r2.bin" $'1\t7\t1B\t'"$MN/cible/vieux.bin" > "$MN/q.csv"
STAT_SIMULATED=0 STAT_SKIPPED=0 DRY_RUN=true MIN_FILE_AGE_MIN=60 MONITOR_DIR=""
process_csv_rows 1 2 "$MN/q.csv" "$MN/cible" > /dev/null 2>&1
check "quota -t 1 : fichiers récents ignorés sans consommer le quota" eq "$STAT_SIMULATED" 1
DRY_RUN=false
# /etc/acmefrag.conf illisible avant sudo (0600) : ne pas conclure « aucune cible »
mkdir -p "$MN/sudo"; printf '#!/usr/bin/env bash\necho appel >> %q\nexit 0\n' "$MN/sudo.log" > "$MN/sudo/sudo"; chmod +x "$MN/sudo/sudo"
: > "$MN/etc.conf"; chmod 000 "$MN/etc.conf"
PATH="$MN/sudo:$PATH" ACMEFRAG_SYSTEM_CONF="$MN/etc.conf" DEFAULT_TARGET="" "$ROOT/AcmeFrag.sh" --auto --dry-run </dev/null >/dev/null 2>&1
check "configuration système illisible avant sudo : relance par sudo" test -s "$MN/sudo.log"
check "surveillance inutile en simulation automatique" not eval 'DRY_RUN=true MONITOR_ENABLE=true monitor_wanted auto'
check "surveillance active en simulation interactive (dry-run désactivable)" eval 'DRY_RUN=true MONITOR_ENABLE=true monitor_wanted interactive'
check "surveillance active hors simulation" eval 'DRY_RUN=false MONITOR_ENABLE=true monitor_wanted auto'
check "surveillance désactivée par --no-monitor" not eval 'DRY_RUN=false MONITOR_ENABLE=false monitor_wanted auto'
check "locale : LC_ALL de l'appelant conservé (détection de la langue)" bash -c "LC_ALL=fr_FR.UTF-8; source '$ROOT/AcmeFrag.sh'; [[ \$LC_ALL == fr_FR.UTF-8 ]]"
check "locale : le tri du CSV est en LC_ALL=C quelle que soit la locale" grep -q 'LC_ALL=C sort' "$ROOT/lib/scan_functions.sh"
PATH="$PATH_AVANT_MONTAGES"
check "--sante : --dry-run ignoré, et dit" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; CLI_TARGET=/nulle-part CLI_DRY_RUN=true; out=\$(run_health_mode 2>&1); grep -q -- 'Ignoré avec --health (lecture seule) : --dry-run' <<< \"\$out\""
rm -rf "$MN"

echo "espace libre"
# Grand disque XFS : au-delà de 10^6 blocs, xfs_db écrit la moyenne en notation
# scientifique (5.37553e+06), à ne pas lire « 5 blocs ».
XDB="$ROOT/.faux-xfs-db"; mkdir -p "$XDB"     # xfs_db passe par `timeout` : un programme, pas une fonction
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$FAUX_XFS_DB"\n' > "$XDB/xfs_db"; chmod +x "$XDB/xfs_db"
# shellcheck disable=SC2317,SC2329  # bouchons appelés indirectement
free_avg_mo() (  # $1 = extents libres, $2 = blocs libres, $3 = moyenne affichée
    FAUX_XFS_DB=$(printf 'total free extents %s\ntotal free blocks %s\naverage free extent size %s' "$@"); export FAUX_XFS_DB
    PATH="$XDB:$PATH"
    fs_type() { echo xfs; }; fs_source() { echo /dev/null; }; stat() { echo 4096; }
    _avg_free_extent_mo /m
)
check "XFS : moyenne en notation scientifique" eq "$(free_avg_mo 413 2220092667 5.37553e+06)" 20998
check "XFS : moyenne décimale" eq "$(free_avg_mo 10 831376 83137.6)" 324
check "XFS : aucune zone libre -> indisponible" not free_avg_mo 0 0 -nan
check "XFS : sortie illisible -> indisponible" not free_avg_mo "" "" ""

echo "chemins d'état, journal, verrou"
ST="$ROOT/.etat"; mkdir -p "$ST/bin" "$ST/run" "$ST/sansgetent"
# Faux getent : le dossier personnel de « sudo » est sous $ST (jamais un vrai compte)
printf '#!/usr/bin/env bash\necho "sudo:x:1000:1000::%s/faux:/bin/sh"\n' "$ST" > "$ST/bin/getent"; chmod +x "$ST/bin/getent"
# Préambule : root simulé ; $1 = corps de root_may_use (testé sur $1 et $2)
stsrc() { printf "source '%s/AcmeFrag.sh'; load_modules; set +e; is_root() { return 0; }; root_may_use() { %s; }" "$ROOT" "$1"; }
sdir() { bash -c "$(stsrc 'return 0'); $1; state_dir" 2>/dev/null; }
check "state_dir_user : XDG_STATE_HOME" eq "$(XDG_STATE_HOME=/xdg bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; state_dir")" /xdg/acmefrag
check "state_dir_user : sans XDG, ~/.local/state" eq "$(env -u XDG_STATE_HOME HOME=/h bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; state_dir")" /h/.local/state/acmefrag
check "state_dir_user : XDG relatif ignoré" eq "$(XDG_STATE_HOME=rel HOME=/h bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; state_dir")" /h/.local/state/acmefrag
check "state_dir_sudo_user : dossier personnel de SUDO_USER (getent), XDG ignoré" \
    eq "$(sdir "PATH='$ST/bin':\$PATH SUDO_USER=sudo XDG_STATE_HOME=/ignore")" "$ST/faux/.local/state/acmefrag"
check "state_dir_root_cron : sans SUDO_USER ni XDG -> /var/log/acmefrag" \
    eq "$(env -u SUDO_USER -u XDG_STATE_HOME bash -c "$(stsrc 'return 0'); state_dir" 2>/dev/null)" /var/log/acmefrag
check "state_dir_root_cron : SUDO_USER=root -> /var/log/acmefrag" \
    eq "$(sdir "PATH='$ST/bin':\$PATH SUDO_USER=root XDG_STATE_HOME=/ignore")" /var/log/acmefrag
# Repli : jamais d'écriture de root chez un compte non fiable
check "state_dir_untrusted_home : ancêtre existant refusé -> /var/log/acmefrag" \
    eq "$(bash -c "$(stsrc "[[ \$1 != '$ST' ]]"); PATH='$ST/bin':\$PATH SUDO_USER=sudo; state_dir" 2>/dev/null)" /var/log/acmefrag
check "state_dir_untrusted_home : raison dans STATE_NOTE" \
    bash -c "$(stsrc "[[ \$1 != '$ST' ]]"); PATH='$ST/bin':\$PATH SUDO_USER=sudo; _state_resolve; [[ \$STATE_DIR == /var/log/acmefrag && \$STATE_NOTE == *'$ST/faux/.local/state/acmefrag'* ]]"
check "state_dir_untrusted_home : le plus proche ancêtre existant est contrôlé, comme parent à compléter" \
    eq "$(bash -c "$(stsrc 'echo "$*" >> '"$ST"'/appels; return 0'); PATH='$ST/bin':\$PATH SUDO_USER=sudo; state_dir >/dev/null; tail -n 1 '$ST/appels'")" "$ST parent"
mkdir -p "$ST/faux/.local/state/acmefrag"
check "state_dir_trusted_existing : dossier existant contrôlé tel quel" \
    eq "$(bash -c "$(stsrc "[[ \$1 != '$ST/faux/.local/state/acmefrag' ]]"); PATH='$ST/bin':\$PATH SUDO_USER=sudo; state_dir" 2>/dev/null)" /var/log/acmefrag
rm -rf "$ST/faux"
ln -sf "$(command -v cut)" "$ST/sansgetent/cut"
check "state_dir_untrusted_home : sans getent -> /var/log/acmefrag" \
    eq "$(bash -c "$(stsrc 'return 0'); PATH='$ST/sansgetent'; SUDO_USER=sudo; _state_resolve; echo \$STATE_DIR" 2>/dev/null)" /var/log/acmefrag
check "state_dir_override : ACMEFRAG_STATE_DIR (essais seulement)" \
    eq "$(ACMEFRAG_STATE_DIR=/etat/essai bash -c "$(stsrc 'return 0'); state_dir")" /etat/essai

echo "chemins : défauts, avertissements"
check "REPORT_DIR par défaut : <état>/reports" eq "$(XDG_STATE_HOME=/xdg bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; config_load; resolve_state_paths; echo \$REPORT_DIR" 2>/dev/null)" /xdg/acmefrag/reports
check "REPORT_DIR réglé : gardé" eq "$(XDG_STATE_HOME=/xdg ACMEFRAG_REPORT_DIR=/ailleurs bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; config_load; resolve_state_paths; echo \$REPORT_DIR" 2>/dev/null)" /ailleurs
check "validate_config : REPORT_DIR relatif toujours refusé" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; REPORT_DIR=rel; ! validate_config 2>/dev/null"
mkdir -p "$ROOT/reports"; touch "$ROOT/reports/ancien.csv"
check "ancien dossier reports du code : un avertissement, rien supprimé" \
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; out=\$(XDG_STATE_HOME=/xdg resolve_state_paths 2>&1); [[ \$out == *\"$ROOT/reports n'est plus utilisé\"* && \$(grep -c . <<< \"\$out\") -eq 1 && -f '$ROOT/reports/ancien.csv' ]]"
mkdir -p "$ROOT/reports/sante"; touch "$ROOT/reports/sante/serie.tsv"
hs=$(XDG_STATE_HOME=/xdg bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; resolve_state_paths" 2>&1)
check "ancien historique santé du défaut 4.x : avertissement qui le nomme et donne <état>/health" \
    bash -c "grep -q \"$ROOT/reports/sante n.est plus lu.*/xdg/acmefrag/health\" <<< \"\$1\" && [[ -f '$ROOT/reports/sante/serie.tsv' ]]" _ "$hs"
check "ancien historique santé du défaut 4.x : l'avertissement du dossier reports reste" eq "$(grep -c . <<< "$hs")" 2
hs=$(XDG_STATE_HOME=/xdg ACMEFRAG_REPORT_DIR="$ROOT/reports" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; config_load; resolve_state_paths" 2>&1)
check "historique santé : REPORT_DIR sur l'ancien défaut, un seul avertissement (pas de doublon)" eq "$(grep -c 'sante n.est plus lu' <<< "$hs")" 1
hs=$(XDG_STATE_HOME=/xdg ACMEFRAG_REPORT_DIR="$ROOT/reports/" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; config_load; resolve_state_paths" 2>&1)
check "REPORT_DIR avec barre finale : pas de faux avertissement « reports n'est plus utilisé »" eq "$(grep -c "reports n.est plus utilisé" <<< "$hs")" 0
check "REPORT_DIR avec barre finale : un seul avertissement d'historique santé (pas de //)" eq "$(grep -c 'sante n.est plus lu' <<< "$hs")/$(grep -c '//' <<< "$hs")" "1/0"
rm -rf "$ROOT/reports"
check "pas d'ancien dossier reports : aucun avertissement" eq "$(XDG_STATE_HOME=/xdg bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; resolve_state_paths" 2>&1)" ""
check "repli /var/log/acmefrag : aucun avertissement à la console (cas normal d'une installation root)" \
    bash -c "$(stsrc "[[ \$1 != '$ST' ]]"); PATH='$ST/bin':\$PATH SUDO_USER=sudo; out=\$(resolve_state_paths 2>&1); [[ -z \$out ]]"
check "repli /var/log/acmefrag : une ligne INFO au journal avec la raison, une seule fois" \
    bash -c "$(stsrc "[[ \$1 != '$ST' ]]"); PATH='$ST/bin':\$PATH SUDO_USER=sudo; resolve_state_paths; log_init '$ST/repli.log'; config_replay_log; config_replay_log; [[ \$(grep -c ' INFO .*/var/log/acmefrag' '$ST/repli.log') -eq 1 ]]"

echo "dossiers d'état : création, confiance"
check "dossiers créés en 0700 (état, rapports)" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; STATE_DIR='$ST/n/etat'; REPORT_DIR='$ST/n/etat/reports'; umask 022; require_state_dirs; [[ \$(stat -c %a '$ST/n/etat') == 700 && \$(stat -c %a '$ST/n/etat/reports') == 700 ]]"
check "dossier de rapports ailleurs : 0700 aussi" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; STATE_DIR='$ST/n/e2'; REPORT_DIR='$ST/n/ailleurs/rap'; umask 022; require_state_dirs; [[ \$(stat -c %a '$ST/n/ailleurs/rap') == 700 ]]"
check "dossier d'état : ancêtre non fiable refusé (code 8), rien créé" \
    bash -c "$(stsrc "[[ \$1 != '$ST/n' ]]"); STATE_DIR='$ST/n/neuf/etat'; REPORT_DIR='$ST/n/neuf/etat/reports'; (require_state_dirs) >/dev/null 2>&1; rc=\$?; [[ \$rc -eq 8 && ! -e '$ST/n/neuf' ]]"
check "dossier d'état : indéterminé -> erreur, pas d'écriture à la racine" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; STATE_DIR=''; REPORT_DIR=''; (require_state_dirs) >/dev/null 2>&1; [[ \$? -eq 1 ]]"
# Sous sudo, les dossiers neufs de l'utilisateur lui sont donnés (chaîne complète), sinon root les garderait
# shellcheck disable=SC2016  # développé par le faux install
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\nmkdir -m 0700 -- "${@: -1}"\n' "$ST/install.log" > "$ST/bin/install"; chmod +x "$ST/bin/install"; : > "$ST/install.log"
mkdir -p "$ST/home"
bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; PATH='$ST/bin':\$PATH SUDO_UID=$(id -u) SUDO_GID=$(id -g); STATE_DIR='$ST/home/.local/state/acmefrag'; REPORT_DIR=\$STATE_DIR/reports; require_state_dirs" >/dev/null 2>&1
check "sudo : chaque dossier neuf créé en 0700 au nom de l'utilisateur" \
    eq "$(grep -c -e "-d -m 0700 -o $(id -u) -g $(id -g) -- $ST/home/.local" "$ST/install.log")" 4
rm -rf "$ST/n" "$ST/bin/install"

echo "verrou"
check "lock_under_runtime_dir : XDG_RUNTIME_DIR" eq "$(XDG_RUNTIME_DIR="$ST/run" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; lock_path")" "$ST/run/acmefrag.lock"
check "lock : sans XDG, /run/user/<uid> (ou état si absent)" \
    bash -c "l=\$(env -u XDG_RUNTIME_DIR bash -c \"source '$ROOT/AcmeFrag.sh'; load_modules; STATE_DIR='$ST/etat'; lock_path\"); [[ \$l == /run/user/\$(id -u)/acmefrag.lock || \$l == '$ST/etat/acmefrag.lock' ]]"
check "lock root : /run/acmefrag.lock" eq "$(bash -c "$(stsrc 'return 0'); XDG_RUNTIME_DIR='$ST/run'; lock_path")" /run/acmefrag.lock
check "lock : dossier d'exécution absent -> dans le dossier d'état, jamais /tmp" \
    eq "$(XDG_RUNTIME_DIR="$ST/absent" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; STATE_DIR='$ST/etat'; lock_path")" "$ST/etat/acmefrag.lock"
check "lock : deuxième instance -> code 4, fichier 0600 créé dans le dossier d'exécution" \
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; export XDG_RUNTIME_DIR='$ST/run'; acquire_lock; (acquire_lock) >/dev/null 2>&1; rc=\$?; [[ \$rc -eq 4 && \$(stat -c %a '$ST/run/acmefrag.lock') == 600 ]]"
rm -f "$ST/run/acmefrag.lock"
echo "PRÉCIEUX" > "$ST/victime"; ln -s "$ST/victime" "$ST/run/acmefrag.lock"
check "lock : lien symbolique posé -> code 8, cible intacte" \
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; export XDG_RUNTIME_DIR='$ST/run'; (acquire_lock) >/dev/null 2>&1; rc=\$?; [[ \$rc -eq 8 && \$(cat '$ST/victime') == PRÉCIEUX ]]"
rm -f "$ST/run/acmefrag.lock"

echo "chemins : /var/log non fiable (groupe inscriptible), repli /var/lib"
check "state_dir_root_cron : /var/log non fiable -> /var/lib/acmefrag, sans avertissement" \
    bash -c "$(stsrc "[[ \$1 != /var/log ]]"); unset SUDO_USER; resolve_state_paths 2>'$ST/w.out'; [[ \$STATE_DIR == /var/lib/acmefrag && ! -s '$ST/w.out' ]]"
check "state_dir_root_cron : /var/log fiable -> /var/log/acmefrag" \
    bash -c "$(stsrc "[[ \$1 != /var/lib ]]"); unset SUDO_USER; _state_resolve; [[ \$STATE_DIR == /var/log/acmefrag && -z \$STATE_NOTE ]]"
check "repli sudo non fiable + /var/log non fiable -> /var/lib/acmefrag" \
    eq "$(bash -c "$(stsrc "[[ \$1 != /var/log && \$1 != '$ST' ]]"); PATH='$ST/bin':\$PATH SUDO_USER=sudo; state_dir" 2>/dev/null)" /var/lib/acmefrag
check "ni /var/log ni /var/lib fiables -> code 8, les deux dossiers cités" \
    bash -c "$(stsrc "[[ \$1 != /var/log && \$1 != /var/lib ]]"); unset SUDO_USER; out=\$( (resolve_state_paths) 2>&1); rc=\$?; [[ \$rc -eq 8 && \$out == *'/var/log '* && \$out == *'/var/lib '* ]]"

echo "chemins : ancien historique santé de REPORT_DIR"
mkdir -p "$ST/rd/sante"
check "REPORT_DIR/sante existant : une ligne d'avertissement (non repris, nouvel emplacement), rien supprimé" \
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; REPORT_DIR='$ST/rd'; out=\$(XDG_STATE_HOME=/xdg resolve_state_paths 2>&1); [[ \$(grep -c . <<< \"\$out\") -eq 1 && \$out == *'$ST/rd/sante'* && \$out == *'/xdg/acmefrag/health'* && -d '$ST/rd/sante' ]]"
rmdir "$ST/rd/sante"
check "pas de REPORT_DIR/sante : aucun avertissement" \
    eq "$(REPORT_DIR="$ST/rd" XDG_STATE_HOME=/xdg bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; REPORT_DIR='$ST/rd'; resolve_state_paths" 2>&1)" ""

echo "verrou : fichier spécial refusé"
mkfifo "$ST/run/acmefrag.lock"
check "lock : FIFO posée -> code 8 sans blocage" \
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; export XDG_RUNTIME_DIR='$ST/run'; (timeout 5 bash -c 'acquire_lock' 2>/dev/null; true); (acquire_lock) >/dev/null 2>&1 & p=\$!; sleep 1; if kill -0 \$p 2>/dev/null; then kill \$p; exit 1; fi; wait \$p; [[ \$? -eq 8 ]]"
rm -f "$ST/run/acmefrag.lock"

echo "rien n'est écrit dans le dossier du code"
# Lancement complet de main (--auto --dry-run) avec les étapes système bouchonnées
CODE="$ST/code"; mkdir -p "$CODE" "$ST/cible"
tar -C "$ROOT" --exclude=./.etat --exclude=./.cfg --exclude=./.faux-sudo -cf - . 2>/dev/null | tar -C "$CODE" -xf -
lister() { find "$CODE" -printf '%p %y %s %T@\n' | sort; }
AVANT=$(lister)
bash -c "source '$CODE/AcmeFrag.sh'; load_modules; set +e
    load_modules() { config_set_defaults; }   # déjà chargés : main ne les recharge pas (il écraserait les bouchons)
    ensure_root() { :; }; apply_qos() { :; }; run_security_checks() { return 0; }; monitor_wanted() { return 1; }
    scan_filesystem() { printf '%s\n' \"\$CSV_HEADER\" > \"\$2\"; }; display_free_space_status() { :; }
    export XDG_STATE_HOME='$ST/xdg' XDG_RUNTIME_DIR='$ST/run'
    main --auto --dry-run '$ST/cible'" > "$ST/main.out" 2>&1
sleep 0.3
check "nothing_written_in_code_dir : le lancement a eu lieu (journal dans l'état)" test -s "$ST/xdg/acmefrag/acmefrag.log"
check "nothing_written_in_code_dir : CSV dans <état>/reports" test -f "$ST/xdg/acmefrag/reports/fragmentation_$(date +%Y-%m-%d).csv"
check "nothing_written_in_code_dir : dossier d'état en 0700" eq "$(stat -c %a "$ST/xdg/acmefrag")" 700
check "nothing_written_in_code_dir : aucun fichier créé ni modifié dans le dossier du code" eq "$(lister)" "$AVANT"
check "nothing_written_in_code_dir : pas de dossier reports dans le code" not test -e "$CODE/reports"
check "verrou : dans le dossier d'exécution, pas dans le dossier d'état" test -f "$ST/run/acmefrag.lock"
rm -rf "$CODE"

echo "ligne de commande commune et codes de sortie"
# État de parse_args dans un processus à part (die y sort sans toucher aux tests)
cli_state() {
    bash -c 'source "$1"; shift; set +e +E; trap - ERR; parse_args "$@"
        printf "T=%s M=%s S=%s P=%s E=%s D=%s SSD=%s NM=%s NQ=%s H=%s FH=%s C=%s PC=%s V=%s NC=%s F=%s L=%s\n" \
            "$CLI_TARGET" "$CLI_MODE" "$CLI_SEUIL" "$CLI_TOP" "$CLI_MIN_EXT" "$CLI_DRY_RUN" "$CLI_FORCE_SSD" \
            "$CLI_NO_MONITOR" "$CLI_NO_QOS" "$CLI_HEALTH" "$CLI_FORCE_HEALTH" "$CLI_CONFIG" "$CLI_PRINT_CONFIG" \
            "$VERBOSITY" "$CLI_NO_COLOR" "$OUTPUT_FORMAT" "$UI_LANG"' _ "$ROOT/AcmeFrag.sh" "$@"
}
cli_field() { sed -n "s/.* $1=\([^ ]*\)\( .*\)\{0,1\}\$/\1/p" <<< "$2"; }
for opt in -q --quiet -v --verbose --no-color "--lang fr" "--lang en" "--format text" "--format json" \
           -n --dry-run --force-ssd --no-monitor --no-qos --auto --interactive --print-config "--config /x" \
           "-t 3" "--top 3" "-s 0" "--threshold 0" "--seuil 0" "-e 2" "--min-extents 2" --health --sante \
           --force-health --force-sante; do
    # shellcheck disable=SC2086  # l'option et sa valeur sont séparées à dessein
    check "option commune acceptée : $opt" cli_state /x $opt
done
check "-q : verbosité 0" eq "$(cli_field V "$(cli_state -q)")" 0
check "défaut : verbosité 1" eq "$(cli_field V "$(cli_state)")" 1
check "-v : verbosité 2" eq "$(cli_field V "$(cli_state -v)")" 2
check "-v -v : verbosité 3 (cumulable)" eq "$(cli_field V "$(cli_state -v -v)")" 3
check "-q et -v ensemble -> code 2" bash -c "'$ROOT/AcmeFrag.sh' -q -v >/dev/null 2>&1; [[ \$? -eq 2 ]]"
check "--lang en : UI_LANG" eq "$(cli_state --lang en | sed 's/.* L=//')" en
check "--format json : OUTPUT_FORMAT" eq "$(cli_field F "$(cli_state --format json)")" json
check "--no-color : mémorisé" eq "$(cli_field NC "$(cli_state --no-color)")" true
check "cadrage par défaut : text, langue automatique" eq "$(cli_state | sed 's/.* F=\([^ ]*\) L=\(.*\)/\1|\2/')" "text|"
# Chaque alias français mène au même état que l'option anglaise
# shellcheck disable=SC2086  # l'option et sa valeur sont séparées à dessein
alias_pair() { check "alias $1 = $2" eq "$(cli_state /x $1)" "$(cli_state /x $2)"; }
alias_pair "--seuil 5" "--threshold 5"
alias_pair "-s 5" "--threshold 5"
alias_pair "-t 5" "--top 5"
alias_pair "-e 4" "--min-extents 4"
alias_pair "-n" "--dry-run"
alias_pair "--sante" "--health"
alias_pair "--force-sante" "--force-health"
check "alias --aide = --help" eq "$("$ROOT/AcmeFrag.sh" --aide)" "$("$ROOT/AcmeFrag.sh" --help)"
check "-h = --help" eq "$("$ROOT/AcmeFrag.sh" -h)" "$("$ROOT/AcmeFrag.sh" --help)"
check "-V = --version" eq "$("$ROOT/AcmeFrag.sh" -V)" "$("$ROOT/AcmeFrag.sh" --version)"
check "--seuil : valeur reprise" eq "$(cli_field S "$(cli_state --seuil 7)")" 7
check "-n : dry-run" eq "$(cli_field D "$(cli_state /x -n)")" true
check "-n : ne pose pas de nombre de fichiers" eq "$(cli_field P "$(cli_state /x -n)")" ""
check "--top 50 : nombre de fichiers" eq "$(cli_field P "$(cli_state /x --top 50)")" 50
sudo_avant=$(wc -l < "$SUDO_LOG")
for bad in "--nope" "--lang" "--lang de" "--format" "--format xml" "-t" "-t abc" "--top" "--threshold" "-e" "--min-extents x" "--config" "/a /b"; do
    # shellcheck disable=SC2086
    check "argument invalide '$bad' -> code 2" bash -c "'$ROOT/AcmeFrag.sh' $bad >/dev/null 2>&1 </dev/null; [[ \$? -eq 2 ]]"
done
check "arguments invalides : aucun appel à sudo" eq "$(wc -l < "$SUDO_LOG")" "$sudo_avant"
nout=$("$ROOT/AcmeFrag.sh" /x -n 50 2>&1 </dev/null); nrc=$?
check "ancien « -n 50 » (top) -> code 2" eq "$nrc" 2
check "ancien « -n 50 » : le message renvoie vers -t" grep -q -- '-t' <<< "$nout"
nout=$("$ROOT/AcmeFrag.sh" -n 50 /x 2>&1 </dev/null); nrc=$?
check "« -n 50 /x » -> code 2 aussi" eq "$nrc" 2
check "valeur d'option avant un nombre : pas de faux « -n » (--config -n 50)" eq "$(cli_state --config -n 50 | sed 's/^T=\([^ ]*\) .* C=\([^ ]*\) .*/\1|\2/')" "50|-n"
check "-s 5 puis nombre seul : cible, pas d'erreur -t" eq "$(cli_state -s 5 50 | sed 's/^T=\([^ ]*\) .*/\1/')" 50
check "message d'exécution : --health, plus --sante" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; CLI_TARGET=/nulle-part CLI_DRY_RUN=true; out=\$(run_health_mode 2>&1); [[ \$out != *'--sante'* ]]"
check "plus de --sante/--force-sante dans les messages (hors alias et anciens chemins)" bash -c "! grep -nE '(warn|err|die).*--(force-)?sante' '$ROOT/AcmeFrag.sh' '$ROOT'/lib/*.sh"

echo "codes de sortie"
check "EXIT_DEPENDENCY = 3"           eq "$EXIT_DEPENDENCY" 3
check "EXIT_LOCKED = 4 (inchangé)"    eq "$EXIT_LOCKED" 4
check "EXIT_PARTIAL = 5"              eq "$EXIT_PARTIAL" 5
check "EXIT_UNTRUSTED = 8 (inchangé)" eq "$EXIT_UNTRUSTED" 8
check "EXIT_REFUSED = 10"             eq "$EXIT_REFUSED" 10
check "EXIT_MONITOR_STOP = 11"        eq "$EXIT_MONITOR_STOP" 11
check "EXIT_HEALTH_ALERT = 12"        eq "$EXIT_HEALTH_ALERT" 12
check "EXIT_HEALTH_UNAVAILABLE = 13"  eq "$EXIT_HEALTH_UNAVAILABLE" 13
check "aucun code de sortie en chiffres dans le code" bash -c "! grep -nE '^[^#]*\\b(exit|die) +\"?[0-9]' '$ROOT/AcmeFrag.sh' '$ROOT'/lib/*.sh"

CL="$ROOT/.cli"; mkdir -p "$CL/cible" "$CL/run"
# Lancement complet de main avec les étapes système bouchonnées ; $1 = bouchons supplémentaires
main_rc() {
    local stubs="$1" rc=0; shift
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e
        load_modules() { config_set_defaults; }
        ensure_root() { :; }; apply_qos() { :; }; run_security_checks() { return 0; }; monitor_wanted() { return 1; }
        fs_type() { echo inconnu; }; display_free_space_status() { :; }
        scan_filesystem() { printf '%s\n' \"\$CSV_HEADER\" > \"\$2\"; }
        $stubs
        export XDG_STATE_HOME='$CL/xdg' XDG_RUNTIME_DIR='$CL/run'
        main \"\$@\"" _ "$@" >/dev/null 2>&1 || rc=$?
    sleep 0.3
    return "$rc"
}
rc_of() { local rc=0; "$@" || rc=$?; echo "$rc"; }
rc_quiet() { local rc=0; "$@" </dev/null >/dev/null 2>&1 || rc=$?; echo "$rc"; }   # code seul : sortie et entrée écartées
HSTUB='check_directory_exists() { return 0; }; check_not_root_fs() { return 0; }'
check "refus de sécurité -> code 10" eq "$(rc_of main_rc 'run_security_checks() { return 1; }' --auto --dry-run "$CL/cible")" 10
# shellcheck disable=SC2016  # le bouchon est évalué dans le processus de main, pas ici
check "outil du FS absent (dans les vérifications) -> code 3, pas 10" eq "$(rc_of main_rc 'run_security_checks() { return "$EXIT_DEPENDENCY"; }' --auto --dry-run "$CL/cible")" 3
check "arrêt par la surveillance -> code 11" eq "$(rc_of main_rc 'process_csv_rows() { STOPPED_BY_MONITOR=true; }' --auto "$CL/cible")" 11
check "--health : alerte -> code 12" eq "$(rc_of main_rc "$HSTUB; run_health_check() { return \"\$EXIT_HEALTH_ALERT\"; }" --health "$CL/cible")" 12
check "--sante : alerte -> code 12" eq "$(rc_of main_rc "$HSTUB; run_health_check() { return \"\$EXIT_HEALTH_ALERT\"; }" --sante "$CL/cible")" 12
check "--health : mesure impossible -> code 13" eq "$(rc_of main_rc "$HSTUB; run_health_check() { return \"\$EXIT_HEALTH_UNAVAILABLE\"; }" --health "$CL/cible")" 13
check "--health : cible absente -> code 13" eq "$(rc_of main_rc 'check_directory_exists() { return 1; }' --health /nulle-part)" 13
check "au moins un échec et un succès -> code 5" eq "$(rc_of main_rc 'process_csv_rows() { STAT_OK=2; STAT_FAILED=1; }' --auto "$CL/cible")" 5
check "échec + « déjà optimal » -> code 5" eq "$(rc_of main_rc 'process_csv_rows() { STAT_ALREADY=1; STAT_FAILED=1; }' --auto "$CL/cible")" 5
check "tous en échec -> code 1" eq "$(rc_of main_rc 'process_csv_rows() { STAT_FAILED=3; }' --auto "$CL/cible")" 1
check "rien d'éligible (ignorés seulement) -> code 0" eq "$(rc_of main_rc 'process_csv_rows() { STAT_SKIPPED=3; }' --auto "$CL/cible")" 0
check "tout réussi -> code 0" eq "$(rc_of main_rc 'process_csv_rows() { STAT_OK=3; STAT_SKIPPED=1; }' --auto "$CL/cible")" 0
check "arrêt surveillance prioritaire sur le partiel" eq "$(rc_of main_rc 'process_csv_rows() { STAT_OK=1; STAT_FAILED=1; STOPPED_BY_MONITOR=true; }' --auto "$CL/cible")" 11
check "session_exit_code : aucun compteur -> 0" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; STAT_OK=0 STAT_ALREADY=0 STAT_SIMULATED=0 STAT_FAILED=0; session_exit_code; [[ \$? -eq 0 ]]"
check "session_exit_code : simulé + échec -> 5" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; STAT_OK=0 STAT_ALREADY=0 STAT_SIMULATED=2 STAT_FAILED=1; session_exit_code; [[ \$? -eq 5 ]]"

echo "dépendances"
# PATH minimal : tout /usr/bin et /usr/sbin sauf l'outil visé ; faux sudo en tête
MB="$ROOT/.mbin"; mkdir -p "$MB"
printf '%s\0' /usr/bin/* /usr/sbin/* | xargs -0 ln -sf -t "$MB"
ln -sf "$ROOT/.faux-sudo/sudo" "$MB/sudo"
run_nopath() {
    local tool="$1" rc=0 real; shift
    real=$(readlink "$MB/$tool"); rm -f "$MB/$tool"
    PATH="$MB" "$@" >"$CL/dep.out" 2>&1 </dev/null || rc=$?
    ln -s "$real" "$MB/$tool"; return "$rc"
}
sudo_base=$(wc -l < "$SUDO_LOG")   # le témoin ci-dessous atteint volontairement le faux sudo
sudo_avant=$sudo_base
PATH="$MB" "$ROOT/AcmeFrag.sh" /x --auto --dry-run >/dev/null 2>&1 </dev/null
check "témoin : outils présents -> la relance par sudo est atteinte" eq "$(( $(wc -l < "$SUDO_LOG") - sudo_avant ))" 1
for tool in findmnt lsblk filefrag flock timeout; do
    sudo_avant=$(wc -l < "$SUDO_LOG")
    check "$tool absent -> code 3" eq "$(rc_of run_nopath "$tool" "$ROOT/AcmeFrag.sh" /x --auto --dry-run)" 3
    check "$tool absent : nommé dans le message" grep -q "$tool" "$CL/dep.out"
    check "$tool absent : code 3 avant la relance par sudo" eq "$(wc -l < "$SUDO_LOG")" "$sudo_avant"
done
head -n "$sudo_base" "$SUDO_LOG" > "$CL/sudo.base"; cat "$CL/sudo.base" > "$SUDO_LOG"   # le témoin est vérifié : retiré du journal d'isolation
sudo_avant=$(wc -l < "$SUDO_LOG")
check "--health : filefrag absent n'empêche pas la relance (outil non utilisé)" eq "$(rc_of run_nopath filefrag "$ROOT/AcmeFrag.sh" /x --health)" 97
check "--health : flock absent n'empêche pas la relance" eq "$(rc_of run_nopath flock "$ROOT/AcmeFrag.sh" /x --health)" 97
check "--health : timeout absent -> code 3" eq "$(rc_of run_nopath timeout "$ROOT/AcmeFrag.sh" /x --health)" 3
head -n "$sudo_base" "$SUDO_LOG" > "$CL/sudo.base"; cat "$CL/sudo.base" > "$SUDO_LOG"
check "--help n'exige aucun outil" eq "$(rc_of run_nopath findmnt "$ROOT/AcmeFrag.sh" --help)" 0
check "--print-config n'exige aucun outil" eq "$(rc_of run_nopath findmnt "$ROOT/AcmeFrag.sh" --print-config)" 0
for fsx in xfs:xfs_fsr ext4:e4defrag; do
    check "${fsx#*:} absent (FS ${fsx%%:*}) -> code 3 dans les vérifications" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e
        check_directory_exists() { return 0; }; check_filesystem_type() { return 0; }; check_not_root_fs() { return 0; }
        check_mounted_rw() { return 0; }; check_ssd_warning() { return 0; }; check_disk_health() { return 0; }
        fs_type() { echo ${fsx%%:*}; }; PATH=/nonexistent; (run_security_checks /x) >/dev/null 2>&1; [[ \$? -eq 3 ]]"
done
check "SSD refusé : le refus reste un refus (1, donc 10 pour main)" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e
    check_directory_exists() { return 0; }; check_filesystem_type() { return 0; }; check_not_root_fs() { return 0; }
    check_mounted_rw() { return 0; }; check_ssd_warning() { return 1; }; (run_security_checks /x) >/dev/null 2>&1; [[ \$? -eq 1 ]]"

echo "aide"
HELP=$("$ROOT/AcmeFrag.sh" --help)
check "aide : un écran (40 lignes au plus)" test "$(wc -l <<< "$HELP")" -le 40
check "aide : 80 colonnes au plus" test "$(wc -L <<< "$HELP")" -le 80
check "aide : renvoie vers docs/" grep -q 'docs/' <<< "$HELP"
for w in --threshold --top --min-extents --dry-run --health --force-health --force-ssd --no-monitor --no-qos --auto --interactive --config --print-config --quiet --verbose --no-color --lang --format --help --version; do
    check "aide : $w" grep -q -- "$w" <<< "$HELP"
done
for f in docs/exit-codes.md docs/exit-codes.fr.md; do
    check "$f existe" test -s "$SOURCE/$f"
    for c in 0 1 2 3 4 5 8 10 11 12 13 130 143; do
        check "$f : code $c" grep -qE "^\| *\`?$c\`? *\|" "$SOURCE/$f"
    done
done

echo "console et journal"
OC="$ROOT/.cons"; mkdir -p "$OC/bin" "$OC/scan" "$OC/run"
# 50 fichiers anciens, un faux filefrag qui les dit fragmentés (5 extents), un faux xfs_fsr
for i in $(seq 1 50); do printf 'x' > "$OC/scan/exemple-$(printf '%02d' "$i").bin"; done
touch -d '2 days ago' "$OC/scan"/*.bin
# shellcheck disable=SC2016  # $f est développé par le faux outil
printf '#!/usr/bin/env bash\nfor f; do printf "%%s: 5 extents found\\n" "$f"; done\n' > "$OC/bin/filefrag"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\necho "message de xfs_fsr"\nexit "${FAKE_FSR_RC:-0}"\n' > "$OC/bin/xfs_fsr"
chmod +x "$OC/bin/filefrag" "$OC/bin/xfs_fsr"
# Chaîne scan + classement + résumé + défragmentation simulée, à la verbosité $1 (stdout puis stderr fusionnés)
cons_pipeline() {
    ( VERBOSITY="$1"; DRY_RUN="${2:-true}" MIN_FILE_AGE_MIN=0 INTEL_THRESHOLD_MO=4096
      # shellcheck disable=SC2317,SC2329  # appelée par process_csv_rows
      fs_type() { echo xfs; }; PATH="$OC/bin:$PATH"
      LOG_OK=false; STAT_OK=0 STAT_ALREADY=0 STAT_SKIPPED=0 STAT_FAILED=0 STAT_SIMULATED=0
      csvc="$OC/c.csv"
      scan_filesystem "$OC/scan" "$csvc"; display_top "$csvc" 50; display_eligibility_summary "$csvc"
      process_csv_rows 50 2 "$csvc" "$OC/scan"; display_session_summary ) 2>&1
}
check "default_console_has_no_per_file_lines : au plus 10 lignes pour 50 fichiers" test "$(cons_pipeline 1 | wc -l)" -le 10
check "default_console_has_no_per_file_lines : aucun nom de fichier" eq "$(cons_pipeline 1 | grep -c 'exemple-')" 0
check "default_console_has_no_per_file_lines : l'étape de scan est une ligne" eq "$(cons_pipeline 1 | grep -c '^✓ Analyse : 50 fichier(s) fragmenté(s) sur 50 analysé(s) (')" 1
check "verbose_shows_per_file : une ligne par fichier" eq "$(cons_pipeline 2 | grep -c 'SIMULATION')" 50
check "verbose_shows_per_file : le TOP est affiché" test "$(cons_pipeline 2 | grep -c ' | OUI ')" -eq 50
check "quiet : la chaîne ne dit rien (ni étape ni résumé)" eq "$(cons_pipeline 0 | wc -c)" 0

# Lancement complet de main, stdout et stderr séparés. $1 = bouchons, puis les arguments.
CO="$ROOT/.cons2"; mkdir -p "$CO/run"
cons_main() {
    local stubs="$1" rc=0; shift
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e
        load_modules() { config_set_defaults; }
        ensure_root() { :; }; apply_qos() { :; }; monitor_wanted() { return 1; }
        fs_type() { echo xfs; }; display_free_space_status() { step_begin; step_end 'Espace libre : 10% occupé' ok; }
        run_security_checks() { ok 'Système de fichiers : XFS'; return 0; }
        $stubs
        export PATH='$OC/bin':\$PATH XDG_STATE_HOME='${CO_STATE:-$CO/xdg}' XDG_RUNTIME_DIR='$CO/run' ACMEFRAG_MIN_FILE_AGE_MIN=0
        main \"\$@\"" _ "$@" > "$CO/out" 2> "$CO/err" || rc=$?
    return "$rc"
}
CO_LOG="$CO/xdg/acmefrag/acmefrag.log"
cons_main '' --auto -n -t 50 "$OC/scan"; rc=$?
check "main sobre : code 0" eq "$rc" 0
check "main sobre : au plus 10 lignes sur stdout" test "$(wc -l < "$CO/out")" -le 10
check "main sobre : stderr vide" test ! -s "$CO/err"
check "main sobre : étapes marquées ✓ avec durée" grep -qE '^✓ Vérifications de sécurité \([0-9]+s\)$' "$CO/out"
check "main sobre : verdict avec le chemin du journal" grep -q "^✓ Terminé[^:]*: .*Journal : $CO_LOG\$" "$CO/out"
check "main sobre : pas de bandeau ====" not grep -q '====' "$CO/out"
check "main sobre : pas d'émoji décoratif sans terminal" not grep -q '[🚀✅❌⚠🔍🏆🔒🩺🤖🧹⏳🔗]' "$CO/out" "$CO/err"
check "main sobre : le journal garde le détail (50 lignes par fichier)" eq "$(grep -c 'SIMULATION' "$CO_LOG")" 50
check "main sobre : journal en 0600" eq "$(stat -c %a "$CO_LOG")" 600
check "main sobre : plus de journal par jour dans reports/" eq "$(find "$CO/xdg/acmefrag/reports" -name 'acmefrag_*.log' | wc -l)" 0
cp "$CO/out" "$OC/echantillon-defaut.out"
rm -rf "$CO/xdg"
cons_main '' --auto -n -t 50 -v "$OC/scan"
check "main -v : lignes par fichier, TOP et détails sur stdout" test "$(grep -c SIMULATION "$CO/out")" -ge 50
check "main -v : le verdict est toujours là" grep -q '^✓ Terminé' "$CO/out"
cp "$CO/out" "$OC/echantillon-verbeux.out"
rm -rf "$CO/xdg"
cons_main '' --auto -n -t 50 -q "$OC/scan"; rc=$?
cp "$CO/out" "$OC/echantillon-silencieux.out"
check "quiet_shows_only_errors_and_verdict : une seule ligne, le verdict" eq "$(wc -l < "$CO/out")" 1
check "quiet_shows_only_errors_and_verdict : c'est le verdict" grep -q '^✓ Terminé[^:]*: .*Journal : ' "$CO/out"
check "quiet_shows_only_errors_and_verdict : stderr vide" test ! -s "$CO/err"
check "quiet_shows_only_errors_and_verdict : code 0" eq "$rc" 0
rm -rf "$CO/xdg"
cons_main 'run_security_checks() { warn "avertissement muet"; err "refus de test" "faire ceci" "à cause de cela"; return 1; }' --auto -n -q "$OC/scan"; rc=$?
check "quiet_shows_only_errors_and_verdict : l'erreur reste affichée (stderr)" grep -q '^✗ refus de test$' "$CO/err"
check "quiet_shows_only_errors_and_verdict : erreur en trois parties" grep -q "^  Pourquoi : à cause de cela$" "$CO/err"
check "quiet_shows_only_errors_and_verdict : quoi faire" grep -q "^  À faire : faire ceci$" "$CO/err"
check "quiet_shows_only_errors_and_verdict : l'avertissement est masqué" not grep -q 'avertissement muet' "$CO/out" "$CO/err"
check "quiet_shows_only_errors_and_verdict : stdout vide en cas d'échec" test ! -s "$CO/out"
check "quiet_shows_only_errors_and_verdict : code 10 inchangé" eq "$rc" 10
check "l'avertissement masqué reste au journal (WARN)" grep -q ' WARN avertissement muet$' "$CO_LOG"
check "l'erreur au journal en une ligne avec ses trois parties" grep -q ' ERROR refus de test — Pourquoi : à cause de cela — À faire : faire ceci$' "$CO_LOG"
rm -rf "$CO/xdg"
cons_main '' --auto --dry-run -t 50 "$OC/scan"
check "défaut : les erreurs vont sur stderr, le reste sur stdout" test ! -s "$CO/err"

# Échecs par fichier : au plus 5 affichés, le reste au journal et dans le bilan
rm -rf "$CO/xdg"
mkdir -p "$OC/scan8"; for i in 1 2 3 4 5 6 7 8; do printf 'x' > "$OC/scan8/f$i.bin"; done; touch -d '2 days ago' "$OC/scan8"/*.bin
FAKE_FSR_RC=1 cons_main '' --auto -t 50 "$OC/scan8"; rc=$?
check "échecs : tous en échec -> code 1" eq "$rc" 1
check "échecs : 5 affichés sur stderr au plus" eq "$(grep -c 'Échec (code' "$CO/err")" 5
check "échecs : le bilan de l'étape compte les échecs non affichés" grep -q "8 échec(s) (3 échec(s) non affichés : voir le journal)" "$CO/err"
check "échecs : les 8 sont au journal (ERROR)" eq "$(grep -c ' ERROR .*Échec (code 1)' "$CO_LOG")" 8
check "outil externe en échec : son message est au journal (ERROR)" grep -q ' ERROR xfs_fsr (code 1) : message de xfs_fsr$' "$CO_LOG"
check "échecs : verdict d'échec sur stderr, pas sur stdout" grep -q '^✗ Échec : 8 fichier(s) en échec' "$CO/err"
rm -rf "$CO/xdg"
cons_main '' --auto -t 3 "$OC/scan"
check "outil externe réussi : message absent de la console par défaut" not grep -q 'message de xfs_fsr' "$CO/out" "$CO/err"
check "outil externe réussi : message au journal (DEBUG)" grep -q ' DEBUG xfs_fsr : message de xfs_fsr$' "$CO_LOG"
rm -rf "$CO/xdg"
cons_main '' --auto -t 3 -v "$OC/scan"
check "outil externe réussi : message affiché à partir de -v" grep -q 'xfs_fsr : message de xfs_fsr' "$CO/out"
rm -rf "$CO/xdg"

# filefrag qui proteste : messages au journal, rien à la console par défaut
cp "$OC/bin/filefrag" "$OC/filefrag.ok"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\nfor f; do printf "%%s: 5 extents found\\n" "$f"; done\necho "filefrag: Permission denied while opening /x" >&2\nexit 1\n' > "$OC/bin/filefrag"
cons_main '' --auto -n -t 50 "$OC/scan"
check "filefrag : erreurs au journal (DEBUG), pas à l'écran" grep -q ' DEBUG filefrag : filefrag: Permission denied' "$CO_LOG"
check "filefrag : rien sur la console par défaut" not grep -q 'Permission denied' "$CO/out" "$CO/err"
cp "$OC/filefrag.ok" "$OC/bin/filefrag"; rm -rf "$CO/xdg"

# --health : la ligne de bilan reste sur stdout, telle quelle, à toute verbosité
HST='check_directory_exists() { return 0; }; check_not_root_fs() { return 0; }; disk_device() { echo /dev/x; }; _health_read() { return 1; }; require_state_dirs() { :; }'
for lvl in "" -q -v; do
    cons_main "$HST" --health $lvl "$OC/scan"; rc=$?
    check "--health $lvl : dernière ligne de stdout inchangée" eq "$(tail -n1 "$CO/out")" "BILAN SANTÉ : mesure impossible : SMART indisponible sur /dev/x (smartmontools absent ou boîtier externe non supporté)"
    check "--health $lvl : code 13 inchangé" eq "$rc" 13
done
check "--health : la ligne de bilan n'est pas sur stderr" not grep -q 'BILAN SANTÉ' "$CO/err"
check "--health : pas de journal ouvert" test ! -e "$CO/xdg/acmefrag/acmefrag.log"

echo "bilan JSON (--format json)"
# Validation et lecture par python3 (mode isolé), à défaut jq
jvalid() { if command -v python3 >/dev/null 2>&1; then python3 -I -c 'import json,sys; json.loads(sys.stdin.buffer.read().decode("utf-8"))'; else jq -e . >/dev/null; fi; }
# jget a.b : valeur du chemin (chaîne nue, sinon JSON compact) sur stdin
jget() {
    if command -v python3 >/dev/null 2>&1; then
        python3 -I -c 'import json,sys
d=json.loads(sys.stdin.buffer.read().decode("utf-8"))
for k in sys.argv[1].split("."): d=d[k]
sys.stdout.buffer.write((d if isinstance(d,str) else json.dumps(d,separators=(",",":"),ensure_ascii=False)).encode("utf-8"))' "$1"
    else jq -j ".$1 | if type==\"string\" then . else tojson end"; fi
}
# jkeys : clés de premier niveau, dans l'ordre, séparées par des virgules (stdin)
jkeys() {
    if command -v python3 >/dev/null 2>&1; then python3 -I -c 'import json,sys; print(",".join(json.load(sys.stdin)))'
    else jq -r 'keys_unsorted | join(",")'; fi
}
jesc() { local o; json_escape_to o "$1"; printf '%s' "$o"; }
U_FFFD=$'\xef\xbf\xbd'
check "json_escape : guillemet et antislash" eq "$(jesc 'a"b\c')" 'a\"b\\c'
check "json_escape : \\n \\r \\t" eq "$(jesc $'a\nb\rc\td')" 'a\nb\rc\td'
check "json_escape : autres contrôles en \\u00XX" eq "$(jesc $'\x01\x1b\x1f')" '\u0001\u001b\u001f'
check "json_escape : DEL en \\u007f" eq "$(jesc $'a\x7fb')" 'a\u007fb'
check "json_escape : C1 (U+0085, U+009F) en \\u00XX" eq "$(jesc $'a\xc2\x85b\xc2\x9fc')" 'a\u0085b\u009fc'
check "json_escape : U+00A0 et U+00A1 gardés" eq "$(jesc $'\xc2\xa0\xc2\xa1')" $'\xc2\xa0\xc2\xa1'
check "json_escape : UTF-8 valide inchangé (é € 😀)" eq "$(jesc 'é€😀')" 'é€😀'
check "json_escape : octet isolé invalide -> U+FFFD" eq "$(jesc $'a\xffb')" "a${U_FFFD}b"
check "json_escape : séquence tronquée -> U+FFFD par octet" eq "$(jesc $'\xe2\x82')" "${U_FFFD}${U_FFFD}"
check "json_escape : forme trop longue (C0 80) refusée" eq "$(jesc $'\xc0\x80')" "${U_FFFD}${U_FFFD}"
check "json_escape : demi-substitut (ED A0 80) refusé" eq "$(jesc $'\xed\xa0\x80')" "${U_FFFD}${U_FFFD}${U_FFFD}"
check "json_escape : forme trop longue E0 80 80 refusée" eq "$(jesc $'\xe0\x80\x80')" "${U_FFFD}${U_FFFD}${U_FFFD}"
check "json_escape : forme trop longue F0 80 80 80 refusée" eq "$(jesc $'\xf0\x80\x80\x80')" "${U_FFFD}${U_FFFD}${U_FFFD}${U_FFFD}"
check "json_escape : séquence de 4 octets tronquée en fin de chaîne" eq "$(jesc $'a\xf0\x9f\x98')" "a${U_FFFD}${U_FFFD}${U_FFFD}"
check "json_escape : au-delà de U+10FFFF refusé" eq "$(jesc $'\xf4\x90\x80\x80')" "${U_FFFD}${U_FFFD}${U_FFFD}${U_FFFD}"
check "json_escape : U+10FFFF accepté" eq "$(jesc $'\xf4\x8f\xbf\xbf')" $'\xf4\x8f\xbf\xbf'
check "json_escape : octet de continuation isolé -> U+FFFD" eq "$(jesc $'\x80x')" "${U_FFFD}x"
for loc in C C.UTF-8 fr_FR.UTF-8 POSIX; do
    check "json_escape : même résultat sous LC_ALL=$loc" eq "$(LC_ALL=$loc bash -c "source '$ROOT/lib/output.sh'; json_escape_to o \$'x\"\xc2\x85\xff\xc3\xa9\n'; printf '%s' \"\$o\"")" "x\\\"\\u0085${U_FFFD}é\\n"
done
# shellcheck disable=SC2123  # PATH vidé volontairement : seuls les builtins répondent
check "json_escape : sans fork (aucune commande externe)" eq "$( ( PATH=/nonexistent; json_escape_to o $'a"\xc2\x85\xff'$'\n'; printf '%s' "$o" ) )" "a\\\"\\u0085${U_FFFD}\\n"
RT_IN=$'q"\\\n\r\t\x01\x7f\xc2\x85é'
check "json_escape : aller-retour par un analyseur JSON" eq "$(printf '{"x":"%s"}' "$(jesc "$RT_IN")" | jget x)" "$RT_IN"
json_str_to s $'a"b'; check "json_str_to : entoure de guillemets" eq "$s" '"a\"b"'
check "clés JSON de santé : une par colonne de l'historique" eq "${#HEALTH_JSON_KEYS[@]}" "${#HEALTH_COLS[@]}"

# Lancements complets (cons_main : stdout dans $CO/out, stderr dans $CO/err)
rm -rf "$CO/xdg"
cons_main '' --auto -n -t 50 --format json "$OC/scan"; rc=$?
check "json_is_single_valid_object : une seule ligne sur stdout" eq "$(wc -l < "$CO/out")" 1
check "json_is_single_valid_object : un objet JSON valide" jvalid < "$CO/out"
check "json_is_single_valid_object : code 0" eq "$rc" 0
check "json : toute la sortie humaine est sur stderr (verdict, étapes)" grep -q '^✓ Terminé' "$CO/err"
check "json : rien d'humain sur stdout" not grep -q '✓\|Terminé' "$CO/out"
check "json : clés dans l'ordre du contrat" eq "$(jkeys < "$CO/out")" "version,mode,target,scanned,eligible,defragmented,failed,skipped_links,multi_name_files,exit,log"
check "json : version = ACMEFRAG_VERSION" eq "$(jget version < "$CO/out")" "$ACMEFRAG_VERSION"
check "json : mode dry-run" eq "$(jget mode < "$CO/out")" dry-run
check "json : cible" eq "$(jget target < "$CO/out")" "$OC/scan"
check "json : fichiers analysés" eq "$(jget scanned < "$CO/out")" 50
check "json : fichiers éligibles" eq "$(jget eligible < "$CO/out")" 50
check "json : défragmentés et échecs à 0 en simulation" eq "$(jget defragmented < "$CO/out")/$(jget failed < "$CO/out")" 0/0
check "json : liens ignorés et multi-noms (nombres)" eq "$(jget skipped_links < "$CO/out")/$(jget multi_name_files < "$CO/out")" 0/0
check "json : exit 0" eq "$(jget exit < "$CO/out")" 0
check "json : log = chemin du journal" eq "$(jget log < "$CO/out")" "$CO_LOG"
cp "$CO/out" "$OC/echantillon-json.out"
rm -rf "$CO/xdg"
cons_main 'process_csv_rows() { STAT_OK=2; STAT_FAILED=1; }' --auto --format json "$OC/scan"; rc=$?
check "json : succès partiel -> code 5, mode auto" eq "$rc/$(jget exit < "$CO/out")/$(jget mode < "$CO/out")" 5/5/auto
check "json : compteurs de la session" eq "$(jget defragmented < "$CO/out")/$(jget failed < "$CO/out")" 2/1
rm -rf "$CO/xdg"
cons_main 'run_security_checks() { err "refus de test"; return 1; }' --auto --format json -n "$OC/scan"; rc=$?
check "json_refusal : code 10 inchangé" eq "$rc" 10
check "json_refusal : une seule ligne JSON valide sur stdout" bash -c "[[ \$(wc -l < '$CO/out') -eq 1 ]]" 
check "json_refusal : objet valide" jvalid < "$CO/out"
check "json_refusal : exit 10 et compteurs à 0" eq "$(jget exit < "$CO/out")/$(jget scanned < "$CO/out")/$(jget failed < "$CO/out")" 10/0/0
check "json_refusal : l'erreur reste sur stderr" grep -q '^✗ refus de test$' "$CO/err"
rm -rf "$CO/xdg"
cons_main 'monitor_wanted() { return 0; }; start_security_monitor() { :; }; stop_security_monitor() { :; }; process_csv_rows() { STOPPED_BY_MONITOR=true; }; monitor_stop_reason() { echo raison; }' --auto --format json "$OC/scan"; rc=$?
check "json : arrêt par la surveillance -> exit 11" eq "$rc/$(jget exit < "$CO/out")" 11/11
rm -rf "$CO/xdg"
# Verrou déjà pris (code 4) : la cible est connue, le bilan est donc émis
( exec {lk}>> "$CO/run/acmefrag.lock"; flock -n "$lk"; cons_main '' --auto --format json -n "$OC/scan"; echo "$?" > "$CO/lock.rc" )
check "json : verrou pris -> code 4, une ligne JSON avec exit 4" eq "$(cat "$CO/lock.rc")/$(jget exit < "$CO/out")/$(wc -l < "$CO/out")" 4/4/1
rm -f "$CO/run/acmefrag.lock"; rm -rf "$CO/xdg"
# Erreur d'usage avant la fin de l'analyse des arguments : pas de JSON
cons_main '' --auto --format json --nope "$OC/scan"; rc=$?
check "json : erreur d'usage -> code 2, stdout vide" eq "$rc/$(wc -c < "$CO/out")" 2/0
cons_main '' --format json --interactive "$OC/scan"; rc=$?
check "json + --interactive -> code 2, stdout vide" eq "$rc/$(wc -c < "$CO/out")" 2/0
check "json + --interactive : message clair sur stderr" grep -q -- '--format json.*--interactive' "$CO/err"
cons_main '' --format json --interactive --lang en "$OC/scan"
check "json + --interactive : message anglais" grep -q 'JSON output is not interactive' "$CO/err"
# Cible hostile : guillemet, retour à la ligne, antislash, octet C1 ; puis octet invalide
HOSTILE="$OC/"$'h"q\nz\\\xc2\x85'
mkdir -p "$HOSTILE"; printf 'x' > "$HOSTILE/exemple-01.bin"; touch -d '2 days ago' "$HOSTILE/exemple-01.bin"
rm -rf "$CO/xdg"
cons_main '' --auto -n --format json "$HOSTILE"
check "json_escapes_hostile_filenames : une ligne, JSON valide" bash -c "[[ \$(wc -l < '$CO/out') -eq 1 ]]" 
check "json_escapes_hostile_filenames : objet valide" jvalid < "$CO/out"
check "json_escapes_hostile_filenames : la cible fait l'aller-retour" eq "$(jget target < "$CO/out")" "$HOSTILE"
check "json_escapes_hostile_filenames : le C1 est écrit en \\u0085" grep -q 'z\\\\\\u0085"' "$CO/out"
check "json_escapes_hostile_filenames : aucun octet de contrôle brut sur stdout" eq "$(LC_ALL=C grep -c $'[\x01-\x1f\x7f]\|\xc2[\x80-\x9f]' "$CO/out")" 0
INVALID="$OC/"$'inv\xffalid'
mkdir -p "$INVALID"
rm -rf "$CO/xdg"
cons_main '' --auto -n --format json "$INVALID"
check "json_invalid_utf8_is_valid_json : objet valide" jvalid < "$CO/out"
check "json_invalid_utf8_is_valid_json : octet remplacé par U+FFFD" eq "$(jget target < "$CO/out")" "$OC/inv${U_FFFD}alid"
rm -rf "$HOSTILE" "$INVALID" "$CO/xdg"
# Même JSON dans les deux langues
cons_main '' --auto -n -t 50 --format json --lang fr "$OC/scan"; cp "$CO/out" "$CO/json.fr"; rm -rf "$CO/xdg"
cons_main '' --auto -n -t 50 --format json --lang en "$OC/scan"; cp "$CO/out" "$CO/json.en"
check "json_same_in_both_languages : stdout identique octet pour octet" cmp -s "$CO/json.fr" "$CO/json.en"
check "json_same_in_both_languages : stderr, lui, est traduit" grep -q '^✓ Done' "$CO/err"
rm -rf "$CO/xdg"
# --health : bilan de santé (smartctl bouchonné, numéro de série haché)
JS="$ROOT/.json-smart"; mkdir -p "$JS"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\ncat "$FAKE_SMART_OUT"\n' > "$JS/smartctl"; chmod +x "$JS/smartctl"
# jsmart 'sed-E' ... : sortie de smartctl dérivée de la fixture
jsmart() { local e; cp "$FIX" "$JS/sortie"; for e in "$@"; do sed -i -E "$e" "$JS/sortie"; done; export FAKE_SMART_OUT="$JS/sortie"; }
export PATH="$JS:$PATH"
rm -rf "$CO/xdg"; jsmart
HST2='check_directory_exists() { return 0; }; check_not_root_fs() { return 0; }; disk_device() { echo /dev/fake; }; require_state_dirs() { :; }'
cons_main "$HST2" --health --format json "$OC/scan"; rc=$?
check "json_health : code 0, une ligne JSON valide" eq "$rc/$(wc -l < "$CO/out")/$(jvalid < "$CO/out" && echo ok)" 0/1/ok
check "json_health : clés dans l'ordre du contrat" eq "$(jkeys < "$CO/out")" "health,device_serial_hash,attributes,exit"
check "json_health : état ok, exit 0" eq "$(jget health < "$CO/out")/$(jget exit < "$CO/out")" ok/0
check "json_health : numéro de série haché (12 hex de sha256)" eq "$(jget device_serial_hash < "$CO/out")" "$(printf %s TEST123 | sha256sum | cut -c1-12)"
check "json_health : le numéro de série en clair n'est nulle part" eq "$(grep -c TEST123 "$CO/out")" 0
check "json_health : attributs (nombres, absents = null)" eq "$(jget attributes < "$CO/out")" '{"overall_assessment":"PASSED","raw_read_error_rate":0,"reallocated_sectors":40,"power_on_hours":12345,"reported_uncorrectable":null,"command_timeout":null,"temperature_celsius":40,"reallocation_events":7,"pending_sectors":0,"offline_uncorrectable":0,"crc_errors":3,"ata_error_count":4}'
check "json_health : la ligne BILAN SANTÉ passe sur stderr, pas sur stdout" eq "$(grep -c 'BILAN SANTÉ' "$CO/out")/$(grep -c 'BILAN SANTÉ' "$CO/err")" 0/1
# Le numéro de série en clair n'est ni sur stdout ni sur stderr au niveau par défaut (texte comme JSON)
check "json_health : série absente de stderr (niveau par défaut)" eq "$(grep -c TEST123 "$CO/err")" 0
rm -rf "$CO/xdg"; cons_main "$HST2" --health "$OC/scan"
check "health texte : série absente de stdout et stderr (niveau par défaut)" eq "$(cat "$CO/out" "$CO/err" | grep -c TEST123)" 0
rm -rf "$CO/xdg"; cons_main "$HST2" --health -v "$OC/scan"
check "health texte -v : la ligne de série est affichée" grep -q 'TEST123' "$CO/out"
rm -rf "$CO/xdg"; jsmart
cons_main "$HST2" --health --format json "$OC/scan"
jsmart 's/^(197 .* )0$/\19/'
cons_main "$HST2" --health --format json "$OC/scan"; rc=$?
check "json_health : alerte -> état alert, exit 12" eq "$rc/$(jget health < "$CO/out")/$(jget exit < "$CO/out")" 12/alert/12
check "json_health : attribut en hausse dans le JSON" eq "$(jget attributes.pending_sectors < "$CO/out")" 9
cons_main "$HST2; _health_read() { return 1; }" --health --format json "$OC/scan"; rc=$?
check "json_health : mesure impossible -> unavailable, série null, exit 13" eq "$rc/$(jget health < "$CO/out")/$(jget device_serial_hash < "$CO/out")/$(jget exit < "$CO/out")" 13/unavailable/null/13
check "json_health : attributs tous null sans mesure" eq "$(jget attributes.reallocated_sectors < "$CO/out")" null
cons_main 'check_directory_exists() { return 1; }' --health --format json /nulle-part; rc=$?
check "json_health : cible absente -> une ligne JSON, exit 13" eq "$rc/$(wc -l < "$CO/out")/$(jget exit < "$CO/out")" 13/1/13
rm -rf "$CO/xdg"
export PATH="$PATH_SANS_FAUX"; unset FAKE_SMART_OUT
# Mode texte inchangé : pas de JSON, verdict sur stdout
cons_main '' --auto -n -t 50 "$OC/scan"
check "texte : stdout inchangé (verdict, aucun JSON)" bash -c "grep -q '^✓ Terminé' '$CO/out' && ! grep -q '^{' '$CO/out'"
rm -rf "$CO/xdg"

echo "journal : format, rotation, échec d'écriture"
LG="$ROOT/.logs"; mkdir -p "$LG"
( log_init "$LG/f.log"; log_write DEBUG d; log_write INFO i; log_write WARN w; log_write ERROR e$'\n'$'\e'"[31mx" )
check "log_line_format : ISO 8601 avec décalage et niveau" eq "$(grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2} (DEBUG d|INFO i|WARN w|ERROR e\?\?\[31mx)$' "$LG/f.log")" 4
check "log_line_format : un message, une ligne (4 lignes pour 4 messages)" eq "$(wc -l < "$LG/f.log")" 4
check "log_line_format : fichier créé en 0600" eq "$(stat -c %a "$LG/f.log")" 600
( export TZ=Asia/Kolkata; log_init "$LG/tz.log"; log_write INFO x )
check "log_line_format : décalage horaire avec deux-points (+05:30)" grep -qE '^[0-9T:-]+\+05:30 INFO x$' "$LG/tz.log"
( log_init "$LG/o.log"; out_info "vu"; out_detail "caché" ; out_warn "attention"; out_error "raté" )  >/dev/null 2>&1
check "journal : tout message de console y est, détail compris" eq "$(sed -E 's/^[^ ]+ //' "$LG/o.log" | tr '\n' '|')" "INFO vu|INFO caché|WARN attention|ERROR raté|"

# log_rotation : plus de 1 Mio -> .1, la ligne courante n'est pas perdue
head -c $((MIB + 1)) /dev/zero | tr '\0' x > "$LG/r.log"
( log_init "$LG/r.log"; log_write INFO "ligne courante" )
check "log_rotation : journal de plus de 1 Mio -> .1 créé" test -f "$LG/r.log.1"
check "log_rotation : l'ancien contenu est dans .1" eq "$(stat -c %s "$LG/r.log.1")" $((MIB + 1))
check "log_rotation : la ligne courante est dans le nouveau journal" grep -q ' INFO ligne courante$' "$LG/r.log"
check "log_rotation : la ligne courante n'est pas dans .1" not grep -q 'ligne courante' "$LG/r.log.1"
check "log_rotation : nouveau journal en 0600" eq "$(stat -c %a "$LG/r.log")" 600
# seuil franchi entre deux écritures, sans perte de ligne
rm -f "$LG"/s.log*
( LOG_MAX_BYTES=300; log_init "$LG/s.log"; for i in $(seq 1 20); do log_write INFO "ligne numéro $i"; done )
check "log_rotation : seuil franchi entre deux écritures -> .1" test -f "$LG/s.log.1"
check "log_rotation : aucune ligne perdue (20 lignes réparties)" eq "$(cat "$LG"/s.log* | grep -c 'ligne numéro')" 20
check "log_rotation : la dernière ligne est dans le journal courant" grep -q 'ligne numéro 20$' "$LG/s.log"
rm -f "$LG"/s.log*
( LOG_MAX_BYTES=300; log_init "$LG/s.log"; for i in $(seq 1 80); do log_write INFO "ligne numéro $i"; done )
check "log_rotation : 5 anciens gardés (.5 existe)" test -f "$LG/s.log.5"
check "log_rotation : pas de .6 (le plus ancien est supprimé)" test ! -e "$LG/s.log.6"
check "log_rotation : la ligne la plus récente est gardée" grep -q 'ligne numéro 80$' "$LG/s.log"
check "log_rotation : la plus ancienne est supprimée" eq "$(cat "$LG"/s.log* | grep -c 'ligne numéro 1$')" 0
# un autre processus (la surveillance) ajoute sans jamais faire tourner
rm -f "$LG"/m.log*
( log_init "$LG/m.log"; LOG_MAX_BYTES=50; ( for i in 1 2 3 4 5; do log_write WARN "surveillance : alertes $i"; done ) )
check "log_rotation : un sous-processus ajoute sans faire tourner" test ! -e "$LG/m.log.1"
check "log_rotation : le sous-processus a bien écrit" eq "$(grep -c 'surveillance : alertes' "$LG/m.log")" 5

# log_write_failure_is_reported : dossier en lecture seule
mkdir -p "$LG/ro"; chmod 555 "$LG/ro"
wf=$( ( log_init "$LG/ro/acmefrag.log"; log_write INFO a; log_write INFO b; echo "continue rc=$?" ) 2>&1 )
check "log_write_failure_is_reported : un seul avertissement sur stderr" eq "$(grep -c 'Journal indisponible' <<< "$wf")" 1
check "log_write_failure_is_reported : l'exécution continue" grep -q 'continue rc=0' <<< "$wf"
check "log_write_failure_is_reported : le dossier est cité" grep -q "$LG/ro/acmefrag.log" <<< "$wf"
check "log_write_failure_is_reported : rien n'a été créé" test ! -e "$LG/ro/acmefrag.log"
check "log_write_failure_is_reported : le verdict dit journal indisponible" eq "$( ( log_init "$LG/ro/acmefrag.log" 2>/dev/null; log_note ) )" "journal indisponible"
wf=$( ( log_init /dev/full; log_write INFO a; log_write INFO b ) 2>&1 )
check "log_write_failure_is_reported : disque plein en cours de route -> un avertissement" eq "$(grep -c 'Journal indisponible' <<< "$wf")" 1
chmod 755 "$LG/ro"
CO_STATE="$CO/xdgro"; mkdir -p "$CO_STATE/acmefrag/reports"; chmod 555 "$CO_STATE/acmefrag"
cons_main '' --auto -n -t 50 "$OC/scan"; rc=$?
check "main sans journal : le lancement continue (code 0)" eq "$rc" 0
check "main sans journal : un avertissement sur stderr" eq "$(grep -c 'Journal indisponible' "$CO/err")" 1
check "main sans journal : le verdict le dit" grep -q '^✓ Terminé[^:]*: .*journal indisponible$' "$CO/out"
chmod 755 "$CO_STATE/acmefrag"; unset CO_STATE

# start_log : mêmes refus qu'avant, journal en 0600
mkfifo "$LG/fifo"
check "journal : fichier spécial -> code 8" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; (start_log '$LG/fifo') >/dev/null 2>&1; [[ \$? -eq 8 ]]"
check "journal : start_log crée un journal en 0600" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; start_log '$LG/n.log' && [[ \$(stat -c %a '$LG/n.log') == 600 ]]"

echo "console : couleur et terminal"
# Sortie sans terminal (tube) : ni couleur ni séquence, même sans NO_COLOR
check "no_color_without_tty : aucune séquence de couleur dans un tube" \
    eq "$( (env -u NO_COLOR bash -c "source '$ROOT/AcmeFrag.sh'; VERBOSITY=2; out_ok a; out_warn b; out_title c; out_step d ok 1; out_verdict ok e; out_error f" 2>&1) | grep -c $'\e')" 0
check "no_color_without_tty : les marques ✓ ! ✗ restent" eq "$( (env -u NO_COLOR bash -c "source '$ROOT/AcmeFrag.sh'; out_step a ok 1; out_step b warn 1; out_step c fail 1" 2>&1) | grep -c '^[✓!✗] ')" 3
# Sur un terminal (pty via script) : couleur, sauf NO_COLOR non vide ou --no-color
pty() {  # pty VARIABLES... : sortie d'un avertissement et d'une erreur sur un faux terminal
    script -qec "env $* bash -c \"source '$ROOT/AcmeFrag.sh'; ${PTY_PRE:-:}; out_warn a; out_error b; out_step c ok 1\"" /dev/null < /dev/null 2>&1
}
check "no_color_without_tty : terminal -> couleur (témoin)" grep -q $'\e\\[3' <<< "$(pty -u NO_COLOR)"
check "no_color_without_tty : terminal + NO_COLOR=1 -> pas de couleur" not grep -q $'\e' <<< "$(pty -u NO_COLOR NO_COLOR=1)"
check "no_color_without_tty : terminal + NO_COLOR vide -> couleur (no-color.org)" grep -q $'\e\\[3' <<< "$(pty -u NO_COLOR NO_COLOR=)"
check "no_color_without_tty : terminal + CLI_NO_COLOR (--no-color) -> pas de couleur" not grep -q $'\e' <<< "$(PTY_PRE='CLI_NO_COLOR=true' pty -u NO_COLOR)"
check "no_color_without_tty : --no-color est lu par l'analyse des arguments" eq "$(bash -c "source '$ROOT/AcmeFrag.sh'; parse_args --no-color; echo \$CLI_NO_COLOR")" true
# Flux humain redirigeable (JSON, plus tard) : tout sauf les erreurs peut passer sur stderr
check "OUT_FD=2 : la console humaine passe sur stderr, stdout reste vide" eq "$(bash -c "source '$ROOT/AcmeFrag.sh'; OUT_FD=2; out_info a; out_step b ok 1; out_verdict ok c" 2>/dev/null | wc -c)" 0
check "OUT_FD par défaut : stdout" eq "$(bash -c "source '$ROOT/AcmeFrag.sh'; out_info a" 2>/dev/null)" a

echo "console : fonctions"
check "out_step ok : « ✓ nom (durée) »" eq "$(VERBOSITY=1 out_step "Analyse" ok 7)" "✓ Analyse (7s)"
check "out_step warn : « ! nom (durée) »" eq "$(VERBOSITY=1 out_step "Analyse" warn 65)" "! Analyse (1m05s)"
check "out_step fail : « ✗ nom » sur stderr uniquement" eq "$(VERBOSITY=1 out_step "Analyse" fail 3 2>&1 >/dev/null)" "✗ Analyse (3s)"
check "out_step fail : stdout vide" eq "$(VERBOSITY=1 out_step "Analyse" fail 3 2>/dev/null)" ""
check "out_detail : rien à la verbosité par défaut" eq "$(VERBOSITY=1 out_detail "x")" ""
check "out_detail : affiché à partir de -v" eq "$(VERBOSITY=2 out_detail "x")" "x"
check "out_error : deux parties sans pourquoi" eq "$(out_error "quoi" "faire" 2>&1 >/dev/null | tr '\n' '|')" "✗ quoi|  À faire : faire|"
check "out_error : visible même en -q" eq "$(VERBOSITY=0 out_error "quoi" 2>&1 >/dev/null)" "✗ quoi"
check "out_verdict : visible même en -q" eq "$(VERBOSITY=0 out_verdict ok "fini")" "✓ fini"
check "out_final : tel quel, même en -q" eq "$(VERBOSITY=0 out_final "BILAN SANTÉ : x")" "BILAN SANTÉ : x"
check "avertissement : masqué en -q, visible par défaut" eq "$(VERBOSITY=0 warn a)|$(VERBOSITY=1 warn b)" "|! b"
check "monitor_status_line : une alerte est un avertissement visible par défaut" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=1
    MONITOR_DIR=\$(mktemp -d '$ROOT/mon.XXXXXX'); printf 'bad_sectors=3\nbad_drift=1\ndisk_temp=61\nsystem_temp=55\nalerts=DISK_TEMP:61C\n' > \"\$MONITOR_DIR/status\"
    [[ \$(monitor_status_line) == '! surveillance : '*'alerts=DISK_TEMP:61C' ]]"
check "monitor_status_line : sans alerte, rien par défaut" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=1
    MONITOR_DIR=\$(mktemp -d '$ROOT/mon.XXXXXX'); printf 'bad_sectors=3\nbad_drift=1\ndisk_temp=41\nsystem_temp=55\nalerts=none\n' > \"\$MONITOR_DIR/status\"
    [[ -z \$(monitor_status_line) ]]"
check "menu : les lignes du menu s'affichent même en -q" eq "$(VERBOSITY=0 _menu "   1) x")" "   1) x"

echo "correctifs de revue (tour 1)"
# I1 + m4 : noms de fichier et de dossier hostiles neutralisés à l'écran, en -v
EV="$OC/scanE"$'\e'"[2J"; mkdir -p "$EV"; printf 'x' > "$EV/x"$'\e'"[31m.bin"; touch -d '2 days ago' "$EV"/*.bin
ev_out=$( ( VERBOSITY=2 DRY_RUN=true MIN_FILE_AGE_MIN=0 INTEL_THRESHOLD_MO=4096; LOG_OK=false
    # shellcheck disable=SC2317,SC2329  # appelée par process_csv_rows
    fs_type() { echo xfs; }; PATH="$OC/bin:$PATH"; STAT_SIMULATED=0
    scan_filesystem "$EV" "$OC/e.csv"; display_top "$OC/e.csv" 5; process_csv_rows 5 2 "$OC/e.csv" "$EV" ) 2>&1 )
check "écran : aucune séquence de terminal d'un nom hostile en -v (simulation, scan, TOP)" not grep -q $'\e' <<< "$ev_out"
check "écran : la ligne de simulation est bien produite" grep -q 'SIMULATION' <<< "$ev_out"
# I2 : verdict d'échec avec le chemin du journal, une seule fois
rm -rf "$CO/xdg"
cons_main 'run_security_checks() { err "refus de test"; return 1; }' --auto -n -q "$OC/scan"; rc=$?
check "verdict sur sortie en erreur : code 10 inchangé" eq "$rc" 10
check "verdict sur sortie en erreur : une fois, avec le chemin du journal (-q)" eq "$(grep -c "^✗ Échec (code 10)\. Journal : $CO_LOG\$" "$CO/err")" 1
rm -rf "$CO/xdg"
cons_main 'process_csv_rows() { false; }' --auto -n "$OC/scan"; rc=$?
check "verdict sur erreur inattendue (ERR) : code 1, un seul verdict" eq "$rc,$(grep -c '^✗ Échec (code 1)\. Journal : ' "$CO/err")" "1,1"
rm -rf "$CO/xdg"
cons_main '' --auto -n "$OC/scan"
check "verdict : pas de verdict d'échec en plus après une fin normale" not grep -q 'Échec (code' "$CO/err"
check "verdict : un seul verdict de fin normale" eq "$(grep -c '^✓ Terminé' "$CO/out")" 1
# I3 : variables de journal héritées de l'environnement ignorées
IN="$ROOT/.inherit"; mkdir -p "$IN"
LOG_OK=true LOG_FILE="$IN/x" bash -c "source '$ROOT/AcmeFrag.sh'; out_warn a; out_info b" >/dev/null 2>&1
check "environnement : LOG_OK/LOG_FILE hérités n'écrivent rien" test ! -e "$IN/x"
# shellcheck disable=SC2016  # valeur hostile littérale
LOG_WRITES='a[$(touch '"$IN"'/PWN)]' LOG_OK=true LOG_FILE="$IN/x" LOG_OWNER_PID=1 LOG_SIZE='a[$(touch '"$IN"'/PWN2)]' bash -c "source '$ROOT/AcmeFrag.sh'; log_init '$IN/y'; log_write INFO a; log_write INFO b" >/dev/null 2>&1
check "environnement : LOG_WRITES / LOG_SIZE hostiles : rien n'est exécuté" bash -c "! ls '$IN'/PWN* >/dev/null 2>&1"
check "environnement : OUT_FD hérité ignoré" eq "$(OUT_FD=7 bash -c "source '$ROOT/AcmeFrag.sh'; out_info a" 2>/dev/null)" a
# I4 : pas de fork par ligne (tr, basename) dans l'affichage et la simulation
mkdir -p "$OC/spy"; for o in tr basename cut; do
    printf '#!/usr/bin/env bash\necho "$*" >> %q\nexec /usr/bin/%s "$@"\n' "$OC/spy/$o.n" "$o" > "$OC/spy/$o"; chmod +x "$OC/spy/$o"; : > "$OC/spy/$o.n"
done
( VERBOSITY=2 DRY_RUN=true MIN_FILE_AGE_MIN=0 INTEL_THRESHOLD_MO=4096; LOG_OK=false
  # shellcheck disable=SC2317,SC2329  # appelée par process_csv_rows
  fs_type() { echo xfs; }; PATH="$OC/spy:$PATH"; STAT_SIMULATED=0
  display_top "$OC/c.csv" 50; process_csv_rows 50 2 "$OC/c.csv" "$OC/scan" ) >/dev/null 2>&1
check "I4 : TOP et simulation de 50 fichiers sans basename" eq "$(wc -l < "$OC/spy/basename.n")" 0
printf '#!/usr/bin/env bash\nexit 0\n' > "$OC/bin/xfs_fsr"; chmod +x "$OC/bin/xfs_fsr"
: > "$OC/spy/cut.n"
( VERBOSITY=1 DRY_RUN=false MIN_FILE_AGE_MIN=0; LOG_OK=false
  # shellcheck disable=SC2317,SC2329  # appelée par process_csv_rows
  fs_type() { echo xfs; }; PATH="$OC/spy:$PATH"; STAT_OK=0 STAT_ALREADY=0 STAT_FAILED=0
  process_csv_rows 5 2 "$OC/c.csv" "$OC/scan" ) >/dev/null 2>&1
check "I4 : défragmentation réussie sans cut -c (raison sans fork)" eq "$(grep -c -- '^-c' "$OC/spy/cut.n")" 0
# m3 : neutralisation indépendante de la locale
for loc in C C.UTF-8; do
    check "printable sous $loc : C1 codé en UTF-8 neutralisé" eq "$(bash -c "source '$ROOT/AcmeFrag.sh'; LC_ALL=$loc; printable \$'a\\xc2\\x9b1mb'")" 'a?1mb'
    check "journal sous $loc : C1 et ESC neutralisés" eq "$(bash -c "source '$ROOT/AcmeFrag.sh'; LC_ALL=$loc; log_init '$IN/c$loc.log'; log_write INFO \$'a\\xc2\\x9b1m\\e[2Jb'; sed -E 's/^[^ ]+ INFO //' '$IN/c$loc.log'")" 'a?1m?[2Jb'
done
check "printable : é (UTF-8) intact" eq "$(bash -c "source '$ROOT/AcmeFrag.sh'; LC_ALL=C; printable 'é'")" 'é'
# m5 : un sous-processus ne répète pas l'avertissement
wf=$( ( log_init /dev/full; ( log_write INFO a ); log_write INFO b ) 2>&1 )
check "journal indisponible : un seul avertissement même avec un sous-processus" eq "$(grep -c 'Journal indisponible' <<< "$wf")" 1
# m2 : texte du verdict partiel
FAKE_FSR_RC=1 cons_main 'process_csv_rows() { STAT_OK=2; STAT_FAILED=1; }' --auto "$OC/scan"
check "verdict partiel : forme « Terminé avec échecs : … »" grep -q '^! Terminé avec échecs : 2 défragmenté(s), 0 sans gain, 0 simulé(s), 1 échec(s)\. Journal : ' "$CO/out"
rm -rf "$CO/xdg"
# m8 : avertissement de santé visible en -q
check "santé : « mauvaise santé » visible en -q (information de sécurité)" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e
    disk_device() { echo /dev/x; }; _health_read() { printf 'SER\tPASSED\n'; }; _health_file() { echo /nonexistent; }
    _health_baseline() { :; }; _health_past_failure() { :; }; _health_refusal() { echo raison; }
    DRY_RUN=true VERBOSITY=0; out=\$(check_disk_health /x 2>&1); [[ \$out == '! Disque en mauvaise santé (raison)'* ]]"

echo "catalogue de messages"
# lang_detection_matrix : --lang > LC_ALL > LC_MESSAGES > LANG ; « en… » -> en, tout le reste -> fr
# (ACMEFRAG_LANG n'existe pas : ce n'est pas un nom réservé de la configuration)
lang_of() {  # lang_of [VAR=valeur…] : detect_lang dans un environnement vierge
    env -u LC_ALL -u LC_MESSAGES -u LANG -u ACMEFRAG_LANG "$@" bash -c "source '$ROOT/AcmeFrag.sh'; detect_lang" 2>/dev/null
}
check "lang_detection_matrix : en_GB.UTF-8 -> en" eq "$(lang_of LANG=en_GB.UTF-8)" en
check "lang_detection_matrix : fr_FR.UTF-8 -> fr" eq "$(lang_of LANG=fr_FR.UTF-8)" fr
check "lang_detection_matrix : de_DE -> fr" eq "$(lang_of LANG=de_DE.UTF-8)" fr
check "lang_detection_matrix : C -> fr" eq "$(lang_of LANG=C)" fr
check "lang_detection_matrix : POSIX -> fr" eq "$(lang_of LANG=POSIX)" fr
check "lang_detection_matrix : langue vide -> fr" eq "$(lang_of LANG=)" fr
check "lang_detection_matrix : rien de posé -> fr" eq "$(lang_of)" fr
check "lang_detection_matrix : LC_ALL=C l'emporte sur LANG=en_GB" eq "$(lang_of LC_ALL=C LANG=en_GB)" fr
check "lang_detection_matrix : LC_ALL=en_US l'emporte sur LANG=fr_FR" eq "$(lang_of LC_ALL=en_US.UTF-8 LANG=fr_FR)" en
check "lang_detection_matrix : LC_MESSAGES l'emporte sur LANG" eq "$(lang_of LC_MESSAGES=en_GB LANG=fr_FR)" en
check "lang_detection_matrix : LC_ALL vide : on passe à LANG" eq "$(lang_of LC_ALL= LANG=en_GB)" en
check "lang_detection_matrix : ACMEFRAG_LANG=en l'emporte sur LANG=fr_FR" eq "$(lang_of ACMEFRAG_LANG=en LANG=fr_FR)" en
check "lang_detection_matrix : ACMEFRAG_LANG=en l'emporte sur LC_ALL=fr_FR" eq "$(lang_of ACMEFRAG_LANG=en LC_ALL=fr_FR.UTF-8)" en
check "lang_detection_matrix : ACMEFRAG_LANG=fr l'emporte sur LC_ALL=en_US" eq "$(lang_of ACMEFRAG_LANG=fr LC_ALL=en_US.UTF-8)" fr
check "lang_detection_matrix : ACMEFRAG_LANG vide : on passe à LANG" eq "$(lang_of ACMEFRAG_LANG= LANG=en_GB)" en
check "lang_detection_matrix : ACMEFRAG_LANG=de -> fr (comme les variables de locale)" eq "$(lang_of ACMEFRAG_LANG=de LANG=en_GB)" fr
check "lang_detection_matrix : --lang fr l'emporte sur ACMEFRAG_LANG=en" \
    eq "$(env ACMEFRAG_LANG=en bash -c "source '$ROOT/AcmeFrag.sh'; parse_args --lang fr; detect_lang")" fr
MK="$ROOT/.i18n"; mkdir -p "$MK"
# Relance par sudo : la langue résolue dans le processus de l'utilisateur voyage en --lang (env_reset de sudo la perdrait)
mkdir -p "$MK/sb"; printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\nexit 0\n' "$MK/sudo.log" > "$MK/sb/sudo"; chmod +x "$MK/sb/sudo"
sudo_argv() {  # sudo_argv [VAR=valeur…] -- args : argv de la relance
    local -a e=(); while [[ "$1" != -- ]]; do e+=("$1"); shift; done; shift
    : > "$MK/sudo.log"
    env -u LC_ALL -u LC_MESSAGES -u LANG -u ACMEFRAG_LANG "${e[@]}" PATH="$MK/sb:$PATH" "$ROOT/AcmeFrag.sh" "$@" </dev/null >/dev/null 2>&1
    cat "$MK/sudo.log"
}
check "sudo : ACMEFRAG_LANG=en transmis en --lang en" grep -q -- '--lang en' <(sudo_argv ACMEFRAG_LANG=en -- /x --auto -n)
check "sudo : sans variable, le français résolu est transmis" grep -q -- '--lang fr' <(sudo_argv LANG=C -- /x --auto -n)
check "sudo : LANG=en_GB transmis en --lang en" grep -q -- '--lang en' <(sudo_argv LANG=en_GB -- /x --auto -n)
check "sudo : --lang déjà donné : pas de doublon, valeur de l'utilisateur" eq "$(sudo_argv ACMEFRAG_LANG=en -- /x --lang fr --auto -n | grep -o -- '--lang [a-z]*' | tr '\n' ,)" "--lang fr,"
check "lang_detection_matrix : --lang fr l'emporte sur LANG=en_GB" \
    eq "$(env LANG=en_GB bash -c "source '$ROOT/AcmeFrag.sh'; parse_args --lang fr; detect_lang")" fr
check "lang_detection_matrix : --lang en l'emporte sur LC_ALL=fr_FR" \
    eq "$(env LC_ALL=fr_FR.UTF-8 bash -c "source '$ROOT/AcmeFrag.sh'; parse_args --lang en; detect_lang")" en
# Les deux catalogues : mêmes clés, mêmes marques de format, rien d'autre que %s %d %%
declare -A CAT_FR=() CAT_EN=()
_i18n_read "$ROOT/locale/fr.msg" CAT_FR; _i18n_read "$ROOT/locale/en.msg" CAT_EN
msg_keys() { awk -F= '/^[[:space:]]*(#|$)/ { next } { print $1 }' "$1"; }
check "catalogs_have_same_keys : les mêmes clés en fr et en" eq "$(diff <(msg_keys "$ROOT/locale/fr.msg" | sort) <(msg_keys "$ROOT/locale/en.msg" | sort) | head -5)" ""
check "catalogs_have_same_keys : le catalogue n'est pas vide (> 150 clés)" test "${#CAT_FR[@]}" -gt 150
check "catalogs_have_same_keys : aucune clé en double (fr)" eq "$(msg_keys "$ROOT/locale/fr.msg" | sort | uniq -d | head -3)" ""
check "catalogs_have_same_keys : aucune clé en double (en)" eq "$(msg_keys "$ROOT/locale/en.msg" | sort | uniq -d | head -3)" ""
check "catalogs_have_same_keys : clés en [a-z0-9_]" eq "$(msg_keys "$ROOT/locale/fr.msg" | grep -vcE '^[a-z][a-z0-9_]*$')" 0
check "catalogs_have_same_keys : chaque ligne est lue par kv_parse_line (fr)" eq "$(bash -c "source '$ROOT/lib/config.sh'; n=0; while IFS= read -r l || [[ -n \$l ]]; do kv_parse_line \"\$l\"; [[ \$? -eq 2 ]] && n=\$((n+1)); done < '$ROOT/locale/fr.msg'; echo \$n")" 0
check "catalogs_have_same_keys : chaque ligne est lue par kv_parse_line (en)" eq "$(bash -c "source '$ROOT/lib/config.sh'; n=0; while IFS= read -r l || [[ -n \$l ]]; do kv_parse_line \"\$l\"; [[ \$? -eq 2 ]] && n=\$((n+1)); done < '$ROOT/locale/en.msg'; echo \$n")" 0
# Séquence des marques d'un format : « sds » pour « %s … %d … %s » ; « ! » si une marque est interdite
placeholders() {
    local f="${1//%%/}" seq="" rest
    while [[ "$f" == *%* ]]; do
        rest="${f#*%}"
        case "${rest:0:1}" in s) seq+=s ;; d) seq+=d ;; *) seq+='!' ;; esac
        f="$rest"
    done
    printf '%s' "$seq"
}
ph_bad=0 ph_bang=0 ph_missing=0
for k in "${!CAT_FR[@]}"; do
    [[ -v "CAT_EN[$k]" ]] || { ph_missing=$((ph_missing + 1)); continue; }
    [[ "$(placeholders "${CAT_FR[$k]}")" == "$(placeholders "${CAT_EN[$k]}")" ]] || { ph_bad=$((ph_bad + 1)); printf '       marques différentes : %s\n' "$k"; }
    [[ "$(placeholders "${CAT_FR[$k]}${CAT_EN[$k]}")" != *'!'* ]] || { ph_bang=$((ph_bang + 1)); printf '       marque interdite : %s\n' "$k"; }
done
check "catalogs_have_same_keys : même séquence de marques %s/%d dans les deux langues" eq "$ph_bad" 0
check "catalogs_have_same_keys : seuls %s, %d et %% sont permis" eq "$ph_bang" 0
check "catalogs_have_same_keys : aucune clé de fr absente de en" eq "$ph_missing" 0
check "placeholders : « %% » n'est pas une marque, « %-5s » est refusé" eq "$(placeholders '90 %% %s')|$(placeholders '%-5s')" 's|!'
# t : mise en forme par printf, arguments jamais interprétés
tmsg() ( i18n_load "$1"; shift; t "$@" )
check "t : français (message à deux arguments)" eq "$(tmsg fr err_need_uint --top abc)" "--top attend un entier (reçu : 'abc')"
check "t : anglais (même clé)" eq "$(tmsg en err_need_uint --top abc)" "--top expects an integer (got: 'abc')"
check "t : « %% » donne « % »" eq "$(tmsg fr warn_disk_full)" "Disque rempli à plus de 90 % : xfs_fsr/e4defrag manqueront de place contiguë."
# shellcheck disable=SC2016  # argument hostile littéral
check "t : argument contenant %s, \$(…) et \\n : pris littéralement" eq "$(tmsg en err_path_missing '%s $(touch '"$ROOT"'/.pwn) \n')" 'Path not found: %s $(touch '"$ROOT"'/.pwn) \n'
check "t : l'argument hostile n'a rien exécuté" test ! -e "$ROOT/.pwn"
check "t : arguments en trop ignorés (pas de format répété)" eq "$(tmsg fr err_path_missing a b c)" "Chemin introuvable : a"
check "t : %d non numérique -> 0, sans erreur affichée" eq "$(tmsg fr info_global_result x y 2>&1)" "xfs_fsr global : 0 défragmenté(s), 0 déjà optimal(aux)"
check "t : le format qui commence par « - » est affiché" eq "$(tmsg fr err_q_v_exclusive)" "-q et -v s'excluent"
# Clé absente : la clé elle-même, un seul WARN au journal
MK="$ROOT/.i18n"; mkdir -p "$MK"
( m1="" m2=""; log_init "$MK/miss.log"; i18n_load fr; t_to m1 cle_inconnue_x; t_to m2 cle_inconnue_x; printf '%s|%s' "$m1" "$m2" > "$MK/miss.out" )
check "clé absente : renvoie la clé elle-même" eq "$(cat "$MK/miss.out")" "cle_inconnue_x|cle_inconnue_x"
check "clé absente : un seul WARN au journal malgré deux appels" eq "$(grep -c ' WARN .*cle_inconnue_x' "$MK/miss.log")" 1
# Catalogue en anglais : une exécution complète avec un faux scan, mêmes codes et mêmes lignes de contrat
printf 'x' > "$OC/scan/exemple-01.bin"
run_lang() {  # run_lang LANG [args…] : main simulé, stdout puis stderr dans $CO/out.$LANG
    local lg="$1"; shift
    rm -rf "$CO/xdg"
    cons_main '' --lang "$lg" "$@" "$OC/scan"; local rc=$?
    cp "$CO/out" "$CO/out.$lg"; cp "$CO/err" "$CO/err.$lg"; cp "$CO/xdg/acmefrag/acmefrag.log" "$CO/log.$lg" 2>/dev/null; return "$rc"
}
run_lang en --auto -n -t 5; rc_en=$?
run_lang fr --auto -n -t 5; rc_fr=$?
check "exit_codes_language_independent : même code (simulation) en fr et en" eq "$rc_en" "$rc_fr"
check "exit_codes_language_independent : anglais : verdict en anglais" grep -q '^✓ Done (dry run): ' "$CO/out.en"
check "exit_codes_language_independent : anglais : aucun mot français dans la sortie" not grep -qE 'Terminé|simulé|Vérifications|fichier\(s\)|Analyse' "$CO/out.en" "$CO/err.en"
check "exit_codes_language_independent : français : verdict en français" grep -q '^✓ Terminé (simulation) : ' "$CO/out.fr"
check "journal en anglais : étape en anglais, mots-clés de niveau inchangés" grep -qE '^[0-9T:+-]+ INFO step: Safety checks \([0-9]+s\) \[ok\]$' "$CO/log.en"
check "journal en français : étape en français, mêmes mots-clés de niveau" grep -qE '^[0-9T:+-]+ INFO step: Vérifications de sécurité \([0-9]+s\) \[ok\]$' "$CO/log.fr"
for bad in "--nope" "--top abc" "-q -v"; do
    # shellcheck disable=SC2086  # options découpées voulu
    check "exit_codes_language_independent : « $bad » -> même code en fr et en" \
        eq "$("$ROOT/AcmeFrag.sh" --lang en $bad >/dev/null 2>&1; echo $?)" "$("$ROOT/AcmeFrag.sh" --lang fr $bad >/dev/null 2>&1; echo $?)"
done
check "erreur d'usage en anglais : message anglais" grep -q 'Unknown option: --nope (see --help)' <("$ROOT/AcmeFrag.sh" --lang en --nope 2>&1)
check "erreur d'usage : --lang après l'option fautive compte aussi" grep -q 'Unknown option: --nope' <("$ROOT/AcmeFrag.sh" --nope --lang en 2>&1)
check "erreur d'usage sous LANG=en_GB : anglais sans --lang" grep -q 'Unknown option: --nope' <(LC_ALL=en_GB.UTF-8 "$ROOT/AcmeFrag.sh" --nope 2>&1)
check "erreur d'usage sous LANG=C : français" grep -q 'Option inconnue : --nope' <(LC_ALL=C "$ROOT/AcmeFrag.sh" --nope 2>&1)
# Ligne de contrat de --health : texte français exact dans les deux langues
hl_run() {  # hl_run LANG : _health_unavailable puis run_health_check simulé, stdout seul
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; i18n_load $1
        disk_device() { echo /dev/x; }; _health_read() { return 2; }
        run_health_check /x; echo \"rc=\$?\"" 2>/dev/null
}
check "BILAN SANTÉ : ligne de contrat identique en fr et en (mesure impossible)" eq "$(hl_run en | grep '^BILAN')" "$(hl_run fr | grep '^BILAN')"
check "BILAN SANTÉ : texte français exact en anglais" eq "$(hl_run en | grep '^BILAN')" 'BILAN SANTÉ : mesure impossible : /dev/x en veille : mesure reportée (disque non réveillé)'
hl_alert() {  # hl_alert LANG : bilan avec alerte (hausse de réalloués), lignes BILAN
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; i18n_load $1; STATE_DIR='$MK/st$1'; rm -rf \"\$STATE_DIR\"; mkdir -p \"\$STATE_DIR/health\"
        disk_device() { echo /dev/x; }
        printf 'date\tbilan\t1\t5\t9\t187\t188\t194\t196\t197\t198\t199\tata\n2026-01-01T00:00:00\tPASSED\tNA\t1\tNA\tNA\tNA\t30\tNA\tNA\tNA\tNA\tNA\n' > \"\$STATE_DIR/health/SER.tsv\"
        _health_read() { printf 'SER\tPASSED\tNA\t4\tNA\tNA\tNA\t30\tNA\tNA\tNA\tNA\tNA\n'; }
        run_health_check /x; echo \"rc=\$?\"" 2>&1
}
check "BILAN SANTÉ : ligne d'alerte identique en fr et en" eq "$(hl_alert en | grep '^BILAN')" "$(hl_alert fr | grep '^BILAN')"
check "BILAN SANTÉ : alerte rédigée en français dans la ligne de contrat" grep -q '^BILAN SANTÉ : Secteurs réalloués (5) : 1 → 4' <(hl_alert en)
check "BILAN SANTÉ : même code (12) en fr et en" eq "$(hl_alert en | grep '^rc=')" "$(hl_alert fr | grep '^rc=')"
check "BILAN SANTÉ : l'alerte affichée (hors ligne de contrat) suit la langue" grep -q 'ALERT: Reallocated sectors (5): 1 → 4' <(hl_alert en)
check "BILAN SANTÉ : l'alerte affichée en français" grep -q 'ALERTE : Secteurs réalloués (5) : 1 → 4' <(hl_alert fr)
# En-tête CSV : contrat de format, inchangé en anglais
check "en-tête CSV inchangé en anglais" eq "$(head -n1 "$CO/xdg/acmefrag/reports/"fragmentation_*.csv 2>/dev/null | head -1)" "$(printf 'Octets\tExtents\tTaille\tChemin')"
# --help dans les deux langues : un écran, 80 colonnes, mêmes options
for lg in fr en; do
    HL=$("$ROOT/AcmeFrag.sh" --lang "$lg" --help)
    check "aide ($lg) : 40 lignes au plus" test "$(wc -l <<< "$HL")" -le 40
    check "aide ($lg) : 80 colonnes au plus" test "$(wc -L <<< "$HL")" -le 80
    check "aide ($lg) : renvoie vers docs/" grep -q 'docs/' <<< "$HL"
done
check "aide : mêmes options en fr et en" eq "$("$ROOT/AcmeFrag.sh" --lang fr --help | grep -oE -- '(^|[[:space:]])--?[a-z][a-z-]*' | tr -d ' ' | sort -u)" "$("$ROOT/AcmeFrag.sh" --lang en --help | grep -oE -- '(^|[[:space:]])--?[a-z][a-z-]*' | tr -d ' ' | sort -u)"
check "aide : --help --lang en (ordre indifférent) est en anglais" grep -q 'Smart XFS' <("$ROOT/AcmeFrag.sh" --help --lang en)
check "aide : LANG=en_GB sans --lang -> anglais" grep -q 'Smart XFS' <(LC_ALL=en_GB.UTF-8 "$ROOT/AcmeFrag.sh" --help)
check "aide : LANG=C -> français" grep -q 'Défragmenteur intelligent' <(LC_ALL=C "$ROOT/AcmeFrag.sh" --help)
# Confirmation interactive : o, O, y, Y acceptés dans les deux langues
confirm_run() {  # confirm_run LANG REPONSE : le menu, choix 7 puis la réponse ; appelle-t-il la défragmentation globale ?
    printf '7\n%s\nq\n' "$2" | bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; i18n_load $1
        monitor_should_stop() { return 1; }; fs_type() { echo xfs; }
        defrag_global_xfs() { echo GLOBAL_APPELEE; }; run_maintenance /x /x.csv" 2>&1 | grep -c GLOBAL_APPELEE
}
for lg in fr en; do
    for ans in o O y Y; do check "confirmation ($lg) : « $ans » accepté" eq "$(confirm_run "$lg" "$ans")" 1; done
    for ans in n N '' x; do check "confirmation ($lg) : « $ans » refusé" eq "$(confirm_run "$lg" "$ans")" 0; done
done
# Catalogue de confiance : refusé en root s'il est modifiable par un autre compte (code 8)
check "root : catalogue non fiable -> code 8" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; is_root() { return 0; }; root_may_use() { [[ \$1 != *en.msg ]]; }; (i18n_load en) >/dev/null 2>&1; [[ \$? -eq 8 ]]"
check "root : catalogue fiable chargé" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; is_root() { return 0; }; root_may_use() { return 0; }; i18n_load en; [[ \$(t err_bad_choice) == 'Invalid choice' ]]"
check "root : fichier d'aide non fiable -> code 8" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; i18n_load en; is_root() { return 0; }; root_may_use() { [[ \$1 != *help.en.txt ]]; }; (print_help) >/dev/null 2>&1; [[ \$? -eq 8 ]]"
check "catalogue chargé une seule fois par exécution" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; n=0; _i18n_read() { n=\$((n + 1)); return 0; }; I18N_LOADED=''; i18n_init; i18n_init; t_to x err_bad_choice; [[ \$n -eq 1 ]]"
# Aucun texte écrit en dur : tout message passe par t. Exceptions explicites (contrats machine, amorçage).
no_hardcoded() {  # no_hardcoded DOSSIER FICHIER… : lignes « fichier:n: texte » trouvées
    local dir="$1"; shift
    # Deux classes. A : les fonctions qui écrivent un message (out_*, warn, err, die…) :
    # tout texte de 3 lettres de suite est suspect. B : printf, echo, read, log_write, qui
    # servent aussi à des formats de fichier, des chemins et des données : suspects seulement
    # si le texte a deux mots d'au moins 3 lettres séparés par une espace (une phrase). Ce qui vient d'un $(t …),
    # d'une variable ou d'une expansion est retiré avant l'examen.
    ( cd "$dir" && awk '
        function strip(s,   prev) {
            gsub(/\$\(\([^()]*\)\)/, "", s)
            do { prev = s; gsub(/\$\([^()]*\)/, "", s) } while (s != prev)
            gsub(/\$\{[^}]*\}/, "", s); gsub(/\$[A-Za-z_][A-Za-z0-9_]*/, "", s); gsub(/\$[0-9@*#?]/, "", s)
            return s
        }
        function flag(file, n, s, classb,   lit, rest, t) {
            rest = strip(s)
            while (match(rest, /"[^"]*"|\x27[^\x27]*\x27/)) {
                lit = substr(rest, RSTART + 1, RLENGTH - 2); rest = substr(rest, RSTART + RLENGTH)
                t = lit; gsub(/%[-0-9.]*[sd]/, "", t); gsub(/\\[a-zA-Z]/, "", t)
                if (classb ? (t ~ /[A-Za-z][A-Za-z][A-Za-z][^ ]* +[^ ]*[A-Za-z][A-Za-z][A-Za-z]/) : (t ~ /[A-Za-z][A-Za-z][A-Za-z]/))
                    printf "%s:%d: %s\n", file, n, lit
            }
        }
        FNR == 1 { carry = 0 }
        /^[[:space:]]*#/ { next }
        / awk / { carry = 0; next }      # programme awk : du code, pas un message
        {
            line = $0
            if (!carry) {
                if (!match(line, /(^|[^[:alnum:]_.-])(out_(info|detail|ok|warn|mark|error|alert|title|step|verdict|final)|log_write|log|ok|warn|err|die|title|step_end|_file_report|_config_warn|_menu|_menu_title|printf|echo|read|_health_unavailable|_health_alert)[[:space:]]/)) next
                w = substr(line, RSTART, RLENGTH); classb = (w ~ /(printf|echo|read|log_write)[[:space:]]$/)
                line = substr(line, RSTART)
            }
            flag(FILENAME, FNR, line, classb)
            carry = (line ~ /\\$/)
        }' "$@" )
}
# Exceptions : (fichier, motif du texte) ; chacune est un contrat machine, un amorçage avant le chargement du catalogue, ou un texte de structure du journal.
declare -a HC_ALLOWED=(   # « fichier|début exact du texte »
    'AcmeFrag.sh|   ✗ Refus : '                      # amorçage : refus de confiance avant tout chargement (le catalogue n'est pas encore lisible)
    'AcmeFrag.sh|AcmeFrag: bash 4.4 ou plus récent requis'  # amorçage : bash trop ancien, une ligne FR+EN avant tout chargement (pas de catalogue)
    'lib/i18n.sh|   ✗ Refus : '                      # amorçage : catalogue ou aide non fiable (le catalogue n'est pas utilisable)
    'lib/i18n.sh|   ! Catalogue de messages illisible'  # amorçage : catalogue illisible, repli sur le français
    'lib/i18n.sh|message catalogue: '    # journal : clé absente (diagnostic du catalogue lui-même, pas un message d'usage)
    'lib/security_checks.sh|filefrag findmnt'        # noms d'outils à chercher dans le PATH (données, pas un message)
)
hc_found=$(no_hardcoded "$ROOT" AcmeFrag.sh config.sh lib/*.sh)
hc_rest=$(awk -F'|' -v allowed="$(printf '%s\n' "${HC_ALLOWED[@]}")" '
    BEGIN { n = split(allowed, a, "\n") }
    { keep = 1
      if (match($0, /^[^:]+:[0-9]+: /)) { f = $0; sub(/:.*/, "", f); lit = substr($0, RLENGTH + 1)
          for (i = 1; i <= n; i++) { af = a[i]; sub(/\|.*/, "", af); ap = a[i]; sub(/^[^|]*\|/, "", ap)
              if (af == f && index(lit, ap) == 1) keep = 0 } }
      if (keep) print }' <<< "$hc_found")
check "no_hardcoded_user_strings : aucun texte en dur hors exceptions" eq "$hc_rest" ""
check "no_hardcoded_user_strings : la liste d'exceptions reste courte (<= 12)" test "${#HC_ALLOWED[@]}" -le 12
# Contrôle du contrôle : un texte en dur ajouté est vu
hc_probe="$ROOT/.i18n/probe"; mkdir -p "$hc_probe/lib"
# shellcheck disable=SC2016  # le source d'essai est littéral
printf 'f() {\n    warn "Un texte en dur"\n    die "$EXIT_USAGE" \\\n        "Autre texte"\n    warn "$(t cle "$x")"\n}\n' > "$hc_probe/lib/x.sh"
check "no_hardcoded_user_strings : le contrôle voit warn et die + continuation, ignore t" eq "$(no_hardcoded "$hc_probe" lib/x.sh | wc -l)" 2
echo "catalogue de messages : passe de correction 1"
XT=$(mktemp -d "${ROOT%/*}/acmefrag-xt.XXXXXX")
# xfs_fsr : sa sortie est lue (bilan global) ; il tourne en LC_ALL=C, un faux traduit si ce n'est pas le cas
mkdir -p "$MK/fsr"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\nif [[ "${LC_ALL:-}" == C ]]; then echo "extents before:5 after:1"; echo "x already fully defragmented"; else echo "Erweiterungen vorher:5 nachher:1"; fi\n' > "$MK/fsr/xfs_fsr"
chmod +x "$MK/fsr/xfs_fsr"
fsr_line() {
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; fs_source() { echo /dev/x; }; VERBOSITY=1 DRY_RUN=false GLOBAL_FSR_TIMEOUT_SEC=5
        PATH='$MK/fsr':\$PATH; defrag_global_xfs /x" 2>&1 | grep 'global : '
}
check "xfs_fsr tourne en LC_ALL=C : bilan global juste sous une locale étrangère" eq "$(LANG=de_DE.UTF-8 fsr_line)" "xfs_fsr global : 1 défragmenté(s), 1 déjà optimal(aux)"
# filefrag : LC_ALL=C aussi (le scan lit son texte)
mkdir -p "$MK/ff"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\nfor f; do if [[ "${LC_ALL:-}" == C ]]; then printf "%%s: 4 extents found\\n" "$f"; else printf "%%s: 4 Erweiterungen gefunden\\n" "$f"; fi; done\n' > "$MK/ff/filefrag"
chmod +x "$MK/ff/filefrag"; : > "$MK/ff/one.bin"
check "filefrag : file_extents lit une sortie en LC_ALL=C" eq "$(LANG=de_DE.UTF-8 PATH="$MK/ff:$PATH" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; file_extents '$MK/ff/one.bin'")" 4
check "filefrag : le scan lit une sortie en LC_ALL=C" eq "$(LANG=de_DE.UTF-8 PATH="$MK/ff:$PATH" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; _scan_extents '$MK/ff' '$MK/l' '$MK/s' | cut -f1")" 4
# Troncature des noms : jamais au milieu d'un caractère UTF-8, même sous une locale non UTF-8
long=$(printf 'é%.0s' $(seq 1 60))
for loc in C C.UTF-8; do
    check "troncature sous LC_ALL=$loc : séquence UTF-8 jamais coupée" bash -c "LC_ALL=$loc; source '$ROOT/AcmeFrag.sh'; load_modules; set +e; _df_prefix '/x/$long.bin' 5; printf '%s' \"\$_DF_PREFIX\" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1"
    check "troncature sous LC_ALL=$loc : nom raccourci à 42 caractères + « ... »" eq "$(bash -c "LC_ALL=$loc; source '$ROOT/AcmeFrag.sh'; load_modules; set +e; _df_prefix '/x/$long.bin' 5; printf '%s' \"\$_DF_PREFIX\"" | grep -o 'é*\.\.\.' | iconv -f UTF-8 -t UTF-32LE | wc -c)" 184
done
# Clé absente : un seul WARN par exécution même via $(t …)
( m1=""; log_init "$MK/miss2.log"; i18n_load fr; : "$(t cle_absente_y)" "$(t cle_absente_y)"; t_to m1 cle_absente_y )
check "clé absente : un seul WARN par exécution malgré les sous-shells \$(t …)" eq "$(grep -c 'cle_absente_y' "$MK/miss2.log")" 1
# Aide absente : erreur claire, code 1
check "aide absente : message clair et code 1" bash -c "cp -r '$ROOT' '$XT/nohelp' && rm -f '$XT/nohelp/locale/help.'*; out=\$('$XT/nohelp/AcmeFrag.sh' --lang fr --help 2>&1 >/dev/null); rc=\$?; [[ \$rc -eq 1 && \$out == *'aide introuvable'* ]]"
# Catalogue anglais absent : repli français, même code, un avertissement sur stderr, stdout intact
cp -r "$ROOT" "$XT/nocat" && rm -f "$XT/nocat/locale/en.msg"
nc_err=$("$XT/nocat/AcmeFrag.sh" --lang en --nope 2>&1 >/dev/null); nc_rc=$?
check "catalogue en absent : repli en français, code 2" bash -c "[[ $nc_rc -eq 2 && \$1 == *'Option inconnue : --nope'* ]]" _ "$nc_err"
check "catalogue en absent : un seul avertissement d'amorçage sur stderr" eq "$(grep -c 'Catalogue de messages illisible' <<< "$nc_err")" 1
check "catalogue en absent : stdout identique au français (--print-config)" eq "$("$XT/nocat/AcmeFrag.sh" --lang en --print-config 2>/dev/null)" "$("$ROOT/AcmeFrag.sh" --lang fr --print-config 2>/dev/null)"
# Pré-lecture de --lang : la valeur de --config n'est pas une option
check "pré-lecture : « --config --lang en » ne fixe pas la langue" eq "$(bash -c "source '$ROOT/AcmeFrag.sh'; parse_args --config --lang en; printf '%s' \"\$UI_LANG\"")" ""
# Traductions retouchées
check "anglais : « allow the root filesystem »" grep -q '^todo_root_fs=.*allow the root filesystem with ALLOW_ROOT_FS' "$ROOT/locale/en.msg"
check "anglais : « environment variable %s »" grep -q '^where_env=environment variable %s' "$ROOT/locale/en.msg"
rm -rf "$XT"
echo "délais des commandes externes"
TO="$ROOT/.timeouts"; mkdir -p "$TO/bin" "$TO/run" "$TO/scan"
# Faux outils qui ne répondent jamais (30 s) : seuls les délais d'une seconde les arrêtent
for outil in smartctl xfs_db e2freefrag findmnt lsblk; do
    printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$TO/bin/$outil"; chmod +x "$TO/bin/$outil"
done
# Durée écoulée en secondes entières (SECONDS), pour les bornes larges : une machine chargée ne doit pas faire échouer
borne() { local d=$SECONDS; "$@"; local rc=$?; BORNE_S=$((SECONDS - d)); return "$rc"; }
rwt() { RWT_RC=0; borne run_with_timeout "$@" >/dev/null 2>&1 || RWT_RC=$?; }
rwt 5 true
check "run_with_timeout : réussite transmise (0)" eq "$RWT_RC" 0
rwt 5 bash -c 'exit 7'
check "run_with_timeout : code de la commande transmis (7)" eq "$RWT_RC" 7
rwt 1 sleep 30
check "run_with_timeout : dépassement -> 124" eq "$RWT_RC" 124
check "run_with_timeout : dépassement borné (< 8 s)" test "$BORNE_S" -lt 8
rwt 1 bash -c 'trap "" TERM; sleep 30'
check "run_with_timeout : commande qui ignore SIGTERM, tuée après le délai de grâce -> 124 aussi" eq "$RWT_RC" 124
check "run_with_timeout : tuée après le délai de grâce en moins de 12 s" test "$BORNE_S" -lt 12
check "run_with_timeout : sortie de la commande préservée" eq "$(run_with_timeout 5 printf '%s' abc)" abc
( log_init "$TO/rwt.log"; run_with_timeout 1 bash -c 'sleep 30' SECRET-ARG ) >/dev/null 2>&1
check "run_with_timeout : un WARN nomme la commande et le délai" grep -qE ' WARN bash .* 1 s' "$TO/rwt.log"
check "run_with_timeout : aucun argument dans le journal" not grep -q 'SECRET-ARG' "$TO/rwt.log"
( log_init "$TO/rwt2.log"; run_with_timeout 1 env LC_ALL=C sleep 30 ) >/dev/null 2>&1
check "run_with_timeout : « env VAR=… cmd » nomme cmd" grep -qE ' WARN .*sleep' "$TO/rwt2.log"

echo "délais : configuration"
check "TIMEOUT_SMART/XFS_DB/E2FREEFRAG/FINDMNT : défauts 20 60 60 10" \
    eq "$("$ROOT/AcmeFrag.sh" --print-config 2>/dev/null | grep -E '^TIMEOUT_' | sed 's/  #.*//' | tr '\n' ' ')" "TIMEOUT_SMART=20 TIMEOUT_XFS_DB=60 TIMEOUT_E2FREEFRAG=60 TIMEOUT_FINDMNT=10 "
for k in SMART XFS_DB E2FREEFRAG FINDMNT; do
    check "TIMEOUT_$k=0 -> code 2" eq "$(rc_quiet env "ACMEFRAG_TIMEOUT_$k=0" "$ROOT/AcmeFrag.sh" --auto --dry-run /x)" 2
    check "TIMEOUT_$k=abc -> code 2" eq "$(rc_quiet env "ACMEFRAG_TIMEOUT_$k=abc" "$ROOT/AcmeFrag.sh" --auto --dry-run /x)" 2
    check "TIMEOUT_$k documenté (docs/acmefrag.md)" grep -q "TIMEOUT_$k" "$ROOT/docs/acmefrag.md"
    check "TIMEOUT_$k documenté (docs/acmefrag.fr.md)" grep -q "TIMEOUT_$k" "$ROOT/docs/acmefrag.fr.md"
done
check "TIMEOUT_SMART=0 : message de validation nomme la clé" grep -q 'TIMEOUT_SMART' <<< "$(ACMEFRAG_TIMEOUT_SMART=0 "$ROOT/AcmeFrag.sh" --auto --dry-run /x </dev/null 2>&1)"
echo "TIMEOUT_SMART=7" > "$TO/t.conf"
check "TIMEOUT_SMART lu depuis un fichier de configuration" grep -qx 'TIMEOUT_SMART=7  # --config' <<< "$("$ROOT/AcmeFrag.sh" --print-config --config "$TO/t.conf" 2>&1)"

echo "délais : smartctl, santé et surveillance"
HS8="$HST2"
rm -rf "$CO/xdg"
d=$SECONDS
PATH="$TO/bin:$PATH" ACMEFRAG_TIMEOUT_SMART=1 cons_main "$HS8" --health --format json "$OC/scan"; rc=$?
BORNE_S=$((SECONDS - d))
check "smartctl_hang_times_out : --health -> code 13" eq "$rc" 13
check "smartctl_hang_times_out : fin dans le délai (< 8 s)" test "$BORNE_S" -lt 8
check "smartctl_hang_times_out : JSON health unavailable, exit 13" eq "$(jget health < "$CO/out")/$(jget exit < "$CO/out")" unavailable/13
check "smartctl_hang_times_out : une seule ligne JSON sur stdout" eq "$(wc -l < "$CO/out")" 1
check "smartctl_hang_times_out : le délai est expliqué sur stderr" grep -q 'SMART' "$CO/err"
rm -rf "$CO/xdg"
PATH="$TO/bin:$PATH" ACMEFRAG_TIMEOUT_SMART=1 cons_main "$HS8" --health "$OC/scan"; rc=$?
check "smartctl_hang_times_out : texte -> code 13 et ligne BILAN SANTÉ sur stdout" eq "$rc/$(grep -c 'BILAN SANTÉ' "$CO/out")" 13/1
rm -rf "$CO/xdg"
# Garde-fou avant défragmentation : un smartctl muet n'est pas un refus (comme une mesure impossible)
check "garde-fou : smartctl muet -> avertissement, poursuite (code 0)" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=2; TIMEOUT_SMART=1
    disk_device() { echo /dev/fake; }; PATH='$TO/bin':\$PATH
    out=\$(check_disk_health /x 2>&1); rc=\$?; [[ \$rc -eq 0 && \$out == *'/dev/fake'* ]]"

# Surveillance : un smartctl muet ne l'arrête jamais
MT="$TO/mon"; mkdir -p "$MT"
bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=2; TIMEOUT_SMART=1 MONITOR_INTERVAL_SEC=1 AUTO_STOP_ON_ALERT=true
    LOG_OK=false; MONITOR_DIR='$MT'; PATH='$TO/bin':\$PATH
    _system_temp() { echo 30; }
    _monitor_loop /dev/fake '' true \$\$ &
    lp=\$!
    for _ in \$(seq 1 40); do [[ -f '$MT/status' ]] && break; sleep 0.5; done
    sleep 3                      # au moins un second relevé, lui aussi expiré
    kill -0 \$lp 2>/dev/null && echo vivant > '$MT/etat'
    kill \$lp 2>/dev/null; wait \$lp 2>/dev/null" > "$MT/sortie" 2>&1
check "surveillance : smartctl muet -> la boucle continue (processus vivant)" eq "$(cat "$MT/etat" 2>/dev/null)" vivant
check "surveillance : smartctl muet -> relevé écrit, valeurs NA, aucune alerte" grep -qx 'alerts=none' "$MT/status"
check "surveillance : smartctl muet -> valeurs NA" grep -qx 'bad_sectors=NA' "$MT/status"
check "surveillance : smartctl muet -> jamais de demande d'arrêt" not test -e "$MT/stop"
check "surveillance : smartctl muet -> un seul avertissement affiché" eq "$(grep -c 'SMART' "$MT/sortie")" 1
rm -rf "$MT"

echo "délais : espace libre (xfs_db, e2freefrag)"
mkdir -p "$TO/cible"
free_try() {  # free_try FS : _avg_free_extent_mo avec l'outil muet
    PATH="$TO/bin:$PATH" TIMEOUT_XFS_DB=1 TIMEOUT_E2FREEFRAG=1 bash -c "
        source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=2; LOG_OK=false
        fs_type() { echo $1; }; fs_source() { echo /dev/fake; }
        TIMEOUT_XFS_DB=1 TIMEOUT_E2FREEFRAG=1
        _avg_free_extent_mo '$TO/cible'; echo \"rc=\$?\"" 2>&1
}
d=$SECONDS; out=$(free_try xfs); BORNE_S=$((SECONDS - d))
check "xfs_db_hang_warns : avertissement nommant xfs_db" grep -q 'xfs_db' <<< "$out"
check "xfs_db_hang_warns : espace libre indisponible (code 1)" grep -qx 'rc=1' <<< "$out"
check "xfs_db_hang_warns : borné (< 8 s)" test "$BORNE_S" -lt 8
out=$(free_try ext4)
check "e2freefrag_hang_warns : avertissement nommant e2freefrag" grep -q 'e2freefrag' <<< "$out"
check "e2freefrag_hang_warns : espace libre indisponible (code 1)" grep -qx 'rc=1' <<< "$out"
rm -rf "$CO/xdg"
check "xfs_db muet : la ligne d'espace libre reste affichée comme indisponible" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=2; LOG_OK=false
    fs_type() { echo xfs; }; fs_source() { echo /dev/fake; }; TIMEOUT_XFS_DB=1; PATH='$TO/bin':\$PATH
    out=\$(display_free_space_status '$TO/cible' 2>&1); [[ \$out == *'indisponible'* ]]"

echo "délais : findmnt et lsblk (refus par défaut)"
# shellcheck disable=SC2016  # développé dans le processus testé
fm_main() {  # fm_main OUTIL : main complet, l'outil muet, cible existante
    local rc=0
    PATH="$TO/bin:$PATH" ACMEFRAG_TIMEOUT_FINDMNT=1 bash -c "
        source '$ROOT/AcmeFrag.sh'; load_modules; set +e
        ensure_root() { :; }; apply_qos() { :; }; monitor_wanted() { return 1; }
        export XDG_STATE_HOME='$TO/xdg' XDG_RUNTIME_DIR='$TO/run'
        main \"\$@\"" _ --auto --dry-run "$TO/cible" > "$TO/main.out" 2>&1 || rc=$?
    return "$rc"
}
d=$SECONDS; fm_main; rc=$?; BORNE_S=$((SECONDS - d))
check "findmnt_hang_refuses : code 10" eq "$rc" 10
check "findmnt_hang_refuses : borné (< 12 s)" test "$BORNE_S" -lt 12
check "findmnt_hang_refuses : message qui nomme le délai" grep -qi 'findmnt' "$TO/main.out"
rm -rf "$TO/xdg"
check "lsblk muet : vérification SSD refusée (fermeture par défaut)" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=2; LOG_OK=false
    fs_source() { echo /dev/fake; }; TIMEOUT_FINDMNT=1; PATH='$TO/bin':\$PATH
    out=\$(check_ssd_warning '$TO/cible' 2>&1); rc=\$?; [[ \$rc -eq 1 && \$out == *lsblk* ]]"
check "lsblk muet : disk_device propage l'échec" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; LOG_OK=false
    fs_source() { echo /dev/fake; }; TIMEOUT_FINDMNT=1; PATH='$TO/bin':\$PATH
    disk_device '$TO/cible' >/dev/null 2>&1; [[ \$? -eq 124 ]]"
check "findmnt muet : le menu des montages est vide, sans blocage" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; LOG_OK=false
    fs_devno() { echo 1:1; }; TIMEOUT_FINDMNT=1; PATH='$TO/bin':\$PATH
    [[ -z \$(detect_available_disks 2>/dev/null) ]]"
check "--health : findmnt muet -> code 13" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; LOG_OK=false; VERBOSITY=0
    fs_source() { echo /dev/fake; }; TIMEOUT_FINDMNT=1; PATH='$TO/bin':\$PATH
    mkdir -p '$TO/h'; STATE_DIR='$TO/h'
    run_health_check '$TO/cible' >/dev/null 2>&1; [[ \$? -eq 13 ]]"

echo "délais : tous les appels passent par run_with_timeout"
# Toute ligne de code (hors commentaire) qui lance l'un de ces outils doit passer par run_with_timeout
# (« command -v » et les listes de noms d'outils ne sont pas des appels).
sans_garde=$(for f in "$ROOT"/lib/*.sh "$ROOT/AcmeFrag.sh"; do
        sed -E 's/[[:space:]]+#.*$//' "$f" | grep -nE '(^|[^[:alnum:]_./-])(smartctl|xfs_db|e2freefrag|findmnt|lsblk)([[:space:]]|$)' \
            | grep -vE '^[0-9]+:[[:space:]]*#|run_with_timeout|command -v|REQUIRED_TOOLS|echo "|\(t |for tool in' | sed "s|^|${f#"$ROOT"/}:|" || true
    done)
check "aucun appel nu à smartctl, xfs_db, e2freefrag, findmnt, lsblk" eq "$sans_garde" ""
check "smartctl, xfs_db, e2freefrag, findmnt, lsblk : appels gardés trouvés" \
    test "$(cat "$ROOT"/lib/*.sh | grep -cE 'run_with_timeout[^#]*(smartctl|xfs_db|e2freefrag|findmnt|lsblk)')" -ge 8
check "xfs_fsr et e4defrag ne sont pas sous timeout (longs par nature, déjà surveillés)" \
    not grep -qE 'run_with_timeout[^#]*(xfs_fsr|e4defrag)' "$ROOT"/lib/*.sh
check "timeout dans les deux listes d'outils requis" bash -c "source '$ROOT/AcmeFrag.sh'; [[ \" \${REQUIRED_TOOLS[*]} \" == *' timeout '* && \" \${REQUIRED_TOOLS_HEALTH[*]} \" == *' timeout '* ]] || { load_modules; [[ \" \${REQUIRED_TOOLS[*]} \" == *' timeout'* && \" \${REQUIRED_TOOLS_HEALTH[*]} \" == *' timeout'* ]]; }"

echo "version de bash"
old_bash() { local rc=0; ACMEFRAG_TEST_BASH_VERSION="$1" "$ROOT/AcmeFrag.sh" --version >"$TO/bash.out" 2>&1 </dev/null || rc=$?; echo "$rc"; }
check "old_bash_refused : bash 4.3 -> code 3" eq "$(old_bash '4 3')" 3
check "old_bash_refused : bash 3.2 -> code 3" eq "$(old_bash '3 2')" 3
check "old_bash_refused : un seul message, FR et EN, version trouvée" eq "$(wc -l < "$TO/bash.out")/$(grep -c '4\.4' "$TO/bash.out")/$(grep -c 'bash 3\.2\|3\.2' "$TO/bash.out")" 1/1/1
check "old_bash_refused : message en français et en anglais" bash -c "grep -q 'requis' '$TO/bash.out' && grep -q 'required' '$TO/bash.out'"
check "bash 4.4 accepté" eq "$(old_bash '4 4')" 0
check "bash 5.2 accepté" eq "$(old_bash '5 2')" 0
check "bash réel : sans variable d'essai, la vraie version décide" eq "$(rc_quiet "$ROOT/AcmeFrag.sh" --version)" 0
check "version de bash : contrôle en tête de fichier, avant tout source" bash -c "
    n=\$(grep -n 'BASH_VERSINFO' '$ROOT/AcmeFrag.sh' | head -n1 | cut -d: -f1)
    s=\$(grep -nE '^[[:space:]]*(source|\\.)[[:space:]]|^set -' '$ROOT/AcmeFrag.sh' | head -n1 | cut -d: -f1)
    [[ -n \$n && -n \$s && \$n -lt \$s ]]"
rm -rf "$TO"

echo "tour de correction 1 : garde de bash, racine, Ctrl+C, bornes"
TO="$ROOT/.timeouts2"; mkdir -p "$TO/bin" "$TO/cible"
for outil in lsblk findmnt; do printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$TO/bin/$outil"; chmod +x "$TO/bin/$outil"; done
bv() { bash -c "source '$ROOT/AcmeFrag.sh'; if _bash_version_refused \"\$@\" 2>/dev/null; then echo 0; else echo 1; fi" _ "$@"; }
check "bash_guard : vrai bash trop ancien, la valeur d'essai « 5 0 » ne le sauve pas" eq "$(bv 3 2 '5 0')" 0
check "bash_guard : vrai 4.3, « 9 9 » ne le sauve pas" eq "$(bv 4 3 '9 9')" 0
check "bash_guard : vrai 5.2, essai « 4 3 » refuse" eq "$(bv 5 2 '4 3')" 0
check "bash_guard : essai « abc » ignoré" eq "$(bv 5 2 'abc')" 1
check "bash_guard : essai « 4 3x » ignoré" eq "$(bv 5 2 '4 3x')" 1
check "bash_guard : essai vide ignoré" eq "$(bv 5 2 '')" 1
check "bash_guard : 4.4 accepté" eq "$(bv 4 4 '4 4')" 1
check "bash_guard : « abc » en production : accepté (code 0)" eq "$(ACMEFRAG_TEST_BASH_VERSION=abc rc_quiet "$ROOT/AcmeFrag.sh" --version)" 0
# shellcheck disable=SC2016  # texte littéral cherché ou écrit tel quel
check "bash_guard : le vrai BASH_VERSINFO est lu" grep -q '_bash_version_refused "${BASH_VERSINFO\[0\]' "$ROOT/AcmeFrag.sh"

# Fermeture par défaut : findmnt qui échoue pour la cible seulement
# shellcheck disable=SC2016  # texte littéral cherché ou écrit tel quel
printf '#!/usr/bin/env bash\nfor a; do [[ "$a" == / ]] && { echo "  8:1"; exit 0; }; done\nexit 1\n' > "$TO/bin/findmnt"
check "root_fs_empty_refuses : devno de la cible vide -> refus" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; LOG_OK=false; PATH='$TO/bin':\$PATH
    check_not_root_fs '$TO/cible' >/dev/null 2>&1; [[ \$? -eq 1 ]]"
check "root_fs_empty_refuses : ALLOW_ROOT_FS n'autorise pas une valeur inconnue" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; LOG_OK=false; ALLOW_ROOT_FS=true; PATH='$TO/bin':\$PATH
    check_not_root_fs '$TO/cible' >/dev/null 2>&1; [[ \$? -eq 1 ]]"
check "findmnt en échec : vérification SSD refusée (source inconnue)" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; LOG_OK=false; PATH='$TO/bin':\$PATH
    check_ssd_warning '$TO/cible' >/dev/null 2>&1; [[ \$? -eq 1 ]]"
printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$TO/bin/findmnt"

# Ctrl+C / SIGTERM : l'outil enveloppé reste dans le groupe du terminal
cat > "$TO/int.sh" <<EOS
source '$ROOT/AcmeFrag.sh'; load_modules; set +e; LOG_OK=false
trap 'exit 143' TERM
run_with_timeout 8 sleep 30
exit 99
EOS
setsid bash "$TO/int.sh" > /dev/null 2>&1 &
ipid=$!
sleep 1
d=$SECONDS; kill -TERM -- "-$ipid" 2>/dev/null; wait "$ipid"; irc=$?; BORNE_S=$((SECONDS - d))
check "sigint_during_timeout : signal du groupe -> 143" eq "$irc" 143
check "sigint_during_timeout : rendu en moins de 3 s (pas à l'échéance du délai)" test "$BORNE_S" -lt 3

# check_disk_health : lsblk muet -> refus
check "garde-fou : lsblk muet -> refus (fermeture par défaut)" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=2; LOG_OK=false; TIMEOUT_FINDMNT=1
    printf '#!/usr/bin/env bash\necho /dev/fake1\n' > '$TO/bin/findmnt'
    PATH='$TO/bin':\$PATH
    out=\$(check_disk_health '$TO/cible' 2>&1); rc=\$?; [[ \$rc -eq 1 && \$out == *lsblk* ]]"
printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$TO/bin/findmnt"
# --health : message de délai seulement sur un vrai délai
check "--health : disque introuvable (pas un délai) -> 13, sans « ne répond pas »" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=1; LOG_OK=false
    disk_device() { return 1; }; STATE_DIR='$TO'
    out=\$(run_health_check '$TO/cible' 2>&1); rc=\$?
    [[ \$rc -eq 13 && \$out != *'ne répond pas'* && \$out == *'introuvable'* ]]"
check "--health : lsblk qui expire (124) -> message de délai" bash -c "
    source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=1; LOG_OK=false
    disk_device() { return 124; }; STATE_DIR='$TO'
    out=\$(run_health_check '$TO/cible' 2>&1); rc=\$?
    [[ \$rc -eq 13 && \$out == *'ne répond pas'* ]]"

# Bornes des délais
for k in SMART XFS_DB E2FREEFRAG FINDMNT; do
    check "TIMEOUT_$k=3601 -> code 2" eq "$(rc_quiet env "ACMEFRAG_TIMEOUT_$k=3601" "$ROOT/AcmeFrag.sh" --auto --dry-run /x)" 2
    check "TIMEOUT_$k=3600 accepté par la validation" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; LOG_OK=false; TIMEOUT_$k=3600; validate_config"
done
check "TIMEOUT_SMART=99999999999999999999 -> code 2 (pas de débordement)" eq "$(rc_quiet env ACMEFRAG_TIMEOUT_SMART=99999999999999999999 "$ROOT/AcmeFrag.sh" --auto --dry-run /x)" 2
check "TIMEOUT_SMART=3601 : message de plage" grep -q 'entre 1 et 3600' <<< "$(ACMEFRAG_TIMEOUT_SMART=3601 "$ROOT/AcmeFrag.sh" --auto --dry-run /x </dev/null 2>&1)"

# Journal : un seul WARN par exécution pour les relevés manqués, puis un bilan
printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$TO/bin/smartctl"; chmod +x "$TO/bin/smartctl"
MT="$TO/mon"; mkdir -p "$MT"
bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=0; TIMEOUT_SMART=1 MONITOR_INTERVAL_SEC=1 AUTO_STOP_ON_ALERT=true
    log_init '$MT/m.log'; MONITOR_DIR='$MT'; PATH='$TO/bin':\$PATH
    _system_temp() { echo 30; }
    _monitor_loop /dev/fake '' true \$\$ &
    lp=\$!
    sleep 8
    kill \$lp; wait \$lp 2>/dev/null" > /dev/null 2>&1
check "smart_poll_warn_once : un seul WARN nommant smartctl malgré plusieurs relevés" eq "$(grep -c 'smartctl' "$MT/m.log")" 1
check "smart_poll_warn_once : bilan des relevés sautés en fin de surveillance" grep -qE ' WARN .* [2-9][0-9]* ' "$MT/m.log"
check "smart_poll_warn_once : jamais de demande d'arrêt" not test -e "$MT/stop"

# getent borné, ancien chemin de journal retiré des docs
check "getent : jamais appelé directement (tout passe par _getent)" eq "$(grep -nE '(^|[^_[:alnum:]])getent[[:space:]]+(passwd|group)' "$ROOT/AcmeFrag.sh" "$ROOT"/lib/*.sh | grep -vc ':[[:space:]]*#')" 0
check "getent : _getent est sous timeout --kill-after=5 10" grep -q 'timeout --kill-after=5 10 getent' "$ROOT/AcmeFrag.sh"
check "docs : plus de <state>/reports/acmefrag_<date>.log" not grep -rq 'acmefrag_<' "$ROOT/docs"
check "run_with_timeout : --foreground (Ctrl+C atteint l'outil)" grep -q 'timeout --foreground --kill-after=5' "$ROOT/lib/common.sh"
rm -rf "$TO"

echo "exemple de configuration"
# Chaque clé de la liste blanche a une ligne « # CLE=défaut » dans acmefrag.conf.example,
# avec la valeur par défaut de config.sh ; aucune ligne active, aucune clé en trop.
EX="$ROOT/acmefrag.conf.example"
ex_mismatch=""
if [[ -f "$EX" ]]; then
    # Défauts pris dans un sous-shell neuf : les tests précédents ont pu modifier les variables
    exdef=$( config_set_defaults
        for k in "${CONFIG_KEYS[@]}"; do
            if _config_in_list "$k" "${CONFIG_LIST_KEYS[@]}"; then
                declare -n _ref="$k"; printf '%s=%s\n' "$k" "${_ref[*]-}"; unset -n _ref
            else printf '%s=%s\n' "$k" "${!k}"; fi
        done )
    for k in "${CONFIG_KEYS[@]}"; do
        n=$(grep -cE "^# ${k}=" "$EX")
        got=$(grep -E "^# ${k}=" "$EX" | head -n1); got="${got#"# ${k}="}"
        want=$(grep -E "^${k}=" <<< "$exdef"); want="${want#"${k}="}"
        { [[ "$n" == 1 && "$got" == "$want" ]]; } || ex_mismatch+=" $k"
    done
else ex_mismatch=" (fichier absent)"; fi
check "example_conf_matches_defaults : fichier présent" test -f "$EX"
check "example_conf_matches_defaults : clés et défauts identiques (écarts :${ex_mismatch})" test -z "$ex_mismatch"
extra=$(grep -oE '^# [A-Z][A-Z0-9_]*=' "$EX" 2>/dev/null | sed -e 's/^# //' -e 's/=$//' | while read -r k; do _config_is_key "$k" || printf '%s ' "$k"; done)
check "example_conf_matches_defaults : aucune clé inconnue (${extra})" test -z "$extra"
check "example_conf_matches_defaults : aucune ligne active (tout est commenté)" not grep -qE '^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=' "$EX"

echo "vague de corrections finales"
FW="$ROOT/.fw"; mkdir -p "$FW/bin" "$FW/sbin"
: > "$FW/vide.conf"
# --- PATH explicite (outils de /usr/sbin)
check "compute_safe_path : root -> PATH fixe, celui de l'appelant ignoré" \
    eq "$(compute_safe_path 0 /tmp/evil:/usr/bin /x)" "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
check "compute_safe_path : hors root -> PATH gardé, sbin ajoutés à la fin" \
    eq "$(compute_safe_path 1000 /usr/bin:/bin /usr/local/sbin:/usr/sbin:/sbin)" "/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin"
check "compute_safe_path : hors root -> pas de doublon, ordre de l'appelant gardé" \
    eq "$(compute_safe_path 1000 /usr/sbin:/usr/bin /usr/local/sbin:/usr/sbin:/sbin)" "/usr/sbin:/usr/bin:/usr/local/sbin:/sbin"
check "compute_safe_path : hors root, liste vide -> PATH inchangé" eq "$(compute_safe_path 1000 /usr/bin:/bin '')" "/usr/bin:/bin"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FW/sbin/filefrag"; chmod +x "$FW/sbin/filefrag"
sudo_avant=$(wc -l < "$SUDO_LOG")
check "PATH sans sbin : filefrag trouvé dans le dossier ajouté -> pas de code 3 (relance sudo atteinte)" \
    eq "$(rc_of run_nopath filefrag env ACMEFRAG_TEST_SBIN="$FW/sbin" "$ROOT/AcmeFrag.sh" /x --auto --dry-run)" 97
check "PATH sans sbin : le faux sudo a bien été atteint" eq "$(( $(wc -l < "$SUDO_LOG") - sudo_avant ))" 1
head -n "$sudo_avant" "$SUDO_LOG" > "$FW/sudo.base"; cat "$FW/sudo.base" > "$SUDO_LOG"   # témoin vérifié : retiré du journal d'isolation
check "PATH sans sbin ni dossier ajouté : filefrag absent -> code 3" \
    eq "$(rc_of run_nopath filefrag env ACMEFRAG_TEST_SBIN= "$ROOT/AcmeFrag.sh" /x --auto --dry-run)" 3

# --- I4 : find qui sort en erreur (fichier disparu pendant le parcours) ne coupe pas la passe
FZ="$FW/find"; mkdir -p "$FZ/bin" "$FZ/cible"; : > "$FZ/appels"
cat > "$FZ/bin/find" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$FZ/appels"
case " \$* " in *" -maxdepth 0 "*) [[ -z "\${FIND_NO_RACE:-}" ]] || [[ " \$* " != *" -ignore_readdir_race "* ]] ;  exit \$? ;; esac
printf '1:1 1 100 %s\0' "$FZ/cible/a.bin"
exit "\${FIND_RC:-0}"
EOF
chmod +x "$FZ/bin/find"
scan_rc() {   # $1 = code de find ; set -Eeuo pipefail comme le vrai programme
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set -Eeuo pipefail; trap 'exit 1' ERR; LOG_OK=false; VERBOSITY=1
        PATH='$FZ/bin':\$PATH FIND_RC=$1 scan_filesystem '$FZ/cible' '$FZ/r.csv'; echo FIN" 2>&1
}
out=$(scan_rc 1)
check "I4 find sort en 1 : la passe continue jusqu'au bout" grep -q '^FIN$' <<< "$out"
check "I4 find sort en 1 : un avertissement nomme le code" grep -q 'find a rendu le code 1' <<< "$out"
out=$(scan_rc 0)
check "I4 find sort en 0 : aucun avertissement" not grep -q 'find a rendu' <<< "$out"
check "I4 find : -ignore_readdir_race demandé quand il est pris en charge" grep -q -- '-ignore_readdir_race -xdev' "$FZ/appels"
: > "$FZ/appels"; FIND_NO_RACE=1 scan_rc 0 >/dev/null
check "I4 find sans -ignore_readdir_race : l'option n'est pas passée au parcours" not grep -q -- '-ignore_readdir_race -xdev' "$FZ/appels"
mkdir -p "$FZ/vrai"; printf 'x' > "$FZ/vrai/f.bin"
check "I4 vrai find : l'option est acceptée (le scan réussit)" \
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set -Eeuo pipefail; LOG_OK=false; scan_filesystem '$FZ/vrai' '$FZ/v.csv' >/dev/null 2>&1"

# --- ACMEFRAG_QOS_APPLIED hérité : n'empêche plus le bridage ; le bandeau dit la vérité
QZ="$FW/qos"; mkdir -p "$QZ/bin"; : > "$QZ/appels"
printf '#!/usr/bin/env bash\nprintf "nice %%s\\n" "$*" >> "%s"\nexit 0\n' "$QZ/appels" > "$QZ/bin/nice"
chmod +x "$QZ/bin/nice"
qos_run() {   # $1 = préambule, puis apply_qos --auto /x ; nice est un bouchon qui note ses arguments
    : > "$QZ/appels"
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; PATH='$QZ/bin':\$PATH; QOS_ENABLE=true QOS_NICE=19 QOS_IO_CLASS=3; $1; apply_qos --auto /x" >/dev/null 2>&1
}
ACMEFRAG_QOS_APPLIED=1 qos_run ':'
check "ACMEFRAG_QOS_APPLIED hérité de l'environnement : le bridage est quand même appliqué" grep -q '^nice -n 19' "$QZ/appels"
check "relancement sous nice : marqueur interne --qos-applied en argument" grep -q -- '--qos-applied --auto /x' "$QZ/appels"
qos_run 'CLI_QOS_APPLIED=true'
check "marqueur --qos-applied : pas de second relancement" eq "$(wc -c < "$QZ/appels")" 0
qos_run 'QOS_ENABLE=false'
check "QOS_ENABLE=false : pas de relancement" eq "$(wc -c < "$QZ/appels")" 0
check "parse_args : --qos-applied accepté et noté" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; parse_args --qos-applied --auto /x; [[ \$CLI_QOS_APPLIED == true && \$CLI_MODE == auto ]]"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\necho "${FAKE_NICE:-0}"\n' > "$QZ/bin/nice"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\necho "${FAKE_IONICE:-none: prio 4}"\n' > "$QZ/bin/ionice"
chmod +x "$QZ/bin/ionice"
qos_text() { bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; PATH='$QZ/bin':\$PATH; QOS_ENABLE=${1:-true} QOS_NICE=19 QOS_IO_CLASS=3; qos_describe"; }
check "bandeau : nice et classe d'E/S réellement en vigueur -> « nice 19 + ionice -c3 »" eq "$(FAKE_NICE=19 FAKE_IONICE=idle qos_text)" "nice 19 + ionice -c3"
check "bandeau : bridage demandé mais pas en vigueur -> non appliqué, valeurs réelles" eq "$(FAKE_NICE=0 FAKE_IONICE='none: prio 4' qos_text)" "non appliquée (nice 0, classe d'E/S ?)"
check "bandeau : nice bon mais E/S non idle -> non appliqué" eq "$(FAKE_NICE=19 FAKE_IONICE='best-effort: prio 4' qos_text)" "non appliquée (nice 19, classe d'E/S 2)"
check "bandeau : QOS_ENABLE=false -> désactivée" eq "$(FAKE_NICE=19 FAKE_IONICE=idle qos_text false)" "désactivée"
check "bandeau : la variable d'environnement ne change rien au bandeau" eq "$(ACMEFRAG_QOS_APPLIED=1 FAKE_NICE=0 FAKE_IONICE=none qos_text)" "non appliquée (nice 0, classe d'E/S ?)"

# --- getent : une consultation par exécution, sous délai
GZ="$FW/getent"; mkdir -p "$GZ/bin"; : > "$GZ/appels"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\necho "$*" >> "%s"\ncase "$1" in group) echo "g:x:$2:" ;; passwd) if [[ -n "${2:-}" ]]; then echo "u:x:1000:1000::/home/faux:/bin/sh"; fi ;; esac\n' "$GZ/appels" > "$GZ/bin/getent"
chmod +x "$GZ/bin/getent"
out=$(bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; PATH='$GZ/bin':\$PATH; SUDO_UID=$(id -u) SUDO_GID=$(id -g)
    for i in 1 2 3 4 5 6; do _trusted_owner_load; done; echo \"\$TRUSTED_UID \$TRUSTED_GID\"")
check "trusted_owner : l'annuaire n'est consulté qu'une fois (groupe + comptes) pour 6 appels" eq "$(wc -l < "$GZ/appels")" 2
check "trusted_owner : résultat inchangé (utilisateur sudo propriétaire du code, groupe privé)" eq "$out" "$(id -u) $(id -g)"
: > "$GZ/appels"
out=$(bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; PATH='$GZ/bin':\$PATH; SUDO_USER=u
    sudo_home_load; sudo_home_load; sudo_home_load; echo \"\$SUDO_HOME\"")
check "sudo_home_load : un seul getent pour trois appels" eq "$(wc -l < "$GZ/appels")" 1
check "sudo_home_load : dossier personnel lu" eq "$out" /home/faux
: > "$GZ/appels"
bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; PATH='$GZ/bin':\$PATH; SUDO_USER=u SUDO_UID=$(id -u) SUDO_GID=$(id -g)
    is_root() { return 0; }; root_may_use() { return 0; }
    config_load '$FW/vide.conf' >/dev/null 2>&1; config_user_file >/dev/null; config_user_file >/dev/null; _state_resolve; _state_resolve" >/dev/null 2>&1
check "config + état : le dossier personnel de SUDO_USER n'est demandé qu'une fois" eq "$(grep -c '^passwd u$' "$GZ/appels")" 1

# --- _config_warn : règles de la console (pas d'émoji, -q, journal)
printf 'INCONNUE=1\n' > "$FW/inconnue.conf"
w=$(config_load "$FW/inconnue.conf" 2>&1 >/dev/null)
check "_config_warn : marque « ! », aucun émoji" eq "$(grep -c '^! ' <<< "$w")/$(grep -c '⚠' <<< "$w")" "1/0"
w=$(VERBOSITY=0; config_load "$FW/inconnue.conf" 2>&1 >/dev/null)
check "_config_warn : -q masque un avertissement sans enjeu de sécurité" eq "$w" ""
w=$(bash -c "$(rootsrc ru.conf); VERBOSITY=0; ACMEFRAG_SYSTEM_CONF=/nonexistent ACMEFRAG_USER_CONF='$CF/ru.conf' config_load" 2>&1 >/dev/null)
check "_config_warn : -q n'efface pas l'avertissement de sécurité (fichier non fiable ignoré)" grep -q 'ru.conf ignoré' <<< "$w"
bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; VERBOSITY=0; config_load '$FW/inconnue.conf' 2>/dev/null; log_init '$FW/cfg.log'; config_replay_log; config_replay_log"
check "_config_warn : écrit au journal une fois qu'il est ouvert (même sous -q), une seule fois" eq "$(grep -c ' WARN .*INCONNUE' "$FW/cfg.log")" 1
w=$(bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; CONFIG_QUIET=1; config_load '$FW/inconnue.conf'; config_flush_warnings" 2>&1)
check "_config_warn : tampon CONFIG_QUIET rejoué avec la même marque" grep -q '^! ' <<< "$w"

# --- --print-config : note hors root
pc=$("$ROOT/AcmeFrag.sh" --print-config 2>&1 >/dev/null)
check "print-config hors root : note sur stderr (vue du compte courant)" grep -q 'sudo acmefrag --print-config' <<< "$pc"
check "print-config : la note ne pollue pas stdout" eq "$("$ROOT/AcmeFrag.sh" --print-config 2>/dev/null | grep -c '^Note')" 0
check "print-config -q : pas de note" eq "$("$ROOT/AcmeFrag.sh" --print-config -q 2>&1 >/dev/null)" ""

# --- LOG_WRITES / LOG_SIZE hostiles : lib/output.sh seul (le test mord si l'affectation redevient conditionnelle)
LW="$FW/lw"; mkdir -p "$LW"
# shellcheck disable=SC2016  # valeurs hostiles littérales
LOG_WRITES='a[$(touch '"$LW"'/PWN)]' LOG_SIZE='a[$(touch '"$LW"'/PWN2)]' bash -c "source '$ROOT/lib/output.sh'; log_init '$LW/y.log'; log_write INFO a; log_write INFO b" >/dev/null 2>&1
check "output.sh seul : LOG_WRITES / LOG_SIZE hostiles hérités : rien n'est exécuté" bash -c "! ls '$LW'/PWN* >/dev/null 2>&1"
check "output.sh seul : le journal est tout de même écrit" eq "$(grep -c ' INFO ' "$LW/y.log")" 2

# --- descripteurs : l'outil de défragmentation n'hérite ni du CSV (fd 3) ni du fd du bilan JSON
FDT="$FW/fd"; mkdir -p "$FDT"
# shellcheck disable=SC2016  # développé par l'outil de sonde
printf '#!/usr/bin/env bash\nfor n in 3 "$1"; do [[ -e /proc/$$/fd/$n ]] && echo "open$n"; done\necho done\n' > "$FDT/sonde.sh"; chmod +x "$FDT/sonde.sh"
bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; monitor_should_stop() { return 1; }
    exec 3< '$ROOT/AcmeFrag.sh'; exec {JSON_FD}>&1
    run_watched '$FDT/out' '$FDT/sonde.sh' \"\$JSON_FD\"" >/dev/null 2>&1
check "run_watched : l'outil n'hérite ni du fd 3 ni du fd du bilan JSON" eq "$(tr '\n' ' ' < "$FDT/out")" "done "

# --- CI : droits minimaux
check "CI : permissions: contents: read" bash -c "grep -qE '^permissions:' '$ROOT/.github/workflows/ci.yml' && grep -qE '^  contents: read' '$ROOT/.github/workflows/ci.yml'"

# --- resolve_target : findmnt muet sur la cible par défaut -> refus de sécurité (10), pas « aucune cible » (2)
check "resolve_target : findmnt sans réponse sur DEFAULT_TARGET -> code 10" bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; CLI_TARGET=''; DEFAULT_TARGET='$FW'; fs_devno() { echo ''; }; (resolve_target auto) >/dev/null 2>&1; [[ \$? -eq 10 ]]"


# --- m1 : en root, les avertissements de configuration sortent une seule fois (le relancement
#     sous nice/ionice ne les répète pas). is_root est bouchonné ; nice note ses appels et n'exécute rien.
M1="$FW/m1"; mkdir -p "$M1/bin" "$M1/etat"
printf '#!/usr/bin/env bash\nprintf "nice %%s\\n" "$*" >> "%s"\nexit 0\n' "$M1/appels" > "$M1/bin/nice"
chmod +x "$M1/bin/nice"
printf 'INCONNUE=1\n' > "$M1/inconnue.conf"
m1_main() {   # arguments de main ; stderr seul est rendu ; le premier point après apply_qos met fin au processus
    : > "$M1/appels"
    # shellcheck disable=SC2069  # stderr seul, voulu
    bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e
        load_modules() { config_set_defaults; }
        is_root() { return 0; }; ensure_root() { :; }; check_dependencies() { :; }
        json_stdout_begin() { exit 0; }
        export PATH='$M1/bin':\$PATH ACMEFRAG_STATE_DIR='$M1/etat'
        main \"\$@\"" _ "$@" 2>&1 >/dev/null
}
check "m1 root : avant le relancement, aucun avertissement de configuration n'est affiché" eq "$(m1_main --config "$M1/inconnue.conf" /x | grep -c '^! ')" 0
check "m1 root : le relancement sous nice a bien lieu (cas de test valide)" grep -q -- '--qos-applied' "$M1/appels"
check "m1 root : processus relancé (--qos-applied) : l'avertissement sort une fois" eq "$(m1_main --qos-applied --config "$M1/inconnue.conf" /x | grep -c '^! ')" 1
check "m1 root : QoS désactivée (pas de relancement) : l'avertissement sort une fois" eq "$(m1_main --no-qos --config "$M1/inconnue.conf" /x | grep -c '^! ')" 1
# variables 4.x exportées : retirées de l'environnement, et la liste suit la relance (--legacy-env)
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\nprintf "nice dry=%%s %%s\\n" "${DRY_RUN-unset}" "$*" >> "%s"\nexit 0\n' "$M1/appels" > "$M1/bin/nice"
check "m1 root : DRY_RUN exporté (false) + -n : pas de refus avant la relance" eq "$(DRY_RUN=false INTEL_THRESHOLD_MO=999 m1_main -n /x | grep -c "n'est pas lu dans l'environnement")" 0
check "m1 root : le relancement ne reçoit plus DRY_RUN (retiré de l'environnement)" grep -q 'nice dry=unset ' "$M1/appels"
check "m1 root : le relancement reçoit la liste des variables 4.x trouvées" grep -q -- '--legacy-env INTEL_THRESHOLD_MO,DRY_RUN' "$M1/appels"
m1o=$(m1_main --qos-applied --legacy-env DRY_RUN,INTEL_THRESHOLD_MO -n /x)
check "m1 root : processus relancé : -n accepté, un seul avertissement qui cite les deux variables" eq "$(grep -c '^! ' <<< "$m1o")/$(grep -c "DRY_RUN -> --dry-run.*INTEL_THRESHOLD_MO -> ACMEFRAG_INTEL_THRESHOLD_MO" <<< "$m1o")" "1/1"
check "m1 root : processus relancé : -n ne devient pas un refus" eq "$(grep -c "n'est pas lu dans l'environnement" <<< "$m1o")" 0
check "m1 : --legacy-env ne retient que les noms 4.x connus" eq "$(m1_main --qos-applied --legacy-env PATH,HOME,FOO -n /x | grep -c '^! ')" 0
check "m1 : variable 4.x exportée : retirée de l'environnement des processus fils" \
    eq "$(DRY_RUN='' INTEL_THRESHOLD_MO=5 bash -c "source '$ROOT/AcmeFrag.sh'; set +e; export DRY_RUN INTEL_THRESHOLD_MO; config_legacy_env_scan; bash -c 'echo \${DRY_RUN-unset}/\${INTEL_THRESHOLD_MO-unset}'")" "unset/unset"

# m2 : l'élévation par sudo transmet la liste des variables 4.x trouvées (--legacy-env), comme --lang
: > "$SUDO_LOG"
INTEL_THRESHOLD_MO=999 ACMEFRAG_FORCE_SSD=1 "$ROOT/AcmeFrag.sh" /x --auto --dry-run </dev/null >/dev/null 2>&1
check "m2 sudo : la relance reçoit --legacy-env avec les noms trouvés (4.x et préfixés)" grep -q -- '--lang [a-z]* --legacy-env INTEL_THRESHOLD_MO,ACMEFRAG_FORCE_SSD ' "$SUDO_LOG"
: > "$SUDO_LOG"
"$ROOT/AcmeFrag.sh" /x --auto --dry-run </dev/null >/dev/null 2>&1
check "m2 sudo : sans variable 4.x, pas de --legacy-env" test "$(grep -c -- '--legacy-env' "$SUDO_LOG")" = 0
check "m2 sudo : le faux sudo a bien été appelé (cas valide)" test -s "$SUDO_LOG"
: > "$SUDO_LOG"

# --- m2 : annuaire muet pour « group » (délai ou erreur) : groupe jamais jugé privé
M2="$FW/m2"; mkdir -p "$M2/bin"
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\ncase "$1" in group) exit "${FAKE_GROUP_RC:-0}" ;; passwd) echo "u:x:1000:1000::/home/u:/bin/sh" ;; esac\n' > "$M2/bin/getent"
chmod +x "$M2/bin/getent"
m2_private() { FAKE_GROUP_RC="${1:-0}" bash -c "source '$ROOT/AcmeFrag.sh'; set +e; PATH='$M2/bin':\$PATH; _private_group 1000 1000"; }
check "m2 getent group expire (124) : groupe non privé" not m2_private 124
check "m2 getent group : gid inconnu (2) : groupe non privé" not m2_private 2
# shellcheck disable=SC2016  # développé par le faux outil
printf '#!/usr/bin/env bash\ncase "$1" in group) echo "g:x:1000:" ;; passwd) echo "u:x:1000:1000::/home/u:/bin/sh" ;; esac\n' > "$M2/bin/getent"
check "m2 annuaire complet, groupe sans autre membre : groupe privé (inchangé)" m2_private 0

# --- m3 : la surveillance ne garde ni stdout ni le fd du bilan JSON ouverts après son arrêt
M3="$FW/m3"; mkdir -p "$M3"
m3_start=$SECONDS
bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; MONITOR_DIR=\$(mktemp -d '$M3/mon.XXXXXX'); MONITOR_INTERVAL_SEC=20
    exec {JSON_FD}>&1
    _monitor_loop none '' false \$\$ & p=\$!; sleep 1; kill \$p; wait \$p" 2>/dev/null | cat > /dev/null
check "m3 surveillance arrêtée : la sortie standard se ferme tout de suite (pas d'attente de l'intervalle)" test $((SECONDS - m3_start)) -lt 5

# --- m7 : bornes de QOS_NICE et bandeau fidèle quand le parent a déjà un nice
check "m7 QOS_NICE > 19 refusé (code d'usage)" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; QOS_NICE=20; ! validate_config 2>/dev/null"
check "m7 QOS_NICE démesuré refusé sans débordement" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; QOS_NICE=99999999999999999999; ! validate_config 2>/dev/null"
check "m7 QOS_NICE 0 et 19 acceptés" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; QOS_NICE=0; validate_config && QOS_NICE=19 && validate_config"
check "QOS_IO_CLASS 1 (temps réel) refusé" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; QOS_IO_CLASS=1; ! validate_config 2>/dev/null"
check "QOS_IO_CLASS 0 et 4 refusés" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; QOS_IO_CLASS=0; ! validate_config 2>/dev/null && QOS_IO_CLASS=4 && ! validate_config 2>/dev/null"
check "QOS_IO_CLASS 2 et 3 acceptés" bash -c "source '$ROOT/lib/common.sh'; ACMEFRAG_HOME='$ROOT'; source '$ROOT/config.sh'; config_set_defaults; QOS_IO_CLASS=2; validate_config && QOS_IO_CLASS=3 && validate_config"
check "QOS_IO_CLASS=1 : code 2 en ligne de commande" bash -c "ACMEFRAG_QOS_IO_CLASS=1 '$ROOT/AcmeFrag.sh' --print-config >/dev/null 2>&1; [[ \$? -eq 2 ]]"
qos_text_n() { bash -c "source '$ROOT/AcmeFrag.sh'; load_modules; set +e; PATH='$QZ/bin':\$PATH; QOS_ENABLE=true QOS_NICE=$1 QOS_IO_CLASS=3; qos_describe"; }
check "m7 bandeau : parent déjà à nice 5, QOS_NICE=10 -> nice 15 : appliqué, valeur réelle" eq "$(FAKE_NICE=15 FAKE_IONICE=idle qos_text_n 10)" "nice 15 + ionice -c3"
check "m7 bandeau : nice réel inférieur au demandé -> non appliqué" eq "$(FAKE_NICE=5 FAKE_IONICE=idle qos_text_n 10)" "non appliquée (nice 5, classe d'E/S 3)"

echo "isolation"
check "aucun appel à sudo pendant les tests" eq "$(cat "$SUDO_LOG")" ""

printf '\n%d réussi(s), %d échec(s)\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
