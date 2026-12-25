## --- Prompt façon powerlevel10k (couleurs douces, sans nerd font) ---

## Thème du prompt (posé par config.sh depuis "chezmoi config set prompt.theme ..."). Thèmes
## disponibles :
##   default   reproduit à l'identique le PS1 par défaut de bash (squelette Debian /etc/skel/.bashrc) :
##             user@host en vert vif, chemin en bleu vif (couleurs ANSI 01;32/01;34 brutes, pas la
##             palette 256 adoucie des autres thèmes), une seule ligne, aucun segment additionnel --
##             prompt.segments ne s'applique donc pas à ce thème (fidélité à l'original prime)
##   minimal   1 ligne : segments par défaut "dir git" (git en rendu compact, sans ahead/behind)
##   agnoster  équivalent du thème oh-my-zsh "agnoster" : segments par défaut "user dir git exitcode"
##             en blocs de couleur pleine, sans police powerline/nerd font (séparateur ▶ au lieu de
##             la flèche  qui en nécessite une)
##   floriaaan 2 lignes façon powerlevel10k : segments par défaut "time user dir git pkg duration"
## Valeur inconnue -> fallback silencieux sur "default" (cf. _build_ps1 plus bas).
##
## Segments : chaque thème affiche une LISTE ORDONNÉE de segments (séparés par des espaces),
## personnalisable via "chezmoi config set prompt.segments '<liste>'" (ex: "time dir git node"),
## appliquée quel que soit le thème actif. Vide/non posée -> liste par défaut du thème (ci-dessus).
## Nom de segment inconnu -> ignoré silencieusement (même logique de fallback que pour le thème).
## Catalogue :
##   time      heure courante
##   user      user@host (préfixé "[ssh]" en session distante ; masqué en agnoster hors ssh/root)
##   dir       chemin courant (tronqué, cf. _prompt_truncate_path)
##   git       branche + dirty + ahead/behind (rendu compact en thème minimal : pas d'ahead/behind)
##   pkg       version lue dans package.json/composer.json du répertoire courant
##   node      version node active ("node -v"), affichée seulement si node dispo et
##             package.json/.nvmrc présent dans le répertoire courant
##   duration  durée de la commande précédente si >=3s
##   exitcode  code de sortie de la commande précédente si non nul
##   docker    contexte docker actif ("docker context show"), masqué si absent/"default" (bruit)
##   battery   charge batterie (Linux /sys/class/power_supply, macOS "pmset -g batt"), masqué si
##             pas de batterie (desktop) ; icône éclair si en charge
## Le repère "[ssh]" du thème minimal reste géré à part (pas un segment) : c'est le seul indice
## ssh de ce thème compact, indépendant du segment "user" (qui affiche le user@host complet).
##
## Les blocs "## chezmoi:theme-begin <nom>" / "## chezmoi:theme-end <nom>" ci-dessous délimitent
## le code propre à chaque thème : ssh.sh (_ssh_build_payload) s'en sert pour n'embarquer sur
## l'hôte distant que le code du thème réellement sélectionné (évite de surcharger la charge utile
## avec le rendu des thèmes non utilisés). Les segments eux, sont tous communs (hors blocs
## thème) puisqu'un segment donné (ex: "node") doit rester utilisable quel que soit le thème actif
## localement ou embarqué en ssh. Ça ne change rien au chargement local, où les quatre thèmes
## restent chargés en même temps pour permettre un changement à chaud (cf. config.sh).
CHEZMOI_PROMPT_THEME="${CHEZMOI_PROMPT_THEME:-default}"
CHEZMOI_PROMPT_SEGMENTS="${CHEZMOI_PROMPT_SEGMENTS:-}"

_PROMPT_PATH_MAXLEN=60

## --- Repère SSH : testé une seule fois au chargement, $SSH_CONNECTION ne change pas pendant la session ---
if [ -n "$SSH_CONNECTION" ] || [ -n "$SSH_TTY" ]; then
    _CHEZMOI_IS_SSH=1
else
    _CHEZMOI_IS_SSH=0
fi

