# Catalogue des messages d'AcmeFrag : français. Lu par lib/i18n.sh avec le même
# lecteur de lignes CLE=valeur que la configuration (kv_parse_line) ; jamais sourcé.
# Message catalogue of AcmeFrag: French. Read by lib/i18n.sh with the same
# KEY=value line reader as the configuration (kv_parse_line); never sourced.
#
# Règles / Rules:
#  - une clé par ligne, [a-z0-9_] (pas de point : kv_parse_line n'en accepte pas) ;
#  - format printf : seuls %s, %d et %% ; mêmes marques, dans le même ordre, dans
#    fr.msg et en.msg (test catalogs_have_same_keys) ;
#  - les espaces de début et de fin d'une valeur sont perdus : l'indentation et
#    l'espace après « : » d'une invite sont ajoutés par le code ;
#  - une valeur ne commence et ne finit pas par le même guillemet.
#
# Messages en deux versions, dans les deux catalogues, texte français inchangé :
# les lignes « BILAN SANTÉ : … » de --health (lues par des enveloppes externes).

# --- Aide / Help
help_title=ACMEFRAG v%s — Défragmenteur intelligent XFS + EXT4

# --- Ligne de commande / Command line
err_need_uint=%s attend un entier (reçu : '%s')
err_need_choice=%s attend l'une de ces valeurs : %s (reçu : '%s')
err_config_needs_file=--config attend un fichier
err_help_missing=Fichier d'aide introuvable : %s
err_unknown_option=Option inconnue : %s (voir --help)
err_n_is_dry_run=« -n » signifie --dry-run ; pour limiter à %s fichiers, utilisez -t %s
err_one_target=Un seul dossier cible accepté (%s, %s)
err_q_v_exclusive=-q et -v s'excluent
err_json_interactive=--format json est non interactif : utilisez --auto, --dry-run ou --health (pas --interactive)
err_extra_args=Arguments en trop : %s
err_no_target=Aucune cible : passez un DOSSIER ou définissez DEFAULT_TARGET dans la configuration (voir --help)
warn_default_target_unavailable=Cible par défaut indisponible : %s
err_cfg_invalid=Configuration invalide
print_config_note=Note : vue du compte courant. En root, le fichier utilisateur peut être ignoré (non fiable) et /etc/acmefrag/acmefrag.conf (mode 0600) n'est lisible que par root : lancez « sudo acmefrag --print-config » pour voir ce que root appliquera.
warn_health_ignored=Ignoré avec --health (lecture seule) :%s

# --- Confiance, état, verrou, journal / Trust, state, lock, log
untrusted_why=n'appartient pas à un compte de confiance (root, ou l'utilisateur sudo si AcmeFrag lui appartient), est un lien symbolique ou est modifiable par un autre compte
err_refused_untrusted=Refus : %s %s (voir docs/acmefrag.fr.md, « Sécurité »).
state_home_missing=dossier personnel de %s introuvable
state_not_used=%s non utilisé : %s %s
state_fatal=/var/log %s ; /var/lib %s
state_refused=Dossier d'état refusé : %s.
state_fallback=dossier d'état : repli sur %s (%s)
reports_old_unused=%s n'est plus utilisé (rapports dans %s) ; ses anciens fichiers ne sont ni migrés ni supprimés
health_old_unused=%s n'est plus lu : l'historique santé est maintenant dans %s (le garde-fou repart de zéro ; déplacez-y les fichiers .tsv pour le garder)
err_state_unknown=Dossier d'état indéterminé (HOME absent ?) : définissez XDG_STATE_HOME ou REPORT_DIR.
err_dir_refused=Dossier refusé : %s %s.
err_need_root_no_sudo=Droits root requis (sudo introuvable).
err_no_flock=flock introuvable (paquet util-linux).
err_lock_refused=Verrou refusé (lien symbolique ou fichier spécial) : %s
err_lock_unreadable=Verrou illisible : %s
err_locked=Une autre instance d'AcmeFrag est en cours.
err_log_refused_link=Journal refusé (lien symbolique ou fichier spécial) : %s
err_log_refused_untrusted=Journal refusé : %s %s.
err_missing_tools=Outil(s) requis absent(s) : %s (paquets util-linux, e2fsprogs, coreutils).
err_unexpected=Erreur inattendue ligne %s (code %s) : %s
log_note=Journal : %s
log_note_none=journal indisponible
warn_log_unavailable=Journal indisponible (%s : %s) ; l'exécution continue sans journal.
log_err_write=erreur d'écriture
log_err_rotate=rotation impossible
log_err_write2=écriture impossible
out_why_fmt=Pourquoi : %s
out_todo_fmt=À faire : %s

