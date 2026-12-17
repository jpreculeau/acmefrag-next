# Codes de sortie

AcmeFrag se termine toujours par l'un de ces codes. Ils sont stables : scripts
et planificateurs peuvent s'y fier. Les codes 0 à 8 et 130/143 suivent une
convention commune ; les codes 10 à 13 sont propres
à AcmeFrag.

| Code | Signification | Quand | Que faire |
|---|---|---|---|
| `0` | Succès | Le passage est terminé, ou il n'y avait rien à faire (aucun fichier éligible, aucune nouvelle dégradation de santé, `--help`, `--version`, `--print-config`). | Rien. |
| `1` | Erreur | Erreur imprévue, ou tous les fichiers traités ont échoué. | Lire le journal (`<état>/acmefrag.log`) et le message à l'écran. |
| `2` | Erreur d'usage | Option inconnue, valeur absente ou invalide, `-q` avec `-v`, deux cibles, ni cible ni `DEFAULT_TARGET`, configuration invalide (dont une liste écrite en tableau bash de 4.x, en parenthèses ou avec des éléments entre guillemets), `--format json` avec `--interactive` ; aussi les refus qui empêchent une simulation demandée de devenir une vraie passe : `DRY_RUN` ou `ACMEFRAG_DRY_RUN` posé dans l'environnement à autre chose que `false`/`no`/`0` (utilisez `-n`), une ligne qui mentionne `DRY_RUN` autrement qu'en simple `DRY_RUN=false` dans l'ancien `local.conf`, dans `/etc/acmefrag.conf` ou dans un fichier de configuration (le message donne le fichier et la ligne) ; le mot dans la valeur d'une clé connue d'un fichier de configuration (`LINK_DIRS=/srv/DRY_RUN`) est accepté, toute affectation de `DRY_RUN` est refusée. Rien n'a été fait. | Corriger la ligne de commande ou la configuration (`--help`, `--print-config`). |
| `3` | Dépendance absente | Un outil obligatoire manque : `findmnt`, `lsblk`, `filefrag`, `flock`, `timeout`, `sudo` quand root est nécessaire, `xfs_fsr` (cible XFS) ou `e4defrag` (cible EXT4) ; ou un bash plus ancien que 4.4 (contrôlé en premier, avant tout chargement). Détecté avant toute élévation de droits, sauf les outils du système de fichiers, qui exigent le montage. | Installer le paquet nommé dans le message (`util-linux`, `e2fsprogs`, `xfsprogs`, `coreutils`). |
| `4` | Déjà en cours | Une autre instance tient le verrou. | Attendre sa fin, ou vérifier qu'aucun processus orphelin ne subsiste. |
| `5` | Succès partiel | Au moins un fichier en échec et au moins un traité (défragmenté, déjà optimal ou simulé). | Lire les échecs dans le bilan et le journal ; relancer s'ils étaient passagers (espace libre, fichier utilisé). |
| `8` | Installation non sûre | En root, le code, la configuration, le dossier d'état ou de rapports, le journal ou le verrou appartient à un compte non fiable, est un lien symbolique, ou peut être modifié par un autre compte. | Corriger propriétaires et droits (voir la section « Sécurité » de docs/acmefrag.fr.md). |
| `10` | Refus de sécurité | Une vérification a refusé le passage : système de fichiers racine, système non pris en charge, montage en lecture seule, SSD ou type de disque inconnu, disque en mauvaise santé, ou `findmnt`/`lsblk` sans réponse dans `TIMEOUT_FINDMNT` (la décision de sécurité ne peut pas être prise). | Lire la raison ; `--force-ssd` passe outre le refus SSD ou type de disque inconnu et `--force-health` celui de la mauvaise santé (déconseillé) ; aucune option ne passe outre un délai `findmnt`/`lsblk`. |
| `11` | Arrêt par la surveillance | Un seuil critique (secteurs réalloués, température) a arrêté l'outil en cours. | Vérifier le disque (`--health`) et les températures avant de relancer. |
| `12` | Alerte santé | `--health` seulement : le disque s'est dégradé depuis la dernière mesure. | Sauvegarder les données, puis examiner le rapport SMART. |
| `13` | Santé indisponible | `--health` seulement : aucune mesure possible (SMART absent, disque en veille, cible absente ou non montée, historique illisible, `smartctl` sans réponse dans `TIMEOUT_SMART`). | Réveiller ou monter le disque, installer `smartmontools`, vérifier le câblage ; la mesure est retentée au passage suivant. |
| `130` | Interrompu | Ctrl+C (SIGINT). L'outil en cours est arrêté. | Relancer quand vous voulez. |
| `143` | Terminé | SIGTERM (planificateur, `kill`). | Relancer quand vous voulez. |

## De la 4.x à la 5.0

Les codes 0, 1, 2, 4, 8, 130 et 143 ne changent pas. Les autres se déplacent,
pour laisser la place aux codes communs 3 (dépendance) et 5 (succès partiel) :

| 4.x | 5.0 | Signification |
|---|---|---|
| `3` | `10` | Refus de sécurité |
| `5` | `11` | Arrêt par la surveillance |
| `6` | `12` | Alerte santé (`--health`, ancien `--sante`) |
| `7` | `13` | Santé indisponible |
| — | `3` | Nouveau : dépendance absente (avant : code 1 ou refus) |
| — | `5` | Nouveau : succès partiel (avant : code 0) |

Adaptez tout script qui testait `3`, `5`, `6` ou `7`.