## Joint les N derniers éléments du tableau passé en argument avec "/"
_prompt_join_last() {
    local count="$1"; shift
    local -a arr=("$@")
    local total=${#arr[@]}
    local start=$((total - count))
    local out="" i
    for ((i = start; i < total; i++)); do
        out="${out:+$out/}${arr[$i]}"
    done
    printf '%s' "$out"
}

## Tronque un chemin par la gauche sur les séparateurs "/", en gardant au moins les 2 derniers segments
_prompt_truncate_path() {
    local full="$1"
    if [ "${#full}" -le "$_PROMPT_PATH_MAXLEN" ]; then
        printf '%s' "$full"
        return
    fi
    local stripped="${full#\~}"
    stripped="${stripped#/}"
    local -a morceaux
    IFS='/' read -ra morceaux <<< "$stripped"
    local n=${#morceaux[@]}
    if [ "$n" -le 2 ]; then
        printf '…/%s' "$(_prompt_join_last "$n" "${morceaux[@]}")"
        return
    fi
    local i candidate
    for ((i = n; i >= 2; i--)); do
        candidate="…/$(_prompt_join_last "$i" "${morceaux[@]}")"
        if [ "${#candidate}" -le "$_PROMPT_PATH_MAXLEN" ] || [ "$i" -eq 2 ]; then
            printf '%s' "$candidate"
            return
        fi
    done
}

## --- Valeurs venues de l'extérieur : référencées par le prompt, jamais recopiées dedans ---
## Un nom de dossier, de branche ou de contexte docker est choisi par quelqu'un d'autre (dépôt
## cloné, archive...). PS1 étant ré-évalué par bash à chaque affichage (promptvars), un texte recopié
## dedans serait interprété : "$(...)", `...`, "\044"... On range donc la valeur dans une variable
## _PV_* et PS1 ne contient que sa référence littérale '${_PV_X}' : bash l'affiche sans la relire.
## Les caractères de contrôle deviennent "?" (sinon : séquences d'échappement envoyées au terminal).
## Toute nouvelle donnée externe doit passer par _prompt_clean.
##
## Les segments se rendent dans la variable _PROMPT_SEG (vide = rien à afficher), pas sur stdout :
## une substitution $(...) par segment coûterait un processus chacun à chaque prompt, et perdrait les
## variables posées par le segment.
_PROMPT_SEG=""

## Nettoie $1 dans _PROMPT_CLEAN.
_prompt_clean() {
    _PROMPT_CLEAN="${1//[[:cntrl:]]/?}"
}

## Chemin affiché (tronqué) dans _PV_DIR.
_prompt_read_dir() {
    local full="$PWD"
    case "$full" in
        "$HOME") full="~" ;;
        "$HOME"/*) full="~${full#"$HOME"}" ;;
    esac
    [ "${#full}" -le "$_PROMPT_PATH_MAXLEN" ] || full="$(_prompt_truncate_path "$full")"
    _prompt_clean "$full"
    _PV_DIR="$_PROMPT_CLEAN"
}

## --- Git : relu à chaque prompt (un cache afficherait l'ancienne branche juste après un checkout) ---
_git_branch=""
_git_dirty=""
_git_ahead=""
_git_behind=""
_GIT_STATUS_V2=1
_PROMPT_GIT_SAFE=()

## Le prompt lance git tout seul, dès l'entrée dans un dossier : fsmonitor et hooks du dépôt sont
## neutralisés pour ces appels-là uniquement.
## GIT_OPTIONAL_LOCKS=0 : "git status" verrouillerait sinon l'index à chaque prompt, et ferait échouer
## un "git add" lancé au même moment dans un autre terminal ou un éditeur.
## GIT_ALLOW_PROTOCOL=none : jamais de téléchargement (clone partiel), ni du programme qu'il désigne.
_prompt_git() {
    GIT_OPTIONAL_LOCKS=0 GIT_ALLOW_PROTOCOL=none command git -c core.fsmonitor=false -c core.hooksPath=/dev/null -c safe.bareRepository=explicit \
        ${_PROMPT_GIT_SAFE[@]+"${_PROMPT_GIT_SAFE[@]}"} "$@" 2>/dev/null
}

## Filtres définis par le dépôt lui-même (.git/config, fichiers inclus) : "git status" lancerait leur
## programme, or une archive peut livrer un ".git" piégé. Pose _PROMPT_GIT_SAFE, qui les vide pour les
## appels du prompt ; ceux de l'utilisateur (~/.gitconfig, ex : git-lfs) restent actifs. Faux si on ne
## sait pas les désigner sûrement : nom contenant "=" (illisible pour "git -c"), ou git < 2.6.
_prompt_git_filters() {
    local liste ligne rc=0 motif='^filter\..*\.(clean|process|required)$' portee=1
    _PROMPT_GIT_SAFE=()
    liste=$(_prompt_git config --show-scope --name-only --get-regexp "$motif") || rc=$?
    if [ "$rc" -gt 1 ]; then
        ## git < 2.26 ne dit pas d'où vient un réglage : tous les filtres sont vidés.
        portee=0
        _prompt_git config --get-regexp "$motif" >/dev/null || return 0
        liste=$(_prompt_git config --name-only --get-regexp "$motif") || return 1
    fi
    [ -n "$liste" ] || return 0
    while IFS= read -r ligne; do
        if [ "$portee" = 1 ]; then
            case "$ligne" in system$'\t'*|global$'\t'*|command$'\t'*) continue ;; esac
            ligne="${ligne#*$'\t'}"
        fi
        case "$ligne" in
            *=*)        return 1 ;;
            *.required) _PROMPT_GIT_SAFE+=(-c "$ligne=false") ;;
            *)          _PROMPT_GIT_SAFE+=(-c "$ligne=") ;;
        esac
    done <<< "$liste"
}

## Vrai si le dossier courant appartient à un dépôt ordinaire (un ".git" dans un parent). Faux hors
## dépôt (aucun processus lancé) et dans un dépôt nu : git en accepterait un livré comme de simples
## fichiers au milieu d'un clone, avec sa propre configuration. Chemin physique, comme git.
_prompt_in_git_repo() {
    [ -n "$GIT_DIR" ] && return 0
    local d
    if [ "$PWD" != "$_PROMPT_PWD_SEEN" ]; then
        _PROMPT_PWD_SEEN="$PWD"
        _PROMPT_PWD_REAL="$(pwd -P 2>/dev/null)"
    fi
    d="$_PROMPT_PWD_REAL"
    while [ -n "$d" ]; do
        [ -e "$d/.git" ] && return 0
        if [ "${d##*/}" != ".git" ] && { [ -e "$d/HEAD" ] || [ -L "$d/HEAD" ]; } \
            && { [ -e "$d/commondir" ] || { [ -e "$d/objects" ] && [ -e "$d/refs" ]; }; }; then
            return 1
        fi
        d="${d%/*}"
    done
    [ -e /.git ]
}

