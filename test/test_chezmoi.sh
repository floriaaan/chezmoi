## --- Tests: chezmoi.sh (barrel) ---
## CHEZMOI_NO_BANNER / CHEZMOI_NO_UPDATE_CHECK / CHEZMOI_NO_ZSH_PLUGINS déjà exportés par run.sh

_test_repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
## XDG_CONFIG_HOME détourné le temps de sourcer le barrel : config.sh calcule
## CHEZMOI_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/chezmoi" sans condition (pas de garde
## "${VAR:-...}" réutilisant une valeur déjà posée), donc sans ce détournement il lirait le vrai
## ~/.config/chezmoi/config de la machine et répercuterait son contenu (prompt.theme,
## prompt.segments...) dans des variables globales -- posées ici hors de tout sous-shell, elles
## survivraient pour le reste du process de test et fausseraient tous les tests de prompt.sh/.zsh
## sourcés après ce fichier (pollution suivant l'ordre de découverte de compgen -A function, qui
## n'est pas garanti être l'ordre alphabétique des fichiers test_*.sh).
_test_chezmoi_orig_xdg_config_home="$XDG_CONFIG_HOME"
XDG_CONFIG_HOME=$(mktemp -d)
export XDG_CONFIG_HOME
source "$_test_repo_dir/chezmoi.sh"
export XDG_CONFIG_HOME="$_test_chezmoi_orig_xdg_config_home"

test_chezmoi_version() {
    local out
    out=$(chezmoi version)
    assert_match "$CHEZMOI_VERSION" "$out" "chezmoi version affiche CHEZMOI_VERSION"
}

test_chezmoi_help() {
    local out
    out=$(chezmoi help)
    assert_match "Usage" "$out" "chezmoi help affiche l'usage"
}

test_chezmoi_unknown_command_fails() {
    assert_failure "chezmoi bogus échoue" -- chezmoi bogus
}

test_chezmoi_doctor_runs() {
    local out
    out=$(chezmoi doctor)
    assert_match "doctor" "$out" "chezmoi doctor affiche son titre"
    assert_match "ports" "$out" "chezmoi doctor vérifie le module ports"
    assert_match "extract" "$out" "chezmoi doctor vérifie le module extract"
}

test_chezmoi_doctor_shows_remote_when_active() {
    (
        export CHEZMOI_REMOTE=1
        local out
        out=$(chezmoi doctor)
        assert_match "CHEZMOI_REMOTE" "$out" "chezmoi doctor signale CHEZMOI_REMOTE actif"
    )
}

test_chezmoi_update_refused_when_remote() {
    (
        export CHEZMOI_REMOTE=1
        assert_failure "chezmoi update échoue en session distante" -- chezmoi update
    )
}

test_chezmoi_reload_resources_without_git() {
    (
        local out
        out=$(chezmoi reload)
        assert_match "rechargement" "$out" "chezmoi reload affiche un message de rechargement"
    )
}

test_chezmoi_reload_works_when_remote() {
    (
        export CHEZMOI_REMOTE=1
        assert_success "chezmoi reload fonctionne aussi en session distante (pas de dépôt git requis)" \
            -- chezmoi reload
    )
}

test_chezmoi_reload_listed_in_help() {
    local out
    out=$(chezmoi help)
    assert_match "reload" "$out" "chezmoi help mentionne reload"
}

## --- chezmoi modules ---

test_chezmoi_modules_list_shows_all_enabled_by_default() {
    (
        CHEZMOI_MODULES_DISABLED=""
        local out
        out=$(_chezmoi_modules_list)
        assert_match "docker" "$out" "chezmoi modules liste le module docker"
        assert_match "net" "$out" "chezmoi modules liste le module net"
        assert_not_match "désactivé" "$out" "aucun module désactivé par défaut"
    )
}

test_chezmoi_modules_disable_persists_and_shows_in_list() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        CHEZMOI_MODULES_DISABLED=""
        _chezmoi_modules_cmd disable docker >/dev/null
        assert_match "docker" "$CHEZMOI_MODULES_DISABLED" "chezmoi modules disable docker: répercuté sur CHEZMOI_MODULES_DISABLED"
        local out
        out=$(_chezmoi_modules_list)
        assert_match "docker \(désactivé\)" "$out" "chezmoi modules: docker marqué désactivé dans la liste"
    )
}