# --- Configuration
err_cfg_bool=%s : %s doit valoir true, false, yes, no, 1 ou 0 (valeur : '%s')
where_cli=option de la ligne de commande
where_env=variable %s
warn_cfg_bad_line=%s:%s : ligne ignorée (attendu CLE=valeur)
warn_cfg_unknown_key=%s:%s : clé inconnue ignorée : %s
err_cfg_missing=Fichier de configuration introuvable ou illisible : %s
warn_cfg_user_untrusted=%s ignoré : il n'est pas de confiance (propriétaire autre que root, ou que l'utilisateur sudo propriétaire d'AcmeFrag ; ou lien ; ou modifiable par un autre compte)
err_legacy_dry_run=%s n'est pas lu dans l'environnement : utilisez -n ou --dry-run (refus, pour qu'une simulation demandée ne devienne pas une vraie passe)
err_legacy_dry_run_file=%s pose DRY_RUN, qui n'est plus lu : utilisez -n ou --dry-run, et déplacez les autres réglages (lignes CLE=valeur) dans %s (refus, pour qu'une simulation demandée ne devienne pas une vraie passe)
err_cfg_dry_run_key=%s : DRY_RUN n'est plus un réglage : utilisez -n ou --dry-run (refus, pour qu'une simulation demandée ne devienne pas une vraie passe)
err_cfg_list_format=%s : %s est une liste d'éléments séparés par des espaces, pas un tableau bash (exemple : SCAN_EXCLUDES=*.tmp *.part) : retirez les parenthèses et les guillemets
warn_cfg_legacy_env=Variables d'environnement sans préfixe : elles ne sont plus lues (ancien nom -> remplaçant) : %s
warn_cfg_env_unread=Ces variables d'environnement ne sont pas lues, ce ne sont pas des réglages (nom -> remplaçant) : %s
warn_cfg_legacy_etc=%s n'est plus lu : déplacez ses réglages (lignes CLE=valeur) dans %s
warn_cfg_localconf=%s n'est plus lu : déplacez ses réglages (lignes CLE=valeur) dans %s
err_cfg_uint=%s doit être un entier positif (valeur : '%s')
err_cfg_min=%s doit être >= %s
err_cfg_range=%s doit être entre %s et %s
err_cfg_io_class=%s doit valoir 2 ou 3
err_cfg_report_dir=REPORT_DIR doit être un chemin absolu (valeur : '%s')
err_cfg_bool_value=%s doit valoir true ou false (valeur : '%s')

