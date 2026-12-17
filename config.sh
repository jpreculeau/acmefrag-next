# shellcheck shell=bash
################################################################################
# CONFIGURATION - AcmeFrag (XFS + EXT4)
#
# Ce fichier ne contient que la table des clés et leurs défauts : ne le
# modifiez pas pour vos réglages. Ceux-ci s'écrivent en lignes CLE=valeur
# (jamais sourcées ; lecteur : lib/config.sh) dans
#   /etc/acmefrag/acmefrag.conf                            (système)
#   ${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf   (utilisateur)
# Priorité : défauts ci-dessous < /etc < fichier utilisateur < variables
# d'environnement ACMEFRAG_<CLE> < options CLI. « --config FICHIER » remplace
# les deux fichiers. « --print-config » montre l'origine de chaque valeur.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

# Clés acceptées dans les fichiers de configuration et par ACMEFRAG_<CLE>. Les
# options d'exécution (DRY_RUN, FORCE_SSD, FORCE_HEALTH) n'en font pas partie :
# la ligne de commande seule les pose.
CONFIG_KEYS=(
    DEFAULT_TARGET ALLOW_ROOT_FS
    INTEL_THRESHOLD_MO DEFAULT_MIN_EXTENTS DEFAULT_TOP_LIMIT MIN_FILE_AGE_MIN
    GLOBAL_FSR_TIMEOUT_SEC SCAN_EXCLUDES LINK_DIRS
    REPORT_DIR REPORT_MAX_AGE_DAYS ALLOW_SSD_DEFRAG
    QOS_ENABLE QOS_NICE QOS_IO_CLASS
    MONITOR_ENABLE MONITOR_INTERVAL_SEC SMART_BAD_SECTOR_THRESHOLD
    SMART_BAD_SECTOR_DRIFT_THRESHOLD DISK_TEMP_THRESHOLD_C SYSTEM_TEMP_THRESHOLD_C
    AUTO_STOP_ON_ALERT SMART_TEMP_ALERT_C SMART_GUARD_DAYS
    TIMEOUT_SMART TIMEOUT_XFS_DB TIMEOUT_E2FREEFRAG TIMEOUT_FINDMNT
)
CONFIG_BOOL_KEYS=(ALLOW_ROOT_FS ALLOW_SSD_DEFRAG QOS_ENABLE MONITOR_ENABLE AUTO_STOP_ON_ALERT)
CONFIG_LIST_KEYS=(SCAN_EXCLUDES LINK_DIRS)   # une ligne, éléments séparés par des espaces

