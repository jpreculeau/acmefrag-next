# shellcheck shell=bash
################################################################################
# SCAN DE FRAGMENTATION - AcmeFrag (XFS + EXT4)
# Un seul scanner pour les deux FS : `filefrag` (ioctl FIEMAP) fonctionne sur XFS
# comme sur EXT4. Les fichiers sont passés par lots (xargs) : quelques dizaines de
# processus au lieu de plusieurs par fichier.
#
# Rapport CSV (séparateur TAB, trié par extents puis taille décroissants) :
#   Octets<TAB>Extents<TAB>Taille<TAB>Chemin
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

readonly CSV_HEADER=$'Octets\tExtents\tTaille\tChemin'

# Arguments `find` d'exclusion construits depuis SCAN_EXCLUDES
_find_exclude_args() {
    local pat
    for pat in "${SCAN_EXCLUDES[@]}"; do
        printf '%s\0' '!' -name "$pat"
    done
}

# Un inode, une seule mesure. Un fichier à plusieurs noms (liens physiques :
# hardlinks de sauvegarde, par exemple) n'est lu qu'une fois, sous le premier
# nom rencontré ; les autres noms sont notés dans $1 ("nom<TAB>premier nom").
# C'est l'inode qui fait foi, pas le chemin : un lien devenu le seul nom restant
# est un fichier comme un autre. Statistiques ajoutées à $2 ("clé<TAB>valeur") :
# multi (inodes à plusieurs noms), shared (leurs octets), links (noms ignorés).
# Enregistrements terminés par NUL, chemin = tout ce qui suit les trois premiers
# champs (il peut contenir des espaces). Un nom à tabulation ou retour à la ligne
# (non représentable au CSV) est écarté ici, avant d'avoir pu devenir le « premier
# nom » d'un inode qui en a un valide. Un inode vu avec nlink > 1 n'est jamais oublié :
# un nom ajouté ensuite (lien créé pendant le parcours) ne le fait pas re-mesurer.
# Limite connue, comme en 4.1.0 : un fichier vu sous son seul nom puis lié pendant le
# parcours est mesuré deux fois (l'éviter imposerait de retenir tous les inodes).
# Dossiers de liens (LINK_DIRS, voir _scan_link_dirs_prepare) : un inode à plusieurs noms
# est de préférence mesuré sous un nom HORS de ces dossiers (le nom de la donnée). Les noms
# rencontrés dans un dossier de liens sont mis de côté et traités à la fin : ignorés si
# l'inode a un autre nom dans la cible, sinon le premier d'entre eux est mesuré comme un
# fichier ordinaire. SCAN_LINK_DIRS : préfixes (avec « / » final) de ces dossiers, un par
# ligne ; vide : comportement d'avant (premier nom rencontré). Sans cela, le nom mesuré
# dépend de l'ordre du parcours de find.
# Locale C : octets tels quels, pas d'avertissement gawk sur un nom non UTF-8 ; d'où
# le retrait explicite des contrôles C1 codés en UTF-8 (\302\200-\302\237), que
# [[:cntrl:]] ne voit pas en C (printable() les retire en C.UTF-8).
SCAN_LINK_DIRS=""
_dedupe_inodes() {
    LINKS="$1" STATS="$2" DIRS="$SCAN_LINK_DIRS" LC_ALL=C awk -v RS='\0' -v ORS='\0' '
        function clean(s) { gsub(/[[:cntrl:]]/, "?", s); gsub(/\302[\200-\237]/, "?", s); return s }
        function in_link_dir(p,   i) {
            for (i = 1; i <= n; i++) if (index(p, L[i]) == 1) return 1
            return 0
        }
        function lien(nom, via) {
            printf "%s\t%s\n", clean(nom), clean(via) >> ENVIRON["LINKS"]; links++
        }
        BEGIN { n = split(ENVIRON["DIRS"], L, "\n"); if (n > 0 && L[n] == "") n-- }
        {
            path = substr($0, length($1) + length($2) + length($3) + 4)
            if (path ~ /[\t\n]/) next
            if ($2 > 1) {                                  # nlink > 1 seulement
                if ($1 in first) { lien(path, first[$1]); next }
                if (n > 0 && in_link_dir(path)) {          # nom sous un dossier de liens : en dernier
                    d++; dpath[d] = path; dino[d] = $1; dsize[d] = $3; next
                }
                first[$1] = path; multi++; shared += $3
            }
            print path
        }
        END {
            for (k = 1; k <= d; k++) {
                i = dino[k]
                if (i in first) { lien(dpath[k], first[i]); continue }
                first[i] = dpath[k]; multi++; shared += dsize[k]
                printf "%s%s", dpath[k], ORS
            }
            printf "multi\t%d\nshared\t%.0f\nlinks\t%d\n", multi, shared, links >> ENVIRON["STATS"]
        }'
}

