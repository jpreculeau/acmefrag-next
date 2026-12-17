# AcmeFrag

[English](README.md)

> Défragmenteur intelligent pour XFS et EXT4 : il mesure d'abord, ne touche que les
> fichiers qui comptent, et s'efface devant tout le reste.

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/bash-%23121011.svg?style=flat&logo=gnu-bash&logoColor=white)](https://www.gnu.org/software/bash/)
[![Version](https://img.shields.io/badge/version-5.0.0-green.svg)](CHANGELOG.md)

## Ce que c'est

AcmeFrag défragmente les fichiers **XFS** et **EXT4** un par un, pour améliorer les
performances de lecture sur disques durs. Il mesure la fragmentation, ne traite que les
fichiers dont l'extent moyen est assez petit pour compter, compte une seule fois un
fichier à plusieurs noms (liens physiques), ignore les fichiers en cours d'écriture et
travaille bridé (`nice 19`, E/S idle). Il offre un menu interactif et un mode
automatique pour les planificateurs, parle français et anglais, et peut produire un
bilan JSON pour les scripts.

## Sécurité

- Refuse le système de fichiers racine, les SSD et les disques de type indéterminé,
  les montages en lecture seule, et une seconde instance en même temps.
- Surveille les secteurs réalloués SMART et les températures pendant son travail, et
  refuse de défragmenter un disque dont la santé se dégrade (`--force-health` pour
  passer outre).
- `--dry-run` (`-n`) ne modifie rien ; `--health` ne fait que lire SMART, sans
  auto-test ni réveil d'un disque en veille.
- En root, refuse le code, la configuration et les dossiers d'état qu'un autre compte
  peut modifier (code de sortie 8).
- Les fichiers de configuration sont des lignes `CLE=valeur` : ils ne sont jamais
  exécutés.
- Les commandes externes les plus susceptibles de se bloquer (`smartctl`, `xfs_db`,
  `e2freefrag`, `findmnt`, `lsblk`) sont lancées sous un délai.

## Démarrage rapide

```bash
# Debian ; bash 4.4 ou plus récent requis
sudo apt install xfsprogs e2fsprogs util-linux coreutils smartmontools

sudo ln -sf "$PWD/AcmeFrag.sh" /usr/local/bin/acmefrag   # optionnel

acmefrag /srv/data --dry-run      # voir ce qui serait fait
acmefrag /srv/data                # menu interactif
acmefrag /srv/data --auto         # 10 premiers fichiers éligibles, sans question
acmefrag /srv/data --health       # santé du disque, en lecture seule
```

Les réglages vont dans `${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf` (ou
`/etc/acmefrag/acmefrag.conf`) ; partez de
[`acmefrag.conf.example`](acmefrag.conf.example) et vérifiez le résultat avec
`acmefrag --print-config`.

## Documentation

- [docs/acmefrag.fr.md](docs/acmefrag.fr.md) : référence complète (installation,
  sécurité, options, table de configuration, journaux, dépannage)
- [docs/exit-codes.fr.md](docs/exit-codes.fr.md) : codes de sortie
- [docs/json.fr.md](docs/json.fr.md) : bilan JSON (`--format json`)
- [CHANGELOG.md](CHANGELOG.md) (en anglais)

## Licence

Copyright (C) 2026 Jean-Philippe Reculeau. Logiciel libre sous **GNU General Public
License v3** ou ultérieure (`GPL-3.0-or-later`), sans aucune garantie. Texte complet :
[LICENSE](LICENSE).