## Pose _git_branch/_git_dirty/_git_ahead/_git_behind, et _PV_GIT (branche affichable).
_git_refresh() {
    _git_branch=""; _git_dirty=""; _git_ahead=""; _git_behind=""; _PV_GIT=""
    _prompt_in_git_repo || return 0
    local out rest rc=0
    if ! _prompt_git_filters; then
        ## Branche seule : chercher les fichiers modifiés pourrait lancer un programme du dépôt.
        _git_refresh_legacy sans_modifs
        _prompt_clean "$_git_branch"
        _PV_GIT="$_PROMPT_CLEAN"
        return 0
    fi
    if [ "$_GIT_STATUS_V2" = 1 ]; then
        out=$(_prompt_git -c status.aheadBehind=true status --porcelain=v2 --branch -uno --ignore-submodules=all) || rc=$?
        ## 129 = option inconnue : git < 2.11 (vieux serveurs), inutile de réessayer à chaque prompt.
        [ "$rc" -eq 129 ] && _GIT_STATUS_V2=0
    else
        rc=129
    fi
    if [ "$rc" -eq 0 ]; then
        case "$out" in
            *"# branch.head "*) rest="${out#*"# branch.head "}"; _git_branch="${rest%%$'\n'*}" ;;
        esac
        [ "$_git_branch" = "(detached)" ] && _git_branch=$(_prompt_git rev-parse --short HEAD)
        ## Une ligne "1 ", "2 " ou "u " par fichier modifié. Dépôt sans aucun commit : signalé modifié.
        case "$out" in
            *$'\n'[12u]" "*|*"# branch.oid (initial)"*) _git_dirty="1" ;;
        esac
        case "$out" in
            *"# branch.ab +"*)
                rest="${out#*"# branch.ab +"}"
                rest="${rest%%$'\n'*}"
                _git_ahead="${rest%% *}"
                _git_behind="${rest##*-}"
                ;;
        esac
    else
        _git_refresh_legacy
    fi
    _prompt_clean "$_git_branch"
    _PV_GIT="$_PROMPT_CLEAN"
}

