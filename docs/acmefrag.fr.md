# Référence AcmeFrag

[English](acmefrag.md) · [README](../README.fr.md)

AcmeFrag défragmente les fichiers des systèmes de fichiers XFS et EXT4, un par
un, seulement là où cela sert. Cette page est la référence complète ; le
[README](../README.fr.md) en est la version courte.

## Sommaire

- [Rôle](#rôle)
- [Installation](#installation)
- [Sécurité](#sécurité)
- [Utilisation](#utilisation)
- [Santé du disque (`--health`)](#santé-du-disque---health)
- [Automatiser avec cron](#automatiser-avec-cron)
- [Configuration](#configuration)
- [Console, journal et rapport CSV](#console-journal-et-rapport-csv)
- [Codes de sortie](#codes-de-sortie)
- [Sortie JSON](#sortie-json)
- [Contenu du dépôt](#contenu-du-dépôt)
- [Dépannage](#dépannage)
- [Licence](#licence)

## Rôle

AcmeFrag améliore les performances de lecture sur disques durs en défragmentant les
fichiers **XFS** et **EXT4** un par un. Au lieu de tout défragmenter
aveuglément, il mesure la fragmentation, ne traite que les fichiers qui comptent,
protège les SSD, surveille la santé du disque et s'efface devant les usages
prioritaires.

Cas typiques :

- fichiers agrandis par de nombreux petits ajouts, donc très fragmentés ;
- liens physiques : un fichier à plusieurs noms n'est mesuré et défragmenté
  qu'une fois ;
- lectures séquentielles lentes dues à la fragmentation ;
- disques durs presque pleins : accès plus réguliers, moins de déplacements de
  têtes.

Fonctionnalités :

- **Scan rapide** XFS et EXT4 (`filefrag` par lots) vers un rapport CSV trié,
  **une mesure par inode** : un fichier à plusieurs noms (liens physiques) n'est
  mesuré, compté et défragmenté qu'une fois, sous le premier nom rencontré ; les
  autres noms sont journalisés et comptés.
- **Filtre intelligent** : les fichiers dont l'extent moyen dépasse
  `INTEL_THRESHOLD_MO` (4096 Mo par défaut, déjà assez contigus) sont ignorés.
- **Sécurités** : refus du système de fichiers racine (disque absent ou démonté,
  bind mount compris), des SSD et des disques de type indéterminé, des montages
  en lecture seule ; verrou anti-double exécution ; en root, refus du code et
  des dossiers modifiables par un autre compte.
- **Fichiers en cours d'écriture ignorés** (modifiés depuis moins de
  `MIN_FILE_AGE_MIN` minutes, 60 par défaut).
- **Bridage automatique** : `nice 19` et E/S `idle`, pour ne travailler que
  lorsque le disque est libre (classe `idle` effective avec l'ordonnanceur BFQ :
  `cat /sys/block/sdX/queue/scheduler`).
- **Surveillance temps réel** : secteurs réalloués SMART, température du disque
  et du système, arrêt automatique sur seuil (y compris au milieu d'un fichier ou
  d'un `xfs_fsr` global).
- **Santé du disque** (`--health`) : relevé SMART en lecture seule (aucun
  auto-test, un disque en veille n'est pas réveillé), historique par numéro de
  série, alertes sur dégradation ; la défragmentation d'un disque qui se dégrade
  est refusée.
- **Bilan** : avant/après mesuré par fichier, résumé de session, santé de
  l'espace libre.
- **Deux modes** : interactif (menu) ou automatique (cron).
- Messages **français et anglais**, **bilan JSON** pour les scripts,
  [codes de sortie](exit-codes.fr.md) stables.

## Installation

```bash
# Dépendances (Debian) ; bash 4.4 ou plus récent requis (sinon code 3)
sudo apt install xfsprogs e2fsprogs util-linux coreutils smartmontools

# Récupérez le dépôt, puis depuis son dossier :
sudo ln -sf "$PWD/AcmeFrag.sh" /usr/local/bin/acmefrag   # optionnel : commande globale
```

`smartmontools` est facultatif : sans lui, `--health` sort en code 13 et le
garde-fou de santé se contente d'avertir. Le script demande lui-même les droits
root (`sudo`) au lancement.

Pour commencer, copiez [`acmefrag.conf.example`](../acmefrag.conf.example) vers
`~/.config/acmefrag/acmefrag.conf` et décommentez ce dont vous avez besoin.

## Sécurité

AcmeFrag travaille en root : son code, sa configuration et ses dossiers d'état
doivent être hors d'atteinte des autres comptes. En root, il refuse (code `8`)
tout fichier ou dossier, et chacun de ses parents, qui n'appartient pas à un
compte de confiance, qui est un lien symbolique, ou qui est inscriptible par un
autre groupe que celui de ce compte (ou par tous, sauf un dossier parent
« sticky » de root comme `/tmp`). Les comptes de confiance sont root et, **si
AcmeFrag lui appartient**, l'utilisateur qui a lancé `sudo`. Son groupe principal
n'est accepté que s'il lui est privé (aucun membre déclaré et aucun autre compte
qui l'a pour groupe principal : pas `users`, d'après `getent` ; avec un annuaire
réseau qui ne liste pas tous ses comptes, gardez le clone hors d'écriture pour le
groupe : `chmod -R g-w`). Le contrôle de `AcmeFrag.sh` lui-même vient forcément
après son lancement : c'est au lanceur (cron, sudoers) de garantir ce fichier.

- **Lancement par `sudo` depuis votre clone** (cas ci-dessus) : accepté, vous
  pourriez de toute façon tout faire en root. Un dossier d'état neuf est créé à
  votre nom, et les rapports vous sont rendus.
- **Cron root, ou règle sudoers `NOPASSWD` limitée à AcmeFrag** : installez une
  copie qui appartient à root, sinon n'importe quel processus de votre compte
  pourrait modifier le code exécuté en root :

```bash
sudo install -d -o root -g root -m 0755 /usr/local/lib/acmefrag
sudo cp -r AcmeFrag.sh config.sh lib locale /usr/local/lib/acmefrag/
sudo chown -R root:root /usr/local/lib/acmefrag && sudo chmod -R go-w /usr/local/lib/acmefrag
sudo ln -sf /usr/local/lib/acmefrag/AcmeFrag.sh /usr/local/bin/acmefrag
```

Rien n'est écrit dans le dossier du code. Lancé par root sans `SUDO_USER` (cron),
AcmeFrag écrit dans `/var/log/acmefrag`, ou dans `/var/lib/acmefrag` si `/var/log`
est modifiable par un groupe (cas de certaines distributions) ; si ni l'un ni
l'autre n'est sûr : code 8, le message nomme le dossier et la raison. Le verrou
est `/run/acmefrag.lock`. Lancé par `sudo`, il utilise le dossier d'état de
l'utilisateur sudo seulement si root peut y écrire sans risque (l'installation
appartient à l'utilisateur sudo, qui est alors de confiance) ; sinon il se replie
sur le dossier système ci-dessus. C'est le cas normal d'une installation qui
appartient à root, lancée par `sudo` : pas d'avertissement, une ligne `INFO` au
journal en donne la raison, et la dernière ligne du passage indique le chemin du
journal. Ces dossiers (et
`REPORT_DIR`) doivent appartenir à root ou à un compte de confiance.

**Sudoers.** `sudo` est lancé sur le chemin *résolu* du script (liens
symboliques suivis) : une règle `NOPASSWD` écrite pour le lien
`/usr/local/bin/acmefrag` ne s'applique donc pas. Écrivez-la pour le vrai
fichier :

```
# /etc/sudoers.d/acmefrag (à modifier avec visudo)
votreutilisateur ALL=(root) NOPASSWD: /usr/local/lib/acmefrag/AcmeFrag.sh
```

Cette règle délègue l'outil entier, sans limite d'arguments : l'utilisateur peut le
diriger vers n'importe quel montage XFS ou EXT4 qui n'est pas la racine, passer
`--force-ssd`, `--force-health` et `--no-monitor`, et voir avec `-v`, dans la
sortie, des noms de fichiers qu'il n'aurait peut-être pas le droit de lire.
Restreindre la règle à des arguments fixes ne marche pas
(`... AcmeFrag.sh --auto /srv/data`) : la relance par `sudo` met `--lang fr` ou
`--lang en` en premier, la ligne de commande ne correspond donc jamais. Pour
restreindre, visez dans la règle une petite enveloppe appartenant à root (non
inscriptible par d'autres) qui fixe les arguments :

```
#!/bin/sh
# /usr/local/sbin/acmefrag-data (root:root, mode 0755)
exec /usr/local/lib/acmefrag/AcmeFrag.sh --lang fr --auto /srv/data

# /etc/sudoers.d/acmefrag
votreutilisateur ALL=(root) NOPASSWD: /usr/local/sbin/acmefrag-data
```

**ACL.** Le contrôle de confiance regarde le propriétaire, le groupe et les bits de
mode. Les ACL POSIX (`getfacl`) ne sont pas évaluées : un fichier de root qui porte
une ACL étendue donnant l'écriture à un autre compte passe le contrôle. Seul le
propriétaire peut poser une telle ACL, ce n'est donc pas une élévation, mais
n'ajoutez aucune entrée d'ACL aux fichiers d'AcmeFrag ni à leurs dossiers
(`getfacl -R /usr/local/lib/acmefrag` les montre).

**Chemin de recherche.** AcmeFrag pose son propre `PATH` avant de chercher le
moindre outil. En root, c'est la liste fixe
`/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin` (celui de l'appelant
est ignoré : un `PATH` trafiqué ne désigne jamais un outil lancé en root) ; sinon le
`PATH` de l'appelant est gardé et `/usr/local/sbin`, `/usr/sbin` et `/sbin` sont
ajoutés à la fin s'ils manquent. `filefrag`, `xfs_fsr`, `e4defrag`, `smartctl`,
`xfs_db` et `e2freefrag` y sont sous Debian, alors que le `PATH` d'un crontab de
root se limite à `/usr/bin:/bin`.

Limite : le `PATH` de root étant fixe, un outil installé hors de ces dossiers
(NixOS ou Guix, `/opt`, un préfixe particulier) n'est pas trouvé quand AcmeFrag
tourne en root : l'exécution s'arrête avec le code `3`. Contournement : ajouter
dans `/usr/local/sbin` un lien symbolique vers l'outil, par exemple
`ln -s /opt/xfsprogs/sbin/xfs_fsr /usr/local/sbin/xfs_fsr`.

Limite connue : un compte qui peut écrire dans la cible (un autre processus) peut
encore remplacer un fichier par un lien symbolique dans l'instant qui sépare le
dernier contrôle du lancement de `xfs_fsr` ou `e4defrag`. Ces outils ne modifient
pas le contenu des fichiers qu'ils traitent.

### Règles de refus et d'exclusion

AcmeFrag refuse (code `10`, ou `3` si un outil du système de fichiers manque) si :
la cible est sur le système de fichiers racine (bind mount compris), le système de
fichiers n'est ni XFS ni EXT4, le montage est en lecture seule, le disque est un
SSD ou de type indéterminé (sauf `--force-ssd`), une autre instance tourne (code
`4`), ou le disque est en mauvaise santé : bilan SMART autre que PASSED (ou déjà
enregistré par `--health`), secteurs en attente, réalloués atteignant
`SMART_BAD_SECTOR_THRESHOLD`, ou en hausse sur `SMART_GUARD_DAYS` jours
d'historique (sauf `--force-health` ; simple avertissement en `--dry-run`). En
root, il refuse aussi le code, la configuration, le dossier d'état et celui des
rapports qui n'appartiennent pas à un compte de confiance ou qu'un autre compte
peut modifier (code `8`). Les fichiers modifiés depuis moins de `MIN_FILE_AGE_MIN`
minutes, les liens symboliques et les chemins hors de la cible sont ignorés. La
surveillance arrête l'outil en cours sur seuil critique (code `11`). La tâche est
bridée par défaut : `nice 19` et E/S « idle » (effectif avec BFQ).

## Utilisation

```bash
acmefrag --help                        # aide d'un écran
acmefrag /srv/data --dry-run           # voir ce qui serait fait, sans rien modifier
acmefrag /srv/data                     # menu interactif (dans un terminal)
acmefrag /srv/data --auto              # 10 premiers fichiers éligibles, sans question
acmefrag /srv/data -s 0 -t 50 --auto   # filtre désactivé, 50 fichiers
acmefrag /srv/data --format json --dry-run 2>/dev/null   # bilan JSON seul
```

La cible peut être le point de montage ou n'importe quel dossier à l'intérieur.
Sans cible, `DEFAULT_TARGET` est utilisé.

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
| `-q, --quiet` / `-v, --verbose` | Sortie réduite / détaillée (`-v` est cumulable ; les deux ensemble : code 2) |
| `--no-color` / `--lang fr\|en` / `--format text\|json` | Sans couleur / langue des messages / format de la sortie |
| `-h, --help` (`--aide`) / `-V, --version` | Aide d'un écran / version |

Le relancement sous `nice` / `ionice` ajoute un argument interne `--qos-applied`
(une variable d'environnement serait héritée par un cron ou un script et ferait
sauter le bridage) : ne le passez pas vous-même. Avec `-v`, le bandeau indique le
`nice` et la classe d'E/S réellement en vigueur, ou « non appliquée ».

Les anciens noms français (`--seuil`, `--sante`, `--force-sante`, `--aide`) restent
acceptés. Un argument inconnu, une valeur manquante ou invalide sort avec le code
`2`, sans rien faire ; `-q` et `-v` ensemble aussi.

**Langue.** Les messages suivent `--lang`, sinon la variable d'environnement
`ACMEFRAG_LANG`, sinon `LC_ALL`, `LC_MESSAGES`, `LANG` (première valeur non vide) :
`en…` donne l'anglais, tout le reste (`fr`, `C`, `POSIX`, `de_DE`, vide) le
français. Sous `sudo`, la langue résolue chez l'utilisateur est transmise en
`--lang`. Les messages sont dans `locale/fr.msg` et `locale/en.msg` (lignes
`clé=format`, jamais sourcées) ; l'aide est dans `locale/help.fr.txt` et
`locale/help.en.txt`. Ce qu'un programme externe peut lire ne change pas avec la
langue : la dernière ligne de `--health` (`BILAN SANTÉ : …`) reste en français,
ainsi que l'en-tête du CSV, les niveaux du journal et les codes de sortie.

**JSON.** Avec `--format json`, la sortie standard ne porte qu'une ligne : un objet
JSON (bilan du passage, ou de `--health`), identique dans les deux langues ; tout
le reste de l'affichage passe sur la sortie d'erreur et le mode devient non
interactif (`--interactive` est refusé, code `2`). Détails : [json.fr.md](json.fr.md).

### Menu interactif

1. Défragmenter les N premiers fichiers éligibles
2. Défragmenter au-delà d'un seuil d'extents
3. Choisir des fichiers dans le classement
4. Afficher le classement · 5. Relancer le scan · 6. État de l'espace libre
7. Défragmentation globale `xfs_fsr` (XFS, durée bornée)
d. Basculer le dry-run · q. Quitter

### Exemple (abrégé)

Capturé lors d'un passage du banc de tests, avec des outils bouchonnés (d'où
les tailles et durées minuscules), raccourci et avec des chemins abrégés. La
console par défaut reste sobre : un bandeau, une ligne par étape avec sa durée,
les avertissements, les erreurs (quoi, pourquoi, quoi faire) et un verdict final
qui donne le chemin du journal :

```
AcmeFrag v5.0.0 — auto — /srv/data
✓ Vérifications de sécurité (0s)
✓ Analyse : 50 fichier(s) fragmenté(s) sur 50 analysé(s) (1s)
Fichiers éligibles : 50 / 50 (seuil 4096 Mo/extent)
✓ Défragmentation : 8 défragmenté(s) (8s)
✓ Terminé : 8 défragmenté(s), 0 sans gain, 0 ignoré(s), 0 échec(s). Journal : /home/user/.local/state/acmefrag/acmefrag.log
```

Avec `-v`, le bandeau est suivi de détails et chaque fichier a sa ligne
(`[heure] (taille) nom : résultat`) ; les premières lignes d'un passage :

```
[13:42:43] (    1B) exemple-01.bin                                : 5 → 1 extents (-4)
[13:42:44] (    1B) exemple-02.bin                                : 5 → 1 extents (-4)
[13:42:45] (    1B) exemple-03.bin                                : 5 → 1 extents (-4)
```

## Santé du disque (`--health`)

```bash
acmefrag /srv/data --health
```

Une sonde `smartctl -n standby -i` (passerelle SATA : repli
automatique sur `-d sat`) puis une lecture `smartctl -n standby -H -i -A -l error` :
**aucun auto-test**, et un disque en veille n'est pas réveillé (mesure reportée).
Chaque mesure est ajoutée à `<état>/health/<numéro de série>.tsv` (bilan, attributs
1, 5, 9, 187, 188, 194, 196, 197, 198, 199, erreurs ATA) et comparée à la
précédente, avec l'évolution « avant → après ».

Alertes (code `12`) :

- bilan SMART différent de `PASSED` : au **changement** seulement (un FAILED déjà
  signalé est rappelé « connu » au journal, pour que les vraies aggravations ne
  soient pas noyées) ;
- hausse des attributs 5, 196, 197, 198, 199 (CRC : câble ou boîtier) ou du nombre
  d'erreurs ATA ;
- température (attribut 194, à défaut 190) strictement au-dessus de
  `SMART_TEMP_ALERT_C` (la surveillance pendant une défragmentation, elle, s'arrête
  dès `DISK_TEMP_THRESHOLD_C` atteint).

Un disque sans numéro de série lisible est mesuré sans historique (pas de
comparaison possible) ; un disque dont SMART ne rend ni bilan ni attribut est
« mesure impossible » (code `13`, de même si `smartctl` ne répond pas dans
`TIMEOUT_SMART`).

La dernière ligne, `BILAN SANTÉ : …`, résume le résultat pour un orchestrateur.
Elle est absente quand le lancement est refusé (code `8`). Aucun verrou :
`--health` peut tourner pendant une défragmentation.

**Garde-fou.** Avant toute défragmentation, AcmeFrag refuse (code `10`) un disque au
bilan autre que PASSED, aujourd'hui **ou à une mesure `--health` passée** (un FAILED
dû à un attribut qui fluctue, comme Raw_Read_Error_Rate, peut redevenir PASSED : le
disque reste suspect), avec des secteurs en attente (197), dont les secteurs
réalloués (5) atteignent `SMART_BAD_SECTOR_THRESHOLD` (50, le seuil de la
surveillance) ou ont augmenté depuis la plus ancienne mesure `--health` des
`SMART_GUARD_DAYS` derniers jours (30) : des écritures massives sur un disque
mourant accélèrent sa fin. Le garde-fou lit l'historique sans l'écrire ; la fenêtre
évite qu'un `--health` quotidien, qui enregistre la hausse, ne la fasse oublier
avant la défragmentation suivante. `--force-health` passe outre ; en `--dry-run`,
simple avertissement, et le contrôle est rejoué si l'on quitte le dry-run depuis le
menu (touche `d`). Si SMART est illisible (smartmontools absent, boîtier externe
muet), le garde-fou avertit et laisse passer.

## Automatiser avec cron

Le cron root exige une copie d'AcmeFrag qui appartient à root (voir
[Sécurité](#sécurité)) : un clone dans votre dossier personnel y est refusé.

```bash
sudo crontab -e
# Chaque semaine : pas de terminal -> mode automatique
@weekly /usr/local/bin/acmefrag /srv/data --auto
# Chaque jour à 8 h : santé du disque
0 8 * * * /usr/local/bin/acmefrag /srv/data --health
```

Aucune ligne `PATH=` n'est nécessaire : AcmeFrag pose son propre chemin de recherche
(voir [Sécurité](#sécurité)).

## Configuration

Les défauts sont la table de [`config.sh`](../config.sh) : **ne le modifiez pas**.
Écrivez vos réglages en lignes `CLE=valeur` dans :

1. `/etc/acmefrag/acmefrag.conf` (système) ;
2. `${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf` (utilisateur ; sous
   `sudo`, `~/.config/acmefrag/acmefrag.conf` du dossier personnel de `SUDO_USER`).

[`acmefrag.conf.example`](../acmefrag.conf.example) liste chaque clé, en
commentaire, avec son défaut et son effet en une ligne.

```bash
# ~/.config/acmefrag/acmefrag.conf
DEFAULT_TARGET=/srv/data
INTEL_THRESHOLD_MO=2048
SMART_BAD_SECTOR_THRESHOLD=20
SCAN_EXCLUDES=*.tmp *.part
# un commentaire occupe toute la ligne
QOS_ENABLE=no
```

Les fichiers ne sont **jamais sourcés** : pas de `$(…)`, pas de variables, pas
d'autre règle de guillemets qu'une paire de guillemets identiques autour d'une
valeur. Une liste s'écrit sur une ligne, séparée par des espaces (pas d'espace dans
un élément ; une valeur qui commence par `(`, ou un élément qui commence par un
guillemet, est un tableau bash de 4.x et est refusé avec le code 2 : écrivez
`SCAN_EXCLUDES=*.tmp *.part` au lieu de `SCAN_EXCLUDES=('*.tmp' '*.part')` ; un guillemet ou `)` au
milieu ou en fin d'élément, comme dans `/srv/data/l'atelier` ou `/srv/Films(VO)`, est un caractère ordinaire). Une clé inconnue ou une ligne mal formée donne un avertissement avec le
fichier et le numéro de ligne ; en cas de doublon, la dernière occurrence l'emporte.
`#` n'introduit un commentaire qu'en début de ligne : après une valeur, il en fait
partie. Booléens : `true|false|yes|no|1|0`. En root (sous `sudo`), le fichier
utilisateur n'est lu que s'il passe le contrôle de confiance (voir
[Sécurité](#sécurité)) : propriétaire root, ou l'utilisateur sudo quand AcmeFrag
lui appartient, et non modifiable par un autre compte. Sinon il est ignoré avec un
avertissement (le contrôle reste bloquant, code 8, pour `/etc` et pour `--config`).

**Priorité**, de la plus faible à la plus forte : défauts <
`/etc/acmefrag/acmefrag.conf` < fichier utilisateur < variables d'environnement
`ACMEFRAG_<CLE>` (ex. `ACMEFRAG_DEFAULT_TARGET`) < options. `--config FICHIER`
remplace les deux fichiers. `acmefrag --print-config` affiche chaque réglage et son
origine (`default`, `/etc`, `user`, `env`, `cli`, `--config`) **tels que les voit le
compte courant** : en root, le fichier utilisateur peut être ignoré (non fiable) et
`/etc/acmefrag/acmefrag.conf` (mode `0600`) n'est lisible que par root. Lancez
`sudo acmefrag --print-config` pour voir ce que root appliquera ; hors root, une note
sur la sortie d'erreur le rappelle. `sudo` efface en
général les variables d'environnement. L'ancien `local.conf` voisin du script et l'ancien fichier système 4.x
`/etc/acmefrag.conf` ne sont plus lus (un avertissement indique le nouveau chemin ;
un cron root qui s'appuyait sur l'ancien fichier tourne avec les défauts tant que
ses réglages ne sont pas déplacés).
Les variables d'environnement sans préfixe de 4.x (`INTEL_THRESHOLD_MO`,
`SMART_BAD_SECTOR_THRESHOLD`, `DRY_RUN`, `FORCE_SSD`, `FORCE_HEALTH`, etc. : tous les
réglages et options d'exécution de 4.x) ne sont plus lues, même par un cron root. Si l'une
est présente dans l'environnement, un avertissement la nomme avec son remplaçant
(`ACMEFRAG_<CLE>`, une clé du fichier de configuration, ou l'option) et reste visible avec
`-q`. `DRY_RUN` à une valeur autre que `false` (`false`, `no` et `0`, casse ignorée,
valent `false`) est refusé avec le code 2 : utilisez `-n` ou `--dry-run`, pour qu'une
simulation demandée ne devienne jamais une vraie passe. `ACMEFRAG_DRY_RUN` est traité de la
même façon (ce n'est pas un réglage non plus), et `ACMEFRAG_FORCE_SSD` ou
`ACMEFRAG_FORCE_HEALTH` dans l'environnement donnent un avertissement qui cite les options
`--force-ssd` et `--force-health`. Le même refus s'applique quand l'ancien `local.conf` ou
`/etc/acmefrag.conf` (lus comme du texte, jamais sourcés) ou un fichier de configuration a une
ligne qui mentionne le mot `DRY_RUN` sous une autre forme qu'une seule affectation simple
`DRY_RUN=false` (`: "${DRY_RUN:=true}"`, `export FOO=1 DRY_RUN=true`, `declare -x`, `readonly`,
deux affectations sur une ligne, `export DRY_RUN=true`...) ; le message donne le fichier et le
numéro de ligne. Une exception, dans un fichier de configuration seulement : le mot dans la
valeur d'une clé 5.0 connue (`LINK_DIRS=/srv/DRY_RUN`) est du texte et est accepté ; toute
affectation de `DRY_RUN` (`=`, `:=` ou `+=`) sur une telle ligne reste refusée. Quand `sudo` est nécessaire, les noms trouvés suivent dans le processus
relancé : l'avertissement s'affiche une fois, là, bien que `sudo` efface l'environnement.
Pour les tests uniquement :
`ACMEFRAG_SYSTEM_CONF` et `ACMEFRAG_USER_CONF` remplacent les deux chemins, `ACMEFRAG_LEGACY_SYSTEM_CONF` l'ancien
`/etc/acmefrag.conf` contrôlé pour l'avertissement,
`ACMEFRAG_STATE_DIR` le dossier d'état (les contrôles de confiance s'y appliquent
quand même), `ACMEFRAG_TEST_BASH_VERSION` (« MAJEUR MINEUR ») simule une version de
bash pour le contrôle de la 4.4 minimale.

| Clé | Défaut | Effet |
|---|---|---|
| `DEFAULT_TARGET` | *(vide)* | Cible sans argument (vide : argument obligatoire en auto, choix interactif sinon) |
| `ALLOW_ROOT_FS` | `false` | Autorise le système de fichiers racine (déconseillé) |
| `INTEL_THRESHOLD_MO` | `4096` | Extent moyen (Mo) au-delà duquel le fichier est ignoré ; `0` = tout traiter |
| `DEFAULT_MIN_EXTENTS` | `2` | Extents minimum pour traiter un fichier (2 ou plus) |
| `DEFAULT_TOP_LIMIT` | `10` | Fichiers éligibles traités en mode auto (1 ou plus) |
| `MIN_FILE_AGE_MIN` | `60` | Ignore les fichiers modifiés depuis moins de N minutes |
| `GLOBAL_FSR_TIMEOUT_SEC` | `10800` | Durée maximale de la passe `xfs_fsr` globale (secondes) |
| `SCAN_EXCLUDES` | `*.tmp *.part *.parts *.crdownload *~` | Motifs exclus du scan (une ligne, sans espace dans un motif, aucun glob développé) |
| `LINK_DIRS` | *(vide)* | Dossiers de liens, absolus ou relatifs à la cible (une ligne, sans espace dans un nom). Un fichier à plusieurs noms est mesuré une fois, sous un nom situé ailleurs dans la cible ; sous un de ces dossiers seulement s'il n'en a pas d'autre. Entrée hors de la cible : ignorée avec un avertissement ; entrée inexistante : ignorée (journal `DEBUG`). Ne change jamais ce qui est traité. Vide : premier nom rencontré |
| `REPORT_DIR` | *(vide = `<état>/reports`)* | Dossier des rapports CSV (chemin absolu) ; voir les chemins ci-dessous |
| `REPORT_MAX_AGE_DAYS` | `30` | Les rapports CSV plus anciens sont supprimés |
| `ALLOW_SSD_DEFRAG` | `false` | Autorise les SSD (déconseillé : usure, aucun gain) |
| `QOS_ENABLE` | `true` | Bridage CPU et E/S |
| `QOS_NICE` | `19` | Gentillesse CPU (19 = priorité minimale) |
| `QOS_IO_CLASS` | `3` | Classe d'E/S : 3 = idle, 2 = best-effort ; 1 (temps réel) est refusé, code 2 |
| `MONITOR_ENABLE` | `true` | Surveillance temps réel SMART et températures |
| `MONITOR_INTERVAL_SEC` | `30` | Secondes entre deux relevés (1 ou plus ; un relevé SMART coûte une requête au disque ou à son boîtier) |
| `SMART_BAD_SECTOR_THRESHOLD` | `50` | Secteurs réalloués (SMART 5) : dès qu'il est atteint (`>=`), la surveillance arrête le passage et la défragmentation est refusée (`0` = critère désactivé) |
| `SMART_BAD_SECTOR_DRIFT_THRESHOLD` | `5` | Hausse des secteurs réalloués pendant un passage qui l'arrête |
| `DISK_TEMP_THRESHOLD_C` | `60` | Température du disque qui arrête le passage (°C) |
| `SYSTEM_TEMP_THRESHOLD_C` | `85` | Température du système qui arrête le passage (°C) |
| `AUTO_STOP_ON_ALERT` | `true` | Arrêt automatique de l'outil en cours sur alerte |
| `SMART_TEMP_ALERT_C` | `55` | `--health` : alerte si la température du disque dépasse strictement ce seuil (°C) |
| `SMART_GUARD_DAYS` | `30` | Garde-fou (1 à 3650) : période sur laquelle une hausse des secteurs réalloués bloque la défragmentation |
| `TIMEOUT_SMART` | `20` | Délai de `smartctl` (secondes, entier de 1 à 3600 : `0` ou plus de 3600 est refusé, code 2). Dépassé : `--health` sort en code `13` (JSON `"health":"unavailable"`), la surveillance saute le relevé et continue, le garde-fou avertit et poursuit |
| `TIMEOUT_XFS_DB` | `60` | Délai de `xfs_db` (analyse des zones libres). Dépassé : avertissement, espace libre « indisponible » |
| `TIMEOUT_E2FREEFRAG` | `60` | Délai de `e2freefrag` (analyse des zones libres). Même effet |
| `TIMEOUT_FINDMNT` | `10` | Délai de `findmnt` et `lsblk`. Dépassé pendant les vérifications de sécurité : refus (code `10`), la décision ne pouvant pas être prise. `xfs_fsr` et `e4defrag` n'ont pas de délai ici (longs par nature, déjà surveillés) |

Les options d'exécution (`--dry-run`, `--force-ssd`, `--force-health`) ne se posent
que sur la ligne de commande : aucun fichier ni variable ne les règle.

### Chemins

| Quoi | Où |
|---|---|
| Dossier d'état `<état>` | `${XDG_STATE_HOME:-~/.local/state}/acmefrag` de l'utilisateur appelant (sous sudo : `~/.local/state/acmefrag` du dossier personnel de `SUDO_USER`) ; `/var/log/acmefrag` (`/var/lib/acmefrag` si `/var/log` n'est pas sûr) pour root sans `SUDO_USER` ; aussi sous sudo quand l'installation appartient à root (le dossier de l'utilisateur sudo n'est alors pas utilisé, voir [Sécurité](#sécurité)) |
| Journal | `<état>/acmefrag.log` |
| Rapports CSV | `REPORT_DIR`, par défaut `<état>/reports/` |
| Historique santé | `<état>/health/<numéro de série>.tsv` (dérivé, non réglable) |
| Verrou | `${XDG_RUNTIME_DIR:-/run/user/UID}/acmefrag.lock` ; `/run/acmefrag.lock` pour root ; `<état>/acmefrag.lock` si le dossier d'exécution manque (jamais `/tmp`) |

Les dossiers sont créés en `0700`. L'ancien dossier `reports/` du code n'est plus
utilisé (ni migré, ni supprimé : un avertissement le signale). Un ancien historique
`REPORT_DIR/sante/`, ou à l'emplacement par défaut de 4.x
`<dossier du code>/reports/sante/`, n'est pas repris non plus (un avertissement nomme le dossier ; le garde-fou SMART
repart de zéro : déplacez les `.tsv` vers `<état>/health/` pour le garder).

## Console, journal et rapport CSV

### Console

Par défaut la console reste sobre : une ligne par étape (`✓`, `!` ou `✗`, avec sa
durée), les avertissements, les erreurs (quoi, pourquoi, quoi faire) et une ligne de
verdict qui donne le chemin du journal. `-q` ne garde que les erreurs (sur la sortie
d'erreur), les alertes de sécurité (alertes de santé, fichier de configuration
ignoré car non fiable) et le verdict ; la ligne `BILAN SANTÉ` de `--health` est
écrite à toute verbosité, telle quelle ; `-v` ajoute une ligne par fichier, le classement, l'état
de la surveillance et les messages des outils externes. La couleur n'apparaît que
sur un terminal, jamais avec `--no-color` ni si la variable `NO_COLOR` n'est pas
vide ; sans terminal, ni couleur ni émoji décoratif (la ligne de bandeau reste). Les erreurs vont sur la sortie
d'erreur, le reste sur la sortie standard.

### Journal

Le journal complet est `<état>/acmefrag.log` (créé en `0600`), toujours au même
niveau de détail quelle que soit la console : une ligne par message,
`AAAA-MM-JJTHH:MM:SS±hh:mm NIVEAU message`, avec `NIVEAU` parmi `DEBUG`, `INFO`,
`WARN`, `ERROR`. Il tourne à 1 Mio, cinq fichiers gardés (`acmefrag.log.1` à `.5`).
Si le journal est inscriptible nulle part, un avertissement le dit et l'exécution
continue. Les anciens journaux par jour de `REPORT_DIR` ne sont ni migrés ni
supprimés.

### Rapport CSV

`<état>/reports/fragmentation_AAAA-MM-JJ.csv`, séparateur **tabulation** (les noms
de fichiers contiennent volontiers des `;`), trié par extents puis taille
décroissants :

```
Octets	Extents	Taille	Chemin
2899102105	731	2.7G	/srv/data/exemple-01.bin
```

L'en-tête est en français dans les deux langues (contrat machine). Une ligne par
**inode** : un fichier à plusieurs noms (liens physiques) n'y figure qu'une fois, sous
le premier nom rencontré. L'espace des fichiers fragmentés est donc compté une fois
par fichier, pas par nom. Le scan journalise chaque nom ignoré (`<nom> : déjà traité
via <premier nom>`, visible avec `-v`) et résume (« multi-noms » : fichiers ayant
plusieurs noms sur le disque, pas forcément tous dans la cible). Avec `-v`, la
ligne de résumé précède la ligne d'étape :

```
Fichiers multi-noms : 12 (38.5G partagés) · liens ignorés : 15
✓ Analyse : 42 fichier(s) fragmenté(s) sur 1870 analysé(s) (31s)
```

## Codes de sortie

`0` OK · `1` erreur · `2` usage · `3` dépendance absente · `4` déjà en cours · `5`
succès partiel · `8` installation non sûre (voir [Sécurité](#sécurité)) · `10` refus
de sécurité · `11` arrêt par la surveillance · `12` alerte santé (`--health`) · `13`
mesure de santé impossible (SMART indisponible, disque en veille ou non monté,
`smartctl` muet) · `130` interruption (Ctrl+C) · `143` arrêt (SIGTERM).

Tableau détaillé, causes et remèdes, et correspondance avec la 4.x :
[exit-codes.fr.md](exit-codes.fr.md) ([English](exit-codes.md)).

## Sortie JSON

`--format json` écrit un objet JSON sur la sortie standard, et rien d'autre. Clés,
types et énumérations : [json.fr.md](json.fr.md) ([English](json.md)).

## Contenu du dépôt

```
AcmeFrag.sh                  Point d'entrée : arguments, root, QoS, verrou, orchestration
config.sh                    Défauts documentés (table des clés) + validation
acmefrag.conf.example        Chaque clé, en commentaire, avec son défaut
lib/config.sh                Lecteur CLE=valeur (ne source jamais un fichier)
lib/i18n.sh                  Choix de la langue et catalogue de messages
lib/output.sh                Console, journal, sortie JSON
lib/common.sh                Codes de sortie, FS/disque, mesure des extents
lib/security_checks.sh       Vérifications préalables, sélection de la cible
lib/security_monitor.sh      Surveillance SMART / températures en tâche de fond
lib/disk_health.sh           Santé du disque : lecture SMART passive, historique, alertes, garde-fou
lib/scan_functions.sh        Scan -> CSV, rotation des rapports
lib/defrag_functions.sh      Défragmentation mesurée (xfs_fsr / e4defrag)
lib/display_functions.sh     Classement, bilans, santé de l'espace libre
lib/maintenance_functions.sh Menu interactif
locale/                      Messages (fr.msg, en.msg) et aide (help.fr.txt, help.en.txt)
docs/                        Cette référence, codes de sortie, schéma JSON (EN et FR)
tests/run_tests.sh           Tests unitaires (sans root ni disque ; faux smartctl et faux sudo)
tests/integration.sh         Tests réels sur images XFS/EXT4 en loop (root, CI seulement)
```

```bash
make lint          # shellcheck
make test          # tests unitaires
sudo make it       # tests d'intégration (images loop, aucun disque réel touché ; IT_TMPDIR=/var/tmp si /tmp est en RAM)
```

## Dépannage

- **« est sur le système de fichiers racine »** : le disque n'est pas monté
  (`findmnt /srv/data`), ou la cible est un bind mount de la racine. C'est voulu : on
  ne défragmente pas le disque système par erreur.
- **« Variables d'environnement sans préfixe : elles ne sont plus lues »** : une ligne de
  cron de 4.x comme `SMART_BAD_SECTOR_THRESHOLD=20` ou `FORCE_SSD=true` n'a plus d'effet.
  Réécrivez-la `ACMEFRAG_SMART_BAD_SECTOR_THRESHOLD=20`, mettez la clé dans le fichier de
  configuration, ou utilisez l'option (`--force-ssd`, `--force-health`).
- **« DRY_RUN n'est pas lu dans l'environnement »** (de même pour `ACMEFRAG_DRY_RUN`), **« ... pose DRY_RUN, qui n'est plus
  lu »** ou **« DRY_RUN n'est plus un réglage »** (code 2) : remplacez `DRY_RUN=true` (dans
  l'environnement, dans l'ancien `local.conf` ou `/etc/acmefrag.conf`, ou dans un fichier de
  configuration) par `-n` ou `--dry-run` en ligne de commande ; la passe a été refusée pour
  ne pas devenir une vraie.
- **« ... est une liste d'éléments séparés par des espaces, pas un tableau bash »** (code 2) :
  une liste recopiée de 4.x avec parenthèses, ou des éléments entre guillemets. Écrivez-la sur une ligne sans
  eux : `SCAN_EXCLUDES=*.tmp *.part`.
- **« /etc/acmefrag.conf n'est plus lu »** : l'ancien fichier système 4.x est
  ignoré et le passage utilise les défauts. Copiez ses lignes `CLE=valeur` dans
  `/etc/acmefrag/acmefrag.conf` (mode `0600`), puis supprimez l'ancien fichier.
- **« Type de disque indéterminé »** : le noyau ne dit pas si le disque est rotatif
  (`lsblk -o NAME,ROTA`). `--force-ssd` si vous êtes sûr qu'il s'agit d'un disque dur.
- **« Refus : … est modifiable par un autre compte »** : voir
  [Sécurité](#sécurité) ; `stat -c '%U %G %a' <chemin>` sur le fichier et ses
  dossiers parents.
- **« SMART indisponible »** : installez `smartmontools` ; certains boîtiers externes
  ne relaient pas SMART.
- **« Défragmentation refusée : bilan SMART FAILED »** (ou « … enregistré le … ») : le
  disque annonce sa fin, même s'il affiche PASSED aujourd'hui ; sauvegardez-le plutôt
  que de le réorganiser. `acmefrag <cible> --health` montre l'évolution,
  `--force-health` passe outre.
- **Beaucoup d'« Espace libre insuffisant »** : libérez de la place ou lancez la
  défragmentation globale (menu 7, XFS).
- **Rien n'est traité** : les fichiers sont peut-être déjà assez contigus (colonne
  `TRAITABLE`), essayez `-s 0`.
- **Un fichier manque au classement alors qu'il est fragmenté** : il a peut-être un
  autre nom (lien physique) déjà mesuré — cherchez `déjà traité via` dans le journal
  (le texte du journal suit la langue).
- **« Le parcours a rencontré des erreurs (find a rendu le code N) »** : un fichier a
  disparu ou un dossier était illisible pendant le parcours d'un disque actif. Le
  passage continue avec la liste obtenue ; relancez plus tard s'il manque un fichier
  attendu.
- **`kill <pid>` semble ignoré pendant le scan** : le signal n'est traité qu'à la fin
  du tube du scan (`find`, `filefrag`, `sort`), ce qui peut durer des minutes sur un
  gros disque. Ctrl+C et `systemctl stop` (qui signale tout le groupe de contrôle)
  agissent tout de suite.
- **Code 13 avec `--health`** : réveillez ou montez le disque, installez
  `smartmontools`, ou vérifiez le câblage ; avec un appareil muet, le passage se
  termine après `TIMEOUT_SMART` secondes.

## Licence

Copyright (C) 2026 Jean-Philippe Reculeau.

Ce programme est un logiciel libre, distribué sous la **GNU General Public License
v3** ou toute version ultérieure (`GPL-3.0-or-later`) : vous pouvez l'utiliser, y
compris commercialement, le modifier et le redistribuer, à condition que toute
version redistribuée reste sous GPL avec son code source. Il est fourni **sans aucune
garantie**. Texte complet : [LICENSE](../LICENSE).

Pour aller plus loin : [documentation XFS](https://xfs.wiki.kernel.org/) ·
[xfs_fsr(8)](https://man7.org/linux/man-pages/man8/xfs_fsr.8.html) ·
[e4defrag(8)](https://man7.org/linux/man-pages/man8/e4defrag.8.html) ·
[filefrag(8)](https://man7.org/linux/man-pages/man8/filefrag.8.html)
