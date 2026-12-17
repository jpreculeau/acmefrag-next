# AcmeFrag reference

[Français](acmefrag.fr.md) · [README](../README.md)

AcmeFrag defragments files on XFS and EXT4 filesystems, one file at a time,
only where it helps. This page is the full reference; the
[README](../README.md) is the short version.

## Contents

- [Role](#role)
- [Installation](#installation)
- [Security](#security)
- [Usage](#usage)
- [Disk health (`--health`)](#disk-health---health)
- [Automation with cron](#automation-with-cron)
- [Configuration](#configuration)
- [Console, log and CSV report](#console-log-and-csv-report)
- [Exit codes](#exit-codes)
- [JSON output](#json-output)
- [Layout of the repository](#layout-of-the-repository)
- [Troubleshooting](#troubleshooting)
- [Licence](#licence)

## Role

AcmeFrag improves read performance on hard disks by defragmenting **XFS** and
**EXT4** files one by one. Instead of defragmenting blindly, it measures
fragmentation, processes only the files that matter, protects SSDs, watches the
health of the disk and steps aside for higher-priority work.

Typical cases:

- files grown by many small appends, hence very fragmented;
- hard links: a file with several names is measured and defragmented once;
- slow sequential reads caused by fragmentation;
- nearly full disks: more regular access, fewer head movements.

Features:

- **Fast scan** of XFS and EXT4 (`filefrag` in batches) into a sorted CSV
  report, **one measure per inode**: a file with several names (hard links) is
  measured, counted and defragmented once, under the first name met; the other
  names are logged and counted.
- **Smart filter**: files whose average extent exceeds `INTEL_THRESHOLD_MO`
  (4096 MB by default, already contiguous enough) are ignored.
- **Safety checks**: refusal of the root filesystem (absent or unmounted disk,
  bind mounts included), of SSDs and disks of unknown type, of read-only mounts;
  lock against a second instance; as root, refusal of code and directories that
  another account can modify.
- **Files being written are skipped** (modified less than `MIN_FILE_AGE_MIN`
  minutes ago, 60 by default).
- **Automatic throttling**: `nice 19` and `idle` I/O class, so the work runs
  only when the disk is free (the `idle` class is effective with the BFQ
  scheduler: `cat /sys/block/sdX/queue/scheduler`).
- **Real-time monitor**: SMART reallocated sectors, disk and system
  temperature, automatic stop on a threshold (even in the middle of a file or of
  a global `xfs_fsr`).
- **Disk health** (`--health`): read-only SMART reading (no self-test, a
  sleeping disk is not woken up), history per serial number, alerts on
  degradation; defragmentation is refused on a degrading disk.
- **Report**: before/after measure per file, session summary, free-space health.
- **Two modes**: interactive (menu) or automatic (cron).
- **English and French** messages, a **JSON summary** for scripts, and stable
  [exit codes](exit-codes.md).

## Installation

```bash
# Dependencies (Debian); bash 4.4 or newer is required (otherwise exit code 3)
sudo apt install xfsprogs e2fsprogs util-linux coreutils smartmontools

# Get the repository, then from its directory:
sudo ln -sf "$PWD/AcmeFrag.sh" /usr/local/bin/acmefrag   # optional: global command
```

`smartmontools` is optional: without it, `--health` exits with code 13 and the
health guard only warns. The script asks for root (`sudo`) itself when it starts.

For a first look, copy [`acmefrag.conf.example`](../acmefrag.conf.example) to
`~/.config/acmefrag/acmefrag.conf` and uncomment what you need.

## Security

AcmeFrag works as root: its code, its configuration and its state directories
must be out of reach of other accounts. As root, it refuses (exit code `8`) any
file or directory, and each of its parents, that does not belong to a trusted
account, is a symbolic link, or is writable by a group other than that
account's (or by everybody, except a root-owned "sticky" parent such as
`/tmp`). The trusted accounts are root and, **if AcmeFrag belongs to them**, the
user who ran `sudo`. Their primary group is accepted only if it is private to them
(no declared member and no other account has it as primary group: not `users`,
according to `getent`; with a network directory that does not list every
account, keep the clone out of group write access: `chmod -R g-w`). The check of
`AcmeFrag.sh` itself necessarily comes after it has started: whoever launches it
(cron, sudoers) must guarantee that file.

- **Launched with `sudo` from your clone** (the case above): accepted, since you
  could do anything as root anyway. A new state directory is created in your
  name and the reports are handed back to you.
- **Root cron, or a `NOPASSWD` sudoers rule limited to AcmeFrag**: install a
  copy owned by root, otherwise any process of your account could change the
  code that runs as root:

```bash
sudo install -d -o root -g root -m 0755 /usr/local/lib/acmefrag
sudo cp -r AcmeFrag.sh config.sh lib locale /usr/local/lib/acmefrag/
sudo chown -R root:root /usr/local/lib/acmefrag && sudo chmod -R go-w /usr/local/lib/acmefrag
sudo ln -sf /usr/local/lib/acmefrag/AcmeFrag.sh /usr/local/bin/acmefrag
```

Nothing is written in the code directory. Run by root without `SUDO_USER`
(cron), AcmeFrag writes to `/var/log/acmefrag`, or to `/var/lib/acmefrag` when
`/var/log` is group-writable (some distributions); if neither is safe it exits
with code 8 and names the directory and the reason. The lock is
`/run/acmefrag.lock`. Run with `sudo`, it uses the state directory of the sudo
user only if root can write there safely (the installation belongs to the sudo
user, who is then trusted); otherwise it falls back to the system directory
above. That is the normal case of a root-owned installation run with `sudo`, so
it is not a warning: one `INFO` line in the log records the reason, and the last
line of the run gives the log path. These directories (and `REPORT_DIR`) must belong to root
or to a trusted account.

**Sudoers.** `sudo` is started on the *resolved* path of the script (symbolic
links followed), so a `NOPASSWD` rule written for the link
`/usr/local/bin/acmefrag` does not match. Write it for the real file:

```
# /etc/sudoers.d/acmefrag (edit with visudo)
youruser ALL=(root) NOPASSWD: /usr/local/lib/acmefrag/AcmeFrag.sh
```

This rule delegates the whole tool, without argument limits: the user can aim
it at any mounted XFS or EXT4 filesystem that is not the root one, pass
`--force-ssd`, `--force-health` and `--no-monitor`, and, with `-v`, see in the
output the names of files they may not be allowed to read. Restricting the rule
to fixed arguments does not work (`... AcmeFrag.sh --auto /srv/data`): the
relaunch under `sudo` puts `--lang fr` or `--lang en` first, so the command
line never matches. If you need to restrict it, point the rule at a small
wrapper owned by root (not writable by others) that fixes the arguments:

```
#!/bin/sh
# /usr/local/sbin/acmefrag-data (root:root, mode 0755)
exec /usr/local/lib/acmefrag/AcmeFrag.sh --lang en --auto /srv/data

# /etc/sudoers.d/acmefrag
youruser ALL=(root) NOPASSWD: /usr/local/sbin/acmefrag-data
```

**ACLs.** The trust check looks at the owner, the group and the mode bits.
POSIX ACLs (`getfacl`) are not evaluated: a file owned by root that carries an
extended ACL giving write access to another account passes the check. Only the
owner can set such an ACL, so this is not an escalation, but do not add ACL
entries to AcmeFrag files or their directories (`getfacl -R /usr/local/lib/acmefrag`
shows them).

**Search path.** AcmeFrag sets its own `PATH` before looking for any tool. As
root it is the fixed list `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`
(the caller's is ignored, so a doctored `PATH` never designates a tool run as
root); otherwise the caller's `PATH` is kept and `/usr/local/sbin`, `/usr/sbin`
and `/sbin` are added at the end when missing. `filefrag`, `xfs_fsr`, `e4defrag`,
`smartctl`, `xfs_db` and `e2freefrag` live there on Debian, and the `PATH` of a
root crontab is only `/usr/bin:/bin`.

Limit: because the root `PATH` is fixed, a tool installed outside these
directories (NixOS or Guix, `/opt`, a custom prefix) is not found when AcmeFrag
runs as root: the run stops with exit code `3`. Workaround: add a symbolic link to
the tool in `/usr/local/sbin`, for example
`ln -s /opt/xfsprogs/sbin/xfs_fsr /usr/local/sbin/xfs_fsr`.

Known limit: an account that can write into the target (another process) can
still replace a file by a symbolic link in the instant between the last check
and the start of `xfs_fsr` or `e4defrag`. These tools do not change the content
of the files they process.

### Refusal and exclusion rules

AcmeFrag refuses (code `10`, or `3` if a filesystem tool is missing) when: the
target is on the root filesystem (bind mounts included); the filesystem is
neither XFS nor EXT4; the mount is read-only; the disk is an SSD or of unknown
type (unless `--force-ssd`); another instance is running (code `4`); or the disk
is in poor health: SMART status other than PASSED (or already recorded by
`--health`), pending sectors, reallocated sectors reaching
`SMART_BAD_SECTOR_THRESHOLD`, or rising over `SMART_GUARD_DAYS` days of history
(unless `--force-health`; a simple warning in `--dry-run`). As root, it also
refuses code, configuration, state directory and report directory that do not
belong to a trusted account or that another account can modify (code `8`). Files
modified less than `MIN_FILE_AGE_MIN` minutes ago, symbolic links and paths
outside the target are skipped. The monitor stops the tool in progress on a
critical threshold (code `11`). The task is throttled by default: `nice 19` and
`idle` I/O (effective with BFQ).

## Usage

```bash
acmefrag --help                        # one-screen help
acmefrag /srv/data --dry-run           # see what would be done, change nothing
acmefrag /srv/data                     # interactive menu (in a terminal)
acmefrag /srv/data --auto              # first 10 eligible files, no questions
acmefrag /srv/data -s 0 -t 50 --auto   # filter off, 50 files
acmefrag /srv/data --format json --dry-run 2>/dev/null   # JSON summary only
```

The target may be the mount point or any directory inside it. Without a target,
`DEFAULT_TARGET` is used.

| Option | Effect |
|---|---|
| `--auto` / `--interactive` | Mode (default: interactive in a terminal, automatic otherwise) |
| `-s, --threshold N` (`--seuil`) | Smart threshold in MB per extent (default 4096, `0` = process everything) |
| `-t, --top N` | Number of eligible files processed in auto mode (default 10) |
| `-e, --min-extents N` | Minimum extents to process a file (default 2) |
| `-n, --dry-run` | Simulation (in 4.x `-n` meant `--top`: use `-t`) |
| `--force-ssd` | Allow an SSD (not recommended) |
| `--health` (`--sante`) | Health of the disk holding the target, without defragmenting (see below) |
| `--force-health` (`--force-sante`) | Defragment despite poor SMART health (not recommended) |
| `--no-monitor` / `--no-qos` | Disable the monitor / the CPU and I/O throttling (not recommended while the disk is busy) |
| `--config FILE` / `--print-config` | Single configuration file / show every setting and its origin |
| `-q, --quiet` / `-v, --verbose` | Reduced / detailed output (`-v` is repeatable; both together: exit 2) |
| `--no-color` / `--lang fr\|en` / `--format text\|json` | No colour / message language / output format |
| `-h, --help` (`--aide`) / `-V, --version` | One-screen help / version |

The relaunch under `nice` / `ionice` adds an internal `--qos-applied` argument
(an environment variable would be inherited by a cron or a script and would skip
the throttling): do not pass it yourself. With `-v`, the banner reports the
`nice` value and I/O class really in force, or "not applied".

The former French names (`--seuil`, `--sante`, `--force-sante`, `--aide`) are
still accepted. An unknown argument, or a missing or invalid value, exits with
code `2` and does nothing; so do `-q` and `-v` together.

**Language.** Messages follow `--lang`, then the `ACMEFRAG_LANG` environment
variable, then `LC_ALL`, `LC_MESSAGES`, `LANG` (first non-empty value): `en...`
gives English, anything else (`fr`, `C`, `POSIX`, `de_DE`, empty) gives French.
Under `sudo`, the language resolved in the user's process is passed on as
`--lang`. Messages live in `locale/fr.msg` and `locale/en.msg` (`key=format`
lines, never sourced); help is in `locale/help.fr.txt` and `locale/help.en.txt`.
What an external program can read does not change with the language: the last
line of `--health` (`BILAN SANTÉ : …`) stays in French, as do the CSV header,
the log levels and the exit codes.

**JSON.** With `--format json`, standard output carries one line, one JSON
object (run summary, or `--health` summary), identical in both languages;
everything else goes to standard error and the mode becomes non-interactive
(`--interactive` is refused, code `2`). Details: [json.md](json.md).

### Interactive menu

1. Defragment the first N eligible files
2. Defragment beyond an extent threshold
3. Choose files from the ranking
4. Show the ranking · 5. Rescan · 6. Free-space status
7. Global `xfs_fsr` defragmentation (XFS, bounded duration)
d. Toggle dry run · q. Quit

### Example (abridged)

Captured from a run in the test harness, with stubbed tools (hence the tiny
sizes and durations), trimmed and with paths shortened. The default console is
quiet: a banner, one line per step with its duration, warnings, errors (what,
why, what to do) and a final verdict with the log path:

```
AcmeFrag v5.0.0 — auto — /srv/data
✓ Safety checks (0s)
✓ Scan: 50 fragmented file(s) out of 50 scanned (0s)
Eligible files: 50 / 50 (threshold 4096 MB/extent)
✓ Defragmentation: 8 defragmented (9s)
✓ Done: 8 defragmented, 0 no gain, 0 skipped, 0 failed. Log: /home/user/.local/state/acmefrag/acmefrag.log
```

With `-v`, the banner is followed by details and each file gets one line
(`[time] (size) name : result`); the first lines of a run:

```
[13:42:26] (    1B) exemple-01.bin                               : 5 → 1 extents (-4)
[13:42:27] (    1B) exemple-02.bin                               : 5 → 1 extents (-4)
[13:42:28] (    1B) exemple-03.bin                               : 5 → 1 extents (-4)
```

## Disk health (`--health`)

```bash
acmefrag /srv/data --health
```

A `smartctl -n standby -i` probe (SATA bridge: automatic fallback to `-d sat`),
then a `smartctl -n standby -H -i -A -l error` reading: **no self-test**, and a sleeping disk is not woken up (the measure is
postponed). Each measure is appended to `<state>/health/<serial number>.tsv`
(status, attributes 1, 5, 9, 187, 188, 194, 196, 197, 198, 199, ATA errors) and
compared with the previous one, with the "before → after" change.

Alerts (exit code `12`):

- SMART status other than `PASSED`: on **change** only (an already reported
  FAILED is recalled as "known" in the log so real aggravations are not
  drowned);
- rise of attributes 5, 196, 197, 198, 199 (CRC: cable or enclosure) or of the
  number of ATA errors;
- temperature (attribute 194, else 190) strictly above `SMART_TEMP_ALERT_C` (the
  monitor during a defragmentation stops as soon as `DISK_TEMP_THRESHOLD_C` is
  reached).

A disk without a readable serial number is measured without history (no
comparison possible); a disk whose SMART returns neither status nor attribute is
"measure unavailable" (exit code `13`, also when `smartctl` does not answer
within `TIMEOUT_SMART`).

The last line, `BILAN SANTÉ : …`, sums the result up for an orchestrator. It is
absent when the run is refused (code `8`). There is no lock: `--health` can run
during a defragmentation.

**Guard.** Before any defragmentation, AcmeFrag refuses (code `10`) a disk whose
status is other than PASSED, today **or at a past `--health` measure** (a FAILED
caused by a fluctuating attribute such as Raw_Read_Error_Rate can become PASSED
again: the disk stays suspect), with pending sectors (197), whose reallocated
sectors (5) reach `SMART_BAD_SECTOR_THRESHOLD` (50, the monitor's threshold) or
have risen since the oldest `--health` measure of the last `SMART_GUARD_DAYS`
days (30): heavy writes on a dying disk hasten its end. The guard reads the
history without writing it; the window keeps a daily `--health`, which records
the rise, from making it forgotten before the next defragmentation.
`--force-health` overrides it; in `--dry-run` it is a simple warning, and the
check is replayed when leaving dry run from the menu (key `d`). If SMART is
unreadable (smartmontools missing, silent enclosure), the guard warns and lets
the run go on.

## Automation with cron

A root cron needs a copy of AcmeFrag owned by root (see [Security](#security)):
a clone in your home directory is refused.

```bash
sudo crontab -e
# Every week: no terminal -> automatic mode
@weekly /usr/local/bin/acmefrag /srv/data --auto
# Every day at 8: disk health
0 8 * * * /usr/local/bin/acmefrag /srv/data --health
```

No `PATH=` line is needed: AcmeFrag sets its own search path (see
[Security](#security)).

## Configuration

The defaults are the table in [`config.sh`](../config.sh): **do not edit it**.
Write your settings as `KEY=value` lines in:

1. `/etc/acmefrag/acmefrag.conf` (system);
2. `${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf` (user; under `sudo`,
   `~/.config/acmefrag/acmefrag.conf` in the home directory of `SUDO_USER`).

[`acmefrag.conf.example`](../acmefrag.conf.example) lists every key, commented
out, with its default and a one-line effect.

```bash
# ~/.config/acmefrag/acmefrag.conf
DEFAULT_TARGET=/srv/data
INTEL_THRESHOLD_MO=2048
SMART_BAD_SECTOR_THRESHOLD=20
SCAN_EXCLUDES=*.tmp *.part
# a comment takes the whole line
QOS_ENABLE=no
```

The files are **never sourced**: no `$(...)`, no variables, no quoting rules
beyond one pair of matching quotes around a value. A list is written on one
line, separated by spaces (no space inside an item; a value that starts with `(`,
or an item that starts with a quote, is a 4.x bash array and is refused with exit code 2:
write `SCAN_EXCLUDES=*.tmp *.part` instead of `SCAN_EXCLUDES=('*.tmp' '*.part')`; a quote or
`)` inside or at the end of an item, as in `/srv/data/l'atelier` or `/srv/Films(VO)`, is an ordinary character). An unknown key or a
malformed line gives a warning with the file and line number; for a duplicate,
the last occurrence wins. `#` starts a comment only at the start of a line:
after a value, it is part of the value. Booleans: `true|false|yes|no|1|0`. As
root (under `sudo`), the user file is read only if it passes the trust check
(see [Security](#security)): owned by root, or by the sudo user when AcmeFrag
itself belongs to that user, and not writable by anyone else. Otherwise it is
skipped with a warning (the check stays blocking, code 8, for `/etc` and for
`--config`).

**Precedence**, from weakest to strongest: defaults < `/etc/acmefrag/acmefrag.conf`
< user file < `ACMEFRAG_<KEY>` environment variables (for example
`ACMEFRAG_DEFAULT_TARGET`) < options. `--config FILE` replaces both files.
`acmefrag --print-config` shows each setting and its origin (`default`, `/etc`,
`user`, `env`, `cli`, `--config`) **as seen by the current account**: as root, the
user file may be skipped (not trusted) and `/etc/acmefrag/acmefrag.conf` (mode
`0600`) is only readable by root. Run `sudo acmefrag --print-config` to see what
root will apply; without root, a note on standard error reminds you of it. `sudo` usually clears environment variables.
The `local.conf` that used to sit next to the script and the 4.x system file
`/etc/acmefrag.conf` are no longer read (a warning gives the new path; a root cron
that relied on the old file runs with the defaults until its settings are moved).
The unprefixed environment variables of 4.x (`INTEL_THRESHOLD_MO`, `SMART_BAD_SECTOR_THRESHOLD`,
`DRY_RUN`, `FORCE_SSD`, `FORCE_HEALTH`, and so on: every 4.x setting and run option) are no longer
read, even by a root cron. If any is set in the environment, a warning names it and its
replacement (`ACMEFRAG_<KEY>`, a key of the configuration file, or the option), and stays visible
with `-q`. `DRY_RUN` set to anything but `false` (`false`, `no` and `0`, in any case, count as
`false`) is refused with exit code 2: use `-n` or `--dry-run`, so that a simulation you asked
for never turns into a real run. `ACMEFRAG_DRY_RUN` is treated the same way (it is not a
setting either), and `ACMEFRAG_FORCE_SSD` or `ACMEFRAG_FORCE_HEALTH` in the environment give one
warning naming the options `--force-ssd` and `--force-health`. The same refusal applies when
the old `local.conf` or `/etc/acmefrag.conf` (read as text, never sourced) or a configuration
file has a line that mentions the word `DRY_RUN` in any form other than one simple
`DRY_RUN=false` assignment (`: "${DRY_RUN:=true}"`, `export FOO=1 DRY_RUN=true`, `declare -x`,
`readonly`, two assignments on a line, `export DRY_RUN=true`...); the message gives the file and
the line number. One exception, in a configuration file only: the word inside the value of a
known 5.0 key (`LINK_DIRS=/srv/DRY_RUN`) is plain text and is accepted; any `DRY_RUN` assignment
(`=`, `:=` or `+=`) on such a line is still refused. When `sudo` is needed, the names found travel to the relaunched process, so the
warning is shown once, there, even though `sudo` clears the environment. For tests only: `ACMEFRAG_SYSTEM_CONF` and
`ACMEFRAG_USER_CONF` replace the two paths, `ACMEFRAG_LEGACY_SYSTEM_CONF` the
old `/etc/acmefrag.conf` checked for the warning, `ACMEFRAG_STATE_DIR` replaces the
state directory (the trust checks still apply), `ACMEFRAG_TEST_BASH_VERSION`
(`MAJOR MINOR`) simulates a bash version for the 4.4 minimum check.

| Key | Default | Effect |
|---|---|---|
| `DEFAULT_TARGET` | *(empty)* | Target when none is given (empty: required argument in auto mode, interactive choice otherwise) |
| `ALLOW_ROOT_FS` | `false` | Allow the root filesystem (not recommended) |
| `INTEL_THRESHOLD_MO` | `4096` | Average extent (MB) above which a file is ignored; `0` = process everything |
| `DEFAULT_MIN_EXTENTS` | `2` | Minimum extents to process a file (2 or more) |
| `DEFAULT_TOP_LIMIT` | `10` | Eligible files processed in auto mode (1 or more) |
| `MIN_FILE_AGE_MIN` | `60` | Ignore files modified less than N minutes ago |
| `GLOBAL_FSR_TIMEOUT_SEC` | `10800` | Maximum duration of the global `xfs_fsr` pass (seconds) |
| `SCAN_EXCLUDES` | `*.tmp *.part *.parts *.crdownload *~` | Patterns excluded from the scan (one line, no space inside a pattern, no glob expansion) |
| `LINK_DIRS` | *(empty)* | Link directories, absolute or relative to the target (one line, no space inside a name). A multi-name file is measured once, under a name located elsewhere in the target, and under one of these directories only if it has no other name. An entry outside the target is ignored with a warning; a missing one is ignored (log `DEBUG`). It never widens what is processed. Empty: first name met |
| `REPORT_DIR` | *(empty = `<state>/reports`)* | CSV reports directory (absolute path); see the paths below |
| `REPORT_MAX_AGE_DAYS` | `30` | CSV reports older than this are removed |
| `ALLOW_SSD_DEFRAG` | `false` | Allow SSDs (not recommended: wear, no gain) |
| `QOS_ENABLE` | `true` | CPU and I/O throttling |
| `QOS_NICE` | `19` | CPU niceness (19 = lowest priority) |
| `QOS_IO_CLASS` | `3` | I/O class: 3 = idle, 2 = best-effort; 1 (realtime) is refused, exit code 2 |
| `MONITOR_ENABLE` | `true` | Real-time SMART and temperature monitor |
| `MONITOR_INTERVAL_SEC` | `30` | Seconds between two readings (1 or more; a SMART reading costs a request to the disk or its enclosure) |
| `SMART_BAD_SECTOR_THRESHOLD` | `50` | Reallocated sectors (SMART 5): the monitor stops the run, and defragmentation is refused, as soon as it is reached (`>=`; `0` = criterion off) |
| `SMART_BAD_SECTOR_DRIFT_THRESHOLD` | `5` | Rise of reallocated sectors during a run that stops it |
| `DISK_TEMP_THRESHOLD_C` | `60` | Disk temperature that stops the run (°C) |
| `SYSTEM_TEMP_THRESHOLD_C` | `85` | System temperature that stops the run (°C) |
| `AUTO_STOP_ON_ALERT` | `true` | Stop the tool in progress on an alert |
| `SMART_TEMP_ALERT_C` | `55` | `--health`: alert if the disk temperature is strictly above this value (°C) |
| `SMART_GUARD_DAYS` | `30` | Guard (1 to 3650): period over which a rise of reallocated sectors blocks defragmentation |
| `TIMEOUT_SMART` | `20` | `smartctl` limit (seconds, integer from 1 to 3600: `0` or more than 3600 is refused, code 2). Exceeded: `--health` exits with code `13` (JSON `"health":"unavailable"`), the monitor skips the reading and goes on, the guard warns and goes on |
| `TIMEOUT_XFS_DB` | `60` | `xfs_db` limit (free-space analysis). Exceeded: warning, free space shown as unavailable |
| `TIMEOUT_E2FREEFRAG` | `60` | `e2freefrag` limit (free-space analysis). Same effect |
| `TIMEOUT_FINDMNT` | `10` | `findmnt` and `lsblk` limit. Exceeded during the safety checks: refusal (code `10`), because the decision cannot be made. `xfs_fsr` and `e4defrag` have no limit here (long by nature, already monitored) |

Runtime options (`--dry-run`, `--force-ssd`, `--force-health`) are command-line
only: no file or variable sets them.

### Paths

| What | Where |
|---|---|
| State directory `<state>` | `${XDG_STATE_HOME:-~/.local/state}/acmefrag` of the calling user (under sudo: `~/.local/state/acmefrag` in the home directory of `SUDO_USER`); `/var/log/acmefrag` (`/var/lib/acmefrag` if `/var/log` is not safe) for root without `SUDO_USER`; also under sudo when the installation belongs to root (the sudo user's directory is then not used, see [Security](#security)) |
| Log | `<state>/acmefrag.log` |
| CSV reports | `REPORT_DIR`, by default `<state>/reports/` |
| Health history | `<state>/health/<serial number>.tsv` (derived, not configurable) |
| Lock | `${XDG_RUNTIME_DIR:-/run/user/UID}/acmefrag.lock`; `/run/acmefrag.lock` for root; `<state>/acmefrag.lock` if the runtime directory is missing (never `/tmp`) |

Directories are created with mode `0700`. The old `reports/` directory next to
the code is no longer used (neither migrated nor deleted: a warning mentions
it). A health history left in `REPORT_DIR/sante/`, or in the 4.x default place
`<code directory>/reports/sante/`, is not read either (a warning names the
directory; the SMART guard starts from scratch: move the `.tsv` files to
`<state>/health/` to keep it).

## Console, log and CSV report

### Console

By default the console stays quiet: one line per step (`✓`, `!` or `✗`, with its
duration), warnings, errors (what, why, what to do) and a verdict line that gives
the log path. `-q` keeps only errors (on standard error), safety alerts (health alerts, a
configuration file ignored because it is not trusted) and the verdict; the
`BILAN SANTÉ` line of `--health` is printed at every verbosity, unchanged; `-v`
adds one line per file, the ranking, the monitor status and the messages of the
external tools. Colour appears only on a terminal, never with `--no-color` or a
non-empty `NO_COLOR`; without a terminal there is no colour and no decorative emoji (the
banner line stays). Errors go to standard error, the rest to standard output.

### Log

The full log is `<state>/acmefrag.log` (mode `0600`), always at the same level of
detail whatever the console: one line per message,
`YYYY-MM-DDTHH:MM:SS+hh:mm LEVEL message`, with `LEVEL` among `DEBUG`, `INFO`,
`WARN`, `ERROR`. It rotates at 1 MiB and keeps five files (`acmefrag.log.1` to
`.5`). If the log is writable nowhere, a warning says so and the run goes on. The
former per-day logs of `REPORT_DIR` are neither migrated nor deleted.

### CSV report

`<state>/reports/fragmentation_YYYY-MM-DD.csv`, **tab** separated (file names
often contain `;`), sorted by extents then size, descending:

```
Octets	Extents	Taille	Chemin
2899102105	731	2.7G	/srv/data/exemple-01.bin
```

The header words are French in both languages (machine contract). One line per
**inode**: a file with several names (hard links) appears once, under the first
name met, so the space of fragmented files is counted once per file, not per
name. The scan logs each skipped name (`<name>: already handled via <first
name>`, visible with `-v`) and summarises it ("multi-name" files: files that have
several names on the disk, not necessarily all inside the target). With `-v`,
the summary line comes just before the step line:

```
Multi-name files: 12 (38.5G shared) · links skipped: 15
✓ Scan: 42 fragmented file(s) out of 1870 scanned (31s)
```

## Exit codes

`0` OK · `1` error · `2` usage · `3` missing dependency · `4` already running ·
`5` partial success · `8` unsafe installation (see [Security](#security)) · `10`
security refusal · `11` stopped by the monitor · `12` health alert (`--health`) ·
`13` health measure unavailable (SMART missing, disk asleep or not mounted,
`smartctl` silent) · `130` interrupted (Ctrl+C) · `143` terminated (SIGTERM).

Detailed table, causes, remedies and the mapping from 4.x:
[exit-codes.md](exit-codes.md) ([Français](exit-codes.fr.md)).

## JSON output

`--format json` writes one JSON object on standard output and nothing else.
Keys, types and enumerations: [json.md](json.md) ([Français](json.fr.md)).

## Layout of the repository

```
AcmeFrag.sh                  Entry point: arguments, root, QoS, lock, orchestration
config.sh                    Documented defaults (key table) and validation
acmefrag.conf.example        Every key, commented out, with its default
lib/config.sh                KEY=value reader (never sources a file)
lib/i18n.sh                  Language choice and message catalogue
lib/output.sh                Console, log, JSON output
lib/common.sh                Exit codes, filesystem/disk helpers, extent measure
lib/security_checks.sh       Preliminary checks, target selection
lib/security_monitor.sh      Background SMART / temperature monitor
lib/disk_health.sh           Disk health: passive SMART, history, alerts, guard
lib/scan_functions.sh        Scan to CSV, report rotation
lib/defrag_functions.sh      Measured defragmentation (xfs_fsr / e4defrag)
lib/display_functions.sh     Ranking, summaries, free-space health
lib/maintenance_functions.sh Interactive menu
locale/                      Messages (fr.msg, en.msg) and help (help.fr.txt, help.en.txt)
docs/                        This reference, exit codes, JSON schema (EN and FR)
tests/run_tests.sh           Unit tests (no root, no disk; fake smartctl and sudo)
tests/integration.sh         Real tests on XFS/EXT4 loop images (root, CI only)
```

```bash
make lint          # shellcheck
make test          # unit tests
sudo make it       # integration tests (loop images, no real disk touched; IT_TMPDIR=/var/tmp if /tmp is in RAM)
```

## Troubleshooting

- **"is on the root filesystem"**: the disk is not mounted (`findmnt /srv/data`),
  or the target is a bind mount of the root. This is intended: the system disk is
  never defragmented by mistake.
- **"/etc/acmefrag.conf is no longer read"**: the 4.x system file is ignored and
  the run uses the defaults. Copy its `KEY=value` lines to
  `/etc/acmefrag/acmefrag.conf` (mode `0600`), then remove the old file.
- **"Unprefixed environment variables are no longer read"**: a 4.x cron line such
  as `SMART_BAD_SECTOR_THRESHOLD=20` or `FORCE_SSD=true` has no effect any more. Rewrite it as
  `ACMEFRAG_SMART_BAD_SECTOR_THRESHOLD=20`, put the key in the configuration file, or use the
  option (`--force-ssd`, `--force-health`).
- **"DRY_RUN is not read from the environment"** (also for `ACMEFRAG_DRY_RUN`), **"... sets DRY_RUN,
  which is no longer read"** or **"DRY_RUN is no longer a setting"** (exit code 2): replace `DRY_RUN=true` (in the
  environment, in the old `local.conf` or `/etc/acmefrag.conf`, or in a configuration file) by
  `-n` or `--dry-run` on the command line; the run was refused so that it does not become a real one.
- **"... is a space-separated list, not a bash array"** (exit code 2): a list copied from 4.x
  with parentheses, or items wrapped in quotes. Write it on one line without them: `SCAN_EXCLUDES=*.tmp *.part`.
- **"Disk type unknown"**: the kernel does not say whether the disk is rotational
  (`lsblk -o NAME,ROTA`). Use `--force-ssd` if you are sure it is a hard disk.
- **"Refused: ... can be modified by another account"**: see
  [Security](#security); run `stat -c '%U %G %a' <path>` on the file and its
  parent directories.
- **"SMART unavailable"**: install `smartmontools`; some external enclosures do
  not relay SMART.
- **"Defragmentation refused: SMART status FAILED"** (or "... recorded on ..."):
  the disk announces its end, even if it shows PASSED today; back it up rather
  than reorganise it. `acmefrag <target> --health` shows the evolution,
  `--force-health` overrides.
- **Many "Not enough free space"**: free some room or run the global
  defragmentation (menu 7, XFS).
- **Nothing is processed**: the files may already be contiguous enough (column
  `ELIGIBLE`); try `-s 0`.
- **A fragmented file is missing from the ranking**: it may have another name
  (hard link) already measured; look for `already handled via` in the log (the
  log text follows the language).
- **"The scan met errors (find exit code N)"**: a file disappeared or a
  directory could not be read during the walk of an active disk. The pass goes
  on with the list obtained; run again later if a file you expected is missing.
- **`kill <pid>` seems ignored during the scan**: the signal is handled once the
  scan pipeline (`find`, `filefrag`, `sort`) ends, which can take minutes on a
  big disk. Ctrl+C and `systemctl stop` (which signals the whole control group)
  act at once.
- **Exit code 13 with `--health`**: wake or mount the disk, install
  `smartmontools`, or check the cabling; with a silent device the run ends after
  `TIMEOUT_SMART` seconds.

## Licence

Copyright (C) 2026 Jean-Philippe Reculeau.

This program is free software, distributed under the **GNU General Public
License v3** or any later version (`GPL-3.0-or-later`): you may use it, including
commercially, modify it and redistribute it, provided that any redistributed
version stays under the GPL with its source code. It comes with **no warranty**.
Full text: [LICENSE](../LICENSE).

Further reading: [XFS documentation](https://xfs.wiki.kernel.org/) ·
[xfs_fsr(8)](https://man7.org/linux/man-pages/man8/xfs_fsr.8.html) ·
[e4defrag(8)](https://man7.org/linux/man-pages/man8/e4defrag.8.html) ·
[filefrag(8)](https://man7.org/linux/man-pages/man8/filefrag.8.html)