## Repli : git trop ancien pour "status --porcelain=v2" (< 2.11, vieux serveurs).
_git_refresh_legacy() {
    local counts
    _git_branch=$(_prompt_git symbolic-ref --short HEAD || _prompt_git rev-parse --short HEAD)
    [ -n "$_git_branch" ] || return 0
    [ "$1" = sans_modifs ] || _prompt_git diff --quiet --no-ext-diff --no-textconv --ignore-submodules HEAD || _git_dirty="1"
    counts=$(_prompt_git rev-list --left-right --count '@{upstream}...HEAD')
    if [ -n "$counts" ]; then
        _git_behind="${counts%%[!0-9]*}"
        _git_ahead="${counts##*[!0-9]}"
    fi
    return 0
}

## Version de package.json/composer.json dans _pkg_version (vide si absente).
_prompt_read_pkg() {
    local file line
    _pkg_version=""
    if [ -f "package.json" ]; then
        file="package.json"
    elif [ -f "composer.json" ]; then
        file="composer.json"
    else
        return 0
    fi
    line=$(grep -m1 '"version"' "$file" 2>/dev/null)
    ## Seuls des caractères inoffensifs passent ce filtre : la version peut aller telle quelle dans
    ## le prompt.
    [[ "$line" =~ [0-9]+\.[0-9]+\.[0-9]+[a-zA-Z0-9._-]* ]] || return 0
    _pkg_version="${BASH_REMATCH[0]}"
}

## Version node active dans _PV_NODE, seulement si node est dispo et le répertoire courant ressemble
## à un projet node (package.json ou .nvmrc) -- évite le bruit d'un "node -v" hors contexte projet.
_prompt_read_node() {
    _PV_NODE=""
    { [ -f package.json ] || [ -f .nvmrc ]; } || return 0
    command -v node >/dev/null 2>&1 || return 0
    local v
    v=$(node -v 2>/dev/null) || return 0
    _prompt_clean "$v"
    _PV_NODE="$_PROMPT_CLEAN"
}

_docker_cache_ctx=""

## Contexte docker actif dans _docker_cache_ctx (brut) et _PV_DOCKER (affichable, vide si "default" :
## bruit, la plupart des sessions locales n'ont jamais changé de contexte).
_docker_refresh_cache() {
    _docker_cache_ctx=""; _PV_DOCKER=""
    command -v docker >/dev/null 2>&1 || return 0
    _docker_cache_ctx=$(docker context show 2>/dev/null) || _docker_cache_ctx=""
    ## WSL sans intégration Docker Desktop : /usr/bin/docker est un stub qui affiche "The command
    ## 'docker' could not be found in this WSL distro..." (sur stdout) -- `command -v` le trouve,
    ## et sa sortie finissait dans le segment. Un vrai nom de contexte n'a jamais d'espace.
    case "$_docker_cache_ctx" in *[[:space:]]*) _docker_cache_ctx="" ;; esac
    [ "$_docker_cache_ctx" = "default" ] && return 0
    _prompt_clean "$_docker_cache_ctx"
    _PV_DOCKER="$_PROMPT_CLEAN"
}

## Batterie : Linux (/sys/class/power_supply/BAT*), macOS (pmset -g batt). Rien si pas de
## batterie détectée (desktop). Sur stdout : "<pourcentage>\t<Charging|Discharging|...>".
_battery_read_linux() {
    local bat cap bstatus
    for bat in /sys/class/power_supply/BAT*; do
        [ -d "$bat" ] || continue
        cap=$(cat "$bat/capacity" 2>/dev/null)
        bstatus=$(cat "$bat/status" 2>/dev/null)
        [ -n "$cap" ] || continue
        printf '%s\t%s' "$cap" "$bstatus"
        return 0
    done
    return 1
}

