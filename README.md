# 🎯 ACMEFRAG

> **Défragmenteur intelligent pour partitions XFS et EXT4** — parce que vos têtes de lecture méritent un traitement ACME !

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/bash-%23121011.svg?style=flat&logo=gnu-bash&logoColor=white)](https://www.gnu.org/software/bash/)
[![Version](https://img.shields.io/badge/version-4.1.2-green.svg)](CHANGELOG.md)

## 📖 Description

**ACMEFRAG** améliore les performances de lecture sur disques durs en défragmentant les fichiers **XFS** et **EXT4** un par un. Au lieu de tout défragmenter aveuglément, il mesure la fragmentation, ne traite que les fichiers qui comptent, protège les SSD, surveille la santé du disque et s'efface devant les usages prioritaires (sessions interactives).

### Cas d'usage

- **Fichiers écrits par morceaux**, donc très fragmentés
- **Liens physiques** : un même fichier sous plusieurs noms n'est lu et défragmenté qu'une fois
- **Lectures lentes** dues à la fragmentation
- **Disques durs pleins** : accès plus réguliers, moins de déplacements de têtes

### ✨ Fonctionnalités

- 🔍 **Scan rapide** XFS et EXT4 (`filefrag` par lots) → rapport CSV trié, **une mesure par inode** : un fichier à plusieurs noms (liens physiques) n'est mesuré, compté et défragmenté qu'une fois, sous le premier nom rencontré ; les autres noms sont journalisés et comptés
- 🧠 **Filtre intelligent** : ignore les fichiers dont l'extent moyen dépasse 4 Go (déjà assez contigus)
- 🛡️ **Sécurités** : refus du FS racine (disque absent ou démonté, bind mount compris), des SSD et des disques de type indéterminé, des montages en lecture seule ; verrou anti-double exécution ; en root, refus du code et des dossiers modifiables par un autre compte
- ⏱️ **Fichiers en cours d'écriture ignorés** (modifiés depuis moins d'1 h)
- 🐢 **Bridage automatique** : `nice 19` + E/S `idle` — la défragmentation ne passe qu'une fois le disque libre (classe `idle` effective avec l'ordonnanceur BFQ : `cat /sys/block/sdX/queue/scheduler`)
- 🌡️ **Surveillance temps réel** : secteurs réalloués SMART, température disque et système, arrêt automatique sur seuil (y compris au milieu d'un fichier ou d'un `xfs_fsr` global)
- 🩺 **Santé du disque** (`--health`) : relevé SMART en lecture seule (aucun auto-test, disque en veille non réveillé), historique par numéro de série, alertes sur dégradation ; refus de défragmenter un disque qui se dégrade
- 📊 **Bilan** : avant/après mesuré par fichier, résumé de session, santé de l'espace libre
- ⚙️ **Deux modes** : interactif (menu) ou automatique (cron)

---

## 🚀 Installation

```bash
# Dépendances (Debian) ; bash 4.4 ou plus récent requis (sinon code 3)
sudo apt install xfsprogs e2fsprogs util-linux coreutils smartmontools

# Récupérez le dépôt, puis placez-vous dans son dossier
sudo ln -sf "$PWD/AcmeFrag.sh" /usr/local/bin/acmefrag   # optionnel : commande globale
```

Le script demande lui-même les droits root (`sudo`) au lancement.

### 🔐 Sécurité

AcmeFrag travaille en root : son code, sa configuration et son dossier de rapports doivent être hors d'atteinte des autres comptes. En root, il refuse (code `8`) tout fichier ou dossier — et chacun de ses parents — qui n'appartient pas à un compte de confiance, qui est un lien symbolique, ou qui est inscriptible par un autre groupe que celui de ce compte (ou par tous, sauf un dossier parent « sticky » de root comme `/tmp`). Les comptes de confiance sont root et, **si AcmeFrag lui appartient**, l'utilisateur qui a lancé `sudo` ; son groupe principal n'est accepté que s'il lui est privé (aucun membre déclaré et aucun autre compte qui l'a pour groupe principal : pas `users`, d'après `getent` ; avec un annuaire réseau qui ne liste pas tous ses comptes, gardez le clone hors d'écriture pour le groupe : `chmod -R g-w`). Le contrôle de `AcmeFrag.sh` lui-même vient forcément après son lancement : c'est au lanceur (cron, sudoers) de garantir ce fichier.