# --- Déroulement / Run
banner=AcmeFrag v%s — %s — %s
banner_dry_run=AcmeFrag v%s — %s — %s — simulation
detail_threshold=Seuil : %s Mo/extent
detail_threshold_off=Seuil : désactivé
detail_dryrun_qos=Simulation : %s · QoS : %s
qos_on=nice %s + ionice -c%s
qos_off=désactivée
qos_on_cpu=nice %s (sans ionice)
qos_not_applied=non appliquée (nice %s, classe d'E/S %s)
step_security=Vérifications de sécurité
detail_auto_mode=Mode automatique : %s premiers fichiers éligibles
err_monitor_stop=Exécution interrompue par la surveillance (seuil critique atteint).
todo_monitor_stop=Laissez le disque refroidir ou vérifiez sa santé (--health), puis relancez.
verdict_monitor_stop=Arrêt par la surveillance. %s
verdict_done_dry=Terminé (simulation) : %s simulé(s), %s ignoré(s), %s échec(s). %s
verdict_done=Terminé : %s défragmenté(s), %s sans gain, %s ignoré(s), %s échec(s). %s
verdict_partial=Terminé avec échecs : %s défragmenté(s), %s sans gain, %s simulé(s), %s échec(s). %s
verdict_failed=Échec : %s fichier(s) en échec, aucun traité. %s
verdict_failed_code=Échec (code %s). %s
verdict_interrupted=Interrompu. %s

# --- Vérifications de sécurité / Safety checks
err_dir_missing=Le dossier %s n'existe pas.
todo_dir_missing=Vérifiez le chemin (ou le montage du disque).
ok_fs=Système de fichiers : %s (%s monté sur %s)
fs_unknown=inconnu
err_fs_unsupported=Système de fichiers '%s' non supporté
todo_fs_unsupported=Visez un dossier XFS ou EXT4.
why_fs_supported=supportés : %s
warn_root_fs_allowed=La cible est sur le FS racine (autorisé par ALLOW_ROOT_FS).
err_root_fs=%s est sur le système de fichiers racine : refus.
todo_root_fs=Montez le disque, ou autorisez la racine avec ALLOW_ROOT_FS.
why_root_fs=le disque n'est peut-être pas monté
err_ro=%s est monté en lecture seule.
todo_ro=Remontez-le en lecture-écriture (mount -o remount,rw).
err_probe_timeout=%s ne répond pas dans les %s s : vérifications de sécurité impossibles, refus.
todo_probe_timeout=Réessayez ; si cela dure, vérifiez le montage (périphérique bloqué ?) ou augmentez TIMEOUT_FINDMNT.
why_probe_timeout=sans cette réponse, la sûreté de la cible ne peut pas être établie
ok_hdd=Disque mécanique (HDD) : défragmentation utile
warn_ssd=Le disque est un SSD/NVMe : la défragmentation use la mémoire flash sans gain.
warn_disk_unknown=Type de disque indéterminé : peut-être un SSD.
warn_ssd_forced=Forcé par --force-ssd / ALLOW_SSD_DEFRAG : à vos risques et périls.
err_ssd_refused=Défragmentation refusée pour protéger un SSD possible
todo_ssd=--force-ssd pour passer outre (déconseillé).
why_ssd=elle use la mémoire flash sans gain
err_tools_missing=Outils manquants : %s
todo_tools_missing=Installez xfsprogs, e2fsprogs et util-linux (sudo apt install xfsprogs e2fsprogs util-linux).
ok_tools=Outils requis présents
warn_optional_missing=Optionnel absent : %s
ok_all_checks=Toutes les vérifications sont passées
menu_mounts_found=📦 Montages XFS/EXT4 détectés :
menu_no_mounts=⚠️  Aucun montage XFS/EXT4 détecté hors racine.
menu_enter_path=C. Saisir un chemin
prompt_choice=🔍 Votre choix :
prompt_path=Chemin >
err_path_missing=Chemin introuvable : %s
err_bad_choice=Choix invalide

# --- Surveillance / Monitor
smart_unavailable=SMART indisponible sur %s (smartmontools absent ou boîtier externe non supporté)
ok_monitor_started=Surveillance active sur %s (relevé toutes les %ss)
log_monitor_alerts=surveillance : alertes %s
log_cmd_timeout=%s sans réponse après %s s : interrompu
log_monitor_smart_skipped=surveillance : %s relevé(s) SMART sauté(s) (délai dépassé)
warn_monitor_smart_timeout=SMART sans réponse après %s s : relevé sauté, la surveillance continue (prochain essai dans %s s)
monitor_status=surveillance : bad_sectors=%s bad_drift=+%s disk_temp=%s system_temp=%s alerts=%s

# --- Scan
log_filefrag=filefrag : %s
detail_filefrag_errors=filefrag : %s message(s) d'erreur (fichiers illisibles ou disparus pendant le scan)
title_scan=Analyse de la fragmentation (%s) sur : %s
detail_scan_slow=Peut prendre plusieurs minutes selon le nombre de fichiers…
warn_scan_find=Le parcours a rencontré des erreurs (find a rendu le code %s) : la liste des fichiers peut être incomplète.
detail_link_seen=%s : déjà traité via %s
warn_link_dir_outside=LINK_DIRS : entrée hors de la cible, ignorée : %s
debug_link_dir_missing=LINK_DIRS : entrée inexistante, ignorée : %s
detail_link_dirs=Dossiers de liens dans la cible : %s ; leurs noms sont mesurés en dernier
detail_multi_names=Fichiers multi-noms : %s (%s partagés) · liens ignorés : %s
detail_report=Rapport : %s
step_scan=Analyse : %s fichier(s) fragmenté(s) sur %s analysé(s)
detail_clean_reports=Nettoyage des rapports de plus de %s jours

# --- Défragmentation / Defragmentation
file_line=%s : %s
file_vanished=Disparu depuis le scan
file_outside=Hors de la cible ou lien symbolique
file_recent=Modifié il y a %s min (écriture en cours ?)
file_no_space=Espace libre insuffisant (%s requis)
file_simulated=[SIMULATION] %s (%s extents)
log_tool_output=%s : %s
log_tool_failed=%s (code %s) : %s
file_stopped=Arrêté par la surveillance : %s
file_gain=%s → %s extents (-%s)
file_nogain=Aucun gain possible (%s extents)
file_failed=Échec (code %s) : %s
file_no_message=sans message
step_defrag_none=Défragmentation : aucun fichier éligible
defrag_head=Défragmentation :
defrag_part_simulated=%s simulé(s)
defrag_part_ok=%s défragmenté(s)
defrag_part_already=%s sans gain
defrag_part_skipped=%s ignoré(s)
defrag_part_failed=%s échec(s)
defrag_hidden=(%s échec(s) non affichés : voir le journal)
err_monitor_requested_stop=Arrêt demandé par la surveillance : %s
err_monitor_requested_stop_short=Arrêt demandé par la surveillance
warn_number_ignored=Numéro ignoré : %s
warn_number_out=Numéro hors classement : %s
info_global_sim=[SIMULATION] xfs_fsr -t %s -v %s
info_global_start=xfs_fsr global sur %s (durée max %ss, Ctrl+C pour arrêter)
detail_global_output=xfs_fsr global : %s
info_global_result=xfs_fsr global : %d défragmenté(s), %d déjà optimal(aux)
err_global_stopped=xfs_fsr global arrêté par la surveillance : %s
err_global_failed=xfs_fsr global en échec (code %s)

# --- Affichage / Display
top_title=TOP %s DES FICHIERS LES PLUS FRAGMENTÉS (extents, puis taille)
top_note=NON* = extent moyen >= %s Mo : ignoré (-s 0 pour tout traiter)
top_col_rank=N°
top_col_extents=EXTENTS
top_col_size=TAILLE
top_col_eligible=TRAITABLE
top_col_name=NOM DU FICHIER
top_yes=OUI
top_no=NON*
top_none=Aucun fichier fragmenté
elig_off=Fichiers éligibles : %s / %s (filtre intelligent désactivé)
elig_on=Fichiers éligibles : %s / %s (seuil %s Mo/extent)
elig_others=Les %s autres sont déjà assez contigus.
elig_space=Espace des fichiers fragmentés : %s (compté une fois par inode)
title_free=État de santé de l'espace libre (%s)
free_line_excellent=Espace libre : %s%% occupé sur %s, zones libres ~ %s Mo : excellent (sain et continu)
free_line_ok=Espace libre : %s%% occupé sur %s, zones libres ~ %s Mo : correct (légèrement morcelé)
free_line_bad=Espace libre : %s%% occupé sur %s, zones libres ~ %s Mo : critique (très haché, la défragmentation échouera souvent)
free_line_unknown=Espace libre : %s%% occupé sur %s : analyse des zones libres indisponible (xfs_db / e2freefrag absent ou illisible)
warn_free_timeout=%s sans réponse après %s s : analyse des zones libres indisponible
warn_disk_full=Disque rempli à plus de 90 %% : xfs_fsr/e4defrag manqueront de place contiguë.
title_summary=RÉSUMÉ DE LA SESSION
sum_ok=[OK]       Défragmentés          : %s
sum_already=[DÉJÀ-OK]  Sans gain possible    : %s
sum_skipped=[IGNORÉ]   Filtre / récent / etc. : %s
sum_failed=[ÉCHEC]    Échecs                : %s
sum_links=[LIENS]    Noms ignorés (inode)  : %s
sum_simulated=[SIMULÉ]   Simulation            : %s

# --- Menu interactif / Interactive menu
err_bad_value=Valeur invalide (entier >= %s attendu)
ask_min_extents=Nombre minimum d'extents
err_monitor_generic=Surveillance : %s
menu_title_on=MENU DE MAINTENANCE — simulation (dry-run) : ACTIVÉE
menu_title_off=MENU DE MAINTENANCE — simulation (dry-run) : désactivée
menu_1=1) Défragmenter les %s premiers fichiers éligibles
menu_2=2) Défragmenter tous les fichiers au-delà d'un seuil d'extents
menu_3=3) Choisir des fichiers dans le classement
menu_4=4) Afficher le classement (TOP 20)
menu_5=5) Relancer le scan
menu_6=6) État de l'espace libre
menu_7=7) Défragmentation globale du disque (xfs_fsr, max %ss)
menu_d=d) Basculer le mode dry-run
menu_q=q) Quitter
prompt_menu=Votre choix :
prompt_numbers=Numéros séparés par des espaces (ex: 1 3 5) :
prompt_confirm_global=Confirmer la défragmentation globale ? (o/N) :
warn_dryrun_off=Dry-run DÉSACTIVÉ : les fichiers seront modifiés
err_dryrun_kept=Dry-run maintenu (--force-health pour passer outre)
ok_dryrun_on=Dry-run ACTIVÉ : opérations simulées
info_bye=Au revoir !

