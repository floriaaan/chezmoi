## --- extract: décompresse n'importe quelle archive, détection par extension ---
## --- compress: sens inverse, détection par l'extension du fichier cible ---

_EXTRACT_OK='\033[38;5;108m'
_EXTRACT_WARN='\033[38;5;179m'
_EXTRACT_ERR='\033[38;5;196m'
_EXTRACT_INFO='\033[38;5;110m'
_EXTRACT_RESET='\033[0m'

_EXTRACT_FORMATS_LIST=".tar.gz .tgz .tar.bz2 .tbz2 .tar.xz .txz .tar.zst .tar .gz .bz2 .xz .zip .7z .rar"

## Entrée = oui. Renvoie 2 si aucune réponse n'est possible (fin d'entrée : script, Ctrl-D).
_extract_confirm() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local msg="$1" answer=""
    printf '%b%s%b ' "$_EXTRACT_INFO" "${msg} [Y/n]" "$_EXTRACT_RESET"
    if ! read -r answer && [ -z "$answer" ]; then
        echo
        return 2
    fi
    [[ -z "$answer" || "$answer" =~ ^[yY]$ ]]
}

## Nom de dossier suggéré : archive sans son extension
_extract_basename() {
    local f="$1"
    local base="$f"
    case "$f" in
        *.tar.gz)  base="${f%.tar.gz}"  ;;
        *.tgz)     base="${f%.tgz}"     ;;
        *.tar.bz2) base="${f%.tar.bz2}" ;;
        *.tbz2)    base="${f%.tbz2}"    ;;
        *.tar.xz)  base="${f%.tar.xz}"  ;;
        *.txz)     base="${f%.txz}"     ;;
        *.tar.zst) base="${f%.tar.zst}" ;;
        *.tar)     base="${f%.tar}"     ;;
        *.gz)      base="${f%.gz}"      ;;
        *.bz2)     base="${f%.bz2}"     ;;
        *.xz)      base="${f%.xz}"      ;;
        *.zip)     base="${f%.zip}"     ;;
        *.7z)      base="${f%.7z}"      ;;
        *.rar)     base="${f%.rar}"     ;;
    esac
    basename "$base"
}

## Binaire requis par format, vide si aucun (formats couverts par tar/gzip/bzip2/xz, toujours présents)
_extract_required_bin() {
    case "$1" in
        *.zip) echo "unzip" ;;
        *.7z)  echo "7z" ;;
        *.rar) echo "unrar" ;;
        *)     echo "" ;;
    esac
}

## Tous les chemins contenus dans une archive, un par ligne ("./" initial retiré). Pour un format
## mono-fichier (.gz...), le nom du fichier décompressé.
_extract_list() {
    local archive="$1"
    ## tar écrit sinon les accents "\303\251", et le fichier existant ne serait pas reconnu : option
    ## dédiée pour GNU tar, langue UTF-8 pour celui de macOS/BSD.
    local -a tar_cmd
    tar_cmd=(env LC_ALL=en_US.UTF-8 tar)
    tar --quoting-style=literal --version >/dev/null 2>&1 && tar_cmd=(tar --quoting-style=literal)
    case "$archive" in
        *.tar.gz|*.tgz)   "${tar_cmd[@]}" -tzf "$archive" ;;
        *.tar.bz2|*.tbz2) "${tar_cmd[@]}" -tjf "$archive" ;;
        *.tar.xz|*.txz)   "${tar_cmd[@]}" -tJf "$archive" ;;
        *.tar.zst)        "${tar_cmd[@]}" --zstd -tf "$archive" ;;
        *.tar)            "${tar_cmd[@]}" -tf "$archive" ;;
        *.gz|*.bz2|*.xz)  _extract_basename "$archive" ;;
        *.zip)            unzip -Z1 "$archive" ;;
        *.7z)             7z l -ba -slt "$archive" | sed -n 's/^Path = //p' ;;
        *.rar)            unrar lb "$archive" ;;
    esac 2>/dev/null | sed -E 's#^\./##; /^$/d'
}

