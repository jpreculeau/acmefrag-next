# Changelog

## 5.0.0 — unreleased

First release of this repository. See the [README](README.md) and the
[reference](docs/acmefrag.md).

### Breaking

- **Configuration is no longer sourced and has moved.** Files hold plain
  `KEY=value` lines. The system file is `/etc/acmefrag/acmefrag.conf` (it was
  `/etc/acmefrag.conf`); the user file is
  `${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf` (that of `SUDO_USER`
  under sudo). The `local.conf` next to the script is no longer read (a warning
  gives the new path). Precedence: defaults, system file, user file,
  `ACMEFRAG_<KEY>` environment variables, options; unprefixed variables are
  ignored. Booleans accept `true|false|yes|no|1|0`. A list is one line,
  space-separated, with no glob expansion (so no spaces inside an item).
- **Logs, reports, health history and the lock have moved out of the code
  directory.** State directory `<state>`:
  `${XDG_STATE_HOME:-~/.local/state}/acmefrag` (that of `SUDO_USER` under sudo,
  only if root can write there safely; otherwise a warning and a fallback to the
  system directory), or `/var/log/acmefrag` for root without `SUDO_USER` (cron;
  `/var/lib/acmefrag` if `/var/log` is not safe, exit code 8 if neither is).
  Reports go to `<state>/reports` by default (`REPORT_DIR`), the health history
  to `<state>/health/` (it was `REPORT_DIR/sante/`; derived, not configurable).
  The lock is `${XDG_RUNTIME_DIR:-/run/user/UID}/acmefrag.lock`
  (`/run/acmefrag.lock` for root, `<state>/acmefrag.lock` if the runtime
  directory is missing, never `/tmp`). Directories are created with mode `0700`.
  The old `reports/` directory and the old per-day logs are neither migrated nor
  deleted, and an old health history is not read any more (a warning says so: the
  SMART guard starts from scratch; move the `.tsv` files to keep it).
- **Exit codes renumbered.** Common codes: `0` OK, `1` error, `2` usage, `3`
  missing dependency, `4` lock, `5` partial success, `8` unsafe installation,
  `130`, `143`. Tool-specific codes moved: security refusal `3` becomes `10`,
  stop by the monitor `5` becomes `11`, health alert `6` becomes `12`, health
  unavailable `7` becomes `13`. Update any script that tests `3`, `5`, `6` or
  `7`. See [docs/exit-codes.md](docs/exit-codes.md).
- **Options are in English; `-n` now means `--dry-run`.** Canonical names:
  `--threshold`, `--health`, `--force-health`. The French names stay as aliases
  (`--seuil`, `--sante`, `--force-sante`, `--aide`). The number of files is set
  with `-t, --top` (it was `-n`): `acmefrag DIR -n 50` is rejected with exit code
  2 and a message pointing to `-t`. `-s` still sets the threshold.
- **Log format.** The per-day files are replaced by a single
  `<state>/acmefrag.log` (mode `0600`), one line per message:
  `YYYY-MM-DDTHH:MM:SS+hh:mm LEVEL message` with `LEVEL` among `DEBUG`, `INFO`,
  `WARN`, `ERROR`. It rotates at 1 MiB and keeps five files (`.1` to `.5`).
- **Quieter console.** The console is no longer a copy of the log: one `✓`, `!`
  or `✗` line per step with its duration, warnings, errors (what, why, what to do)
  and a final verdict line with the log path. See "Changed".
- **JSON summary replaces the text lines for wrappers.** `--format json` writes
  one JSON object on standard output; the text lines `liens ignorés` and
  `Fichiers multi-noms` should be replaced by the keys `skipped_links` and
  `multi_name_files`, and the `BILAN SANTÉ` line by `health`, `exit` and
  `attributes`. The text lines are unchanged for now, but only the JSON keys are
  a stable interface. See [docs/json.md](docs/json.md).
- **Default exclusions changed.** `*~` is now excluded; `SCAN_EXCLUDES` is
  `*.tmp *.part *.parts *.crdownload *~`. Further patterns
  belong in your own configuration file.

### Added

- Configuration reader (`lib/config.sh`): unknown keys and malformed lines give a
  warning with `file:line`, the last duplicate wins, nothing is ever executed.
  An untrusted user file is skipped with a warning when running as root; the
  system file and `--config` file still exit with code 8.
- Options `--config FILE` (replaces both files) and `--print-config` (every value
  with its origin), plus `-q, --quiet`, `-v, --verbose` (repeatable),
  `--no-color`, `--lang fr|en` and `--format text|json`. An invalid value exits
  with code 2. `NO_COLOR` is honoured.
- English interface. Every message (console, verdicts, errors, warnings,
  interactive menu, log text) comes from a catalogue, `locale/fr.msg` and
  `locale/en.msg` (plain `key=format` lines, never sourced), and `--help` exists
  in both languages. The language is chosen by `--lang`, then `ACMEFRAG_LANG`,
  then `LC_ALL`, `LC_MESSAGES`, `LANG`: a value starting with `en` gives English,
  anything else gives French. The relaunch under `sudo` passes the resolved
  language on.