test_chezmoi_modules_enable_removes_from_disabled() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        CHEZMOI_MODULES_DISABLED=""
        _chezmoi_modules_cmd disable docker >/dev/null
        _chezmoi_modules_cmd enable docker >/dev/null
        assert_not_match "docker" "$CHEZMOI_MODULES_DISABLED" "chezmoi modules enable docker: retiré de CHEZMOI_MODULES_DISABLED"
    )
}

test_chezmoi_modules_disable_refuses_config() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        assert_failure "chezmoi modules disable config est refusé" -- _chezmoi_modules_cmd disable config
    )
}

test_chezmoi_modules_disable_refuses_unknown_module() {
    assert_failure "chezmoi modules disable <module inconnu> échoue" -- _chezmoi_modules_cmd disable bogus
}

test_chezmoi_modules_disable_without_name_fails() {
    assert_failure "chezmoi modules disable sans nom échoue" -- _chezmoi_modules_cmd disable
}

test_chezmoi_modules_unknown_subcommand_fails() {
    assert_failure "chezmoi modules <sous-commande inconnue> échoue" -- _chezmoi_modules_cmd bogus
}

test_chezmoi_modules_listed_in_help() {
    local out
    out=$(chezmoi help)
    assert_match "modules" "$out" "chezmoi help mentionne modules"
}

test_chezmoi_barrel_skips_disabled_module() {
    (
        ## Le module désactivé doit venir du fichier de config réel : CHEZMOI_MODULES_DISABLED
        ## posé ici serait de toute façon écrasé par _chezmoi_config_load_all (fin de config.sh,
        ## sourcé avant que la boucle du barrel n'atteigne "docker") lors du re-source ci-dessous.
        ## docker.sh est déjà sourcé au niveau global par test_docker.sh (comme tous les
        ## test_*.sh, chargés une fois par run.sh) : "dps" existe donc déjà comme alias hérité
        ## du process parent avant même ce sous-shell. On le retire explicitement ici (effet
        ## local au sous-shell, sans impact sur le reste de la suite) pour repartir d'un état
        ## propre et vérifier que le re-source du barrel ne le redéfinit pas.
        unalias dps 2>/dev/null
        local xdg
        xdg=$(mktemp -d)
        mkdir -p "$xdg/chezmoi"
        printf 'modules.disabled=docker\n' > "$xdg/chezmoi/config"
        export XDG_CONFIG_HOME="$xdg"
        source "$_test_repo_dir/chezmoi.sh"
        assert_failure "module docker désactivé -> son alias dps n'est pas défini" -- alias dps
    )
}

## --- chezmoi themes (raccourci pour prompt.theme) ---

test_chezmoi_themes_list_shows_all_choices() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        local out
        out=$(chezmoi themes)
        assert_match "default" "$out" "chezmoi themes liste 'default'"
        assert_match "minimal" "$out" "chezmoi themes liste 'minimal'"
        assert_match "agnoster" "$out" "chezmoi themes liste 'agnoster'"
        assert_match "floriaaan" "$out" "chezmoi themes liste 'floriaaan'"
    )
}

test_chezmoi_themes_set_persists_and_applies() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        chezmoi themes minimal >/dev/null
        assert_eq "minimal" "$(_chezmoi_config_get prompt.theme)" "chezmoi themes minimal: persisté dans le fichier de config"
        assert_eq "minimal" "$CHEZMOI_PROMPT_THEME" "chezmoi themes minimal: appliqué tout de suite (CHEZMOI_PROMPT_THEME)"
    )
}

test_chezmoi_themes_matches_config_set_equivalent() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        chezmoi themes agnoster >/dev/null
        local via_themes
        via_themes="$(_chezmoi_config_get prompt.theme)"
        chezmoi config set prompt.theme minimal >/dev/null
        local via_config
        via_config="$(_chezmoi_config_get prompt.theme)"
        assert_eq "agnoster" "$via_themes" "chezmoi themes <thème> écrit bien prompt.theme"
        assert_eq "minimal" "$via_config" "chezmoi config set prompt.theme reste un équivalent fonctionnel"
    )
}

