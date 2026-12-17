# Changelog

## Unreleased

- First release of this repository; see README.
- Configuration files are never sourced: they hold plain `KEY=value` lines. An unknown key or a malformed line gives a warning with `file:line`; the last duplicate wins.
- The system file moves from `/etc/acmefrag.conf` to `/etc/acmefrag/acmefrag.conf`. The `local.conf` next to the script is no longer read (a warning names the new path). New user file: `${XDG_CONFIG_HOME:-~/.config}/acmefrag/acmefrag.conf` (the `SUDO_USER` one under sudo).
- Precedence is now defaults, system file, user file, environment, options. Environment variables are `ACMEFRAG_<KEY>` and now override files; unprefixed variables are ignored.
- New options `--config FILE` (replaces both files) and `--print-config` (every value with its origin).
- Booleans accept `true|false|yes|no|1|0`.
- When run as root, an untrusted user file is skipped with a warning; the system file and `--config` file still exit with code 8.