# Collapse « . » et « .. » d'un chemin ($2) sans accès au système de fichiers (ni lien ni fork) ;
# résultat dans la variable $1. Un « .. » en tête d'un chemin relatif est conservé.
_scan_collapse_path() {
    local -n _out="$1"
    local path="$2" lead="" seg
    local -a parts=() stack=()
    [[ "$path" == /* ]] && lead=/
    IFS=/ read -ra parts <<< "$path"
    for seg in "${parts[@]}"; do
        case "$seg" in
            ''|.) ;;
            ..) if (( ${#stack[@]} > 0 )) && [[ "${stack[-1]}" != .. ]]; then unset 'stack[-1]'
                elif [[ -z "$lead" ]]; then stack+=(..); fi ;;
            *) stack+=("$seg") ;;
        esac
    done
    local IFS=/
    _out="$lead${stack[*]}"
}

# Prépare _dedupe_inodes pour la cible $1 (dans le shell courant, pas dans un pipeline) :
# SCAN_LINK_DIRS reçoit les entrées de LINK_DIRS situées strictement dans la cible, sous la
# forme où find écrira leurs chemins. Une entrée hors de la cible (« .. », dossier parent,
# la cible elle-même) est ignorée avec un avertissement ; une entrée inexistante l'est
# sans bruit (journal DEBUG). Aucune commande externe : tout se fait en bash.
_scan_link_dirs_prepare() {
    local raw="${1%/}" entry full rel shown base tnorm n=0
    SCAN_LINK_DIRS=""
    (( ${#LINK_DIRS[@]} > 0 )) || return 0
    [[ -n "$raw" ]] || raw=/
    base="$raw"; [[ "$base" == /* ]] || base="$PWD/$base"
    _scan_collapse_path tnorm "$base"
    for entry in "${LINK_DIRS[@]}"; do
        [[ -n "$entry" ]] || continue
        if [[ "$entry" == /* ]]; then full="$entry"; else full="$base/$entry"; fi
        _scan_collapse_path full "$full"
        printable_to shown "$entry"
        if [[ "$full" != "$tnorm"/* ]]; then
            out_warn "$(t warn_link_dir_outside "$shown")"; continue
        fi
        if [[ ! -d "$full" ]]; then
            log_write DEBUG "$(t debug_link_dir_missing "$shown")"; continue
        fi
        rel="${full#"$tnorm"/}"
        [[ "$rel" == *[$'\t\n']* ]] && continue    # un nom à tabulation casserait la liste
        SCAN_LINK_DIRS+="$raw/$rel/"$'\n'; n=$((n + 1))
    done
    (( n == 0 )) || out_detail "$(t detail_link_dirs "$n")"
}

# Écrit sur stdout "extents<TAB>chemin" pour chaque fichier à >= 2 extents.
# $2 = fichier des noms ignorés, $3 = fichier des statistiques (voir
# _dedupe_inodes ; « total » = nombre d'inodes analysés y est ajouté), $4 =
# fichier qui reçoit les messages d'erreur de filefrag (défaut : écartés).
_scan_extents() {
    local target="$1" links="$2" stats="$3" errs="${4:-/dev/null}"
    local -a excl=() race=()
    mapfile -d '' -t excl < <(_find_exclude_args)
    # Sur un disque actif, un fichier qui disparaît entre la lecture du dossier et son
    # stat fait sortir find en 1 : -ignore_readdir_race (GNU find) le tolère. Là où
    # l'option n'existe pas, le code de sortie de find ne doit de toute façon pas arrêter
    # la passe (pipefail + set -e + piège ERR) : le code est noté dans le fichier des
    # statistiques (le tube ne porte que des données), scan_filesystem avertit une fois
    # et la liste obtenue reste utilisée.
    find "$target" -maxdepth 0 -ignore_readdir_race >/dev/null 2>&1 && race=(-ignore_readdir_race)
    # `filefrag` sort en erreur (code != 0) dès qu'un fichier est illisible : ce
    # n'est pas bloquant pour un scan, d'où le `|| true` sur la seule étape xargs.
    { find "$target" "${race[@]}" -xdev -type f -size +0 "${excl[@]}" -printf '%D:%i %n %s %p\0' \
        || { printf 'findrc\t%s\n' "$?" >> "$stats"; true; }; } \
        | _dedupe_inodes "$links" "$stats" \
        | { LC_ALL=C xargs -0 -r filefrag 2>>"$errs" || true; } \
        | parse_filefrag \
        | ST="$stats" awk -F'\t' '{ total++ } $1 >= 2 { print }
                                   END { printf "total\t%d\n", total >> ENVIRON["ST"] }'
}

# Valeur de la statistique $1 du fichier $2 (vide si absente)
scan_stat() { awk -F'\t' -v k="$1" '$1 == k { print $2 }' "$2" 2>/dev/null; }

# "extents<TAB>chemin" (stdin, sortie de _scan_extents) -> lignes CSV sans en-tête.
# $2 = fichier de travail. Écartés, par défense en profondeur (_dedupe_inodes ne
# laisse déjà passer aucun nom à tabulation ou retour à la ligne) : chemin hors de
# la cible $1 ou contenant une tabulation (non représentable). Tailles par lots
# (xargs stat) : pas de processus par fichier.
_scan_rows() {
    local list="$2"
    # Chemins par l'environnement : awk -v interpréterait les « \ » d'un nom
    PRE="${1%/}/" awk -F '\t' 'NF == 2 && index($2, ENVIRON["PRE"]) == 1' > "$list"
    cut -f2- "$list" | tr '\n' '\0' | { xargs -0 -r stat -c $'%s\t%n' -- 2>/dev/null || true; } \
        | LC_ALL=C awk -F '\t' -v OFS='\t' "$AWK_HUMAN"'
            NR == FNR { size[$2] = $1; next }
            ($2 in size) { print size[$2], $1, human(size[$2]), $2 }' - "$list"
}

# Noms ignorés par le dernier scan (autres noms d'un inode déjà mesuré), fichiers
# analysés, inodes à plusieurs noms : lus par le bilan JSON (--format json)
SCAN_LINKS_SKIPPED=0 SCAN_TOTAL=0 SCAN_MULTI=0

# Messages d'erreur de filefrag ($1 = fichier) : au journal en DEBUG (50 premiers,
# sans séquence de terminal), un résumé à partir de -v ; la console par défaut
# n'en dit rien (fichiers illisibles : bruit normal d'un scan).
_scan_report_errors() {
    local n line i=0 msg
    n=$(wc -l < "$1")
    (( n > 0 )) || return 0
    while IFS= read -r line && (( i < 50 )); do
        printable_to line "$line"
        t_to msg log_filefrag "$line"
        log_write DEBUG "$msg"; i=$((i + 1))
    done < "$1"
    out_detail "$(t detail_filefrag_errors "$n")" DEBUG
}

# Scan complet -> CSV. $1 = cible, $2 = fichier CSV
scan_filesystem() {
    local target="$1" csv="$2" tmp stats links list errs total multi shared a b shown find_rc
    step_begin
    printable_to shown "$target"
    out_title "$(t title_scan "$(fs_type "$target")" "$shown")"
    out_detail "$(t detail_scan_slow)"
    _scan_link_dirs_prepare "$target"

    tmp=$(mktemp "${csv}.XXXXXX")
    stats=$(mktemp "${csv}.stats.XXXXXX")
    links=$(mktemp "${csv}.links.XXXXXX")
    list=$(mktemp "${csv}.list.XXXXXX")       # créés ici : connus de cleanup après un Ctrl+C
    errs=$(mktemp "${csv}.errs.XXXXXX")
    TMP_FILES+=("$tmp" "$stats" "$links" "$list" "$errs")
    {
        printf '%s\n' "$CSV_HEADER"
        _scan_extents "$target" "$links" "$stats" "$errs" | _scan_rows "$target" "$list" | LC_ALL=C sort -t $'\t' -k2,2rn -k1,1rn
    } > "$tmp"
    mv -f -- "$tmp" "$csv"      # écriture atomique : jamais de rapport à moitié écrit

    multi=$(scan_stat multi "$stats"); shared=$(scan_stat shared "$stats")
    SCAN_LINKS_SKIPPED=$(scan_stat links "$stats")
    : "${multi:=0}" "${shared:=0}" "${SCAN_LINKS_SKIPPED:=0}"
    find_rc=$(scan_stat findrc "$stats")
    [[ -z "$find_rc" ]] || warn "$(t warn_scan_find "$find_rc")"
    while IFS=$'\t' read -r a b; do
        printable_to a "$a"; printable_to b "$b"
        out_detail "$(t detail_link_seen "$a" "$b")"
    done < "$links"
    _scan_report_errors "$errs"
    total=$(scan_stat total "$stats")
    SCAN_TOTAL=$total SCAN_MULTI=$multi
    is_uint "$SCAN_TOTAL" || SCAN_TOTAL=0
    is_uint "$SCAN_MULTI" || SCAN_MULTI=0
    if (( multi > 0 )); then   # inodes à plusieurs noms sur le disque (pas forcément tous dans la cible)
        out_detail "$(t detail_multi_names "$multi" "$(human_size "$shared")" "$SCAN_LINKS_SKIPPED")"
    fi
    out_detail "$(t detail_report "$csv")"
    step_end "$(t step_scan "$(csv_count "$csv")" "${total:-?}")" ok
    rm -f -- "$stats" "$links" "$list" "$errs"
}

# Nombre de lignes de données du CSV
csv_count() { local n; n=$(wc -l < "$1"); echo $(( n > 0 ? n - 1 : 0 )); }

# Ligne de données n° N (1 = la plus fragmentée), sans en-tête
csv_row() { sed -n "$(( $2 + 1 ))p" "$1"; }

# NB : les lectures du CSV se font directement sur le fichier (pas de `tail | head`) :
# un lecteur qui s'arrête tôt provoquerait un SIGPIPE en amont (code 141).

# Supprime les rapports CSV plus anciens que REPORT_MAX_AGE_DAYS. Le journal
# (<état>/acmefrag.log) tourne tout seul ; les anciens journaux par jour de
# REPORT_DIR (4.x) ne sont ni migrés ni supprimés.
clean_old_reports() {
    out_detail "$(t detail_clean_reports "$REPORT_MAX_AGE_DAYS")"
    find "$REPORT_DIR" -maxdepth 1 -type f -name 'fragmentation_*.csv' \
        -mtime +"$REPORT_MAX_AGE_DAYS" -delete
}
