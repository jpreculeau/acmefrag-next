# Exit codes

AcmeFrag always ends with one of these codes. They are stable: scripts and
schedulers can rely on them. Codes 0 to 8 and 130/143 follow a common
convention; codes 10 to 13 are specific to
AcmeFrag.

| Code | Meaning | When | What to do |
|---|---|---|---|
| `0` | Success | The run finished, or there was nothing to do (no eligible file, no new health degradation, `--help`, `--version`, `--print-config`). | Nothing. |
| `1` | Error | An unexpected error, or every processed file failed. | Read the log (`<state>/acmefrag.log`) and the message on the screen. |
| `2` | Usage error | Unknown option, missing or invalid value, `-q` together with `-v`, two targets, no target and no `DEFAULT_TARGET`, invalid configuration (including a list written as a 4.x bash array, in parentheses or with quoted items), `--format json` with `--interactive`; also the refusals that keep a requested simulation from becoming a real run: `DRY_RUN` or `ACMEFRAG_DRY_RUN` set in the environment to anything but `false`/`no`/`0` (use `-n`), a line that mentions `DRY_RUN` other than a simple `DRY_RUN=false` in the old `local.conf`, in `/etc/acmefrag.conf` or in a configuration file (the message gives the file and the line); the word inside the value of a known key in a configuration file (`LINK_DIRS=/srv/DRY_RUN`) is accepted, any `DRY_RUN` assignment is refused. Nothing was done. | Fix the command line or the configuration (`--help`, `--print-config`). |
| `3` | Missing dependency | A required tool is absent: `findmnt`, `lsblk`, `filefrag`, `flock`, `timeout`, `sudo` when root is needed, `xfs_fsr` (XFS target) or `e4defrag` (EXT4 target); also bash older than 4.4 (checked first, before anything is loaded). Detected before any privilege escalation, except the filesystem tools, which need the mount. | Install the package named in the message (`util-linux`, `e2fsprogs`, `xfsprogs`, `coreutils`). |
| `4` | Already running | Another instance holds the lock. | Wait for it to finish, or check that no stale process remains. |
| `5` | Partial success | At least one file failed and at least one was processed (defragmented, already optimal or simulated). | Read the failures in the summary and the log; run again if they were temporary (free space, file in use). |
| `8` | Unsafe installation | As root, the code, the configuration, the state or report directory, the log or the lock belongs to an untrusted account, is a symbolic link, or can be modified by another account. | Fix owners and permissions (see the "Security" section of docs/acmefrag.md). |
| `10` | Security refusal | A safety check refused the run: root filesystem, unsupported filesystem, read-only mount, SSD or unknown disk type, disk in bad health, or `findmnt`/`lsblk` not answering within `TIMEOUT_FINDMNT` (the safety decision cannot be made). | Read the reason; `--force-ssd` overrides the SSD / unknown disk type refusal and `--force-health` the bad health one (not recommended); no option overrides a `findmnt`/`lsblk` timeout. |
| `11` | Stopped by the monitor | A critical threshold (reallocated sectors, temperature) stopped the tool in progress. | Check the disk (`--health`) and the temperatures before running again. |
| `12` | Health alert | `--health` only: the disk degraded since the last measurement. | Back up the data, then investigate the SMART report. |
| `13` | Health unavailable | `--health` only: no measure is possible (SMART missing, disk asleep, target absent or not mounted, history unreadable, `smartctl` not answering within `TIMEOUT_SMART`). | Wake or mount the disk, install `smartmontools`, or check the cabling; the measure is retried on the next run. |
| `130` | Interrupted | Ctrl+C (SIGINT). The tool in progress is stopped. | Run again when ready. |
| `143` | Terminated | SIGTERM (scheduler, `kill`). | Run again when ready. |

## From 4.x to 5.0

Codes 0, 1, 2, 4, 8, 130 and 143 are unchanged. The others moved, to leave room
for the common codes 3 (dependency) and 5 (partial):

| 4.x | 5.0 | Meaning |
|---|---|---|
| `3` | `10` | Security refusal |
| `5` | `11` | Stopped by the monitor |
| `6` | `12` | Health alert (`--health`, formerly `--sante`) |
| `7` | `13` | Health unavailable |
| — | `3` | New: missing dependency (formerly exit 1 or a refusal) |
| — | `5` | New: partial success (formerly exit 0) |

Update any script that tested for `3`, `5`, `6` or `7`.
