## --- Mini "z" (jump) ---
## ~/.zdirs : une ligne "chemin|rang|date" par dossier visité, 500 au plus.
export _Z_DATA="$HOME/.zdirs"
## Liste des dossiers visités : privée (600), y compris dès sa création.
[ -e "$_Z_DATA" ] || ( umask 077; : > "$_Z_DATA" ) 2>/dev/null

unalias z 2>/dev/null   # évite un conflit si un alias 'z' existe déjà (zsh)

_z_last=""      # dossier du prompt précédent
_z_visits=0     # prompts affichés dans ce dossier, pas encore enregistrés
_z_purged=0     # dossiers supprimés déjà purgés dans cette session ?

## Appelée à chaque prompt : compte en mémoire, n'écrit qu'au changement de dossier, à la fermeture
## du terminal, et toutes les 10 visites (terminal tué, ou trap EXIT déjà pris).
_z_add() {
    if [ "$PWD" = "$_z_last" ]; then
        _z_visits=$((_z_visits + 1))
        [ "$_z_visits" -ge 10 ] && _z_flush
        return 0
    fi
    _z_write "$_z_last" "$_z_visits" "$PWD"
    _z_last="$PWD"
    _z_visits=0
}

_z_flush() {
    [ "$_z_visits" -gt 0 ] && _z_write "$_z_last" "$_z_visits" ""
    _z_visits=0
}

## Contenu du fichier, sans les dossiers disparus la première fois de la session.
## Attention aux noms de variables : sous zsh, "path" est lié à PATH.
_z_known() {
    [ -r "$_Z_DATA" ] || return 0
    if [ "$_z_purged" = 1 ]; then
        cat "$_Z_DATA"
        return
    fi
    local dossier reste
    while IFS='|' read -r dossier reste; do
        [ -d "$dossier" ] && printf '%s|%s\n' "$dossier" "$reste"
    done < "$_Z_DATA"
    return 0
}

