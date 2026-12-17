# Changelog

## 5.0.0 — unreleased

First release of this repository. See the [README](README.md) and the
[reference](docs/acmefrag.md).

### Breaking

- **Configuration is no longer sourced and has moved.** Files hold plain
  `KEY=value` lines. The system file is `/etc/acmefrag/acmefrag.conf` (it was
  `/etc/acmefrag.conf`); the user file is
  `${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf` (under sudo, the file
  `~/.config/acmefrag/acmefrag.conf` of the home directory of `SUDO_USER`). The
  `local.conf` next to the script is no longer read (a warning gives the new
  path), and neither is the 4.x system file `/etc/acmefrag.conf` (a warning names
  `/etc/acmefrag/acmefrag.conf`). Precedence: defaults, system file, user file, `ACMEFRAG_<KEY>`
  environment variables, options; unprefixed variables are no longer read (a warning names
  each one set in the environment and its replacement, once, even when the run is relaunched
  under `nice`/`ionice`; the names are removed from the environment of the relaunched process).
  A requested simulation never becomes a real run: `DRY_RUN` or `ACMEFRAG_DRY_RUN` set to
  anything but `false`/`no`/`0` (any case) in the environment, or, in the old `local.conf`,
  `/etc/acmefrag.conf` (read as text, never sourced) or a configuration file, any line that
  mentions `DRY_RUN` other than one simple `DRY_RUN=false` assignment (`: "${DRY_RUN:=true}"`,
  `export FOO=1 DRY_RUN=true`, `declare -x`, `readonly`, `export DRY_RUN=true`...), is refused with
  exit code 2 naming the file and line, use `-n`/`--dry-run`. Exception, in a configuration file
  only: the word inside the value of a known 5.0 key (`LINK_DIRS=/srv/DRY_RUN`) is accepted; any
  `DRY_RUN` assignment (`=`, `:=`, `+=`) on that line is refused. `ACMEFRAG_FORCE_SSD` and
  `ACMEFRAG_FORCE_HEALTH` in the environment give one warning naming the options. The 4.x variable
  warning is also shown, once, when `sudo` is needed. Booleans
  accept `true|false|yes|no|1|0`. A list is one line, space-separated, with no
  glob expansion (so no spaces inside an item); a 4.x bash array
  (`SCAN_EXCLUDES=('*.tmp' '*.part')`: a value starting with `(`, or an item
  starting with a quote; a quote or `)` inside or at the end of an item is fine) is refused with exit code 2
  and the expected format.
- **Logs, reports, health history and the lock have moved out of the code
  directory.** State directory `<state>`: `${XDG_STATE_HOME:-~/.local/state}/acmefrag`
  (under sudo, `~/.local/state/acmefrag` of the home directory of `SUDO_USER`,
  only if root can write there safely; otherwise a fallback to the system
  directory, recorded as an `INFO` line in the log), or `/var/log/acmefrag` for root without `SUDO_USER` (cron;
  `/var/lib/acmefrag` if `/var/log` is not safe, exit code 8 naming the directory
  and the reason if neither is). Reports go to `<state>/reports` by default
  (`REPORT_DIR`), the health history to `<state>/health/` (it was
  `REPORT_DIR/sante/`; derived, not configurable). The lock is
  `${XDG_RUNTIME_DIR:-/run/user/UID}/acmefrag.lock` (`/run/acmefrag.lock` for
  root, `<state>/acmefrag.lock` if the runtime directory is missing, never
  `/tmp`); exit code 4 is unchanged. Directories are created with mode `0700`.
  The old `reports/` directory and the old per-day logs are neither migrated nor
  deleted (a warning mentions `reports/` while it exists), and an old health
  history is not read any more, whether it is in `REPORT_DIR/sante/` or in the 4.x
  default place `reports/sante/` next to the code (a warning says so and gives the
  new location: the SMART guard starts from scratch; move the `.tsv` files to keep it).
- **Exit codes renumbered.** Common codes: `0` OK, `1` error, `2` usage, `3`
  missing dependency, `4` lock, `5` partial success, `8` unsafe installation,
  `130`, `143`. Tool-specific codes moved: security refusal becomes `10`, stop by
  the monitor `5` becomes `11`, health alert `6` becomes `12`, health unavailable
  `7` becomes `13`. Update any script that tests `3`,
  `5`, `6` or `7`. See [docs/exit-codes.md](docs/exit-codes.md).
