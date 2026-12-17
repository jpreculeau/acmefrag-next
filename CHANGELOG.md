# Changelog

## Unreleased

- First release of this repository; see README.
- Configuration files are never sourced: they hold plain `KEY=value` lines. An unknown key or a malformed line gives a warning with `file:line`; the last duplicate wins.
- The system file moves from `/etc/acmefrag.conf` to `/etc/acmefrag/acmefrag.conf`. The `local.conf` next to the script is no longer read (a warning names the new path). New user file: `${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf` (the `SUDO_USER` one under sudo).
- Precedence is now defaults, system file, user file, environment, options. Environment variables are `ACMEFRAG_<KEY>` and now override files; unprefixed variables are ignored.
- New options `--config FILE` (replaces both files) and `--print-config` (every value with its origin).
- Booleans accept `true|false|yes|no|1|0`.
- When run as root, an untrusted user file is skipped with a warning; the system file and `--config` file still exit with code 8.
- Logs, reports, health history and the lock no longer live in the code directory. State directory: `${XDG_STATE_HOME:-~/.local/state}/acmefrag` (the `SUDO_USER` one under sudo, only if root can safely write there; otherwise a warning and a fallback to `/var/log/acmefrag`), or `/var/log/acmefrag` for root without `SUDO_USER` (cron). The default `REPORT_DIR` is `<state>/reports`.
- The health history moves from `REPORT_DIR/sante/` to `<state>/health/` (derived from the state directory, not configurable).
- The lock is the file `${XDG_RUNTIME_DIR:-/run/user/UID}/acmefrag.lock` (`/run/acmefrag.lock` for root; `<state>/acmefrag.lock` if the runtime directory is missing, never `/tmp`). A symbolic link in its place is refused (exit 8). Exit code 4 is unchanged.
- State and report directories are created with mode `0700`. The old `reports/` directory next to the code is no longer used; it is neither migrated nor deleted, and a warning mentions it while it exists.
- Root without `SUDO_USER` uses `/var/log/acmefrag` only if `/var/log` is safe (not writable by a non-root group, no symbolic link); otherwise it uses `/var/lib/acmefrag`. If neither parent is safe, AcmeFrag exits with code 8 and names the directory and the reason. The same system directory is the fallback of the sudo case.
- A health history left in `REPORT_DIR/sante/` is not read any more (it is neither migrated nor deleted): a warning says so and gives the new location, because the SMART guard starts from scratch.
- A special file (such as a FIFO) in place of the lock file is refused (exit 8). `getent` is bounded by a 10 s timeout. `ACMEFRAG_STATE_DIR` is a test-only variable.
- **Breaking: exit codes.** Common codes are now `0` OK, `1` error, `2` usage, `3` missing dependency, `4` lock, `5` partial success, `8` unsafe installation, `130`, `143`. Tool-specific codes moved: security refusal `3` becomes `10`, stop by the monitor `5` becomes `11`, health alert `6` becomes `12`, health unavailable `7` becomes `13`. Update any script that tests `3`, `5`, `6` or `7`. See `docs/exit-codes.md` (English) and `docs/exit-codes.fr.md`.
- A missing required tool (`findmnt`, `lsblk`, `filefrag`, `flock`, `timeout`, `sudo`) now exits with code 3 before any privilege escalation; a missing `xfs_fsr` or `e4defrag` exits with code 3 once the target filesystem is known (it used to be a security refusal).
- A run where at least one file failed and at least one was processed exits with code 5; if every processed file failed, code 1. Nothing eligible still exits with code 0.
- **Breaking: option names.** English names are canonical; the French names stay as aliases (`--seuil`, `--sante`, `--force-sante`, `--aide`). New: `--threshold`, `--health`, `--force-health`.
- **Breaking: `-n` now means `--dry-run`** (it was `--top`). The number of files is set with `-t, --top`. `acmefrag DIR -n 50` is rejected with exit code 2 and a message pointing to `-t`. The short option for the threshold stays `-s`.
- New common options: `-q, --quiet`, `-v, --verbose` (repeatable), `--no-color`, `--lang fr|en`, `--format text|json`. They are parsed and validated (an invalid value exits with code 2); their effects arrive in later changes.
- `--help` is reduced to one screen and points to the README and `docs/` for configuration, paths, safety rules and exit codes.