## Protection anti-tarbomb : si l'archive a >1 entrée racine, propose un dossier dédié.
## Positionne _EXTRACT_TARGET_DIR (".": pas de proposition/refusée, sinon le dossier créé).
_extract_check_tarbomb() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local archive="$1" contenu="$2" count suggested
    _EXTRACT_TARGET_DIR="."
    case "$archive" in
        *.tar.gz|*.tgz|*.tar.bz2|*.tbz2|*.tar.xz|*.txz|*.tar.zst|*.tar|*.zip) ;;
        *) return 0 ;;   # formats mono-fichier (gz/bz2/xz seuls) : pas de notion de racine multiple
    esac

    count=$(printf '%s\n' "$contenu" | cut -d/ -f1 | sort -u | sed '/^$/d' | wc -l | tr -d ' ')
    [ "$count" -le 1 ] && return 0

    suggested="$(_extract_basename "$archive")"
    printf '%b%s%b\n' "$_EXTRACT_WARN" "extract: '${archive#./}' contient ${count} entrées à la racine (tarbomb potentiel)" "$_EXTRACT_RESET"
    _extract_confirm "Créer '${suggested}/' et y extraire ?"
    [ $? -eq 1 ] && return 0
    mkdir -p "./$suggested" || return 1
    _EXTRACT_TARGET_DIR="./$suggested"
}

## Accord avant de remplacer des fichiers existants de $1 par ceux de la liste $2. Pose
## _EXTRACT_REPLACE=1 si des fichiers vont l'être. Sans réponse possible : refus.
_extract_check_existing() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local dir="$1" contenu="$2" entree n=0 exemples=""
    _EXTRACT_REPLACE=0
    [ -n "$(ls -A "$dir" 2>/dev/null)" ] || return 0
    while IFS= read -r entree; do
        entree="${entree%/}"
        [ -n "$entree" ] || continue
        [ -e "$dir/$entree" ] || [ -L "$dir/$entree" ] || continue
        [ -d "$dir/$entree" ] && [ ! -L "$dir/$entree" ] && continue   # dossier déjà là : l'archive s'y ajoute, rien n'est perdu
        n=$((n + 1))
        [ "$n" -le 5 ] && exemples="${exemples}  ${entree//[[:cntrl:]]/?}"$'\n'
    done <<< "$contenu"
    [ "$n" -eq 0 ] && return 0

    [ "$n" -gt 5 ] && exemples="${exemples}  … et $((n - 5)) de plus"$'\n'
    printf '%b%s%b\n%s' "$_EXTRACT_WARN" "extract: ${n} fichier(s) déjà présent(s) seraient remplacés :" "$_EXTRACT_RESET" "$exemples"
    _extract_confirm "Remplacer ?" || return 1
    _EXTRACT_REPLACE=1
}

## $3 = 1 : remplacement des fichiers existants déjà accepté (évite une seconde question de l'outil).
_extract_run() {
    local archive="$1" dir="$2" nom
    local -a force
    ## Sans accord, 7z et unrar gardent l'existant plutôt que de poser une question que personne ne verrait.
    force=()
    case "$archive" in
        *.7z)  force=(-aos) ;;
        *.rar) force=(-o-) ;;
    esac
    if [ "$3" = 1 ]; then
        case "$archive" in
            *.zip) force=(-o) ;;
            *.7z)  force=(-aoa) ;;
            *.rar) force=(-o+) ;;
            *)     force=(-f) ;;
        esac
    fi
    nom="$(_extract_basename "$archive")"
    case "$archive" in
        *.tar.gz|*.tgz)   tar -xzf "$archive" -C "$dir" ;;
        *.tar.bz2|*.tbz2) tar -xjf "$archive" -C "$dir" ;;
        *.tar.xz|*.txz)   tar -xJf "$archive" -C "$dir" ;;
        *.tar.zst)        tar --zstd -xf "$archive" -C "$dir" ;;
        *.tar)            tar -xf "$archive" -C "$dir" ;;
        *.gz)
            if [ "$dir" = "." ]; then gunzip -k ${force[@]+"${force[@]}"} "$archive"
            else gunzip -k -c "$archive" >| "$dir/$nom"; fi ;;
        *.bz2)
            if [ "$dir" = "." ]; then bunzip2 -k ${force[@]+"${force[@]}"} "$archive"
            else bunzip2 -k -c "$archive" >| "$dir/$nom"; fi ;;
        *.xz)
            if [ "$dir" = "." ]; then unxz -k ${force[@]+"${force[@]}"} "$archive"
            else unxz -k -c "$archive" >| "$dir/$nom"; fi ;;
        *.zip) unzip -q ${force[@]+"${force[@]}"} "$archive" -d "$dir" ;;
        *.7z)  7z x ${force[@]+"${force[@]}"} "$archive" -o"$dir" >/dev/null ;;
        *.rar) unrar x ${force[@]+"${force[@]}"} "$archive" "$dir/" >/dev/null ;;
    esac
}