- **`QOS_IO_CLASS` accepts only 2 (best-effort) and 3 (idle).** `1` (realtime)
  is refused like any invalid value, with exit code 2.
- **Options are in English; `-n` now means `--dry-run`.** Canonical names:
  `--threshold`, `--health`, `--force-health`. The French names stay as aliases
  (`--seuil`, `--sante`, `--force-sante`, `--aide`). The number of files is set
  with `-t, --top` (it was `-n`): `acmefrag DIR -n 50` is rejected with exit code
  2 and a message pointing to `-t`. `-s` still sets the threshold.
- **Log format.** The per-day files are replaced by a single
  `<state>/acmefrag.log` (mode `0600`), one line per message:
  `YYYY-MM-DDTHH:MM:SS+hh:mm LEVEL message` with `LEVEL` among `DEBUG`, `INFO`,
  `WARN`, `ERROR`. It rotates at 1 MiB and keeps five files (`.1` to `.5`; only
  the main process rotates, the monitor just appends).
- **Quieter console.** The console is no longer a copy of the log: one `✓`, `!`
  or `✗` line per step with its duration, warnings, errors (what, why, what to do)
  and a final verdict line with the log path. See "Changed".
- **JSON summary replaces the text lines for wrappers.** `--format json` writes
  one JSON object on standard output; the text lines `liens ignorés` and
  `Fichiers multi-noms` should be replaced by the keys `skipped_links` and
  `multi_name_files`, and the `BILAN SANTÉ` line by `health`, `exit` and
  `attributes`. The text lines are unchanged for now, but only the JSON keys are
  a stable interface. See [docs/json.md](docs/json.md).

### Added

- Configuration reader (`lib/config.sh`): an unknown key or a malformed line
  gives a warning with `file:line`, the last duplicate wins, nothing is ever
  executed.
- Options `--config FILE` (replaces both files) and `--print-config` (every value
  with its origin), plus `-q, --quiet`, `-v, --verbose` (repeatable),
  `--no-color`, `--lang fr|en` and `--format text|json`. An invalid value exits
  with code 2. `NO_COLOR` is honoured.
- English interface. Every message (console, verdicts, errors, warnings,
  interactive menu, log text) comes from a catalogue, `locale/fr.msg` and
  `locale/en.msg` (plain `key=format` lines read with the configuration reader and
  never sourced; formats use only `%s`, `%d` and `%%`), and `--help` exists in
  both languages (`locale/help.fr.txt`, `locale/help.en.txt`). A missing key
  prints the key and writes one `WARN` per run to the log.
- The language is chosen by `--lang`, then `ACMEFRAG_LANG`, then `LC_ALL`,
  `LC_MESSAGES`, `LANG` (first non-empty value): a value starting with `en` gives
  English, anything else (`fr`, `C`, `POSIX`, `de_DE`, empty) gives French. The
  relaunch under `sudo` passes the language resolved in the user's process as
  `--lang`, so `sudo` resetting the environment does not change it. `--lang`
  anywhere on the command line also applies to usage errors found earlier on that
  line.
- JSON summary (`--format json`): one line on standard output, written once per
  run on every exit once the target is known (refusals and errors included, with
  the real exit code). A run gives
  `{"version","mode","target","scanned","eligible","defragmented","failed","skipped_links","multi_name_files","exit","log"}`;
  `--health` gives `{"health":"ok|alert|unavailable","device_serial_hash","attributes","exit"}`.
  The disk serial number is never in the JSON, only the first 12 hex characters of
  its SHA-256. Strings are escaped so that the output is always valid UTF-8 JSON
  (control characters, DEL and C1 controls as `\u00xx`, bytes that are not valid
  UTF-8 as U+FFFD), and keys and values are identical in both languages. JSON
  output is non-interactive: it implies `--auto` (unless `--dry-run` or
  `--health`), and `--format json --interactive` exits with code 2. Text mode is
  unchanged.
- New list key `LINK_DIRS` (also `ACMEFRAG_LINK_DIRS`, shown by `--print-config`;
  empty by default). A file with several names (hard links) is still measured
  once; names found under a link directory are set aside and handled last, so the
  file is measured under a name located elsewhere in the target, and only if it
  has none, under the first of its link-directory names. Entries are absolute or
  relative to the target and normalised; an entry outside the target is ignored
  with a warning, a missing one is ignored (`DEBUG` in the log). `LINK_DIRS` only
  changes which name of a multi-name file is measured: it never widens what is
  processed. Empty, the behaviour is unchanged (first name met by the walk).
