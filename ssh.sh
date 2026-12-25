## --- ssh: wrapper qui embarque un sous-ensemble de la config chezmoi sur l'hôte distant ---
## Aucune écriture persistante côté distant : la config (base64) est passée en argument
## littéral de la commande distante exécutée par ssh, décodée et évaluée en mémoire par le
## shell distant. Rien n'est jamais écrit sur son disque.
##
## Pourquoi un argument de commande et pas une variable d'env (`-o SetEnv`) : SetEnv/SendEnv
## sont soumis à `AcceptEnv` côté sshd, presque toujours verrouillé pour les variables
## non-standard sur les hôtes durcis/d'entreprise — l'injection échouerait alors
## systématiquement. L'argument de commande, lui, n'est soumis à aucune telle restriction
## (ce n'est que du texte que le shell distant parse). L'alphabet base64 (A-Za-z0-9+/=) ne
## contient aucun caractère spécial de shell ni de guillemet simple, donc l'embarquer entre
## guillemets simples est sûr quel que soit son contenu.

_SSH_CHEZMOI_ENABLED=1
## Défaut si non déjà posé par config.sh (source config -> ssh dans le barrel ; ex: "chezmoi config
## set ssh.modules ...") — préserve la compat des tests qui sourcent ssh.sh seul ou surchargent la
## variable directement après le source.
_SSH_CHEZMOI_MODULES="${_SSH_CHEZMOI_MODULES:-prompt git-aliases gtag}"
_SSH_CHEZMOI_MAXSIZE=32768
_SSH_CHEZMOI_SHELL="bash"
_SSH_CHEZMOI_CACHE_FILE="$HOME/.cache/chezmoi_ssh_hosts"
_SSH_CHEZMOI_CACHE_TTL=86400   # 1 jour ; 0 désactive le cache

_SSH_OK='\033[38;5;108m'
_SSH_WARN='\033[38;5;179m'
_SSH_ERR='\033[38;5;196m'
_SSH_INFO='\033[38;5;110m'
_SSH_DIM='\033[38;5;244m'
_SSH_RESET='\033[0m'

alias ssh-raw='command ssh'

## Le CLI tourne dans un processus Bash séparé (strict mode, exec ssh).
appssh() {
    bash "$CHEZMOI_DIR/appssh.sh" "$@"
}

## --- Injection active seulement pour une session ssh interactive et sans commande distante ---
## Lit les arguments comme ssh : options groupées (-vp 2222), valeur collée (-p2222) ou séparée.
## Pose l'hôte dans _SSH_DEST. Échoue si rien ne doit être injecté : commande distante, tunnel
## (-N, -f, -W), pilotage d'une connexion (-O), sous-système (-s), interrogation (-G, -Q, -V)...
_ssh_parse() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local arg letters letter attend=""
    _SSH_DEST=""
    for arg in "$@"; do
        if [ -n "$attend" ]; then
            [ "$attend" = "o" ] && _ssh_option_blocks "$arg" && return 1
            attend=""
            continue
        fi
        case "$arg" in
            --) continue ;;
            -?*) ;;
            *)
                [ -z "$_SSH_DEST" ] || return 1
                _SSH_DEST="$arg"
                continue
                ;;
        esac
        letters="${arg#-}"
        while [ -n "$letters" ]; do
            letter="${letters%"${letters#?}"}"
            letters="${letters#?}"
            case "$letter" in
                [NTfnGVsOQW]) return 1 ;;
                [BbcDEeFIiJLlmopPRSw])
                    if [ -z "$letters" ]; then
                        attend="$letter"
                    elif [ "$letter" = "o" ]; then
                        _ssh_option_blocks "$letters" && return 1
                    fi
                    break
                    ;;
            esac
        done
    done
    [ -n "$_SSH_DEST" ]
}

## Vrai si une option "-o Clé=valeur" rend la session non interactive ou lui donne déjà une commande.
_ssh_option_blocks() {
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -d '[:blank:]')" in
        remotecommand=none|remotecommandnone) return 1 ;;
        remotecommand*|sessiontype*none|sessiontype*subsystem|requesttty*no|stdinnull*yes|forkafterauthentication*yes) return 0 ;;
    esac
    return 1
}

_ssh_wrapper_should_inject() {
    _ssh_parse "$@"
}