## $1/$2 : dossier quitté et visites à lui ajouter ; $3 : dossier où l'on arrive (+1).
## Écrit dans un fichier voisin puis le renomme : un autre terminal lit toujours une liste complète,
## et un disque plein laisse l'ancienne intacte. Si ~/.zdirs est un lien (dotfiles), c'est sa cible
## qui est remplacée. ">|" : fonctionne aussi avec "set -o noclobber".
_z_write() {
    local tmp
    local cible="$_Z_DATA" lien n=0
    while [ -L "$cible" ] && [ "$n" -lt 10 ]; do
        lien=$(readlink "$cible")
        case "$lien" in /*) cible="$lien" ;; *) cible="${cible%/*}/$lien" ;; esac
        n=$((n + 1))
    done
    tmp=$(mktemp "$cible.XXXXXX" 2>/dev/null) || return 0
    if _z_known | _Z_LEFT="$1" _Z_NEW="$3" awk -F'|' -v visits="$2" -v now="$(date +%s)" -v max=500 '
        function add(dir, n) {
            ## "|" et saut de ligne sont les séparateurs du fichier.
            if (dir == "" || dir == ENVIRON["HOME"] || n < 1 || dir ~ /[|\n]/) return
            if (!(dir in rank)) order[++count] = dir
            rank[dir] += n
            seen[dir] = now
        }
        function frecency(dir,    age) {
            age = now - seen[dir]
            return rank[dir] * (age < 3600 ? 4 : age < 86400 ? 2 : age < 604800 ? 0.5 : 0.25)
        }
        NF == 3 && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ && !($1 in rank) {
            order[++count] = $1; rank[$1] = $2; seen[$1] = $3
        }
        END {
            add(ENVIRON["_Z_LEFT"], visits + 0)
            add(ENVIRON["_Z_NEW"], 1)
            for (extra = count - max; extra > 0; extra--) {
                worst = 0
                for (i = 1; i <= count; i++)
                    if (!(i in dropped) && (!worst || frecency(order[i]) < frecency(order[worst]))) worst = i
                dropped[worst] = 1
            }
            for (i = 1; i <= count; i++)
                if (!(i in dropped)) print order[i] "|" rank[order[i]] "|" seen[order[i]]
        }
    ' >| "$tmp"; then
        _z_purged=1
        mv -f "$tmp" "$cible" && return 0
    fi
    rm -f "$tmp"
    return 0
}

## Dossiers dont le chemin correspond à $2, meilleur score d'abord : "score<TAB>chemin".
## $1 = regex (défaut) ou texte (motif pris au pied de la lettre) ; motif vide = tous.
_z_rank() {
    _Z_PAT="$2" awk -F'|' -v mode="$1" -v now="$(date +%s)" '
        function frecency(rank, t,    age, mult) {
            age = now - t
            if (age < 3600) mult = 4
            else if (age < 86400) mult = 2
            else if (age < 604800) mult = 0.5
            else mult = 0.25
            return rank * mult
        }
        ENVIRON["_Z_PAT"] == "" || (mode == "texte" ? index($1, ENVIRON["_Z_PAT"]) : $1 ~ ENVIRON["_Z_PAT"]) {
            printf "%.2f\t%s\n", frecency($2 + 0, $3 + 0), $1
        }
    ' "$_Z_DATA" 2>/dev/null | LC_ALL=C sort -rn
}

z() {
    if [ -z "$1" ]; then cd "$HOME" || return; return; fi
    if [ "$1" = "-l" ]; then
        _z_list
        return
    fi
    if [ -d "$1" ]; then cd "$1" || return; return; fi
    local mode score dossier best=""
    ## Motif littéral en second : un nom contenant "(" ou "[" n'est pas une expression régulière.
    for mode in regex texte; do
        # shellcheck disable=SC2034  # score : première colonne, lue pour être écartée
        while IFS=$'\t' read -r score dossier; do
            [ -d "$dossier" ] && { best="$dossier"; break; }
        done <<EOF
$(_z_rank "$mode" "$1")
EOF
        [ -n "$best" ] && break
    done
    if [ -n "$best" ]; then
        cd "$best" || return
    else
        echo "z: aucun dossier trouvé pour '$1'" >&2
        return 1
    fi
}

_z_list() {
    _z_rank regex "" | head -n 30
}

## --- Autocomplétion pour z ---
## Pas de "compgen -W" : bash y développe les $(...), et ces noms de dossiers viennent de partout.
_z_complete() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local cur="${COMP_WORDS[COMP_CWORD]}" dossier reste nom quoted seen=$'\n'
    cur="${cur//\\/}"
    COMPREPLY=()
    while IFS='|' read -r dossier reste; do
        nom="${dossier##*/}"
        case "$nom" in "$cur"*) ;; *) continue ;; esac
        case "$seen" in *$'\n'"$nom"$'\n'*) continue ;; esac
        [ -n "$nom" ] && [ -d "$dossier" ] || continue
        seen="${seen}${nom}"$'\n'
        printf -v quoted '%q' "$nom"
        COMPREPLY+=("$quoted")
    done < "$_Z_DATA"
}
complete -F _z_complete z

## Idempotent : évite doublons/`;;` si chezmoi.sh est re-sourcé (ex: `chezmoi update`).
if [ -n "$ZSH_VERSION" ]; then
    autoload -Uz add-zsh-hook
    add-zsh-hook precmd _z_add
    add-zsh-hook zshexit _z_flush
else
    ## Un ";" final déjà présent donnerait ";;" : erreur de syntaxe à chaque prompt.
    { PROMPT_COMMAND="${PROMPT_COMMAND%"${PROMPT_COMMAND##*[!;[:space:]]}"}"; } 2>/dev/null
    case ";${PROMPT_COMMAND};" in
        *";_z_add;"*) ;;
        *) { PROMPT_COMMAND="_z_add${PROMPT_COMMAND:+;}${PROMPT_COMMAND}"; } 2>/dev/null ;;
    esac
    ## Un trap EXIT déjà posé par l'utilisateur est laissé en place.
    case "$-" in *i*) [ -n "$(trap -p EXIT)" ] || trap _z_flush EXIT ;; esac
fi