- **Lancement par `sudo` depuis votre clone** (cas ci-dessus) : accepté, vous pourriez de toute façon tout faire en root. Un dossier de rapports neuf est créé à votre nom, et les rapports vous sont rendus.
- **Cron root, ou règle sudoers `NOPASSWD` limitée à AcmeFrag** : installez une copie qui appartient à root, sinon n'importe quel processus de votre compte pourrait modifier le code exécuté en root :

```bash
sudo install -d -o root -g root -m 0755 /usr/local/lib/acmefrag
sudo cp -r AcmeFrag.sh config.sh lib /usr/local/lib/acmefrag/
sudo chown -R root:root /usr/local/lib/acmefrag && sudo chmod -R go-w /usr/local/lib/acmefrag
sudo ln -sf /usr/local/lib/acmefrag/AcmeFrag.sh /usr/local/bin/acmefrag
```

Rien n'est écrit dans le dossier du code. Lancé par root sans `SUDO_USER` (cron), AcmeFrag écrit dans `/var/log/acmefrag`, ou dans `/var/lib/acmefrag` si `/var/log` est modifiable par un groupe (cas de certaines distributions ; si ni l'un ni l'autre n'est sûr : code 8, le message nomme le dossier et la raison) (verrou : `/run/acmefrag.lock`). Lancé par `sudo`, il utilise le dossier d'état de l'utilisateur sudo seulement si root peut y écrire sans risque (l'installation appartient à l'utilisateur sudo, qui est alors de confiance) ; sinon il se replie sur le dossier système ci-dessus avec un avertissement. Ces dossiers (et `REPORT_DIR`) doivent appartenir à root ou à un compte de confiance.

Limite connue : un compte qui peut écrire dans la cible (un autre processus) peut encore remplacer un fichier par un lien symbolique dans l'instant qui sépare le dernier contrôle du lancement de `xfs_fsr` ou `e4defrag`. Ces outils ne modifient pas le contenu des fichiers qu'ils traitent.

### Règles de refus et d'exclusion

AcmeFrag refuse (code `10`, ou `3` si un outil du système de fichiers manque) si : la cible est sur le système de fichiers racine (bind mount compris), le système de fichiers n'est ni XFS ni EXT4, le montage est en lecture seule, le disque est un SSD ou de type indéterminé (sauf `--force-ssd`), une autre instance tourne (code `4`), ou le disque est en mauvaise santé : bilan SMART autre que PASSED (ou déjà enregistré par `--health`), secteurs en attente, réalloués au-delà de `SMART_BAD_SECTOR_THRESHOLD`, ou en hausse sur `SMART_GUARD_DAYS` jours d'historique (sauf `--force-health` ; simple avertissement en `--dry-run`). En root, il refuse aussi le code, la configuration, le dossier d'état et celui des rapports qui n'appartiennent pas à un compte de confiance ou qu'un autre compte peut modifier (code `8`). Les fichiers modifiés depuis moins de `MIN_FILE_AGE_MIN` minutes, les liens symboliques et les chemins hors de la cible sont ignorés. La surveillance arrête l'outil en cours sur seuil critique (code `11`). La tâche est bridée par défaut : `nice 19` et E/S « idle » (effectif avec BFQ).

---

## 💻 Utilisation

```bash
acmefrag --help                        # aide complète
acmefrag /srv/data --dry-run           # voir ce qui serait fait, sans rien modifier
acmefrag /srv/data                     # menu interactif
acmefrag /srv/data --auto              # 10 premiers fichiers éligibles, sans question
acmefrag /srv/data -s 0 -t 50 --auto   # filtre désactivé, 50 fichiers
```

