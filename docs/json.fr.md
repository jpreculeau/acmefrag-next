# Bilan JSON (`--format json`)

Avec `--format json`, AcmeFrag écrit **une ligne sur la sortie standard : un
objet JSON**, et rien d'autre. Tout ce qui s'adresse à un humain (étapes,
avertissements, erreurs, verdict final, note sur le journal) va sur la sortie
d'erreur : un programme lit le bilan avec `acmefrag --auto /srv/data 2>/dev/null`
ou garde les messages avec `2>run.log`.

- Le mode texte ne change pas (y compris la dernière ligne `BILAN SANTÉ : …` de
  `--health`, sur la sortie standard).
- La sortie JSON est non interactive : `--format json` implique `--auto`, sauf si
  `--dry-run` ou `--health` est donné. `--format json --interactive` sort avec le
  code 2 et n'écrit rien sur la sortie standard.
- La sortie standard reste aussi vide, sans JSON, quand l'exécution s'arrête
  avant que la cible soit connue : un outil obligatoire absent (code `3`, contrôlé
  avant la relance par `sudo`), un fichier de code ou de catalogue refusé au
  chargement en root (code `8`), ou une relance par `sudo` en échec. Il en va de
  même des autres sorties prises avant ce point : une configuration invalide ou
  aucune cible (code `2`, y compris si la saisie de la cible est abandonnée), aucun
  dossier d'état système sûr (ni `/var/log` ni `/var/lib`, code `8`), et une cible par défaut sur
  laquelle `findmnt` ne répond pas (code `10`, refus de sécurité).
- L'objet est le même dans les deux langues : clés et valeurs énumérées en
  anglais, aucun texte traduit. `--lang` ne change que la sortie d'erreur.
- Un seul objet par exécution, écrit à la fin, quel que soit le code de sortie
  (succès, refus, erreur, interruption) **dès que la cible est connue**. Une
  erreur d'usage détectée en lisant la ligne de commande (option inconnue, valeur
  invalide, `--help`, `--version`, `--print-config`) n'écrit aucun JSON.
- La sortie est toujours du JSON en UTF-8 valide, même si un chemin contient des
  guillemets, des retours à la ligne, des caractères de contrôle ou des octets qui
  ne sont pas de l'UTF-8 (voir [Échappement](#échappement)).
- Des clés pourront être ajoutées dans une version ultérieure : lisez par nom de
  clé et ignorez celles que vous ne connaissez pas. Les clés existantes gardent
  leur nom et leur type.

## Bilan d'un passage (défragmentation ou `--dry-run`)

```json
{"version":"5.0.0","mode":"dry-run","target":"/srv/data","scanned":50,"eligible":50,"defragmented":0,"failed":0,"skipped_links":0,"multi_name_files":0,"exit":0,"log":"/home/utilisateur/.local/state/acmefrag/acmefrag.log"}
```

| Clé | Type | Signification |
|---|---|---|
| `version` | chaîne | Version d'AcmeFrag (`acmefrag --version`). |
| `mode` | chaîne | `auto` (exécution réelle) ou `dry-run` (simulation, rien n'est écrit). |
| `target` | chaîne | Le dossier cible résolu. |
| `scanned` | entier | Fichiers analysés par le scan. |
| `eligible` | entier | Fichiers fragmentés qui passent le filtre d'éligibilité (`INTEL_THRESHOLD_MO`). |
| `defragmented` | entier | Fichiers réellement défragmentés. Toujours `0` en `dry-run` : les fichiers simulés n'y sont pas comptés. |
| `failed` | entier | Fichiers pour lesquels l'outil a échoué. |
| `skipped_links` | entier | Noms supplémentaires d'un même fichier (liens physiques) ignorés : chaque fichier n'est traité qu'une fois. |
| `multi_name_files` | entier | Fichiers à plusieurs noms (liens physiques) trouvés par le scan. |
| `exit` | entier | Le code de sortie du processus (voir [exit-codes.fr.md](exit-codes.fr.md)). |
| `log` | chaîne ou `null` | Chemin du journal ; `null` s'il n'a pas pu être ouvert. |

Les compteurs sont ceux connus à la fin de l'exécution : après un refus (code
`10`), un verrou pris (`4`) ou une interruption ils valent `0` ou sont partiels,
et `exit` dit pourquoi. Lisez d'abord `exit`.

