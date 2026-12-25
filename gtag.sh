## --- gtag: crée et pousse un tag semver ---

_GTAG_RESET='\033[0m'
_GTAG_BOLD='\033[1m'
_GTAG_PROD='\033[38;5;108m'
_GTAG_RC='\033[38;5;179m'
_GTAG_DEV='\033[38;5;167m'
_GTAG_INFO='\033[38;5;110m'
_GTAG_WARN='\033[38;5;208m'
_GTAG_ERR='\033[38;5;196m'
_GTAG_TREE_LIMIT=4   # nombre de tags affichés par environnement dans l'arbre (0 = illimité)

## Entrée = oui. Une fin d'entrée (pas de clavier : script, CI, Ctrl-D) = non.
_gtag_confirm() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local msg="$1" answer=""
    printf "%b" "${_GTAG_INFO}${msg}${_GTAG_RESET} [Y/n] "
    if ! read -r answer && [ -z "$answer" ]; then
        echo
        return 1
    fi
    [[ -z "$answer" || "$answer" =~ ^[yY]$ ]]
}

## Une section de l'arbre : libellé, couleur, puis les tags du plus ancien au plus récent.
_gtag_print_section() {
    local label="$1" color="$2" prefix_char="$3" i=0 hidden=0 branch mark tag
    shift 3
    if [ "$_GTAG_TREE_LIMIT" -gt 0 ] && [ $# -gt "$_GTAG_TREE_LIMIT" ]; then
        hidden=$(($# - _GTAG_TREE_LIMIT))
        shift "$hidden"
    fi

    printf "%b\n" "${color}${prefix_char} ${label}${_GTAG_RESET}"
    [ "$hidden" -gt 0 ] && printf "%b\n" "│   ${color}⋯ (${hidden} de plus)${_GTAG_RESET}"
    for tag in "$@"; do
        i=$((i + 1))
        branch="├─"
        mark=""
        if [ "$i" -eq $# ]; then
            branch="└─"
            mark=" ${_GTAG_BOLD}(latest)${_GTAG_RESET}"
        fi
        printf "%b\n" "│   ${branch} ${tag}${mark}${_GTAG_RESET}"
    done
    [ $# -eq 0 ] && printf "%b\n" "│   └─ (aucun)"
    return 0
}

_gtag_tree() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local filter="$1" all_tags t
    local -a l_prod l_rc l_dev
    l_prod=(); l_rc=(); l_dev=()
    all_tags=$(git tag --no-column -l | sort -V)

    if [ -z "$all_tags" ]; then
        printf "%b\n" "${_GTAG_ERR}gtag: aucun tag trouvé${_GTAG_RESET}"
        return 0
    fi

    while IFS= read -r t; do
        if [[ "$t" =~ -dev$ ]]; then
            l_dev+=("$t")
        elif [[ "$t" =~ -rc\.[0-9]+$ ]]; then
            l_rc+=("$t")
        elif [[ "$t" =~ ^[a-zA-Z]*[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            l_prod+=("$t")
        fi
    done <<< "$all_tags"

    printf "%b\n" "${_GTAG_BOLD}Tags${_GTAG_RESET}"

    case "$filter" in ""|prod)       _gtag_print_section "PROD" "$_GTAG_PROD" "├─" "${l_prod[@]}" ;; esac
    case "$filter" in ""|rc|recette) _gtag_print_section "RECETTE (rc)" "$_GTAG_RC" "├─" "${l_rc[@]}" ;; esac
    case "$filter" in ""|dev)        _gtag_print_section "DEV" "$_GTAG_DEV" "└─" "${l_dev[@]}" ;; esac
    return 0
}

## Dernière version parmi les tags lus sur stdin : "majeur mineur patch tag" ("0 0 0 " si aucun).
## $1 = préfixe exact ; sans préfixe, "v1.4.2" compte comme "1.4.2".
## $2 = version de base : cherche alors le plus grand N des "<base>-rc.N" et n'affiche que lui.
## awk compte en base 10, là où $((08)) est une erreur du shell.
_gtag_latest() {
    awk -v p="$1" -v base="$2" '
        index($0, p) != 1 { next }
        {
            v = substr($0, length(p) + 1)
            if (p == "") sub(/^v/, "", v)
        }
        base != "" {
            if (index(v, base "-rc.") != 1) next
            v = substr(v, length(base) + 5)
            if (v ~ /^[0-9]+$/ && v + 0 > n) n = v + 0
            next
        }
        v ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ {
            split(v, a, ".")
            a[1] += 0; a[2] += 0; a[3] += 0
            if (tag == "" || a[1] > x || (a[1] == x && (a[2] > y || (a[2] == y && a[3] >= z)))) {
                x = a[1]; y = a[2]; z = a[3]; tag = $0
            }
        }
        END { if (base != "") printf "%d\n", n; else printf "%d %d %d %s\n", x, y, z, tag }
    '
}

gtag() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        printf "%b\n" "${_GTAG_ERR}gtag: pas un dépôt git${_GTAG_RESET}" >&2
        return 1
    fi

    if [ $# -eq 0 ]; then
        _gtag_tree
        return 0
    fi

    if [ "$1" = "list" ]; then
        _gtag_tree "$2"
        return 0
    fi

    local arg bump="" prefix="" force=0 rc=0 dev=0 dry_run=0

    for arg in "$@"; do
        case "$arg" in
            major|minor|patch)
                if [ -n "$bump" ] && [ "$bump" != "$arg" ]; then
                    printf "%b\n" "${_GTAG_ERR}gtag: '$bump' et '$arg' demandés ensemble, choisis l'un des deux${_GTAG_RESET}" >&2
                    return 1
                fi
                bump="$arg"
                ;;
            --force)           force=1 ;;
            --prefix=*)        prefix="${arg#--prefix=}" ;;
            --rc)               rc=1 ;;
            --dev)              dev=1 ;;
            --dry-run)          dry_run=1 ;;
            *)
                printf "%b\n" "${_GTAG_ERR}gtag: option inconnue '$arg'${_GTAG_RESET}" >&2
                return 1
                ;;
        esac
    done

    if [ -z "$bump" ]; then
        printf "%b\n" "${_GTAG_ERR}gtag: usage: gtag <major|minor|patch> [--force] [--prefix=v] [--rc] [--dev] [--dry-run]${_GTAG_RESET}" >&2
        printf "%b\n" "${_GTAG_INFO}       gtag list [prod|rc|dev]${_GTAG_RESET}" >&2
        return 1
    fi

    if [ "$rc" -eq 1 ] && [ "$dev" -eq 1 ]; then
        printf "%b\n" "${_GTAG_ERR}gtag: --rc et --dev demandés ensemble, choisis l'un des deux${_GTAG_RESET}" >&2
        return 1
    fi

    [ "$dev" -eq 1 ] && force=1

    ## Tags connus = locaux + ceux d'origin, lus sans rien modifier en local : un collègue a pu en
    ## pousser depuis le dernier fetch.
    local tags distants="" major_n minor_n patch_n last_tag
    tags=$(git tag --no-column -l)
    printf "%b\n" "${_GTAG_INFO}gtag: lecture des tags d'origin…${_GTAG_RESET}" >&2
    ## Serveur injoignable (VPN coupé) : 5 s d'attente par essai, si aucune commande ssh n'est réglée.
    local ssh_cmd="$GIT_SSH_COMMAND" refs=""
    [ -n "$ssh_cmd$GIT_SSH" ] || ssh_cmd=$(git config core.sshCommand)
    [ -n "$ssh_cmd$GIT_SSH" ] || ssh_cmd="ssh -o ConnectTimeout=5"
    if refs=$([ -n "$ssh_cmd" ] && export GIT_SSH_COMMAND="$ssh_cmd"; git ls-remote --tags --refs origin 2>/dev/null </dev/null); then
        distants=$(printf '%s\n' "$refs" | sed 's|^.*refs/tags/||')
        tags="${tags}"$'\n'"${distants}"
    else
        printf "%b\n" "${_GTAG_WARN}gtag: tags d'origin illisibles (hors ligne ?), numéro calculé d'après les seuls tags locaux${_GTAG_RESET}" >&2
    fi
    read -r major_n minor_n patch_n last_tag <<< "$(printf '%s\n' "$tags" | _gtag_latest "$prefix" "")"

    case "$bump" in
        major) major_n=$((major_n + 1)); minor_n=0; patch_n=0 ;;
        minor) minor_n=$((minor_n + 1)); patch_n=0 ;;
        patch) patch_n=$((patch_n + 1)) ;;
    esac

    local base_ver="${major_n}.${minor_n}.${patch_n}"
    local suffix="" seg_color="$_GTAG_PROD" env_label="PROD"

    if [ "$rc" -eq 1 ]; then
        suffix="-rc.$(($(printf '%s\n' "$tags" | _gtag_latest "$prefix" "$base_ver") + 1))"
        seg_color="$_GTAG_RC"
        env_label="RECETTE"
    fi

    if [ "$dev" -eq 1 ]; then
        suffix="-dev"
        seg_color="$_GTAG_DEV"
        env_label="DEV"
    fi

    local new_tag="${prefix}${base_ver}${suffix}"

    if ! git check-ref-format "refs/tags/${new_tag}"; then
        printf "%b\n" "${_GTAG_ERR}gtag: '${new_tag}' n'est pas un nom de tag valide${_GTAG_RESET}" >&2
        return 1
    fi

    if [ "$dry_run" -eq 1 ]; then
        printf "%b\n" "${_GTAG_INFO}[dry-run] gtag créerait '${new_tag}' (${env_label}) et le pousserait sur origin${_GTAG_RESET}"
        [ "$force" -eq 1 ] && printf "%b\n" "${_GTAG_INFO}[dry-run] supprimerait aussi le tag existant en local + origin (--force)${_GTAG_RESET}"
        return 0
    fi

    ## Garde-fou de branche : --rc cible la recette, qui se tague depuis 'staging' ; sans --rc
    ## (prod ou --dev), c'est 'main'/'master' qui est attendu.
    local current_branch alerte=""
    current_branch=$(git symbolic-ref --short HEAD 2>/dev/null)
    case "$rc:$current_branch" in
        *:|1:staging|0:main|0:master) ;;
        1:*) alerte="tu es sur la branche '${current_branch}' (pas staging)" ;;
        0:staging)
            alerte="tu es sur la branche 'staging' (pas main/master)"
            [ "$dev" -eq 0 ] && alerte="Tag de PRODUCTION depuis 'staging' (pas main/master) : vouliez-vous --rc ?"
            ;;
        *) alerte="tu es sur la branche '${current_branch}' (pas main/master)" ;;
    esac
    if [ -n "$alerte" ]; then
        printf "%b\n" "${_GTAG_WARN}gtag: ${alerte}${_GTAG_RESET}"
        if ! _gtag_confirm "Continuer quand même ?"; then
            printf "%b\n" "${_GTAG_ERR}gtag: annulé${_GTAG_RESET}"
            return 1
        fi
    fi

    local ancien existe=0
    ancien=$(git rev-parse -q --verify "refs/tags/${new_tag}")
    printf '%s\n' "$tags" | grep -qxF -- "$new_tag" && existe=1
    if [ "$existe" -eq 1 ] && [ "$force" -eq 0 ]; then
        printf "%b\n" "${_GTAG_ERR}gtag: le tag '$new_tag' existe déjà (utilise --force pour le remplacer)${_GTAG_RESET}" >&2
        return 1
    fi

    printf "%b\n" "${_GTAG_INFO}gtag: dernier : ${last_tag:-aucun} → nouveau : ${seg_color}${_GTAG_BOLD}${new_tag}${_GTAG_RESET}${_GTAG_INFO} (${env_label})${_GTAG_RESET}"
    [ "$existe" -eq 1 ] && printf "%b\n" "${_GTAG_WARN}gtag: '${new_tag}' existe déjà et sera remplacé${_GTAG_RESET}"
    if ! _gtag_confirm "Créer et pousser le tag '${new_tag}' (${env_label}) sur origin ?"; then
        printf "%b\n" "${_GTAG_ERR}gtag: annulé${_GTAG_RESET}"
        return 1
    fi

    ## Rien n'est supprimé avant cette ligne.
    ## Sur origin, l'ancien tag est remplacé en une fois (push --force) : si l'envoi est refusé, il y
    ## reste. Exception, tag déjà sur ce même commit : supprimé puis renvoyé, sinon origin ne verrait
    ## aucun changement et ne relancerait pas de déploiement.
    local -a push_force
    push_force=()
    if [ "$force" -eq 1 ]; then
        push_force=(--force)
        [ -n "$ancien" ] && git tag -d "$new_tag" >/dev/null 2>&1
        case $'\n'"$refs"$'\n' in
            *$'\n'"$(git rev-parse HEAD)"$'\t'"refs/tags/${new_tag}"$'\n'*)
                git push origin ":refs/tags/${new_tag}" >/dev/null 2>&1 ;;
        esac
    fi

    if ! git tag "$new_tag"; then
        [ -n "$ancien" ] && git update-ref "refs/tags/${new_tag}" "$ancien"
        printf "%b\n" "${_GTAG_ERR}gtag: échec création du tag${_GTAG_RESET}" >&2
        return 1
    fi
    if ! git push ${push_force[@]+"${push_force[@]}"} origin "refs/tags/${new_tag}"; then
        ## Sans ce retour arrière, le prochain calcul partirait d'un tag que personne d'autre ne voit.
        if [ -n "$ancien" ]; then
            git update-ref "refs/tags/${new_tag}" "$ancien"
            printf "%b\n" "${_GTAG_ERR}gtag: échec push du tag, ancien tag local '${new_tag}' remis en place (vérifie origin : l'ancien a pu y être supprimé)${_GTAG_RESET}" >&2
        else
            git tag -d "$new_tag" >/dev/null 2>&1
            printf "%b\n" "${_GTAG_ERR}gtag: échec push du tag, tag local '${new_tag}' retiré${_GTAG_RESET}" >&2
        fi
        return 1
    fi

    printf "%b\n" "${seg_color}${_GTAG_BOLD}gtag: tag '${new_tag}' créé et poussé sur origin${_GTAG_RESET}"
}