| Option | Effet |
|---|---|
| `--auto` / `--interactive` | Mode (défaut : interactif dans un terminal, automatique sinon) |
| `-s, --threshold N` (`--seuil`) | Seuil intelligent en Mo/extent (défaut 4096, `0` = tout traiter) |
| `-t, --top N` | Nombre de fichiers éligibles traités en mode auto (défaut 10) |
| `-e, --min-extents N` | Extents minimum pour traiter un fichier (défaut 2) |
| `-n, --dry-run` | Simulation (en 4.x, `-n` désignait `--top` : utilisez `-t`) |
| `--force-ssd` | Autorise un SSD (déconseillé) |
| `--health` (`--sante`) | Santé du disque qui porte la cible, sans défragmenter (voir ci-dessous) |
| `--force-health` (`--force-sante`) | Défragmente malgré une mauvaise santé SMART (déconseillé) |
| `--no-monitor` / `--no-qos` | Désactive la surveillance / le bridage CPU et E/S (déconseillé pendant que le disque est occupé) |
| `--config FICHIER` / `--print-config` | Fichier de configuration unique / affiche chaque réglage et son origine |
| `-q, --quiet` / `-v, --verbose` | Sortie réduite / détaillée (`-v` est cumulable) |
| `--no-color` / `--lang fr\|en` / `--format text\|json` | Sans couleur / langue des messages / format de la sortie |
| `-h, --help` (`--aide`) / `-V, --version` | Aide d'un écran / version |

La langue des messages est celle de `--lang`, sinon de la variable d'environnement `ACMEFRAG_LANG`, sinon de `LC_ALL`, `LC_MESSAGES` ou `LANG` (première valeur non vide) : `en…` donne l'anglais, tout le reste (`fr`, `C`, `POSIX`, `de_DE`, vide) le français. Sous `sudo`, la langue résolue chez l'utilisateur est transmise en `--lang`. Les messages sont dans `locale/fr.msg` et `locale/en.msg` (lignes `clé=format`, jamais sourcées) ; l'aide est dans `locale/help.fr.txt` et `locale/help.en.txt`. Ce qu'un programme externe peut lire ne change pas avec la langue : la dernière ligne `BILAN SANTÉ : …` de `--health` reste en français, ainsi que l'en-tête du CSV, les niveaux du journal et les codes de sortie.

Avec `--format json`, la sortie standard ne porte qu'une ligne : un objet JSON (bilan du passage, ou de `--health`), identique dans les deux langues ; tout le reste de l'affichage passe sur la sortie d'erreur, et le mode devient non interactif (`--interactive` est refusé, code `2`). Clés, types et énumérations : [docs/json.fr.md](docs/json.fr.md) ([English](docs/json.md)).

Les anciens noms français (`--seuil`, `--sante`, `--force-sante`, `--aide`) restent acceptés. Un argument inconnu, une valeur manquante ou invalide sort avec le code `2`, sans rien faire. `-q` et `-v` ensemble sont refusés de la même façon (code `2`).

La cible peut être le point de montage ou n'importe quel dossier à l'intérieur.

### Menu interactif

1. Défragmenter les N premiers fichiers éligibles
2. Défragmenter au-delà d'un seuil d'extents
3. Choisir des fichiers dans le classement
4. Afficher le classement · 5. Relancer le scan · 6. État de l'espace libre
7. Défragmentation globale `xfs_fsr` (XFS, durée bornée)
d. Basculer le dry-run · q. Quitter

### Exemple de sortie

```
   🔒 MONITOR: bad_sectors=0 bad_drift=+0 disk_temp=41°C system_temp=55°C alerts=none
⏳ [14:32:18] (  1.4G) exemple-01.bin                               : 47 → 1 extents (-46) ✅
⏳ [14:32:45] (  850M) exemple-02.bin                               : Aucun gain possible (3 extents) ✅
⏳ [14:33:12] (  2.1G) exemple-03.bin                               : Modifié il y a 12 min (écriture en cours ?) ⏭️
```

### Santé du disque (`--health`)

```bash
acmefrag /srv/data --health
```

Une sonde `smartctl -n standby -i` (boîtier externe, passerelle SATA : repli automatique sur `-d sat`) puis une lecture `smartctl -n standby -H -i -A -l error` : **aucun auto-test**, et un disque en veille n'est pas réveillé (mesure reportée). Chaque mesure est ajoutée à `<état>/health/<numéro de série>.tsv` (bilan, attributs 1, 5, 9, 187, 188, 194, 196, 197, 198, 199, erreurs ATA) et comparée à la précédente, avec l'évolution « avant → après ».