# Pose les défauts (appelée par load_modules, puis au début de config_load).
# shellcheck disable=SC2034  # variables lues par les autres modules
config_set_defaults() {
    # --- Cible -------------------------------------------------------------------
    DEFAULT_TARGET=                # dossier par défaut (vide = à préciser ou choix interactif)
    ALLOW_ROOT_FS=false            # autoriser le FS racine (/) — déconseillé

    # --- Seuils de défragmentation -------------------------------------------------
    # Seuil d'intelligence : si la taille moyenne d'un extent (Mo) dépasse ce seuil,
    # le fichier est déjà « assez contigu » : on l'ignore.
    # 0 = filtre désactivé (tout est traité).
    INTEL_THRESHOLD_MO=4096
    DEFAULT_MIN_EXTENTS=2          # nb minimum d'extents pour traiter un fichier
    DEFAULT_TOP_LIMIT=10           # nb de fichiers éligibles traités en mode auto
    # Fichiers modifiés depuis moins de N minutes ignorés (écriture en cours)
    MIN_FILE_AGE_MIN=60
    # Durée max de la défragmentation globale xfs_fsr (secondes)
    GLOBAL_FSR_TIMEOUT_SEC=10800

    # Motifs exclus du scan (fichiers temporaires ou partiels)
    # Une liste s'écrit sur une ligne, séparée par des espaces : un motif ne peut donc pas
    # contenir d'espace, et aucun glob n'est développé.
    SCAN_EXCLUDES=('*.tmp' '*.part' '*.parts' '*.crdownload' '*~')

    # Dossiers de liens : un fichier à plusieurs noms (liens physiques) n'est mesuré
    # qu'une fois. Par défaut c'est sous le premier nom rencontré par le parcours.
    # Les noms situés sous les dossiers listés ici sont traités en dernier : le fichier
    # est alors mesuré sous un nom situé AILLEURS dans la cible (le nom de la donnée), et
    # seulement si le fichier n'a aucun autre nom, sous le nom du dossier de liens.
    # Entrées : absolues ou relatives à la cible, normalisées ( .. résolus) ; une entrée
    # hors de la cible est ignorée avec un avertissement, une entrée inexistante est
    # ignorée (journal DEBUG). Sans espace dans les noms (comme SCAN_EXCLUDES). Ne change
    # jamais ce qui est traité (les chemins hors de la cible restent ignorés), seulement
    # le nom retenu pour un inode à plusieurs noms. Vide = un seul nom, le premier rencontré.
    LINK_DIRS=()

    # --- Rapports ------------------------------------------------------------------
    # CSV + journaux. Vide = <état>/reports, résolu après la lecture des fichiers
    # (AcmeFrag.sh : resolve_state_paths) ; <état> = ${XDG_STATE_HOME:-~/.local/state}/acmefrag
    # (celui de SUDO_USER sous sudo), ou /var/log/acmefrag (/var/lib/acmefrag si /var/log n'est pas sûr) pour root sans
    # SUDO_USER. ACMEFRAG_STATE_DIR (essais seulement) impose ce dossier, contrôles de confiance gardés.
    REPORT_DIR=""
    REPORT_MAX_AGE_DAYS=30

    # --- Protection SSD ------------------------------------------------------------
    # Les SSD ne doivent PAS être défragmentés (usure inutile, aucun gain).
    ALLOW_SSD_DEFRAG=false

    # --- Qualité de service --------------------------------------------------------
    # La défragmentation est une tâche de fond : elle ne doit jamais gêner les autres
    # usages du disque ni les sessions interactives. Par défaut : CPU nice 19 + E/S classe « idle »
    # (le disque n'est utilisé que lorsque personne d'autre ne s'en sert — effectif avec
    # les ordonnanceurs BFQ/CFQ).
    QOS_ENABLE=true
    QOS_NICE=19
    QOS_IO_CLASS=3                 # 3 = idle, 2 = best-effort (1, realtime, is refused / refusé)

    # --- Surveillance temps réel (SMART + températures) ----------------------------
    MONITOR_ENABLE=true
    MONITOR_INTERVAL_SEC=30        # un relevé SMART coûte une requête au disque ou à son boîtier
    # Secteurs réalloués (attribut SMART 5) — repères :
    #   0-5 excellent | 6-20 usure normale | 21-50 surveiller | 51-100 critique | >100 danger
    #   Strict : 20 / 3   — Usage courant : 50 / 5   — Fin de vie : 100 / 10
    SMART_BAD_SECTOR_THRESHOLD=50
    SMART_BAD_SECTOR_DRIFT_THRESHOLD=5
    DISK_TEMP_THRESHOLD_C=60
    SYSTEM_TEMP_THRESHOLD_C=85
    AUTO_STOP_ON_ALERT=true

    # --- Santé du disque (--sante et garde-fou avant défragmentation) --------------
    # Lecture SMART passive (aucun auto-test). Historique : <état>/health/<n° de série>.tsv
    # Alerte si : bilan différent de PASSED (au changement), hausse des attributs 5, 196,
    # 197, 198, 199 ou des erreurs ATA, température au-dessus du seuil ci-dessous.
    # La défragmentation est refusée si le bilan est autre que PASSED (aujourd'hui, ou à une
    # mesure --sante passée : un FAILED redevenu PASSED reste suspect), si des secteurs sont en
    # attente (197), si les réalloués (5) atteignent SMART_BAD_SECTOR_THRESHOLD (0 = critère
    # désactivé) ou ont augmenté sur SMART_GUARD_DAYS jours (par rapport à la plus ancienne
    # mesure de cette période).
    SMART_TEMP_ALERT_C=55          # alerte si la température dépasse strictement ce seuil (°C)
    SMART_GUARD_DAYS=30            # période du garde-fou « réalloués en hausse » (jours)

    # --- Délais des commandes externes (secondes) ----------------------------------
    # Toute commande qui peut rester bloquée (disque en veille, boîtier muet) est lancée
    # sous `timeout` : SIGTERM au délai, SIGKILL 5 s plus tard. Entiers de 1 à 3600 : un délai
    # ne se désactive pas (0 ou plus de 3600 : refusé, code 2).
    #  - smartctl dépassé : --health sort en code 13 (JSON health "unavailable") ; la
    #    surveillance saute le relevé et continue ; le garde-fou avant défragmentation
    #    avertit et poursuit (comme pour une mesure impossible).
    #  - xfs_db / e2freefrag dépassés : avertissement, espace libre « indisponible ».
    #  - findmnt / lsblk dépassés pendant les vérifications de sécurité : refus (code 10),
    #    car la décision de sécurité ne peut pas être prise.
    # xfs_fsr et e4defrag n'ont pas de délai ici : longs par nature, déjà surveillés.
    TIMEOUT_SMART=20
    TIMEOUT_XFS_DB=60
    TIMEOUT_E2FREEFRAG=60
    TIMEOUT_FINDMNT=10             # findmnt et lsblk

    # --- Options d'exécution (modifiées par la ligne de commande) -------------------
    DRY_RUN=false
    FORCE_SSD=false
    FORCE_HEALTH=false             # --force-sante : défragmenter malgré une mauvaise santé
}