- Time limits on the external commands most likely to hang (SIGTERM at the limit,
  SIGKILL 5 s later): `smartctl` (`TIMEOUT_SMART=20`), `xfs_db`
  (`TIMEOUT_XFS_DB=60`), `e2freefrag` (`TIMEOUT_E2FREEFRAG=60`), `findmnt` and
  `lsblk` (`TIMEOUT_FINDMNT=10`), and `getent` (fixed 10 s, through a single
  helper; each answer is looked up once per run). The four keys take integers from 1 to 3600 seconds (also
  settable as `ACMEFRAG_<KEY>`); `0` or more than 3600 is refused with exit code
  2. `xfs_fsr` and `e4defrag` stay without a limit (long by design, already
  monitored). A timeout is logged as a `WARN` naming the command and the delay,
  never its arguments. Consequences: `--health` exits with 13 when `smartctl` does
  not answer (JSON `"health":"unavailable"`); the monitor skips that reading,
  warns once and keeps running (a timeout alone never stops the run); the
  pre-defragmentation health guard warns and continues, as for any unreadable
  SMART; `xfs_db` and `e2freefrag` give a warning and the free-space analysis is
  shown as unavailable; `findmnt` or `lsblk` timing out during the safety checks
  refuses the run with exit code 10, because the safety decision cannot be made
  (fail closed).
- bash 4.4 or newer is required. The check is the very first thing the script
  does, before anything is loaded; an older bash gets a one-line message (French
  and English) and exit code 3. `ACMEFRAG_TEST_BASH_VERSION` is a test-only
  variable, like `ACMEFRAG_STATE_DIR`, `ACMEFRAG_SYSTEM_CONF` and
  `ACMEFRAG_USER_CONF`.
- Documentation: a short README in English and French, a reference
  ([docs/acmefrag.md](docs/acmefrag.md), [Français](docs/acmefrag.fr.md)) with a
  sudoers example for the resolved script path, the search path, the ACL limit of
  the trust check and `--print-config` as root, exit
  codes and JSON schema (English and French), and
  [`acmefrag.conf.example`](acmefrag.conf.example) listing every key, commented
  out, with its default (a test keeps it in line with the defaults).

### Changed

- A missing required tool (`findmnt`, `lsblk`, `filefrag`, `flock`, `timeout`,
  `sudo`) exits with code 3 before any privilege escalation; a missing `xfs_fsr`
  or `e4defrag` exits with code 3 once the target filesystem is known (it used to
  be a security refusal).
- A run where at least one file failed and at least one was processed exits with
  code 5; if every processed file failed, code 1. Nothing eligible still exits
  with code 0.
- `-q` keeps errors (standard error), safety alerts (health alerts included) and
  the verdict; the `BILAN SANTÉ` line of `--health` is unchanged at every
  verbosity; `-v` adds per-file lines,
  the ranking, the monitor status and the messages of `xfs_fsr` and `e4defrag`
  (these and the `filefrag` messages are always in the log, at `DEBUG` or `ERROR`
  on failure; `-v` shows only a count for `filefrag`). Without `-v`, at most five
  per-file failures are printed; the rest are counted and logged.
- Colour is used only on a terminal, never with `--no-color` or a non-empty
  `NO_COLOR`. Without a terminal there is no colour and no decorative emoji; the
  marks `✓ ! ✗` and the banner line stay. Errors go to standard error, everything else to standard
  output; with `--format json` the whole console goes to standard error.
- `--help` is reduced to one screen and points to the documentation.
- AcmeFrag no longer forces `LC_ALL`: the caller's locale is kept (it carries the
  language). The steps whose output is read or sorted set `LC_ALL=C` themselves:
  `filefrag`, `xfs_fsr` (whose output is parsed and would break in a translated
  locale) and the CSV sort. File names are shortened by character, never inside a
  UTF-8 sequence. A missing help file is a clear error (exit 1).
- Machine contracts do not depend on the language: the final `BILAN SANTÉ : …`
  line of `--health` keeps its exact French text in both languages, the CSV header
  (`Octets`, `Extents`, `Taille`, `Chemin`) and the log levels are unchanged, and
  exit codes are identical. The interactive confirmation accepts `o`, `O`, `y` and
  `Y` in both languages.
