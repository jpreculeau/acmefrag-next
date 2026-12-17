# AcmeFrag

[Français](README.fr.md)

> Smart defragmenter for XFS and EXT4: it measures first, touches only the files
> that matter, and steps aside for everything else.

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/bash-%23121011.svg?style=flat&logo=gnu-bash&logoColor=white)](https://www.gnu.org/software/bash/)
[![Version](https://img.shields.io/badge/version-5.0.0-green.svg)](CHANGELOG.md)

## What it is

AcmeFrag defragments **XFS** and **EXT4** files one by one, to improve read
performance on hard disks. It measures fragmentation, processes only the files whose
average extent is small enough to matter, counts a file with several names (hard
links) once, ignores files still being written, and runs throttled (`nice 19`,
idle I/O). It has an interactive menu and an automatic mode for schedulers, speaks
English and French, and can print a JSON summary for scripts.

## Safety stance

- Refuses the root filesystem, SSDs and disks of unknown type, read-only mounts,
  and a second instance at the same time.
- Watches SMART reallocated sectors and temperatures while it works, and refuses
  to defragment a disk whose health is degrading (`--force-health` to override).
- `--dry-run` (`-n`) changes nothing; `--health` only reads SMART and never runs
  a self-test or wakes a sleeping disk.
- As root, refuses code, configuration and state directories that another account
  can modify (exit code 8).
- Configuration files are plain `KEY=value` lines: they are never executed.
- The external commands most likely to hang (`smartctl`, `xfs_db`, `e2freefrag`,
  `findmnt`, `lsblk`) run under a time limit.

## Quick start

```bash
# Debian; bash 4.4 or newer is required
sudo apt install xfsprogs e2fsprogs util-linux coreutils smartmontools

sudo ln -sf "$PWD/AcmeFrag.sh" /usr/local/bin/acmefrag   # optional

acmefrag /srv/data --dry-run      # see what would be done
acmefrag /srv/data                # interactive menu
acmefrag /srv/data --auto         # first 10 eligible files, no questions
acmefrag /srv/data --health       # disk health, read-only
```

Settings go in `${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf` (or
`/etc/acmefrag/acmefrag.conf`); start from
[`acmefrag.conf.example`](acmefrag.conf.example) and check the result with
`acmefrag --print-config`.

## Documentation

- [docs/acmefrag.md](docs/acmefrag.md): full reference (installation, security,
  options, configuration table, logs, troubleshooting)
- [docs/exit-codes.md](docs/exit-codes.md): exit codes
- [docs/json.md](docs/json.md): JSON summary (`--format json`)
- [CHANGELOG.md](CHANGELOG.md)

## Licence

Copyright (C) 2026 Jean-Philippe Reculeau. Free software under the **GNU General
Public License v3** or later (`GPL-3.0-or-later`), with no warranty. Full text:
[LICENSE](LICENSE).