_battery_read_macos() {
    command -v pmset >/dev/null 2>&1 || return 1
    local line pct bstatus
    line=$(pmset -g batt 2>/dev/null | grep -m1 '%')
    [ -z "$line" ] && return 1
    pct=$(printf '%s' "$line" | grep -oE '[0-9]+%' | head -n1 | tr -d '%')
    [ -z "$pct" ] && return 1
    bstatus="Discharging"
    printf '%s' "$line" | grep -qiE '; *charging' && bstatus="Charging"
    printf '%s\t%s' "$pct" "$bstatus"
}

## Pose _battery_text ("🔋80%", vide si pas de batterie) et _battery_color.
_prompt_read_battery() {
    local raw pct bstatus icon="🔋"
    _battery_text=""
    raw="$(_battery_read_linux)" || raw="$(_battery_read_macos)" || return 0
    pct="${raw%%$'\t'*}"
    bstatus="${raw#*$'\t'}"
    [[ "$pct" =~ ^[0-9]+$ ]] || return 0
    if [ "$pct" -le 20 ]; then
        _battery_color=196
    elif [ "$pct" -le 50 ]; then
        _battery_color=179
    else
        _battery_color=108
    fi
    [ "$bstatus" = "Charging" ] && icon="⚡"
    _battery_text="${icon}${pct}%"
}

## --- Timer de durée de commande ---
## Le départ est noté au moment où une commande tapée est lancée, jamais pendant l'attente au clavier :
## - bash >= 4.4 : PS0, évalué juste avant chaque commande ; l'expression n'affiche rien ;
## - avant (bash 3.2 de macOS...) : trap DEBUG à usage unique, posé en toute fin de PROMPT_COMMAND
##   par _prompt_ready et retiré dès la première commande.
_cmd_timer_start=""
if [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -ge 4 ]; }; then
    _CMD_TIMER_PS0=1
    case "$PS0" in
        *_cmd_timer_start*) ;;
        *) PS0="${PS0}"'${SECONDS:$((_cmd_timer_start = SECONDS, 0)):0}' ;;
    esac
else
    _CMD_TIMER_PS0=0
fi

## Durée de la commande précédente dans _duration_text ("1m5s", vide sous 3 s) ; remet le timer à zéro.
_prompt_read_duration() {
    local dur=""
    _duration_text=""
    [ -n "$_cmd_timer_start" ] && dur=$((SECONDS - _cmd_timer_start))
    _cmd_timer_start=""
    [ -n "$dur" ] && [ "$dur" -ge 3 ] || return 0
    local h=$((dur/3600)) m=$(((dur%3600)/60)) s=$((dur%60))
    [ "$h" -gt 0 ] && _duration_text="${h}h"
    [ "$m" -gt 0 ] && _duration_text="${_duration_text}${m}m"
    _duration_text="${_duration_text}${s}s"
}

## Code de sortie de la commande précédente, affiché seulement en cas d'échec. $? doit être
## capturé en tout premier (avant toute autre commande, cf. fin de fichier) et passé en argument.
_exitcode_segment() {
    _PROMPT_SEG=""
    [ -n "$1" ] && [ "$1" != 0 ] && _PROMPT_SEG=" \[\033[38;5;196m\]✘ ${1}\[\033[0m\]"
    return 0
}

## Dispatcheur des segments "plats" (thèmes floriaaan/minimal) : $1 = nom, $2 = style git ("full"
## ou "compact"), $3 = code de sortie. Nom de segment inconnu -> silence.
_plain_segment_render() {
    _PROMPT_SEG=""
    case "$1" in
        time)     _PROMPT_SEG=" \[\033[38;5;244m\][\D{%Y-%m-%dT%H:%M:%S}]\[\033[0m\]" ;;
        ## user@host, préfixé "[ssh]" et en orange en session distante, bleu en local.
        user)
            if [ "$_CHEZMOI_IS_SSH" = "1" ]; then
                _PROMPT_SEG=" \[\033[38;5;208m\][ssh]\[\033[0m\] \[\033[38;5;208m\][\u@\h]\[\033[0m\]"
            else
                _PROMPT_SEG=" \[\033[38;5;110m\][\u@\h]\[\033[0m\]"
            fi
            ;;
        dir)      _prompt_read_dir; _PROMPT_SEG=" \[\033[38;5;73m\]"'${_PV_DIR}'"\[\033[0m\]" ;;
        git)      if [ "$2" = "compact" ]; then _git_segment_minimal; else _git_segment; fi ;;
        pkg)      _prompt_read_pkg; [ -n "$_pkg_version" ] && _PROMPT_SEG=" \[\033[38;5;108m\]v${_pkg_version}\[\033[0m\]" ;;
        node)     _node_segment ;;
        duration) [ -n "$_duration_text" ] && _PROMPT_SEG=" \[\033[38;5;244m\]took ${_duration_text}\[\033[0m\]" ;;
        exitcode) _exitcode_segment "$3" ;;
        docker)   _docker_refresh_cache; [ -n "$_PV_DOCKER" ] && _PROMPT_SEG=" \[\033[38;5;110m\]🐳 "'${_PV_DOCKER}'"\[\033[0m\]" ;;
        battery)  _prompt_read_battery; [ -n "$_battery_text" ] && _PROMPT_SEG=" \[\033[38;5;${_battery_color}m\]${_battery_text}\[\033[0m\]" ;;
    esac
    return 0
}

