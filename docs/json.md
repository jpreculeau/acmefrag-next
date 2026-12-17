# JSON summary (`--format json`)

With `--format json`, AcmeFrag writes **one line on standard output: one JSON
object**, and nothing else. Everything meant for a human (steps, warnings,
errors, the final verdict, the log note) goes to standard error, so a program
can read the summary with `acmefrag --auto /srv/data 2>/dev/null` or keep the
messages with `2>run.log`.

- The text mode is unchanged (including the final `BILAN SANTÉ : …` line of
  `--health`, on standard output).
- JSON output is non-interactive: `--format json` implies `--auto` unless
  `--dry-run` or `--health` is given. `--format json --interactive` exits with
  code 2 and prints nothing on standard output.
- Standard output also stays empty, without any JSON, when the run stops before
  the target is known: a missing required tool (exit `3`, checked before the
  relaunch under `sudo`), a code or catalogue file refused when loading as root
  (exit `8`), or a failed `sudo` relaunch. The same holds for the other exits
  taken before that point: an invalid configuration or no target at all (exit
  `2`, also when the target prompt is cancelled), no safe system state directory
  (neither `/var/log` nor `/var/lib`, exit `8`), and a default target on which
  `findmnt` gives no answer (exit `10`, a safety refusal).
- The object is the same in both languages: keys and enumerated values are
  English, no translated text is inside. `--lang` only changes standard error.
- Exactly one object per run, written when the run ends, whatever the exit code
  (success, refusal, error, interruption) **as soon as the target is known**. A
  usage error found while reading the command line (unknown option, invalid
  value, `--help`, `--version`, `--print-config`) prints no JSON.
- The output is always valid UTF-8 JSON, even when a path contains quotes,
  newlines, control characters or bytes that are not UTF-8 (see
  [Escaping](#escaping)).
- New keys may be added in a later release; keep reading by key name and ignore
  the ones you do not know. Existing keys keep their name and type.

## Run summary (a defragmentation pass or `--dry-run`)

```json
{"version":"5.0.0","mode":"dry-run","target":"/srv/data","scanned":50,"eligible":50,"defragmented":0,"failed":0,"skipped_links":0,"multi_name_files":0,"exit":0,"log":"/home/user/.local/state/acmefrag/acmefrag.log"}
```

| Key | Type | Meaning |
|---|---|---|
| `version` | string | AcmeFrag version (`acmefrag --version`). |
| `mode` | string | `auto` (real run) or `dry-run` (simulation, nothing written). |
| `target` | string | The resolved target directory. |
| `scanned` | integer | Files analysed by the scan. |
| `eligible` | integer | Fragmented files that pass the eligibility filter (`INTEL_THRESHOLD_MO`). |
| `defragmented` | integer | Files really defragmented. Always `0` in `dry-run`; simulated files are not counted here. |
| `failed` | integer | Files where the tool failed. |
| `skipped_links` | integer | Extra names of the same file (hard links) skipped: each file is processed once. |
| `multi_name_files` | integer | Files that have several names (hard links) found by the scan. |
| `exit` | integer | The exit code of the process (see [exit-codes.md](exit-codes.md)). |
| `log` | string or `null` | Path of the log file; `null` if it could not be opened. |

The counters are those known when the run ended: after a refusal (exit `10`), a
lock conflict (`4`) or an interruption they are `0` or partial, and `exit` says
why. Read `exit` first.

## Health summary (`--health`)

```json
{"health":"ok","device_serial_hash":"56a7010456b4","attributes":{"overall_assessment":"PASSED","raw_read_error_rate":0,"reallocated_sectors":40,"power_on_hours":12345,"reported_uncorrectable":null,"command_timeout":null,"temperature_celsius":40,"reallocation_events":7,"pending_sectors":0,"offline_uncorrectable":0,"crc_errors":3,"ata_error_count":4},"exit":0}
```

| Key | Type | Meaning |
|---|---|---|
| `health` | string | `ok` (exit `0`), `alert` (exit `12`: the disk degraded since the last measure) or `unavailable` (exit `13`, or any other failure such as an interruption: no valid measure). |
| `device_serial_hash` | string or `null` | The first 12 hexadecimal characters of the SHA-256 of the disk serial number: it tells two disks apart without revealing the serial, which is never written in the JSON. `null` if the serial is unknown or no measure was made. |
| `attributes` | object | The values read from the disk, below. Always the same keys; a value that is absent or unreadable is `null`. Without any measure all values are `null`. |
| `exit` | integer | The exit code of the process. |

`attributes` keys (the raw value of the SMART attribute, as an integer):

| Key | Source |
|---|---|
| `overall_assessment` | SMART overall-health result, a string (`PASSED`, `FAILED`, …) |
| `raw_read_error_rate` | attribute 1 |
| `reallocated_sectors` | attribute 5 |
| `power_on_hours` | attribute 9 |
| `reported_uncorrectable` | attribute 187 |
| `command_timeout` | attribute 188 |
| `temperature_celsius` | attribute 194 (else 190, else the NVMe temperature) |
| `reallocation_events` | attribute 196 |
| `pending_sectors` | attribute 197 |
| `offline_uncorrectable` | attribute 198 |
| `crc_errors` | attribute 199 |
| `ata_error_count` | number of ATA errors in the device log |

The health history file keeps the serial number in its name, in the private
state directory (`<state>/health/`); it is never sent to the JSON.

## Escaping

Strings are escaped in pure shell, so any file name is safe:

- `"` and `\` become `\"` and `\\`; line feed, carriage return and tab become
  `\n`, `\r`, `\t`.
- Every other control character (U+0000 to U+001F), DEL (U+007F) and the C1
  controls (U+0080 to U+009F) become `\u00xx`.
- A byte sequence that is not valid UTF-8 (stray or truncated bytes, overlong
  forms, surrogates, values above U+10FFFF) is replaced by U+FFFD, one per
  rejected byte.
- Valid UTF-8 is kept as is. The result does not depend on the locale.

## For wrappers

Before 5.0 a wrapper read text lines. Read the JSON keys instead:

| 4.x text line | 5.0 JSON key |
|---|---|
| `liens ignorés : N` | `skipped_links` |
| `Fichiers multi-noms : N` | `multi_name_files` |
| `BILAN SANTÉ : …` (`--health`) | `health`, `exit` and `attributes` |