## Bilan de santé (`--health`)

```json
{"health":"ok","device_serial_hash":"56a7010456b4","attributes":{"overall_assessment":"PASSED","raw_read_error_rate":0,"reallocated_sectors":40,"power_on_hours":12345,"reported_uncorrectable":null,"command_timeout":null,"temperature_celsius":40,"reallocation_events":7,"pending_sectors":0,"offline_uncorrectable":0,"crc_errors":3,"ata_error_count":4},"exit":0}
```

| Clé | Type | Signification |
|---|---|---|
| `health` | chaîne | `ok` (code `0`), `alert` (code `12` : le disque s'est dégradé depuis la dernière mesure) ou `unavailable` (code `13`, ou tout autre échec comme une interruption : pas de mesure valable). |
| `device_serial_hash` | chaîne ou `null` | Les 12 premiers caractères hexadécimaux du SHA-256 du numéro de série du disque : il distingue deux disques sans révéler le numéro, qui n'est jamais écrit dans le JSON. `null` si le numéro est inconnu ou si aucune mesure n'a été faite. |
| `attributes` | objet | Les valeurs lues sur le disque, ci-dessous. Toujours les mêmes clés ; une valeur absente ou illisible vaut `null`. Sans mesure, toutes valent `null`. |
| `exit` | entier | Le code de sortie du processus. |

Clés de `attributes` (la valeur brute de l'attribut SMART, en entier) :

| Clé | Source |
|---|---|
| `overall_assessment` | bilan global SMART, une chaîne (`PASSED`, `FAILED`, …) |
| `raw_read_error_rate` | attribut 1 |
| `reallocated_sectors` | attribut 5 |
| `power_on_hours` | attribut 9 |
| `reported_uncorrectable` | attribut 187 |
| `command_timeout` | attribut 188 |
| `temperature_celsius` | attribut 194 (à défaut 190, à défaut la température NVMe) |
| `reallocation_events` | attribut 196 |
| `pending_sectors` | attribut 197 |
| `offline_uncorrectable` | attribut 198 |
| `crc_errors` | attribut 199 |
| `ata_error_count` | nombre d'erreurs ATA du journal du disque |

Le fichier d'historique de santé garde le numéro de série dans son nom, dans le
dossier d'état privé (`<état>/health/`) ; il n'est jamais écrit dans le JSON.

## Échappement

Les chaînes sont échappées en shell pur : tout nom de fichier est sans danger.

- `"` et `\` deviennent `\"` et `\\` ; saut de ligne, retour chariot et
  tabulation deviennent `\n`, `\r`, `\t`.
- Tout autre caractère de contrôle (U+0000 à U+001F), DEL (U+007F) et les
  contrôles C1 (U+0080 à U+009F) deviennent `\u00xx`.
- Une suite d'octets qui n'est pas de l'UTF-8 valide (octets isolés ou tronqués,
  formes trop longues, demi-substituts, valeurs au-delà de U+10FFFF) est
  remplacée par U+FFFD, un par octet rejeté.
- L'UTF-8 valide est gardé tel quel. Le résultat ne dépend pas de la locale.

## Pour les enveloppes

Avant la 5.0, une enveloppe lisait des lignes de texte. Lisez plutôt les clés JSON :

| Ligne de texte 4.x | Clé JSON 5.0 |
|---|---|
| `liens ignorés : N` | `skipped_links` |
| `Fichiers multi-noms : N` | `multi_name_files` |
| `BILAN SANTÉ : …` (`--health`) | `health`, `exit` et `attributes` |