_node_segment() {
    _PROMPT_SEG=""
    _prompt_read_node
    [ -n "$_PV_NODE" ] && _PROMPT_SEG=" \[\033[38;5;70m\]⬡ "'${_PV_NODE}'"\[\033[0m\]"
    return 0
}

## chezmoi:theme-begin floriaaan
_git_segment() {
    _PROMPT_SEG=""
    _git_refresh
    [ -n "$_git_branch" ] || return 0
    _PROMPT_SEG=" on \[\033[38;5;179m\]⎇ "'${_PV_GIT}'"\[\033[0m\]"
    [ -n "$_git_dirty" ] && _PROMPT_SEG="${_PROMPT_SEG} \[\033[38;5;167m\]●\[\033[0m\]"
    [ "${_git_ahead:-0}" -gt 0 ] 2>/dev/null && _PROMPT_SEG="${_PROMPT_SEG} \[\033[38;5;108m\]↑${_git_ahead}\[\033[0m\]"
    [ "${_git_behind:-0}" -gt 0 ] 2>/dev/null && _PROMPT_SEG="${_PROMPT_SEG} \[\033[38;5;167m\]↓${_git_behind}\[\033[0m\]"
    return 0
}

_build_ps1_floriaaan() {
    local segs="${CHEZMOI_PROMPT_SEGMENTS:-time user dir git pkg duration}"
    local body="" seg
    for seg in $segs; do
        _plain_segment_render "$seg" full "$1"
        body="${body}${_PROMPT_SEG}"
    done
    body="${body# }"
    PS1="\n${body}\n\[\033[38;5;108m\]❯\[\033[0m\] "
}
## chezmoi:theme-end floriaaan

## chezmoi:theme-begin minimal
## Version compacte du segment git : juste "(branche●)", pas d'ahead/behind.
_git_segment_minimal() {
    _PROMPT_SEG=""
    _git_refresh
    [ -n "$_git_branch" ] && _PROMPT_SEG=" \[\033[38;5;244m\]("'${_PV_GIT}'"${_git_dirty:+●})\[\033[0m\]"
    return 0
}

## Une ligne : segments par défaut "dir git" (compact), rien d'autre. "[ssh]" reste géré à part
## (pas un segment) : c'est le seul indice ssh du thème minimal.
_build_ps1_minimal() {
    local ssh_seg=""
    [ "$_CHEZMOI_IS_SSH" = "1" ] && ssh_seg="\[\033[38;5;208m\][ssh]\[\033[0m\] "
    local segs="${CHEZMOI_PROMPT_SEGMENTS:-dir git}"
    local body="" seg
    for seg in $segs; do
        _plain_segment_render "$seg" compact "$1"
        body="${body}${_PROMPT_SEG}"
    done
    body="${body# }"
    PS1="${ssh_seg}${body} \[\033[38;5;108m\]❯\[\033[0m\] "
}
## chezmoi:theme-end minimal

## chezmoi:theme-begin agnoster
## Équivalent du thème oh-my-zsh "agnoster" sans police powerline/nerd font : blocs de couleur
## pleine (contexte/chemin/git/statut), chacun terminé par un ▶ dans sa propre couleur plutôt que
## par la flèche  qui nécessite une police patchée ("effet drapeau" au lieu d'un fondu continu).
_agnoster_segment() {
    _PROMPT_SEG="\[\033[48;5;${1}m\]\[\033[38;5;${2}m\] ${3} \[\033[0m\]\[\033[38;5;${1}m\]▶\[\033[0m\]"
}