Alertes (code `12`) :
- bilan SMART différent de `PASSED` : au **changement** seulement (un FAILED déjà signalé est rappelé « connu » au journal, pour que les vraies aggravations ne soient pas noyées) ;
- hausse des attributs 5, 196, 197, 198, 199 (CRC : câble ou boîtier) ou du nombre d'erreurs ATA ;
- température (attribut 194, à défaut 190) strictement au-dessus de `SMART_TEMP_ALERT_C` (la surveillance pendant une défragmentation, elle, s'arrête dès `DISK_TEMP_THRESHOLD_C` atteint).

Un disque sans numéro de série lisible est mesuré sans historique (pas de comparaison possible) ; un disque dont SMART ne rend ni bilan ni attribut est « mesure impossible » (code `13`).

La dernière ligne, `BILAN SANTÉ : …`, résume le résultat pour un orchestrateur. Elle est absente quand le lancement est refusé (code `8`). Aucun verrou : `--health` peut tourner pendant une défragmentation.

**Garde-fou** : avant toute défragmentation, AcmeFrag refuse (code `10`) un disque au bilan autre que PASSED — aujourd'hui **ou à une mesure `--health` passée** (un FAILED dû à un attribut qui fluctue, comme Raw_Read_Error_Rate, peut redevenir PASSED : le disque reste suspect) —, avec des secteurs en attente (197), dont les secteurs réalloués (5) atteignent `SMART_BAD_SECTOR_THRESHOLD` (50, le seuil de la surveillance), ou ont augmenté depuis la plus ancienne mesure `--health` des `SMART_GUARD_DAYS` derniers jours (30) : des écritures massives sur un disque mourant accélèrent sa fin. Le garde-fou lit l'historique sans l'écrire ; la fenêtre évite qu'un `--health` quotidien, qui enregistre la hausse, ne la fasse oublier avant la défragmentation suivante. `--force-health` passe outre ; en `--dry-run`, simple avertissement, et le contrôle est rejoué si l'on quitte le dry-run depuis le menu (touche `d`). Si SMART est illisible (smartmontools absent, boîtier externe muet), le garde-fou avertit et laisse passer.

### Automatiser avec cron

Le cron root exige une copie d'AcmeFrag qui appartient à root (voir [Sécurité](#-sécurité)) : un clone dans votre dossier personnel y est refusé.

```bash
sudo crontab -e
# Chaque semaine : pas de TTY -> mode automatique
@weekly /usr/local/bin/acmefrag /srv/data --auto
# Chaque jour à 8 h : santé du disque
0 8 * * * /usr/local/bin/acmefrag /srv/data --health
```

Codes de sortie : `0` OK · `1` erreur · `2` usage · `3` dépendance absente · `4` déjà en cours · `5` succès partiel · `8` installation non sûre (voir [Sécurité](#-sécurité)) · `10` refus de sécurité · `11` arrêt par la surveillance · `12` alerte santé (`--health`) · `13` mesure de santé impossible (SMART indisponible, disque en veille ou non monté) · `130` interruption (Ctrl+C) · `143` arrêt (SIGTERM). Tableau détaillé, causes et remèdes, et correspondance avec la 4.x : [docs/exit-codes.fr.md](docs/exit-codes.fr.md) ([English](docs/exit-codes.md)).

---

## ⚙️ Configuration

Les défauts sont documentés dans [`config.sh`](config.sh). **Ne le modifiez pas** : écrivez vos réglages en lignes `CLE=valeur` (jamais sourcées : pas de `$(…)`, pas de variables ; une liste s'écrit sur une ligne, séparée par des espaces) dans `/etc/acmefrag/acmefrag.conf` (système) ou `${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf` (utilisateur ; sous `sudo`, celui de `SUDO_USER`) :

```bash
# ~/.config/acmefrag/acmefrag.conf
DEFAULT_TARGET=/srv/data
INTEL_THRESHOLD_MO=2048
SMART_BAD_SECTOR_THRESHOLD=20
SCAN_EXCLUDES=*.tmp *.part
# un commentaire occupe toute la ligne
QOS_ENABLE=no
```

Une clé inconnue ou une ligne mal formée donne un avertissement avec le fichier et le numéro de ligne ; en cas de doublon, la dernière occurrence l'emporte. `#` n'introduit un commentaire qu'en début de ligne : après une valeur, il en fait partie. Booléens : `true|false|yes|no|1|0`. En root (sous `sudo`), un fichier utilisateur appartenant à un autre compte que root est ignoré avec un avertissement : seul `/etc/acmefrag/acmefrag.conf` compte alors (le contrôle de confiance reste bloquant, code 8, pour `/etc` et pour `--config`). `acmefrag --print-config` affiche chaque réglage et son origine (`default`, `/etc`, `user`, `env`, `cli`, `--config`).

| Variable | Défaut | Rôle |
|---|---|---|
| `DEFAULT_TARGET` | *(vide)* | Cible sans argument (vide : argument obligatoire en auto, choix interactif sinon) |
| `INTEL_THRESHOLD_MO` | `4096` | Extent moyen au-delà duquel le fichier est ignoré |
| `DEFAULT_TOP_LIMIT` / `DEFAULT_MIN_EXTENTS` | `10` / `2` | Mode auto |
| `MIN_FILE_AGE_MIN` | `60` | Ignore les fichiers modifiés récemment |
| `SCAN_EXCLUDES` | `*.tmp *.part *.parts *.crdownload *~` | Motifs exclus (liste sur une ligne, sans espace dans un motif) |
| `LINK_DIRS` | *(vide)* | Dossiers de liens, absolus ou relatifs à la cible (liste sur une ligne, sans espace dans un nom). Un fichier à plusieurs noms est mesuré une fois, sous un nom situé ailleurs dans la cible ; sous un de ces dossiers seulement s'il n'en a pas d'autre. Entrée hors de la cible : ignorée avec un avertissement. Vide : premier nom rencontré |
| `REPORT_DIR` / `REPORT_MAX_AGE_DAYS` | `<état>/reports` / `30` | Rapports CSV (chemin absolu). `<état>` : `${XDG_STATE_HOME:-~/.local/state}/acmefrag` (celui de `SUDO_USER` sous sudo), ou `/var/log/acmefrag` (`/var/lib/acmefrag` si `/var/log` n'est pas sûr) pour root sans `SUDO_USER`. L'historique santé est dans `<état>/health/` (dérivé, non réglable) ; le verrou dans `${XDG_RUNTIME_DIR:-/run/user/UID}/acmefrag.lock` (`/run/acmefrag.lock` pour root), à défaut dans `<état>`. Dossiers créés en `0700`. L'ancien dossier `reports/` du code n'est plus utilisé (ni migré, ni supprimé : un avertissement le signale). Un ancien historique `REPORT_DIR/sante/` n'est pas repris non plus (avertissement ; le garde-fou SMART repart de zéro, déplacez les `.tsv` vers `<état>/health/` pour le garder) |
| `QOS_ENABLE` / `QOS_NICE` / `QOS_IO_CLASS` | `true` / `19` / `3` (idle) | Bridage |
| `MONITOR_ENABLE` / `MONITOR_INTERVAL_SEC` | `true` / `30` | Surveillance |
| `SMART_BAD_SECTOR_THRESHOLD` / `..._DRIFT_THRESHOLD` | `50` / `5` | Secteurs réalloués (absolu / dérive) : surveillance, et refus de défragmenter au-delà du seuil absolu (`0` = critère désactivé) |
| `DISK_TEMP_THRESHOLD_C` / `SYSTEM_TEMP_THRESHOLD_C` | `60` / `85` | Températures critiques |
| `AUTO_STOP_ON_ALERT` | `true` | Arrêt automatique sur alerte |
| `SMART_TEMP_ALERT_C` | `55` | `--health` : alerte si la température du disque dépasse ce seuil (°C) |
| `SMART_GUARD_DAYS` | `30` | Garde-fou (1 à 3650) : période sur laquelle une hausse des secteurs réalloués bloque la défragmentation |
| `ALLOW_SSD_DEFRAG` / `ALLOW_ROOT_FS` | `false` | Garde-fous |
| `TIMEOUT_SMART` | `20` | Délai de `smartctl` (secondes, entier de 1 à 3600 : `0` ou au-delà est refusé, code 2). Dépassé : `--health` sort en code `13` (JSON `"health":"unavailable"`), la surveillance saute le relevé et continue, le garde-fou avertit et poursuit |
| `TIMEOUT_XFS_DB` / `TIMEOUT_E2FREEFRAG` | `60` / `60` | Délai de `xfs_db` / `e2freefrag` (analyse des zones libres). Dépassé : avertissement, espace libre « indisponible » |
| `TIMEOUT_FINDMNT` | `10` | Délai de `findmnt` et `lsblk`. Dépassé pendant les vérifications de sécurité : refus (code `10`), la décision ne pouvant pas être prise. `xfs_fsr` et `e4defrag` n'ont pas de délai (longs par nature, déjà surveillés) |

Priorité, de la plus faible à la plus forte : défauts < `/etc/acmefrag/acmefrag.conf` < fichier utilisateur < variables d'environnement `ACMEFRAG_<CLE>` (ex. `ACMEFRAG_DEFAULT_TARGET`) < options. `--config FICHIER` remplace les deux fichiers. L'ancien `local.conf` voisin du script n'est plus lu (un avertissement indique le nouveau chemin). Les variables d'environnement sont en général effacées par `sudo`. En root, un fichier de configuration modifiable par un autre compte est refusé (code 8). Pour les tests uniquement : `ACMEFRAG_SYSTEM_CONF` et `ACMEFRAG_USER_CONF` remplacent les deux chemins, `ACMEFRAG_STATE_DIR` le dossier d'état (les contrôles de confiance s'y appliquent quand même), `ACMEFRAG_TEST_BASH_VERSION` (« MAJEUR MINEUR ») simule une version de bash pour le contrôle de la 4.4 minimale.

---

## 📊 Rapport CSV

`<état>/reports/fragmentation_AAAA-MM-JJ.csv`, séparateur **tabulation** (les noms de fichiers contiennent volontiers des `;`), trié par extents puis taille décroissants :

```
Octets	Extents	Taille	Chemin
2899102105	731	2.7G	/srv/data/exemple-01.bin
```

Une ligne par **inode** : un fichier à plusieurs noms (liens physiques, par exemple des liens créés dans un autre dossier) n'y figure qu'une fois, sous le premier nom rencontré. L'espace des fichiers fragmentés est donc compté une fois par fichier, pas par nom. Le scan journalise chaque nom ignoré (`<nom> : déjà traité via <premier nom>`, visible avec `-v`) et résume (« multi-noms » : fichiers ayant plusieurs noms sur le disque, pas forcément tous dans la cible) :

```
✓ Analyse : 42 fichier(s) fragmenté(s) sur 1870 analysé(s) (31s)
Fichiers multi-noms : 12 (38.5G partagés) · liens ignorés : 15
```

### Console et journal

Par défaut la console reste sobre : une ligne par étape (`✓`, `!` ou `✗`, avec sa durée), les avertissements, les erreurs (quoi, pourquoi, quoi faire) et une ligne de verdict qui donne le chemin du journal. `-q` ne garde que les erreurs (sur la sortie d'erreur) et le verdict ; `-v` ajoute une ligne par fichier, le classement, l'état de la surveillance et les messages des outils externes. La couleur n'apparaît que sur un terminal, jamais avec `--no-color` ni si la variable `NO_COLOR` n'est pas vide. Les erreurs vont sur la sortie d'erreur, le reste sur la sortie standard.

Le journal complet est `<état>/acmefrag.log` (créé en `0600`), toujours au même niveau de détail quelle que soit la console : une ligne par message, `AAAA-MM-JJTHH:MM:SS±hh:mm NIVEAU message`, avec `NIVEAU` parmi `DEBUG`, `INFO`, `WARN`, `ERROR`. Il tourne à 1 Mio, cinq fichiers gardés (`acmefrag.log.1` à `.5`). Si le journal est inscriptible nulle part, un avertissement le dit et l'exécution continue. Les anciens journaux par jour de `REPORT_DIR` ne sont ni migrés ni supprimés.

---

## 🏗️ Architecture

```
AcmeFrag.sh                 Point d'entrée : arguments, root, QoS, verrou, orchestration
config.sh                   Défauts documentés + validation
lib/common.sh               Journalisation, codes de sortie, FS/disque, mesure des extents
lib/security_checks.sh      Vérifications préalables, sélection de la cible
lib/security_monitor.sh     Surveillance SMART / températures en tâche de fond
lib/disk_health.sh          Santé du disque : lecture SMART passive, historique, alertes, garde-fou
lib/scan_functions.sh       Scan -> CSV, rotation des rapports
lib/defrag_functions.sh     Défragmentation mesurée (xfs_fsr / e4defrag)
lib/display_functions.sh    Classement, bilans, santé de l'espace libre
lib/maintenance_functions.sh Menu interactif
docs/exit-codes.md         Codes de sortie (EN) ; docs/exit-codes.fr.md (FR)
docs/json.md               Bilan JSON, `--format json` (EN) ; docs/json.fr.md (FR)
tests/run_tests.sh          Tests unitaires (sans root ni disque ; faux smartctl, copie sans local.conf)
tests/integration.sh        Tests réels sur images XFS/EXT4 en loop (root)
```

```bash
make lint          # shellcheck
make test          # tests unitaires
sudo make it       # tests d'intégration (images loop, aucun disque réel touché ; IT_TMPDIR=/var/tmp si /tmp est en RAM)
```

---

## 🐛 Dépannage

- **« est sur le système de fichiers racine »** : le disque n'est pas monté (`findmnt /srv/data`), ou la cible est un bind mount de la racine. C'est voulu : on ne défragmente pas le disque système par erreur.
- **« Type de disque indéterminé »** : le noyau ne dit pas si le disque est rotatif (`lsblk -o NAME,ROTA`). `--force-ssd` si vous êtes sûr qu'il s'agit d'un disque dur.
- **« Refus : … est modifiable par un autre compte »** : voir [Sécurité](#-sécurité) ; `stat -c '%U %G %a' <chemin>` sur le fichier et ses dossiers parents.
- **« SMART indisponible »** : installez `smartmontools` ; certains boîtiers externes ne relaient pas SMART.
- **« Défragmentation refusée : bilan SMART FAILED »** (ou « … enregistré le … ») : le disque annonce sa fin, même s'il affiche PASSED aujourd'hui ; sauvegardez-le plutôt que de le réorganiser. `acmefrag <cible> --health` montre l'évolution, `--force-health` passe outre.
- **Beaucoup d'« Espace libre insuffisant »** : libérez de la place ou lancez la défragmentation globale (menu 7, XFS).
- **Rien n'est traité** : les fichiers sont peut-être déjà assez contigus (colonne `TRAITABLE`), essayez `-s 0`.
- **Un fichier manque au classement alors qu'il est fragmenté** : il a peut-être un autre nom (lien physique) déjà mesuré — cherchez `déjà traité via` dans le journal.

---

## 📜 Licence

Copyright (C) 2026 Jean-Philippe Reculeau.

Ce programme est un logiciel libre, distribué sous la **GNU General Public License v3** ou toute version ultérieure (`GPL-3.0-or-later`) : vous pouvez l'utiliser, y compris commercialement, le modifier et le redistribuer, à condition que toute version redistribuée reste sous GPL avec son code source. Il est fourni **sans aucune garantie**. Texte complet : [LICENSE](LICENSE).

## 👤 Auteur

**Jean-Philippe Reculeau** — [GitHub](https://github.com/jpreculeau/acmefrag)

## 📚 Ressources

- [Documentation XFS](https://xfs.wiki.kernel.org/) · [xfs_fsr(8)](https://man7.org/linux/man-pages/man8/xfs_fsr.8.html) · [e4defrag(8)](https://man7.org/linux/man-pages/man8/e4defrag.8.html) · [filefrag(8)](https://man7.org/linux/man-pages/man8/filefrag.8.html)