# Valide la configuration : refuse les valeurs aberrantes au lieu de les corriger
# silencieusement (une config fausse doit se voir).
validate_config() {
    local errors=0 var v
    for var in INTEL_THRESHOLD_MO DEFAULT_MIN_EXTENTS DEFAULT_TOP_LIMIT MIN_FILE_AGE_MIN \
               GLOBAL_FSR_TIMEOUT_SEC REPORT_MAX_AGE_DAYS QOS_NICE QOS_IO_CLASS \
               MONITOR_INTERVAL_SEC SMART_BAD_SECTOR_THRESHOLD SMART_BAD_SECTOR_DRIFT_THRESHOLD \
               DISK_TEMP_THRESHOLD_C SYSTEM_TEMP_THRESHOLD_C SMART_TEMP_ALERT_C SMART_GUARD_DAYS \
               TIMEOUT_SMART TIMEOUT_XFS_DB TIMEOUT_E2FREEFRAG TIMEOUT_FINDMNT; do
        if ! is_uint "${!var}"; then
            err "$(t err_cfg_uint "$var" "${!var}")"
            errors=$((errors + 1))
        fi
    done
    if is_uint "$DEFAULT_MIN_EXTENTS" && (( DEFAULT_MIN_EXTENTS < 2 )); then
        err "$(t err_cfg_min DEFAULT_MIN_EXTENTS 2)"; errors=$((errors + 1))
    fi
    if is_uint "$DEFAULT_TOP_LIMIT" && (( DEFAULT_TOP_LIMIT < 1 )); then
        err "$(t err_cfg_min DEFAULT_TOP_LIMIT 1)"; errors=$((errors + 1))
    fi
    if is_uint "$MONITOR_INTERVAL_SEC" && (( MONITOR_INTERVAL_SEC < 1 )); then
        err "$(t err_cfg_min MONITOR_INTERVAL_SEC 1)"; errors=$((errors + 1))
    fi
    for var in TIMEOUT_SMART TIMEOUT_XFS_DB TIMEOUT_E2FREEFRAG TIMEOUT_FINDMNT; do
        # Longueur d'abord : une valeur énorme ferait déborder (( )) (négatif, ou même « sans délai »)
        v="${!var}"
        if is_uint "$v" && (( ${#v} > 4 || v < 1 || v > 3600 )); then
            err "$(t err_cfg_range "$var" 1 3600)"; errors=$((errors + 1))
        fi
    done
    if is_uint "$SMART_GUARD_DAYS" && (( SMART_GUARD_DAYS < 1 || SMART_GUARD_DAYS > 3650 )); then
        err "$(t err_cfg_range SMART_GUARD_DAYS 1 3650)"; errors=$((errors + 1))
    fi
    v="$QOS_NICE"
    if is_uint "$v" && (( ${#v} > 2 || v > 19 )); then
        err "$(t err_cfg_range QOS_NICE 0 19)"; errors=$((errors + 1))
    fi
    if is_uint "$QOS_IO_CLASS" && (( QOS_IO_CLASS < 2 || QOS_IO_CLASS > 3 )); then
        err "$(t err_cfg_io_class QOS_IO_CLASS)"; errors=$((errors + 1))
    fi
    [[ "$REPORT_DIR" == / ]] || REPORT_DIR="${REPORT_DIR%/}"
    if [[ -n "$REPORT_DIR" && "$REPORT_DIR" != /* ]]; then
        err "$(t err_cfg_report_dir "$REPORT_DIR")"; errors=$((errors + 1))
    fi
    for var in ALLOW_ROOT_FS ALLOW_SSD_DEFRAG QOS_ENABLE MONITOR_ENABLE AUTO_STOP_ON_ALERT DRY_RUN FORCE_SSD FORCE_HEALTH; do
        case "${!var,,}" in
            true|false) printf -v "$var" '%s' "${!var,,}" ;;
            *) err "$(t err_cfg_bool_value "$var" "${!var}")"; errors=$((errors + 1)) ;;
        esac
    done
    (( errors == 0 ))
}