## Contexte user@host : masqué en local (bruit inutile, comme le vrai agnoster), affiché en
## orange en session ssh, en rouge si root (prioritaire sur ssh).
_agnoster_context_segment() {
    _PROMPT_SEG=""
    if [ "${EUID:-1000}" -eq 0 ] 2>/dev/null; then
        _agnoster_segment 196 255 "\u@\h"
    elif [ "$_CHEZMOI_IS_SSH" = "1" ]; then
        _agnoster_segment 208 0 "\u@\h"
    fi
}

_agnoster_dir_segment() {
    _prompt_read_dir
    _agnoster_segment 73 0 '${_PV_DIR}'
}

_agnoster_git_segment() {
    _PROMPT_SEG=""
    _git_refresh
    [ -n "$_git_branch" ] || return 0
    if [ -n "$_git_dirty" ]; then
        _agnoster_segment 179 0 '⎇ ${_PV_GIT} ±'
    else
        _agnoster_segment 108 0 '⎇ ${_PV_GIT}'
    fi
}

## Segment de statut : uniquement affiché si la commande précédente a échoué (comme le vrai agnoster).
_agnoster_status_segment() {
    _PROMPT_SEG=""
    [ -n "$1" ] && [ "$1" != 0 ] && _agnoster_segment 196 255 "✘ ${1}"
    return 0
}

## Dispatcheur des segments "blocs" (thème agnoster). Nom de segment inconnu -> silence.
_agnoster_segment_render() {
    _PROMPT_SEG=""
    case "$1" in
        time)     _agnoster_segment 244 255 "\D{%H:%M:%S}" ;;
        user)     _agnoster_context_segment ;;
        dir)      _agnoster_dir_segment ;;
        git)      _agnoster_git_segment ;;
        pkg)      _prompt_read_pkg; [ -n "$_pkg_version" ] && _agnoster_segment 108 0 "v${_pkg_version}" ;;
        node)     _prompt_read_node; [ -n "$_PV_NODE" ] && _agnoster_segment 70 255 '⬡ ${_PV_NODE}' ;;
        duration) [ -n "$_duration_text" ] && _agnoster_segment 244 255 "took ${_duration_text}" ;;
        exitcode) _agnoster_status_segment "$2" ;;
        docker)   _docker_refresh_cache; [ -n "$_PV_DOCKER" ] && _agnoster_segment 110 0 '🐳 ${_PV_DOCKER}' ;;
        battery)  _prompt_read_battery; [ -n "$_battery_text" ] && _agnoster_segment "$_battery_color" 255 "$_battery_text" ;;
    esac
    return 0
}

_build_ps1_agnoster() {
    local segs="${CHEZMOI_PROMPT_SEGMENTS:-user dir git exitcode}"
    local body="" seg
    for seg in $segs; do
        _agnoster_segment_render "$seg" "$1"
        body="${body}${_PROMPT_SEG}"
    done
    PS1="${body} "
}
## chezmoi:theme-end agnoster

## chezmoi:theme-begin default
## Reproduit tel quel le PS1 par défaut de bash (celui du squelette Debian /etc/skel/.bashrc, le
## plus répandu) : mêmes échappements (\u \h \w \$), mêmes couleurs ANSI brutes (01;32 vert vif,
## 01;34 bleu vif -- pas la palette 256 adoucie du reste du fichier), même prise en charge de
## $debian_chroot. Pas de dispatch par segment ici : le vrai bash n'en a pas, donc prompt.segments
## ne s'applique pas à ce thème (contrairement aux trois autres).
_build_ps1_default() {
    # shellcheck disable=SC2154  # posée par /etc/bash.bashrc sur Debian/Ubuntu
    PS1='${debian_chroot:+($debian_chroot)}\[\033[01;32m\]\u@\h\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\]\$ '
}
## chezmoi:theme-end default

