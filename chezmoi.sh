#!/usr/bin/env bash
## --- chezmoi: barrel file ---

CHEZMOI_REPO="floriaaan/chezmoi"

# Détection du chemin du script, compatible bash ET zsh
_chezmoi_self="${BASH_SOURCE[0]:-$0}"
case "$_chezmoi_self" in */*) ;; *) _chezmoi_self="./$_chezmoi_self" ;; esac
## Ni hook chpwd, ni fonction ou alias "cd", ni CDPATH : ce qu'ils affichent finirait dans CHEZMOI_DIR.
if [ -n "$ZSH_VERSION" ]; then
    CHEZMOI_DIR="$(CDPATH='' builtin cd -q "${_chezmoi_self%/*}/" && builtin pwd)"
else
    CHEZMOI_DIR="$(CDPATH='' builtin cd "${_chezmoi_self%/*}/" >/dev/null && builtin pwd)"
fi
unset _chezmoi_self

# Le fichier VERSION est l'unique source de vérité (pas de numéro dupliqué en dur ici)
## Première ligne du fichier $1 dans _FIRST_LINE (vide si illisible), sans lancer de processus.
_chezmoi_read_line() {
    _FIRST_LINE=""
    [ -r "$1" ] && IFS= read -r _FIRST_LINE < "$1"
    return 0
}
_chezmoi_read_line "$CHEZMOI_DIR/VERSION"
CHEZMOI_VERSION="$_FIRST_LINE"

## Vrai si $1 est un numéro de version : chiffres et points, sur une seule ligne. À appliquer à toute
## version lue dans un fichier ou reçue du réseau : elle finit dans le prompt, que le shell ré-évalue.
_chezmoi_is_version() {
    case "$1" in
        ""|*[!0-9.]*|.*|*.|*..*) return 1 ;;
    esac
}
_chezmoi_is_version "$CHEZMOI_VERSION" || CHEZMOI_VERSION="0.0.0"

CHEZMOI_CACHE="$HOME/.cache/chezmoi_last_check"

# Couleurs
_CHEZMOI_OK='\033[38;5;108m'
_CHEZMOI_WARN='\033[38;5;179m'
_CHEZMOI_ERR='\033[38;5;196m'
_CHEZMOI_INFO='\033[38;5;110m'
_CHEZMOI_RESET='\033[0m'

## --- Activation de la compat "complete" bash sous zsh (pour l'autocomplétion de z) ---
if [ -n "$ZSH_VERSION" ]; then
    ## Déjà fait par le ~/.zshrc ou un framework (oh-my-zsh...) : ne pas payer compinit deux fois, sauf
    ## si des complétions ont été ajoutées à fpath depuis (nombre de fichiers noté par compinit en
    ## tête de son cache).
    _chezmoi_compinit_done() {
        emulate -L zsh -o extended_glob
        # shellcheck disable=SC2154  # _comp_dumpfile : posée par compinit
        typeset -f compdef >/dev/null && [ -r "$_comp_dumpfile" ] || return 1
        local entete
        local -a fichiers
        IFS= read -r entete < "$_comp_dumpfile"
        # shellcheck disable=SC2206,SC2296  # syntaxe zsh, même motif que compinit
        eval 'fichiers=( ${^~fpath:/.}/^([^_]*|*~|*.zwc)(N) )'
        [[ "$entete" == "#files: ${#fichiers}"[[:space:]]* ]]
    }
    _chezmoi_compinit_done || { autoload -Uz compinit && compinit -u; }
    unset -f _chezmoi_compinit_done
    autoload -Uz bashcompinit && bashcompinit
fi

## --- Source des modules communs (bash + zsh) ---
## config en premier : ssh.sh (modules embarqués), prompt.sh/.zsh (thème) et le reste du barrel
## (modules.disabled, cf. ci-dessous) lisent les valeurs qu'il pose. history ensuite : certaines
## options d'historique doivent être posées tôt. completion/colors restent en toute fin, juste
## avant le prompt (comportement inchangé depuis 1.3.0). "config" n'est jamais désactivable (c'est
## lui qui porte la liste des modules désactivés -- cf. _chezmoi_modules_cmd) : le filtre ci-dessous
## ne s'applique qu'à partir du 2e module de la liste, une fois CHEZMOI_MODULES_DISABLED déjà posée.
## Liste en mots littéraux (pas une variable "for x in $VAR") à dessein : zsh natif (sans
## "emulate -L bash") ne découpe PAS un scalaire non guillemeté sur les espaces (contrairement à
## bash, où c'est le comportement par défaut) -- une boucle sur une variable multi-mots itérerait
## ici sur un seul "mot" (toute la chaîne). _CHEZMOI_MODULES_LIST est construite ci-dessous par
## simple concaténation de chaîne (sûr, aucun découpage requis) pour l'affichage/les recherches
## par motif ("chezmoi modules", "chezmoi doctor", complétion...), jamais pour boucler dessus.
_CHEZMOI_MODULES_LIST=""
for _f in config history z git-aliases gtag ports extract ssh docker net completion colors; do
    _CHEZMOI_MODULES_LIST="${_CHEZMOI_MODULES_LIST:+$_CHEZMOI_MODULES_LIST }$_f"
    case " ${CHEZMOI_MODULES_DISABLED:-} " in
        *" $_f "*) continue ;;
    esac
    [ -f "$CHEZMOI_DIR/$_f.sh" ] && source "$CHEZMOI_DIR/$_f.sh"
done
unset _f

## --- Prompt : fichier différent selon le shell ---
if [ -n "$ZSH_VERSION" ]; then
    [ -f "$CHEZMOI_DIR/prompt.zsh" ] && source "$CHEZMOI_DIR/prompt.zsh"
else
    [ -f "$CHEZMOI_DIR/prompt.sh" ] && source "$CHEZMOI_DIR/prompt.sh"
fi

## --- Plugins zsh externes (syntax-highlighting/autosuggestions) : doit être sourcé en dernier ---
[ -n "$ZSH_VERSION" ] && declare -f _chezmoi_load_zsh_syntax_plugins >/dev/null 2>&1 && _chezmoi_load_zsh_syntax_plugins

## --- Commande chezmoi ---
chezmoi() {
    case "$1" in
        update)
            if [ -n "$CHEZMOI_REMOTE" ]; then
                printf "%b\n" "${_CHEZMOI_ERR}chezmoi: session distante (CHEZMOI_REMOTE), pas de dépôt git à jour ici${_CHEZMOI_RESET}" >&2
                return 1
            fi
            if [ ! -d "$CHEZMOI_DIR/.git" ]; then
                printf "%b\n" "${_CHEZMOI_WARN}chezmoi: '$CHEZMOI_DIR' n'est pas un dépôt git, impossible de mettre à jour${_CHEZMOI_RESET}" >&2
                return 1
            fi
            printf "%b\n" "${_CHEZMOI_INFO}chezmoi: mise à jour en cours...${_CHEZMOI_RESET}"
            local before after
            before=$(git -C "$CHEZMOI_DIR" rev-parse HEAD 2>/dev/null)
            if ! git -C "$CHEZMOI_DIR" pull --ff-only origin main; then
                printf "%b\n" "${_CHEZMOI_WARN}chezmoi: échec du pull (conflits locaux ?)${_CHEZMOI_RESET}" >&2
                return 1
            fi
            after=$(git -C "$CHEZMOI_DIR" rev-parse HEAD 2>/dev/null)
            if [ "$before" = "$after" ]; then
                printf "%b\n" "${_CHEZMOI_OK}chezmoi: déjà à jour${_CHEZMOI_RESET}"
                return 0
            fi
            date +%s >| "$CHEZMOI_CACHE"
            printf "%b\n" "${_CHEZMOI_OK}chezmoi: mis à jour, rechargement...${_CHEZMOI_RESET}"
            source "$CHEZMOI_DIR/chezmoi.sh"
            ;;
        reload)
            printf "%b\n" "${_CHEZMOI_INFO}chezmoi: rechargement...${_CHEZMOI_RESET}"
            source "$CHEZMOI_DIR/chezmoi.sh"
            ;;
        version|-v|--version)
            printf "%b\n" "${_CHEZMOI_OK}chezmoi${_CHEZMOI_RESET} ${_CHEZMOI_INFO}v${CHEZMOI_VERSION}${_CHEZMOI_RESET}"
            ;;
        doctor)
            _chezmoi_doctor
            ;;
        config)
            shift
            _chezmoi_config_cmd "$@"
            ;;
        modules)
            shift
            _chezmoi_modules_cmd "$@"
            ;;
        themes)
            shift
            _chezmoi_themes_cmd "$@"
            ;;
        prompt)
            shift
            _chezmoi_prompt_cmd "$@"
            ;;
        bench)
            _chezmoi_bench
            ;;
        ""|help|-h|--help)
            cat <<EOF
chezmoi - gestion de la config shell perso

Usage:
  chezmoi update     met à jour les fichiers depuis origin/main et recharge
  chezmoi reload     resource les fichiers depuis le disque, sans git pull (relit une modif locale)
  chezmoi version    affiche la version installée
  chezmoi doctor     vérifie les dépendances et l'état des modules
  chezmoi config     préférences persistantes (thème du prompt, modules ssh) ; 'chezmoi config help' pour le détail
  chezmoi modules    active/désactive des modules du barrel ; 'chezmoi modules help' pour le détail
  chezmoi themes     raccourci pour prompt.theme (liste/bascule le thème) ; 'chezmoi themes help' pour le détail
  chezmoi prompt     raccourci pour prompt.segments (liste/définit les segments) ; 'chezmoi prompt help' pour le détail
  chezmoi bench      mesure le temps de chargement de chaque module du barrel
  chezmoi help       affiche cette aide
EOF
            ;;
        *)
            printf "%b\n" "${_CHEZMOI_WARN}chezmoi: commande inconnue '$1' (essaie 'chezmoi help')${_CHEZMOI_RESET}" >&2
            return 1
            ;;
    esac
}

## --- chezmoi doctor : checklist colorée des dépendances/modules ---
_chezmoi_doctor_check() {
    local desc="$1" ok="$2" optional="${3:-0}"
    if [ "$ok" -eq 1 ]; then
        printf "%b\n" "  ${_CHEZMOI_OK}✔${_CHEZMOI_RESET} ${desc}"
    elif [ "$optional" -eq 1 ]; then
        printf "%b\n" "  ${_CHEZMOI_WARN}○${_CHEZMOI_RESET} ${desc} (optionnel, absent)"
    else
        printf "%b\n" "  ${_CHEZMOI_ERR}✘${_CHEZMOI_RESET} ${desc}"
    fi
}

_chezmoi_doctor() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    printf "%b\n" "${_CHEZMOI_INFO}chezmoi doctor${_CHEZMOI_RESET}"
    local ok

    command -v git >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "git présent" "$ok"

    command -v curl >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "curl présent (vérification de version)" "$ok"

    { command -v ss >/dev/null 2>&1 || command -v netstat >/dev/null 2>&1; } && ok=1 || ok=0
    _chezmoi_doctor_check "ss ou netstat présent (ports)" "$ok"

    command -v tar >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "tar présent (extract)" "$ok"

    command -v unzip >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "unzip présent (extract)" "$ok"

    command -v 7z >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "7z présent (.7z)" "$ok" 1

    command -v unrar >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "unrar présent (.rar)" "$ok" 1

    declare -f ports >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "module ports chargé" "$ok"

    declare -f extract >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "module extract chargé" "$ok"

    declare -f ssh >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "module ssh chargé" "$ok"

    declare -f _chezmoi_config_cmd >/dev/null 2>&1 && ok=1 || ok=0
    _chezmoi_doctor_check "module config chargé" "$ok"

    if [ -n "$CHEZMOI_REMOTE" ]; then
        printf "%b\n" "  ${_CHEZMOI_INFO}ℹ${_CHEZMOI_RESET} CHEZMOI_REMOTE actif — session distante (injectée via ssh)"
    fi
    if [ -n "$CHEZMOI_MODULES_DISABLED" ]; then
        printf "%b\n" "  ${_CHEZMOI_WARN}○${_CHEZMOI_RESET} modules désactivés: ${CHEZMOI_MODULES_DISABLED}"
    fi
}

## --- chezmoi modules : active/désactive des modules du barrel sans éditer chezmoi.sh (façon
## "apt"/"brew"), via la clé de config modules.disabled (cf. config.sh) ---
## Même liste littérale que la boucle du barrel plus haut (pas "for m in $_CHEZMOI_MODULES_LIST" :
## même piège de découpage sous zsh natif, cf. commentaire sur la boucle du barrel).
_chezmoi_modules_list() {
    printf "%b\n" "${_CHEZMOI_INFO}chezmoi modules${_CHEZMOI_RESET}"
    local m
    for m in config history z git-aliases gtag ports extract ssh docker net completion colors; do
        case " ${CHEZMOI_MODULES_DISABLED:-} " in
            *" $m "*) printf "%b\n" "  ${_CHEZMOI_WARN}○${_CHEZMOI_RESET} ${m} (désactivé)" ;;
            *)        printf "%b\n" "  ${_CHEZMOI_OK}✔${_CHEZMOI_RESET} ${m}" ;;
        esac
    done
}

## Recherche par motif (pas une boucle) : sûr sous n'importe quel mode shell, aucun découpage requis.
_chezmoi_modules_is_known() {
    case " ${_CHEZMOI_MODULES_LIST} " in
        *" $1 "*) return 0 ;;
        *)        return 1 ;;
    esac
}

## Persiste la nouvelle liste (via config.sh si chargé) et la répercute tout de suite sur
## CHEZMOI_MODULES_DISABLED, comme les autres clés de "chezmoi config set". Liste vide -> "unset"
## plutôt que "set ... ''" : _chezmoi_config_set traite une valeur vide comme "pas de valeur"
## (liste les choix au lieu d'écrire, cf. config.sh), donc "set modules.disabled ''" n'écrirait rien.
## "emulate -L bash" ici : $1 est une liste dynamique (contenu de CHEZMOI_MODULES_DISABLED + un
## nom ajouté/retiré), son découpage par le "printf ... $1" a besoin du comportement bash (même
## convention que _ssh_prompt_segments_sanitize dans ssh.sh pour une liste dynamique similaire) --
## sans risque ici, cette fonction ne source aucun fichier de module.
_chezmoi_modules_persist_disabled() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local list
    list=$(printf '%s\n' $1 | sort -u | tr '\n' ' ')
    list="${list% }"
    if [ -z "$list" ]; then
        if declare -f _chezmoi_config_unset >/dev/null 2>&1; then
            _chezmoi_config_unset modules.disabled >/dev/null
        else
            CHEZMOI_MODULES_DISABLED=""
        fi
        return
    fi
    if declare -f _chezmoi_config_set >/dev/null 2>&1; then
        _chezmoi_config_set modules.disabled "$list" >/dev/null
    else
        CHEZMOI_MODULES_DISABLED="$list"
    fi
}

## "emulate -L bash" : la branche "enable" reconstruit la liste en bouclant sur
## CHEZMOI_MODULES_DISABLED (liste dynamique) -- même raison que _chezmoi_modules_persist_disabled.
_chezmoi_modules_cmd() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    case "$1" in
        ""|list)
            _chezmoi_modules_list
            ;;
        disable)
            local name="$2"
            if [ -z "$name" ]; then
                printf "%b\n" "${_CHEZMOI_ERR}chezmoi modules: usage: chezmoi modules disable <module>${_CHEZMOI_RESET}" >&2
                return 1
            fi
            if [ "$name" = "config" ]; then
                printf "%b\n" "${_CHEZMOI_ERR}chezmoi modules: 'config' ne peut pas être désactivé (porte modules.disabled lui-même)${_CHEZMOI_RESET}" >&2
                return 1
            fi
            if ! _chezmoi_modules_is_known "$name"; then
                printf "%b\n" "${_CHEZMOI_ERR}chezmoi modules: module inconnu '${name}' (modules: ${_CHEZMOI_MODULES_LIST})${_CHEZMOI_RESET}" >&2
                return 1
            fi
            case " ${CHEZMOI_MODULES_DISABLED:-} " in
                *" $name "*) ;;
                *) _chezmoi_modules_persist_disabled "${CHEZMOI_MODULES_DISABLED:-} $name" ;;
            esac
            printf "%b\n" "${_CHEZMOI_OK}chezmoi modules: '${name}' désactivé (effectif au prochain 'chezmoi reload' ou nouveau shell)${_CHEZMOI_RESET}"
            ;;
        enable)
            local name="$2" kept="" m
            if [ -z "$name" ]; then
                printf "%b\n" "${_CHEZMOI_ERR}chezmoi modules: usage: chezmoi modules enable <module>${_CHEZMOI_RESET}" >&2
                return 1
            fi
            for m in ${CHEZMOI_MODULES_DISABLED:-}; do
                [ "$m" = "$name" ] || kept="${kept:+$kept }$m"
            done
            _chezmoi_modules_persist_disabled "$kept"
            printf "%b\n" "${_CHEZMOI_OK}chezmoi modules: '${name}' réactivé (effectif au prochain 'chezmoi reload' ou nouveau shell)${_CHEZMOI_RESET}"
            ;;
        help|-h|--help)
            cat <<EOF
chezmoi modules - active/désactive des modules du barrel sans éditer chezmoi.sh

Usage:
  chezmoi modules                    liste les modules et leur état (alias: chezmoi modules list)
  chezmoi modules disable <module>   désactive un module (persisté, effectif au prochain reload/shell)
  chezmoi modules enable <module>    réactive un module

Modules: ${_CHEZMOI_MODULES_LIST}
'config' ne peut pas être désactivé (porte la liste des modules désactivés).

Équivalent : chezmoi config set modules.disabled "<liste des modules désactivés>"
             chezmoi config get modules.disabled
EOF
            ;;
        *)
            printf "%b\n" "${_CHEZMOI_ERR}chezmoi modules: sous-commande inconnue '${1}' (essaie 'chezmoi modules help')${_CHEZMOI_RESET}" >&2
            return 1
            ;;
    esac
}

## --- chezmoi themes : raccourci pour la clé de config prompt.theme (liste/aperçu/bascule) ---
## Délègue entièrement à config.sh (_chezmoi_config_set/_chezmoi_config_unset) : même
## comportement, mêmes garde-fous (thème inconnu -> liste les choix), juste un point d'entrée plus
## court. "chezmoi config set prompt.theme ..." reste équivalent et continue de fonctionner.
_chezmoi_themes_cmd() {
    if ! declare -f _chezmoi_config_set >/dev/null 2>&1; then
        printf "%b\n" "${_CHEZMOI_ERR}chezmoi themes: module config non chargé${_CHEZMOI_RESET}" >&2
        return 1
    fi
    case "$1" in
        ""|list)
            _chezmoi_config_set prompt.theme
            ;;
        unset)
            _chezmoi_config_unset prompt.theme
            ;;
        help|-h|--help)
            cat <<EOF
chezmoi themes - raccourci pour la clé de config prompt.theme

Usage:
  chezmoi themes             liste les thèmes disponibles avec aperçu (thème actif marqué)
  chezmoi themes <thème>     bascule sur ce thème (persisté + appliqué immédiatement)
  chezmoi themes unset       revient au thème par défaut

Équivalent : chezmoi config set prompt.theme [<thème>]
             chezmoi config unset prompt.theme
EOF
            ;;
        *)
            _chezmoi_config_set prompt.theme "$1"
            ;;
    esac
}

## --- chezmoi prompt : raccourci pour la clé de config prompt.segments (liste/définit) ---
## Même principe que "chezmoi themes" ci-dessus, pour prompt.segments. Les arguments sont joints
## par un espace ("$*") plutôt qu'exiger un seul argument pré-guillemeté : "chezmoi prompt time
## dir git" fonctionne aussi bien que "chezmoi prompt \"time dir git\"".
_chezmoi_prompt_cmd() {
    if ! declare -f _chezmoi_config_set >/dev/null 2>&1; then
        printf "%b\n" "${_CHEZMOI_ERR}chezmoi prompt: module config non chargé${_CHEZMOI_RESET}" >&2
        return 1
    fi
    case "$1" in
        ""|list)
            _chezmoi_config_set prompt.segments
            ;;
        unset)
            _chezmoi_config_unset prompt.segments
            ;;
        help|-h|--help)
            cat <<EOF
chezmoi prompt - raccourci pour la clé de config prompt.segments

Usage:
  chezmoi prompt                          liste le catalogue de segments et la valeur actuelle
  chezmoi prompt <segment> [segment...]   définit la liste de segments affichés (persisté + appliqué)
  chezmoi prompt unset                    revient à la liste par défaut du thème actif

Équivalent : chezmoi config set prompt.segments "<liste>"
             chezmoi config unset prompt.segments
EOF
            ;;
        *)
            _chezmoi_config_set prompt.segments "$*"
            ;;
    esac
}

## --- chezmoi bench : temps de chargement (source) de chaque module du barrel, dans l'ordre réel
## de chargement -- utile pour repérer un module devenu lent (ex: un hookup de complétion qui
## fork/exec un binaire). Tourne dans un sous-shell dédié : ne pollue jamais la session courante,
## et reflète le comportement réel (modules déjà désactivés via "chezmoi modules" restent sautés).
_chezmoi_bench_now() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    ## EPOCHREALTIME est formatée selon LC_NUMERIC (ex: "1700000000,123456" en locale fr_FR) :
    ## la virgule casserait l'arithmétique awk faite dessus par l'appelant (awk n'y verrait que
    ## la partie entière). Normalisée en notation décimale à point ici, une bonne fois.
    if [ -n "$EPOCHREALTIME" ]; then
        printf '%s' "${EPOCHREALTIME//,/.}"
        return
    fi
    if [ -n "$ZSH_VERSION" ]; then
        zmodload zsh/datetime 2>/dev/null
        if [ -n "$EPOCHREALTIME" ]; then
            printf '%s' "${EPOCHREALTIME//,/.}"
            return
        fi
    fi
    ## Repli (bash < 5.0 sans EPOCHREALTIME, ou zsh/datetime indisponible) : nanosecondes GNU date
    ## si dispo, sinon la seconde entière (précision dégradée mais jamais de plantage). LC_NUMERIC=C
    ## pour le même motif que ci-dessus : awk formate "%.9f" selon la locale sans ça.
    local ns
    ns=$(date +%s%N 2>/dev/null)
    case "$ns" in
        *[!0-9]*|"") date +%s ;;
        *)           LC_NUMERIC=C awk -v n="$ns" 'BEGIN{printf "%.9f", n/1000000000}' ;;
    esac
}

## Pas d'"emulate -L bash" ici (contrairement à la plupart des fonctions de ce fichier) : le
## sous-shell ci-dessous "source" les vrais modules du barrel, exactement comme le fait le vrai
## barrel (sans émulation) -- il hérite donc du mode ambiant de l'appelant, ni plus ni moins,
## comme "chezmoi reload"/"chezmoi update" (qui font le même "source" du barrel complet). La liste
## ci-dessous est en mots littéraux, pas "for mod in $_CHEZMOI_MODULES_LIST" (même piège de
## découpage que la boucle du barrel, cf. son commentaire plus haut).
_chezmoi_bench() {
    printf "%b\n" "${_CHEZMOI_INFO}chezmoi bench${_CHEZMOI_RESET} (ordre réel de chargement du barrel)"
    (
        CHEZMOI_NO_BANNER=1
        CHEZMOI_NO_UPDATE_CHECK=1
        local mod file start end ms total_ms=0
        for mod in config history z git-aliases gtag ports extract ssh docker net completion colors; do
            case " ${CHEZMOI_MODULES_DISABLED:-} " in
                *" $mod "*)
                    printf "%b\n" "  ${_CHEZMOI_WARN}○${_CHEZMOI_RESET} ${mod} (désactivé, sauté)"
                    continue
                    ;;
            esac
            file="$CHEZMOI_DIR/$mod.sh"
            [ -f "$file" ] || continue
            start=$(_chezmoi_bench_now)
            source "$file"
            end=$(_chezmoi_bench_now)
            ms=$(LC_NUMERIC=C awk -v a="$start" -v b="$end" 'BEGIN{printf "%.1f", (b-a)*1000}')
            total_ms=$(LC_NUMERIC=C awk -v a="$total_ms" -v b="$ms" 'BEGIN{printf "%.1f", a+b}')
            printf "  %-14s %8s ms\n" "$mod" "$ms"
        done
        printf "%b\n" "${_CHEZMOI_OK}total: ${total_ms} ms${_CHEZMOI_RESET}"
    )
}

## --- Vérification de version (async, non bloquant) ---
## Le premier shell de la journée (throttle 24h, CHEZMOI_CACHE) lance en arrière-plan un curl vers
## le VERSION de origin/main et range le résultat dans CHEZMOI_REMOTE_VERSION_FILE. Rien n'est
## imprimé par la tâche de fond (un message asynchrone tombait n'importe où, en plein prompt ou
## commande) : c'est le prompt qui lit ce fichier, cf. "Notice de mise à jour" plus bas. Le
## résultat d'un fetch est donc visible dès le shell suivant (le curl n'a pas fini avant le
## premier prompt du shell qui l'a lancé) ; un fetch qui échoue (hors-ligne) laisse l'ancien fichier.
CHEZMOI_REMOTE_VERSION_FILE="${CHEZMOI_REMOTE_VERSION_FILE:-$HOME/.cache/chezmoi_remote_version}"

## $1 strictement plus récent que $2 ? (comparaison numérique champ par champ : 1.10.0 > 1.9.2,
## ce que ni "!=" ni un tri lexicographique ne donnent)
_chezmoi_version_newer() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        n = split(a, x, "."); m = split(b, y, "."); if (m > n) n = m
        for (i = 1; i <= n; i++) {
            if (x[i] + 0 > y[i] + 0) exit 0
            if (x[i] + 0 < y[i] + 0) exit 1
        }
        exit 1
    }'
}

_chezmoi_check_update() {
    [ -d "${CHEZMOI_CACHE%/*}" ] || mkdir -p "${CHEZMOI_CACHE%/*}"
    local now="" last_check
    if [ -n "$ZSH_VERSION" ]; then
        zmodload zsh/datetime 2>/dev/null
        now="$EPOCHSECONDS"
    else
        printf -v now '%(%s)T' -1 2>/dev/null   # bash >= 4.2 ; sinon "date" ci-dessous
    fi
    case "$now" in ""|*[!0-9]*) now=$(date +%s) ;; esac
    _chezmoi_read_line "$CHEZMOI_CACHE"
    last_check="$_FIRST_LINE"
    case "$last_check" in ""|*[!0-9]*) last_check=0 ;; esac
    [ $((now - last_check)) -lt 86400 ] && return
    (
        local remote_version
        remote_version=$(curl -fsSL --max-time 2 \
            "https://raw.githubusercontent.com/${CHEZMOI_REPO}/main/VERSION" 2>/dev/null)
        ## Un vrai numéro de version uniquement (pas une page d'erreur/portail captif).
        if _chezmoi_is_version "$remote_version"; then
            printf '%s\n' "$remote_version" >| "$CHEZMOI_REMOTE_VERSION_FILE"
            echo "$now" >| "$CHEZMOI_CACHE"
        fi
    ) >/dev/null 2>&1 & disown 2>/dev/null
}
[ -z "$CHEZMOI_NO_UPDATE_CHECK" ] && [ -z "$CHEZMOI_REMOTE" ] && _chezmoi_check_update

## --- Bannière de chargement ---
## Rien n'est imprimé pendant le chargement : la version est injectée dans le PREMIER prompt de la
## session, en bout de ligne d'infos (cf. _chezmoi_prompt_inject_notice dans prompt.sh/prompt.zsh,
## qui consomme puis vide _CHEZMOI_PROMPT_NOTICE -- les prompts suivants sont inchangés). Aucune
## ligne volée au scrollback, et plus rien dans les shells non interactifs (scripts, `ssh <cmd>`),
## où la bannière polluait la sortie. CHEZMOI_NO_BANNER=1 supprime la notice.
## Échappements dépendants du shell : \[...\] (largeur nulle) sous bash, %F{}/%f sous zsh.
_CHEZMOI_PROMPT_NOTICE=""
if [ -z "$CHEZMOI_NO_BANNER" ]; then
    if [ -n "$ZSH_VERSION" ]; then
        _CHEZMOI_PROMPT_NOTICE="%F{108}chezmoi%f %F{110}v${CHEZMOI_VERSION}%f"
        [ -n "$CHEZMOI_REMOTE" ] && _CHEZMOI_PROMPT_NOTICE="${_CHEZMOI_PROMPT_NOTICE} %F{179}remote%f"
    else
        _CHEZMOI_PROMPT_NOTICE="\[\033[38;5;108m\]chezmoi\[\033[0m\] \[\033[38;5;110m\]v${CHEZMOI_VERSION}\[\033[0m\]"
        [ -n "$CHEZMOI_REMOTE" ] && _CHEZMOI_PROMPT_NOTICE="${_CHEZMOI_PROMPT_NOTICE} \[\033[38;5;179m\]remote\[\033[0m\]"
    fi
fi

## --- Notice de mise à jour ---
## Ajoutée à la notice du premier prompt (même mécanisme que la version, cf. plus haut) quand le
## dernier fetch a vu une version strictement plus récente que la locale. Lue depuis le fichier à
## chaque démarrage de shell : après "chezmoi update" (qui re-source le barrel), la version locale
## rattrape la distante et la notice disparaît toute seule. Pas de fetch en session distante.
if [ -z "$CHEZMOI_NO_UPDATE_CHECK" ] && [ -z "$CHEZMOI_REMOTE" ]; then
    _chezmoi_read_line "$CHEZMOI_REMOTE_VERSION_FILE"
    _chezmoi_remote_version="$_FIRST_LINE"
    if [ "$_chezmoi_remote_version" != "$CHEZMOI_VERSION" ] && _chezmoi_is_version "$_chezmoi_remote_version" && _chezmoi_version_newer "$_chezmoi_remote_version" "$CHEZMOI_VERSION"; then
        if [ -n "$ZSH_VERSION" ]; then
            _CHEZMOI_PROMPT_NOTICE="${_CHEZMOI_PROMPT_NOTICE:+$_CHEZMOI_PROMPT_NOTICE }%F{179}⬆ v${_chezmoi_remote_version} dispo (chezmoi update)%f"
        else
            _CHEZMOI_PROMPT_NOTICE="${_CHEZMOI_PROMPT_NOTICE:+$_CHEZMOI_PROMPT_NOTICE }\[\033[38;5;179m\]⬆ v${_chezmoi_remote_version} dispo (chezmoi update)\[\033[0m\]"
        fi
    fi
    unset _chezmoi_remote_version
fi