## Destination (hôte) des arguments ssh : sert de clé de cache.
_ssh_extract_dest() {
    _ssh_parse "$@"
    printf '%s' "$_SSH_DEST"
}

## --- Cache par hôte du résultat de ssh-chezmoi-test, pour éviter de re-tenter l'injection
## (et son avertissement) à chaque connexion vers un hôte déjà connu incompatible ---
_ssh_cache_get() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local host="$1" h etat ts
    [ "$_SSH_CHEZMOI_CACHE_TTL" -gt 0 ] || return 0
    [ -f "$_SSH_CHEZMOI_CACHE_FILE" ] || return 0
    while IFS=$'\t' read -r h etat ts; do
        [ "$h" = "$host" ] || continue
        case "$ts" in ""|*[!0-9]*) continue ;; esac
        [ $(($(date +%s) - ts)) -le "$_SSH_CHEZMOI_CACHE_TTL" ] || continue
        printf '%s' "$etat"
        return 0
    done < "$_SSH_CHEZMOI_CACHE_FILE"
}

_ssh_cache_set() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local host="$1" etat="$2" tmp   # "status" est réservé par zsh
    [ "$_SSH_CHEZMOI_CACHE_TTL" -gt 0 ] || return 0
    mkdir -p "$(dirname "$_SSH_CHEZMOI_CACHE_FILE")" 2>/dev/null
    tmp=$(mktemp "$_SSH_CHEZMOI_CACHE_FILE.XXXXXX") || return 1
    [ -f "$_SSH_CHEZMOI_CACHE_FILE" ] && awk -F'\t' -v h="$host" '$1 != h' "$_SSH_CHEZMOI_CACHE_FILE" >| "$tmp"
    if printf '%s\t%s\t%s\n' "$host" "$etat" "$(date +%s)" >> "$tmp"; then
        mv -f "$tmp" "$_SSH_CHEZMOI_CACHE_FILE"
    else
        rm -f "$tmp"
    fi
}

## Contenu des fichiers donnés après $2, allégé pour le voyage : sans commentaires ni indentation, et sans les
## thèmes autres que $2, délimités dans prompt.sh/.zsh par "## chezmoi:theme-begin <nom>" et
## "## chezmoi:theme-end <nom>". Un seul awk pour tous les fichiers.
_ssh_prompt_filter_theme() {
    local file="$1" theme="$2"
    shift 2
    awk -v theme="$theme" '
        /^## chezmoi:theme-begin / { skip = ($3 != theme); next }
        /^## chezmoi:theme-end /   { skip = 0; next }
        !skip && !/^[[:space:]]*#/ && NF { sub(/^[[:space:]]+/, ""); print }
    ' "$file" "$@"
}

## Valide qu'un thème existe (réutilise le registre de config.sh si chargé, sinon liste de secours).
## Indispensable avant de filtrer : un thème inconnu ferait sauter TOUS les blocs "## chezmoi:theme-*"
## (aucun ne matche), laissant le dispatcheur distant appeler une fonction de rendu qui n'existe plus.
_ssh_prompt_theme_is_known() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local theme="$1" known c
    if declare -f _chezmoi_config_choices >/dev/null 2>&1; then
        known="$(_chezmoi_config_choices prompt.theme)"
    else
        known="default minimal agnoster floriaaan"
    fi
    for c in $known; do
        [ "$c" = "$theme" ] && return 0
    done
    return 1
}

## Ne garde, dans une liste de segments prompt.segments, que les noms reconnus (catalogue de
## config.sh si chargé, sinon liste de secours) -- whitelist par-mot plutôt qu'échappement : un
## nom de segment valide ne contient jamais de guillemet, donc le résultat est toujours sûr à
## embarquer tel quel entre guillemets simples littéraux (cf. _ssh_build_payload). Même logique de
## fallback silencieux qu'un nom de segment inconnu au rendu local (cf. prompt.sh).
_ssh_prompt_segments_sanitize() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local val="$1" known seg out=""
    known="${_CHEZMOI_PROMPT_SEGMENT_NAMES:-time user dir git pkg node duration exitcode docker battery}"
    for seg in $val; do
        case " $known " in
            *" $seg "*) out="${out:+$out }${seg}" ;;
        esac
    done
    printf '%s' "$out"
}