## --- Notice de version dans le premier prompt ---
## chezmoi.sh pose _CHEZMOI_PROMPT_NOTICE au chargement plutôt que d'imprimer une bannière ; on la
## colle en bout de ligne d'infos (prompt multi-ligne) ou sur sa propre ligne juste au-dessus
## (thèmes mono-ligne : default, minimal), puis on la vide -- un seul prompt la porte.
## Les thèmes multi-ligne de ce fichier écrivent le saut de ligne en échappement bash ("\n", deux
## caractères interprétés par bash au rendu du prompt), pas en newline littéral -- les deux formes
## sont gérées, la notice allant toujours en fin de l'avant-dernière ligne (la ligne d'infos).
_chezmoi_prompt_inject_notice() {
    [ -n "$_CHEZMOI_PROMPT_NOTICE" ] || return 0
    case "$PS1" in
        *'\n'*)  PS1="${PS1%'\n'*} ${_CHEZMOI_PROMPT_NOTICE}\n${PS1##*'\n'}" ;;
        *$'\n'*) PS1="${PS1%$'\n'*} ${_CHEZMOI_PROMPT_NOTICE}"$'\n'"${PS1##*$'\n'}" ;;
        *)        PS1="${_CHEZMOI_PROMPT_NOTICE}\n$PS1" ;;
    esac
    _CHEZMOI_PROMPT_NOTICE=""
}

_build_ps1() {
    local ec=$?
    _prompt_read_duration
    case "$CHEZMOI_PROMPT_THEME" in
        minimal)   _build_ps1_minimal "$ec" ;;
        agnoster)  _build_ps1_agnoster "$ec" ;;
        floriaaan) _build_ps1_floriaaan "$ec" ;;
        *)         _build_ps1_default ;;
    esac
    _chezmoi_prompt_inject_notice
    _PROMPT_PS1="$PS1"
}

## Dernière accroche avant la main à l'utilisateur. Sur un serveur, le ~/.bashrc du compte peut
## recomposer PS1 dans PROMPT_COMMAND, après nous : on remet le nôtre.
_prompt_ready() {
    [ -n "$CHEZMOI_REMOTE" ] && PS1="$_PROMPT_PS1"
    [ "$_CMD_TIMER_PS0" = 1 ] && return 0
    ## Doit rester la dernière instruction : la suivante, même "return", déclencherait le trap.
    trap '_cmd_timer_start=$SECONDS; trap - DEBUG' DEBUG
}

## Idempotent : pas de doublon si chezmoi.sh est re-sourcé (ex: `chezmoi update`). Un ";" ou des
## espaces laissés en fin de PROMPT_COMMAND donneraient ";;", une erreur de syntaxe à chaque prompt.
{ PROMPT_COMMAND="${PROMPT_COMMAND%"${PROMPT_COMMAND##*[!;[:space:]]}"}"; } 2>/dev/null
case ";${PROMPT_COMMAND};" in
    *";_build_ps1;"*) ;;
    *) { PROMPT_COMMAND="_build_ps1${PROMPT_COMMAND:+;}${PROMPT_COMMAND}"; } 2>/dev/null ;;
esac
## _prompt_ready en toute fin ; bash >= 5.1 accepte un tableau, dont il doit alors être le dernier.
case ";${PROMPT_COMMAND[*]};" in
    *_prompt_ready*) ;;
    *_build_ps1*)
        if [ "${#PROMPT_COMMAND[@]}" -gt 1 ]; then
            PROMPT_COMMAND+=(_prompt_ready)
        else
            # shellcheck disable=SC2178,SC2128  # ici une simple chaîne
            PROMPT_COMMAND="${PROMPT_COMMAND};_prompt_ready"
        fi
        ;;
    *)  ## PROMPT_COMMAND en lecture seule (serveur audité) : rien ne pourra être recalculé à chaque
        ## prompt, donc un prompt fixe, dont bash remplit lui-même le contenu.
        PS1='\[\033[38;5;110m\][\u@\h]\[\033[0m\] \[\033[38;5;73m\]\w\[\033[0m\]\n\[\033[38;5;108m\]❯\[\033[0m\] '
        ;;
esac
## "chezmoi update" depuis une version <= 1.11.0 : l'ancien chronomètre reste accroché à la session
## (bash restaure le trap DEBUG à la fin d'un "source" ou d'une fonction) ; on le rend inerte.
declare -F _cmd_timer_trap >/dev/null && _cmd_timer_trap() { :; }