# --- Santé du disque / Disk health
hl_1=Erreurs de lecture brutes (1)
hl_5=Secteurs réalloués (5)
hl_9=Heures de fonctionnement (9)
hl_187=Erreurs non corrigées (187)
hl_188=Commandes expirées (188)
hl_194=Température °C (194, à défaut 190)
hl_196=Événements de réallocation (196)
hl_197=Secteurs en attente (197)
hl_198=Secteurs non corrigibles (198)
hl_199=Erreurs CRC, câble ou boîtier (199)
hl_ata=Erreurs ATA journalisées
warn_alert=ALERTE : %s
health_passed=Bilan SMART : PASSED
health_passed_prev=Bilan SMART : PASSED (précédent : %s)
health_na=Bilan SMART indisponible
health_known=Bilan SMART : %s (connu, déjà signalé)
health_change=Bilan SMART : %s → %s
health_first=première mesure
fmt_delta=%s : %s → %s
fmt_value=%s : %s
health_temp_alert=Température %s °C au-dessus du seuil (%s °C)
hu_standby=%s en veille : mesure reportée (disque non réveillé)
hu_smart_timeout=%s : SMART sans réponse après %s s : mesure impossible
hu_mount_timeout=%s : le montage ne répond pas après %s s : mesure impossible
hu_device_unknown=%s : disque du montage introuvable : mesure impossible
hu_history_link=Historique refusé (lien symbolique) : %s
hu_history_unwritable=historique non inscriptible : %s
hu_target_missing=cible %s absente ou disque non monté
title_health=Santé du disque %s (SMART, lecture seule)
health_banner=AcmeFrag v%s — santé du disque — %s
warn_serial_unreadable=Numéro de série illisible : mesure sans historique
info_serial=N° de série : %s · historique : %s
detail_history_file=Fichier d'historique : %s
warn_history_not_written=Historique non écrit : %s
bilan_unavailable=BILAN SANTÉ : mesure impossible : %s
bilan_alerts=BILAN SANTÉ : %s
bilan_ok=BILAN SANTÉ : aucune nouvelle dégradation (bilan %s)
warn_standby_unchecked=%s en veille : santé non vérifiée (simulation, disque non réveillé)
warn_smart_unverifiable=Santé SMART de %s non vérifiable : poursuite
ok_health=Santé SMART de %s : bilan %s, réalloués %s, en attente %s, erreurs ATA %s (sous les seuils)
alert_bad_health_dry=Disque en mauvaise santé (%s) : simulation seulement, poursuite
alert_bad_health_forced=Disque en mauvaise santé (%s) : forcé par --force-health
err_defrag_refused=Défragmentation refusée : %s
todo_defrag_refused=Sauvegardez ce disque plutôt que d'y écrire massivement (--force-health pour passer outre).
why_defrag_refused=disque en mauvaise santé
hr_verdict=bilan SMART %s
hr_past=bilan SMART %s enregistré le %s
hr_pending=%s secteur(s) en attente
hr_realloc=%s secteurs réalloués (seuil %s)
hr_rise=secteurs réalloués %s → %s (%s derniers jours)