## Charge le ~/.bashrc du compte distant avant la configuration de chezmoi (pas son ~/.bash_profile,
## que seule une connexion ssh normale lit). CHEZMOI_SSH_NO_BASHRC=1 (posé en local) : ne charge que chezmoi, comme avant la 1.11.1.
## Les alias du serveur sont ensuite suspendus le temps de définir les fonctions embarquées : bash
## remplacerait sinon les mots "grep", "git"... dans leur corps.
_ssh_remote_prelude() {
    if [ "$_SSH_CHEZMOI_SHELL" = "zsh" ]; then
        printf '%s\n' '[ -f "$_cz_zdotdir/.zshrc" ] && command rm -rf -- "$_cz_zdotdir"' 'unset ZDOTDIR _cz_zdotdir'
        [ -n "$CHEZMOI_SSH_NO_BASHRC" ] || printf '%s\n' '[ -f "$HOME/.zshrc" ] && source "$HOME/.zshrc"'
        printf '%s\n' 'unsetopt aliases'
    else
        [ -n "$CHEZMOI_SSH_NO_BASHRC" ] || printf '%s\n' '[ -f "$HOME/.bashrc" ] && . "$HOME/.bashrc"'
        printf '%s\n' 'shopt -u expand_aliases'
    fi
}

_ssh_remote_epilogue() {
    if [ "$_SSH_CHEZMOI_SHELL" = "zsh" ]; then echo 'setopt aliases'; else echo 'shopt -s expand_aliases'; fi
}

## Concatène les modules listés dans _SSH_CHEZMOI_MODULES (prompt -> variante du shell distant,
## réduite au thème actif), encadrés par les réglages du serveur. Vide si aucun module.
_ssh_build_payload() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local mod file theme="" segments=""
    local -a files
    files=()
    for mod in $_SSH_CHEZMOI_MODULES; do
        ## Outils SSH locaux uniquement, même si sélectionnés dans ssh.modules.
        case "$mod" in
            appssh|ssh) continue ;;
            prompt)
                if [ "$_SSH_CHEZMOI_SHELL" = "zsh" ]; then
                    file="$CHEZMOI_DIR/prompt.zsh"
                else
                    file="$CHEZMOI_DIR/prompt.sh"
                fi
                theme="${CHEZMOI_PROMPT_THEME:-default}"
                _ssh_prompt_theme_is_known "$theme" || theme="default"
                segments="$(_ssh_prompt_segments_sanitize "${CHEZMOI_PROMPT_SEGMENTS:-}")"
                ;;
            *) file="$CHEZMOI_DIR/$mod.sh" ;;
        esac
        [ -f "$file" ] && files+=("$file")
    done
    [ ${#files[@]} -gt 0 ] || return 0
    _ssh_remote_prelude
    ## Thème et segments sont imposés en dur : l'hôte distant n'a pas la config locale.
    [ -n "$theme" ] && printf "CHEZMOI_PROMPT_THEME='%s'\nCHEZMOI_PROMPT_SEGMENTS='%s'\n" "$theme" "$segments"
    _ssh_prompt_filter_theme "${files[0]}" "$theme" "${files[@]:1}"
    _ssh_remote_epilogue
}

## Construit la commande distante. Le b64 (config + bannière, cf. ssh()) est embarqué comme
## littéral entre guillemets simples, sûr quel que soit son contenu (alphabet base64 sans
## métacaractère shell ni guillemet simple).
##
## Piège évité : un "eval" dans le shell courant PUIS un "exec <shell> -i" perd tout ce que
## l'eval vient de poser (PROMPT_COMMAND, fonctions...) — exec REMPLACE le process, seules les
## variables exportées survivent (ex: CHEZMOI_REMOTE). Constaté en prod : la bannière
## s'affichait mais le prompt restait celui de l'hôte. Fix : ne jamais eval-puis-exec ;
## faire lire la config par le shell interactif final lui-même, comme rcfile.
##   - bash : `--rcfile <(...)` fournit ça sans écrire sur disque. `<(...)` est une syntaxe
##     bash — on l'isole dans un `bash -c '...'` explicite pour ne pas dépendre du shell qui
##     exécute cette commande côté sshd (souvent le login shell de l'utilisateur, potentiellement
##     sh/dash pour un compte de service : testé et sûr avec dash comme interprète externe).
##     bash 3.2 (macOS) lit un --rcfile <(...) comme un fichier vide : la config y passe par une
##     variable d'environnement, évaluée puis effacée par le tout premier PROMPT_COMMAND.
##   - autre shell (zsh...) : pas d'équivalent à `--rcfile` sans fichier ; ZDOTDIR pointé sur un
##     dossier `mktemp -d` contenant un `.zshrc` qui se supprime dès sa première ligne
##     (cf. _ssh_remote_prelude).
_ssh_remote_command() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local shell_bin="$1" b64="$2"
    if [ "$shell_bin" = "bash" ]; then
        printf '%s' \
"export CHEZMOI_REMOTE=1; \
if command -v base64 >/dev/null 2>&1 && command -v bash >/dev/null 2>&1; then \
exec bash -c 'if [ \"\${BASH_VERSINFO[0]}\" -ge 4 ]; then \
exec bash --rcfile <(printf \"%s\" \"\$1\" | base64 -d 2>/dev/null) -i; \
else \
export _cz_rc=\"\$(printf \"%s\" \"\$1\" | base64 -d 2>/dev/null)\"; \
export PROMPT_COMMAND=\"unset PROMPT_COMMAND; eval \\\"\\\$_cz_rc\\\"; unset _cz_rc; eval \\\"\\\$PROMPT_COMMAND\\\"\"; \
exec bash --norc -i; \
fi' _ '${b64}'; \
else \
printf '\\033[38;5;179mchezmoi: base64/bash indisponible côté distant, session normale\\033[0m\\n' >&2; \
exec \"\${SHELL:-sh}\" -i; \
fi"
    else
        printf '%s' \
"export CHEZMOI_REMOTE=1; \
if command -v base64 >/dev/null 2>&1 && command -v ${shell_bin} >/dev/null 2>&1; then \
_cz_zdotdir=\$(mktemp -d 2>/dev/null); \
if [ -n \"\$_cz_zdotdir\" ]; then \
printf '%s' '${b64}' | base64 -d > \"\$_cz_zdotdir/.zshrc\" 2>/dev/null; \
export _cz_zdotdir; ZDOTDIR=\"\$_cz_zdotdir\" exec ${shell_bin} -i; \
fi; \
exec ${shell_bin} -i; \
else \
printf '\\033[38;5;179mchezmoi: base64/${shell_bin} indisponible côté distant, session normale\\033[0m\\n' >&2; \
exec \"\${SHELL:-sh}\" -i; \
fi"
    fi
}