extract() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local archive="$1" dest="$2"

    if [ -z "$archive" ]; then
        printf "%b\n" "${_EXTRACT_ERR}extract: usage: extract <archive> [dest]${_EXTRACT_RESET}" >&2
        return 1
    fi
    if [ ! -f "$archive" ]; then
        printf "%b\n" "${_EXTRACT_ERR}extract: fichier introuvable: ${archive}${_EXTRACT_RESET}" >&2
        return 1
    fi

    local recognized=0 fmt
    # shellcheck disable=SC2086  # split volontaire d'une liste statique, pas de glob/espaces dans les valeurs
    for fmt in $_EXTRACT_FORMATS_LIST; do
        case "$archive" in
            *"$fmt") recognized=1; break ;;
        esac
    done
    if [ "$recognized" -eq 0 ]; then
        printf "%b\n" "${_EXTRACT_ERR}extract: extension non reconnue pour '${archive}'${_EXTRACT_RESET}" >&2
        printf "%b\n" "${_EXTRACT_INFO}formats supportés: ${_EXTRACT_FORMATS_LIST}${_EXTRACT_RESET}" >&2
        return 1
    fi

    local need
    need=$(_extract_required_bin "$archive")
    if [ -n "$need" ] && ! command -v "$need" >/dev/null 2>&1; then
        printf "%b\n" "${_EXTRACT_ERR}extract: binaire '${need}' manquant pour extraire '${archive}'${_EXTRACT_RESET}" >&2
        return 1
    fi

    ## "./" devant un nom relatif : "-x.tar" serait lu comme une option, "@x" ou "hote:x" comme autre
    ## chose qu'un fichier par certains outils.
    local source_archive="$archive" contenu target_dir ou
    case "$source_archive" in /*|./*|../*) ;; *) source_archive="./$source_archive" ;; esac
    contenu=$(_extract_list "$source_archive")
    if [ -n "$dest" ]; then
        target_dir="$dest"
        case "$target_dir" in -*) target_dir="./$target_dir" ;; esac
        mkdir -p "$target_dir" || { printf "%b\n" "${_EXTRACT_ERR}extract: impossible de créer '${dest}'${_EXTRACT_RESET}" >&2; return 1; }
    else
        _extract_check_tarbomb "$source_archive" "$contenu" || return 1
        target_dir="$_EXTRACT_TARGET_DIR"
    fi

    ## Sans destination, gunzip et consorts écrivent à côté de l'archive, pas dans le dossier courant.
    ou="$target_dir"
    if [ "$target_dir" = "." ]; then
        case "$source_archive" in
            *.tar.gz|*.tar.bz2|*.tar.xz) ;;
            *.gz|*.bz2|*.xz) ou="$(dirname "$source_archive")" ;;
        esac
    fi
    if ! _extract_check_existing "$ou" "$contenu"; then
        printf "%b\n" "${_EXTRACT_ERR}extract: annulé, rien n'a été extrait${_EXTRACT_RESET}"
        return 1
    fi

    if ! _extract_run "$source_archive" "$target_dir" "$_EXTRACT_REPLACE"; then
        printf "%b\n" "${_EXTRACT_ERR}extract: échec de l'extraction de '${archive}'${_EXTRACT_RESET}" >&2
        return 1
    fi

    printf "%b\n" "${_EXTRACT_OK}extract: ${archive} → ${dest:-${target_dir#./}}${_EXTRACT_RESET}"
}

## Accord avant de toucher à une archive $1 déjà présente. Sans réponse possible : refus.
_compress_check_existing() {
    [ -e "$1" ] || [ -L "$1" ] || return 0
    local question
    case "$1" in
        *.zip|*.7z|*.rar) question="'$1' existe déjà. Y ajouter ces fichiers ?" ;;   # ces outils complètent l'archive
        *)                question="'$1' existe déjà. Remplacer ?" ;;
    esac
    _extract_confirm "${question//[[:cntrl:]]/?}" && return 0
    printf "%b\n" "${_EXTRACT_ERR}compress: annulé, rien n'a été modifié${_EXTRACT_RESET}" >&2
    return 1
}

compress() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local dest="$1"
    if [ -z "$dest" ] || [ $# -lt 2 ]; then
        printf "%b\n" "${_EXTRACT_ERR}compress: usage: compress <dest.tar.gz|...> <fichiers...>${_EXTRACT_RESET}" >&2
        return 1
    fi
    shift
    _compress_check_existing "$dest" || return 1

    case "$dest" in
        *.tar.gz|*.tgz)   tar -czf "$dest" "$@" ;;
        *.tar.bz2|*.tbz2) tar -cjf "$dest" "$@" ;;
        *.tar.xz|*.txz)   tar -cJf "$dest" "$@" ;;
        *.tar.zst)        tar --zstd -cf "$dest" "$@" ;;
        *.tar)            tar -cf "$dest" "$@" ;;
        *.gz)
            [ $# -eq 1 ] || { printf "%b\n" "${_EXTRACT_ERR}compress: .gz ne supporte qu'un seul fichier (utilise .tar.gz pour plusieurs)${_EXTRACT_RESET}" >&2; return 1; }
            gzip -k -c "$1" >| "$dest" ;;
        *.bz2)
            [ $# -eq 1 ] || { printf "%b\n" "${_EXTRACT_ERR}compress: .bz2 ne supporte qu'un seul fichier (utilise .tar.bz2 pour plusieurs)${_EXTRACT_RESET}" >&2; return 1; }
            bzip2 -k -c "$1" >| "$dest" ;;
        *.xz)
            [ $# -eq 1 ] || { printf "%b\n" "${_EXTRACT_ERR}compress: .xz ne supporte qu'un seul fichier (utilise .tar.xz pour plusieurs)${_EXTRACT_RESET}" >&2; return 1; }
            xz -k -c "$1" >| "$dest" ;;
        *.zip)
            command -v zip >/dev/null 2>&1 || { printf "%b\n" "${_EXTRACT_ERR}compress: binaire 'zip' manquant${_EXTRACT_RESET}" >&2; return 1; }
            zip -rq "$dest" "$@" ;;
        *.7z)
            command -v 7z >/dev/null 2>&1 || { printf "%b\n" "${_EXTRACT_ERR}compress: binaire '7z' manquant${_EXTRACT_RESET}" >&2; return 1; }
            7z a "$dest" "$@" >/dev/null ;;
        *.rar)
            command -v rar >/dev/null 2>&1 || { printf "%b\n" "${_EXTRACT_ERR}compress: binaire 'rar' manquant (unrar seul ne compresse pas)${_EXTRACT_RESET}" >&2; return 1; }
            rar a "$dest" "$@" >/dev/null ;;
        *)
            printf "%b\n" "${_EXTRACT_ERR}compress: extension non reconnue pour '${dest}'${_EXTRACT_RESET}" >&2
            printf "%b\n" "${_EXTRACT_INFO}formats supportés: ${_EXTRACT_FORMATS_LIST}${_EXTRACT_RESET}" >&2
            return 1 ;;
    esac

    local rc=$?
    if [ "$rc" -eq 0 ]; then
        printf "%b\n" "${_EXTRACT_OK}compress: ${dest} créé${_EXTRACT_RESET}"
    else
        printf "%b\n" "${_EXTRACT_ERR}compress: échec de la création de '${dest}'${_EXTRACT_RESET}" >&2
    fi
    return "$rc"
}