test_chezmoi_themes_unset_resets_to_default() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        chezmoi themes minimal >/dev/null
        chezmoi themes unset >/dev/null
        assert_eq "default" "$(_chezmoi_config_get prompt.theme)" "chezmoi themes unset revient au défaut"
    )
}

test_chezmoi_themes_listed_in_help() {
    local out
    out=$(chezmoi help)
    assert_match "themes" "$out" "chezmoi help mentionne themes"
}

## --- chezmoi prompt (raccourci pour prompt.segments) ---

test_chezmoi_prompt_list_shows_segment_catalog() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        local out
        out=$(chezmoi prompt)
        assert_match "time" "$out" "chezmoi prompt liste le segment 'time'"
        assert_match "battery" "$out" "chezmoi prompt liste le segment 'battery'"
        assert_match "docker" "$out" "chezmoi prompt liste le segment 'docker'"
    )
}

test_chezmoi_prompt_set_joins_bare_args_with_space() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        chezmoi prompt time dir git >/dev/null
        assert_eq "time dir git" "$(_chezmoi_config_get prompt.segments)" \
            "chezmoi prompt time dir git (sans guillemets) persiste 'time dir git'"
        assert_eq "time dir git" "$CHEZMOI_PROMPT_SEGMENTS" "chezmoi prompt ... appliqué tout de suite"
    )
}

test_chezmoi_prompt_unset_resets_to_theme_default() {
    (
        CHEZMOI_CONFIG_DIR=$(mktemp -d)
        # shellcheck disable=SC2034  # lue par config.sh
        CHEZMOI_CONFIG_FILE="$CHEZMOI_CONFIG_DIR/config"
        chezmoi prompt dir >/dev/null
        chezmoi prompt unset >/dev/null
        assert_eq "" "$(_chezmoi_config_get prompt.segments)" "chezmoi prompt unset revient au défaut (vide, liste du thème)"
    )
}

test_chezmoi_prompt_listed_in_help() {
    local out
    out=$(chezmoi help)
    assert_match "prompt" "$out" "chezmoi help mentionne prompt"
}

## --- chezmoi bench ---

test_chezmoi_bench_runs_and_reports_total() {
    (
        local out
        out=$(chezmoi bench)
        assert_match "chezmoi bench" "$out" "chezmoi bench affiche son titre"
        assert_match "total:" "$out" "chezmoi bench affiche un total"
        assert_match "config" "$out" "chezmoi bench liste le module config"
    )
}

test_chezmoi_bench_skips_disabled_module() {
    (
        ## "chezmoi bench" (re)source aussi config.sh dans son sous-shell dédié : la valeur de
        ## CHEZMOI_MODULES_DISABLED doit donc venir du fichier de config réel, sans quoi
        ## _chezmoi_config_load_all l'écraserait avec la valeur par défaut (vide) avant que la
        ## boucle de bench n'atteigne "docker" (même piège que pour le barrel, cf. test ci-dessus).
        local xdg
        xdg=$(mktemp -d)
        mkdir -p "$xdg/chezmoi"
        printf 'modules.disabled=docker\n' > "$xdg/chezmoi/config"
        export XDG_CONFIG_HOME="$xdg"
        local out
        out=$(chezmoi bench)
        assert_match "docker.*désactivé" "$out" "chezmoi bench signale docker comme désactivé, sauté"
    )
}

test_chezmoi_bench_listed_in_help() {
    local out
    out=$(chezmoi help)
    assert_match "bench" "$out" "chezmoi help mentionne bench"
}

## --- Notice de mise à jour (auto-scan) ---

test_version_newer_compares_numerically_per_field() {
    assert_success "1.10.0 > 1.9.2 (numérique, pas lexicographique)" -- _chezmoi_version_newer 1.10.0 1.9.2
    assert_success "1.9.2 > 1.9.1" -- _chezmoi_version_newer 1.9.2 1.9.1
    assert_success "2.0 > 1.9.9 (longueurs différentes)" -- _chezmoi_version_newer 2.0 1.9.9
    assert_failure "1.9.1 = 1.9.1 -> pas plus récent" -- _chezmoi_version_newer 1.9.1 1.9.1
    assert_failure "1.9.0 < 1.9.1" -- _chezmoi_version_newer 1.9.0 1.9.1
}