- The run takes the lock before opening the log, so a refused second instance
  leaves the first one's log alone. A run that ends with an error also prints a
  failure verdict with the log path. If the log cannot be written, one warning goes
  to standard error, the run continues and the verdict says the log is
  unavailable.
- `clean_old_reports` only removes old CSV reports.
- `*~` is excluded by default: `SCAN_EXCLUDES` is `*.tmp *.part *.parts
  *.crdownload *~`.
- The disk serial number no longer appears in console messages at the default
  level, nor in the `BILAN SANTÉ` line (which cron mails): history messages name
  the history directory only. The full path, serial number included, is shown
  with `-v` and written to the log.
- The relaunch under `nice` / `ionice` is marked by an internal `--qos-applied`
  argument; the `ACMEFRAG_QOS_APPLIED` environment variable is no longer read, so
  an exported variable cannot skip the throttling. The `-v` banner reports the
  `nice` value and I/O class actually in force (or "not applied"); a parent that
  already runs with a `nice` value is not reported as "not applied" when the
  resulting value is at least `QOS_NICE`.
- `QOS_NICE` must be between 0 and 19 (invalid values exit with code 2).
- Configuration messages follow the console rules: the `!` mark (no emoji), hidden
  by `-q` unless they concern safety (an untrusted file that was ignored), and
  written to the log once it is open. Falling back to the system state directory
  (sudo with a root-owned installation, the normal case) is an `INFO` line in the
  log, not a warning on every run.
- `--print-config` run without root prints a note on standard error: root may skip
  the user file and alone can read a `0600` system file, so use
  `sudo acmefrag --print-config` to see what root applies.
- A silent `findmnt` on the default target is a safety refusal (code 10), no
  longer reported as "no target" (code 2).
- `xfs_fsr` and `e4defrag` no longer inherit the descriptors of the CSV being read
  and of the JSON summary.
- The CI workflow runs with read-only repository permissions.

### Security

- AcmeFrag sets its own `PATH` at startup: as root a fixed list (the caller's is
  ignored), otherwise the caller's with `/usr/local/sbin`, `/usr/sbin` and `/sbin`
  appended when missing.
- The directory lookups behind the trust check (`getent`) run under
  `timeout --kill-after=5 10` and are done once per run instead of at each check.
- Run as root, the message catalogues and help files are subject to the same trust
  check as the code (exit code 8). An untrusted user configuration file is skipped
  with a warning; the system file and a `--config` file still exit with code 8.
- A symbolic link in place of the lock or the log is refused (exit code 8), and so
  is a special file such as a FIFO.
- Root without `SUDO_USER` writes to `/var/log/acmefrag` only if `/var/log` is safe
  (not writable by a non-root group, no symbolic link), otherwise to
  `/var/lib/acmefrag`; the same system directory is the fallback of the sudo case.
- When the directory lookup for a group fails or times out, that group is no
  longer treated as private to the account: files writable by it stay untrusted.

### Fixed

- The monitor treats `SMART_BAD_SECTOR_THRESHOLD=0` as "criterion disabled", as the
  pre-defragmentation health guard already did: with `0`, the first readable
  reading used to raise an alert and stop the run (exit code 11).
- Tools in `/usr/sbin` (`filefrag`, `xfs_fsr`, `e4defrag`, `smartctl`, `xfs_db`,
  `e2freefrag`) were not found from a root crontab, whose `PATH` is
  `/usr/bin:/bin`: the scan was empty and `--health` could not run. The same
  lookup would have refused users whose `PATH` has no `sbin` (Debian 12 and
  older) before `sudo`. The new `PATH` handling (see Security) fixes both, and the
  documented cron recipe works without a `PATH=` line.
- A file deleted while the scan walked an active disk made `find` exit with code 1,
  which aborted the whole pass with "unexpected error" (exit 1) before anything
  was defragmented. The walk now uses `-ignore_readdir_race` where `find`
  supports it, and any other non-zero exit of `find` is one warning (console and
  log) instead of an abort.
- Run as root, the configuration warnings are printed once: the relaunch under
  `nice` / `ionice` no longer repeats them.
- The background monitor no longer keeps standard output (or the JSON summary
  descriptor) open for up to `MONITOR_INTERVAL_SEC` seconds after the run ends:
  `acmefrag --format json | jq` and cron return as soon as the run does.