## Mot-clé "function" : si un alias "ssh" existe déjà (ex : alias ssh="ssh -A"), "ssh() {" serait une
## erreur de syntaxe ; ainsi l'alias de l'utilisateur continue de s'appliquer par-dessus.
function ssh {
    [ -n "$ZSH_VERSION" ] && emulate -L bash

    if [ "$_SSH_CHEZMOI_ENABLED" != "1" ] || [ $# -eq 0 ]; then
        command ssh "$@"
        return
    fi
    if ! [ -t 0 ] || ! [ -t 1 ]; then
        command ssh "$@"
        return
    fi
    if ! _ssh_parse "$@"; then
        command ssh "$@"
        return
    fi
    if ! command -v base64 >/dev/null 2>&1; then
        command ssh "$@"
        return
    fi

    local dest="$_SSH_DEST"
    if [ "$(_ssh_cache_get "$dest")" = "fail" ]; then
        printf "%b\n" "${_SSH_DIM}note: ${dest} connu incompatible avec l'injection (cache) — 'ssh-chezmoi-test ${dest}' pour re-vérifier${_SSH_RESET}" >&2
        command ssh "$@"
        return
    fi

    local payload size b64 remote_cmd
    payload="$(_ssh_build_payload)"
    size=${#payload}

    if [ "$size" -eq 0 ]; then
        command ssh "$@"
        return
    fi
    if [ "$size" -gt "$_SSH_CHEZMOI_MAXSIZE" ]; then
        printf "%b\n" "${_SSH_WARN}ssh: charge chezmoi trop volumineuse (${size} > ${_SSH_CHEZMOI_MAXSIZE} octets), session normale${_SSH_RESET}" >&2
        command ssh "$@"
        return
    fi

    ## La bannière fait partie de ce qui est sourcé côté distant (cf. note dans
    ## _ssh_remote_command) : elle doit voyager dans le même b64 que les modules, pas être
    ## reconstruite après coup dans un process qui va disparaître au prochain exec.
    local banner full_payload
    banner="printf '\\033[38;5;108mchezmoi\\033[0m \\033[38;5;110mv${CHEZMOI_VERSION} chargé (${_SSH_CHEZMOI_SHELL}, remote)\\033[0m\\n'"
    full_payload="${payload}"$'\n'"${banner}"

    b64="$(printf '%s' "$full_payload" | base64 | tr -d '\n')"
    remote_cmd="$(_ssh_remote_command "$_SSH_CHEZMOI_SHELL" "$b64")"

    command ssh -t "$@" "$remote_cmd"
}

## --- ssh-chezmoi-test <host> : diagnostic sans ouvrir de session interactive ---
ssh-chezmoi-test() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local host="$1"
    if [ -z "$host" ]; then
        printf "%b\n" "${_SSH_ERR}ssh-chezmoi-test: usage: ssh-chezmoi-test <host>${_SSH_RESET}" >&2
        return 1
    fi

    printf "%b\n" "${_SSH_INFO}ssh-chezmoi-test ${host}${_SSH_RESET}"

    local payload size b64 got code presents
    payload="$(_ssh_build_payload)"
    size=${#payload}
    b64="$(printf '%s' "$payload" | base64 | tr -d '\n')"

    if [ "$size" -le "$_SSH_CHEZMOI_MAXSIZE" ]; then
        printf "%b\n" "  ${_SSH_OK}✔${_SSH_RESET} charge utile: ${size} octets (limite ${_SSH_CHEZMOI_MAXSIZE})"
    else
        printf "%b\n" "  ${_SSH_ERR}✘${_SSH_RESET} charge utile: ${size} octets, dépasse la limite ${_SSH_CHEZMOI_MAXSIZE}"
    fi

    got=$(command ssh -o BatchMode=yes -o ConnectTimeout=5 "$host" \
        "printf '%s' '${b64}' | base64 -d" 2>/dev/null)
    code=$?
    ## 255 = ssh lui-même a échoué (réseau, authentification) : cela ne dit rien de la compatibilité
    ## de l'hôte, donc rien n'est mis en cache.
    if [ "$code" -eq 255 ]; then
        printf "%b\n" "  ${_SSH_ERR}✘${_SSH_RESET} connexion impossible : hôte injoignable, ou mot de passe demandé (ce test exige une connexion par clé)"
        return 1
    fi
    if [ "$got" = "$payload" ]; then
        printf "%b\n" "  ${_SSH_OK}✔${_SSH_RESET} transmission de la charge utile en argument de commande OK"
        _ssh_cache_set "$host" ok
    else
        printf "%b\n" "  ${_SSH_ERR}✘${_SSH_RESET} échec de la transmission (commande distante forcée ? base64 absent ? charge trop grosse pour la limite du serveur ?)"
        _ssh_cache_set "$host" fail
    fi

    ## Une seule connexion pour tous les programmes.
    presents=" $(command ssh -o BatchMode=yes -o ConnectTimeout=5 "$host" \
        "for b in $_SSH_CHEZMOI_SHELL git grep awk; do command -v \$b >/dev/null 2>&1 && echo \$b; done" 2>/dev/null | tr '\n' ' ')"

    case "$presents" in
        *" $_SSH_CHEZMOI_SHELL "*) printf "%b\n" "  ${_SSH_OK}✔${_SSH_RESET} shell '${_SSH_CHEZMOI_SHELL}' présent côté distant" ;;
        *) printf "%b\n" "  ${_SSH_WARN}○${_SSH_RESET} shell '${_SSH_CHEZMOI_SHELL}' absent côté distant (session normale)" ;;
    esac

    local bin
    for bin in git grep awk; do
        case "$presents" in
            *" $bin "*) printf "%b\n" "  ${_SSH_OK}✔${_SSH_RESET} binaire '${bin}' présent côté distant" ;;
            *) printf "%b\n" "  ${_SSH_ERR}✘${_SSH_RESET} binaire '${bin}' absent côté distant" ;;
        esac
    done
}