test_is_version_rejects_anything_but_a_number() {
    assert_success "1.10.0 est un numéro de version" -- _chezmoi_is_version 1.10.0
    assert_failure "vide rejeté" -- _chezmoi_is_version ""
    assert_failure "texte rejeté" -- _chezmoi_is_version "<html>"
    assert_failure "plusieurs lignes rejetées, même si la première est valide" -- _chezmoi_is_version "1.2.3"$'\n'"autre"
    assert_failure "suffixe rejeté" -- _chezmoi_is_version "1.2.3 x"
}

## Source le barrel dans un HOME jetable (cache "dernier check" frais -> aucun curl lancé) avec le
## fichier de version distante donné, et affiche la notice du premier prompt obtenue.
_test_update_notice_for() {
    (
        local h
        h=$(mktemp -d)
        mkdir -p "$h/.cache"
        date +%s > "$h/.cache/chezmoi_last_check"
        [ -n "$1" ] && echo "$1" > "$h/.cache/chezmoi_remote_version"
        HOME="$h" XDG_CONFIG_HOME="$h/.config" CHEZMOI_REMOTE_VERSION_FILE="" \
        CHEZMOI_NO_UPDATE_CHECK="" CHEZMOI_NO_BANNER=1
        unset CHEZMOI_NO_UPDATE_CHECK CHEZMOI_REMOTE_VERSION_FILE
        export HOME XDG_CONFIG_HOME
        source "$_test_repo_dir/chezmoi.sh"
        printf '%s' "$_CHEZMOI_PROMPT_NOTICE"
    )
}

test_update_notice_shown_when_remote_is_newer() {
    local out
    out=$(_test_update_notice_for 99.0.0)
    assert_match "v99.0.0 dispo" "$out" "version distante plus récente -> notice dans le premier prompt"
    assert_match "chezmoi update" "$out" "la notice indique la commande à lancer"
}

test_update_notice_hidden_when_up_to_date() {
    local out
    out=$(_test_update_notice_for "$CHEZMOI_VERSION")
    assert_eq "" "$out" "version distante = locale -> pas de notice"
}

test_update_notice_hidden_without_cached_remote_version() {
    local out
    out=$(_test_update_notice_for "")
    assert_eq "" "$out" "aucun fetch encore fait (fichier absent) -> pas de notice"
}

test_chezmoi_loads_when_cd_prints() {
    local s avant
    for s in bash zsh; do
        command -v "$s" >/dev/null 2>&1 || continue
        for avant in 'chpwd() { ls; }' 'cd() { builtin cd "$@" && ls; }' "CDPATH='$_test_repo_dir/..'"; do
            assert_success "$s: chargement malgré « $avant »" -- env HOME="$(mktemp -d)" CHEZMOI_NO_UPDATE_CHECK=1 "$s" -c \
                "$avant; builtin cd '$_test_repo_dir/..'; . '${_test_repo_dir##*/}/chezmoi.sh'; typeset -f gtag >/dev/null"
        done
    done
}

test_chezmoi_zsh_sees_completions_added_after_compinit() {
    command -v zsh >/dev/null 2>&1 || { _test_skip "zsh absent"; return 0; }
    local h avant
    h=$(mktemp -d)
    mkdir "$h/comp"
    echo '#compdef montruc' > "$h/comp/_montruc"
    avant="autoload -Uz compinit; compinit -u"
    assert_match "_montruc" "$(HOME="$h" ZDOTDIR="$h" CHEZMOI_NO_UPDATE_CHECK=1 zsh -fc "$avant; fpath+=('$h/comp'); . '$_test_repo_dir/chezmoi.sh'; echo \$_comps[montruc]" 2>&1)" "zsh: complétion ajoutée après compinit prise en compte"
    assert_eq "" "$(HOME="$h" ZDOTDIR="$h" CHEZMOI_NO_UPDATE_CHECK=1 zsh -fc "$avant; compinit() { echo RELANCE; }; . '$_test_repo_dir/chezmoi.sh'" 2>&1)" "zsh: compinit déjà à jour, pas relancé"
}