- JSON summary (`--format json`): one line on standard output, written once per
  run on every exit once the target is known (refusals and errors included, with
  the real exit code). Run summary
  `{"version","mode","target","scanned","eligible","defragmented","failed","skipped_links","multi_name_files","exit","log"}`;
  `--health` gives `{"health","device_serial_hash","attributes","exit"}`. The
  disk serial number is never in the JSON, only the first 12 hex characters of
  its SHA-256. Strings are escaped so that the output is always valid UTF-8 JSON,
  and keys and values are identical in both languages. JSON output is
  non-interactive: it implies `--auto` (unless `--dry-run` or `--health`), and
  `--format json --interactive` exits with code 2.
- New list key `LINK_DIRS` (also `ACMEFRAG_LINK_DIRS`; empty by default). A file
  with several names (hard links) is still measured once; names found under a
  link directory are set aside and handled last, so the file is measured under a
  name located elsewhere in the target, and only if it has none, under the first
  of its link-directory names. Entries are absolute or relative to the target and
  normalised; an entry outside the target is ignored with a warning, a missing
  one is ignored (`DEBUG` in the log). It never widens what is processed.
- Time limits on every external command that can hang (SIGTERM at the limit,
  SIGKILL 5 s later): `smartctl` (`TIMEOUT_SMART=20`), `xfs_db`
  (`TIMEOUT_XFS_DB=60`), `e2freefrag` (`TIMEOUT_E2FREEFRAG=60`), `findmnt` and
  `lsblk` (`TIMEOUT_FINDMNT=10`). Integers from 1 to 3600 seconds; `0` or more is
  refused with exit code 2. `xfs_fsr` and `e4defrag` stay without a limit (long by
  design, already monitored). A timeout is logged as a `WARN` naming the command
  and the delay, never its arguments. Consequences: `--health` exits with 13 when
  `smartctl` does not answer; the monitor skips that reading, warns once and keeps
  running; the pre-defragmentation health guard warns and continues; `xfs_db` and
  `e2freefrag` give a warning and the free-space analysis is shown as
  unavailable; `findmnt` or `lsblk` timing out during the safety checks refuses
  the run with exit code 10 (the safety decision cannot be made).
- A missing required tool (`findmnt`, `lsblk`, `filefrag`, `flock`, `timeout`,
  `sudo`) exits with code 3 before any privilege escalation; a missing `xfs_fsr`
  or `e4defrag` exits with code 3 once the target filesystem is known. A run where
  some files failed and some were processed exits with code 5.
- bash 4.4 or newer is required; the check is the first thing the script does,
  and an older bash gets a one-line message (both languages) and exit code 3.
- Documentation: a short README in English and French, a reference
  ([docs/acmefrag.md](docs/acmefrag.md), [Français](docs/acmefrag.fr.md)), exit
  codes and JSON schema (English and French), and
  [`acmefrag.conf.example`](acmefrag.conf.example) listing every key, commented
  out, with its default.

### Changed

- `-q` keeps errors (standard error) and the verdict; `-v` adds per-file lines,
  the ranking, the monitor status and the messages of `xfs_fsr` and `e4defrag`
  (these and the `filefrag` messages are always in the log, at `DEBUG` or `ERROR`
  on failure). Without `-v`, at most five per-file failures are printed; the rest
  are counted and logged.
- Colour is used only on a terminal, never with `--no-color` or a non-empty
  `NO_COLOR`. Without a terminal there are no banners and no decorative emoji; the
  marks `✓ ! ✗` stay. Errors go to standard error, everything else to standard
  output; with `--format json` the whole console goes to standard error.
- `--help` is reduced to one screen and points to the documentation.
- AcmeFrag no longer forces `LC_ALL`: the caller's locale is kept. The steps whose
  output is read or sorted set `LC_ALL=C` themselves (`filefrag`, `xfs_fsr`, the
  CSV sort). File names are shortened by character, never inside a UTF-8
  sequence.
- Machine contracts do not depend on the language: the final `BILAN SANTÉ : …`
  line of `--health`, the CSV header (`Octets`, `Extents`, `Taille`, `Chemin`)
  and the log levels are unchanged, and exit codes are identical. The interactive
  confirmation accepts `o`, `O`, `y` and `Y` in both languages.
- The run takes the lock before opening the log, so a refused second instance
  leaves the first one's log alone. A run that ends with an error prints a
  failure verdict with the log path.
- `clean_old_reports` only removes old CSV reports.

### Fixed

- A symbolic link or a special file (such as a FIFO) in place of the lock or the
  log is refused (exit 8) instead of being followed.
- If the log cannot be written, one warning goes to standard error, the run
  continues and the verdict says the log is unavailable.
- `getent` is bounded by a 10 s timeout.
- A missing message key is reported once per run in the log and prints the key; a
  missing help file is a clear error (exit 1).
