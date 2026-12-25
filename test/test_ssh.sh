## --- Tests: ssh.sh ---
## Ne teste que les fonctions pures de décision : aucune vraie connexion ssh n'est ouverte.

_test_repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
source "$_test_repo_dir/ssh.sh"

test_ssh_inject_plain_host_is_interactive() {
    assert_success "ssh host (juste une destination) -> injection candidate" -- _ssh_wrapper_should_inject "myhost"
}

test_ssh_inject_with_options_still_interactive() {
    assert_success "ssh -p 2222 -o StrictHostKeyChecking=no host -> injection candidate" \
        -- _ssh_wrapper_should_inject -p 2222 -o StrictHostKeyChecking=no myhost
}

test_ssh_no_inject_with_remote_command() {
    assert_failure "ssh host ls -la (commande distante) -> pas d'injection" \
        -- _ssh_wrapper_should_inject myhost ls -la
}

test_ssh_no_inject_with_dash_n() {
    assert_failure "ssh -N host (tunnel) -> pas d'injection" -- _ssh_wrapper_should_inject -N myhost
}

test_ssh_no_inject_with_dash_capital_t() {
    assert_failure "ssh -T host -> pas d'injection" -- _ssh_wrapper_should_inject -T myhost
}

test_ssh_no_inject_without_destination() {
    assert_failure "ssh -v (aucune destination) -> pas d'injection" -- _ssh_wrapper_should_inject -v
}

test_ssh_build_payload_contains_modules() {
    (
        _SSH_CHEZMOI_MODULES="git-aliases"
        local out
        out=$(_ssh_build_payload)
        assert_match "alias ga=" "$out" "le payload embarque le contenu de git-aliases.sh"
    )
}

test_ssh_build_payload_size_within_default_limit() {
    local payload size
    payload=$(_ssh_build_payload)
    size=${#payload}
    assert_success "le payload par défaut (prompt+git-aliases+gtag) tient sous _SSH_CHEZMOI_MAXSIZE" \
        -- test "$size" -le "$_SSH_CHEZMOI_MAXSIZE"
}

test_ssh_disabled_flag_skips_wrapper_check() {
    (
        _SSH_CHEZMOI_ENABLED=0
        # avec le flag désactivé, ssh() doit passer directement à command ssh -- on ne peut pas
        # tester l'appel réseau ici, mais on vérifie au moins que la fonction reste définie et safe à appeler à blanc.
        assert_success "_SSH_CHEZMOI_ENABLED=0 n'empêche pas la fonction ssh d'exister" -- declare -f ssh
    )
}

test_ssh_raw_alias_bypasses_wrapper() {
    assert_match "command ssh" "$(alias ssh-raw)" "ssh-raw = command ssh (contourne le wrapper)"
}

test_ssh_extract_dest_plain() {
    local out
    out=$(_ssh_extract_dest "myhost")
    assert_eq "myhost" "$out" "_ssh_extract_dest: destination seule"
}

test_ssh_extract_dest_skips_option_values() {
    local out
    out=$(_ssh_extract_dest -p 2222 -o StrictHostKeyChecking=no myhost)
    assert_eq "myhost" "$out" "_ssh_extract_dest: options avec valeur sautées correctement"
}

test_ssh_remote_command_embeds_b64_literal_not_env_var() {
    local out
    out=$(_ssh_remote_command bash "QUlDSQ==")
    assert_match "'QUlDSQ=='" "$out" "_ssh_remote_command embarque le b64 en littéral"
    assert_not_match "CHEZMOI_SSH_PAYLOAD" "$out" "_ssh_remote_command ne dépend plus d'une variable d'env (AcceptEnv)"
}

test_ssh_remote_command_bash_never_evals_then_execs() {
    # Régression : un "eval" dans le shell courant PUIS un "exec bash -i" perd PROMPT_COMMAND
    # et les fonctions (seules les variables exportées survivent à exec). La commande générée
    # doit faire lire la config par le "bash --rcfile" final lui-même, jamais eval-puis-exec.
    local out
    out=$(_ssh_remote_command bash "QUlDSQ==")
    assert_match "\-\-rcfile" "$out" "bash: la config est lue via --rcfile (survit à l'exec), pas eval-puis-exec"
    assert_not_match "^eval " "$out" "bash: pas d'eval au niveau racine de la commande"
}

test_ssh_remote_command_isolates_process_substitution_in_bash_dash_c() {
    # <(...) est une syntaxe bash : elle doit être confinée dans un 'bash -c ...' explicite pour
    # rester sûre même si le shell qui exécute cette commande côté sshd est sh/dash.
    if ! command -v dash >/dev/null 2>&1; then
        _test_skip "dash absent"
        return 0
    fi
    local out
    out=$(_ssh_remote_command bash "QUlDSQ==")
    assert_success "la commande générée est parseable par dash (pas de <(...) au niveau racine)" \
        -- dash -n <(printf '%s' "$out")
}

test_ssh_remote_command_zsh_uses_zdotdir_not_setenv_payload() {
    local out
    out=$(_ssh_remote_command zsh "QUlDSQ==")
    assert_match "ZDOTDIR" "$out" "zsh: transport via ZDOTDIR (pas de --rcfile pour zsh)"
    assert_not_match "CHEZMOI_SSH_PAYLOAD" "$out" "zsh: pas de dépendance à une variable d'env"
}

test_ssh_cache_roundtrip_ok() {
    (
        _SSH_CHEZMOI_CACHE_FILE=$(mktemp)
        _ssh_cache_set "goodhost" ok
        local out
        out=$(_ssh_cache_get "goodhost")
        assert_eq "ok" "$out" "cache: lit ce qui vient d'être écrit"
    )
}

test_ssh_cache_overwrites_previous_status() {
    (
        _SSH_CHEZMOI_CACHE_FILE=$(mktemp)
        _ssh_cache_set "flappy" ok
        _ssh_cache_set "flappy" fail
        local out
        out=$(_ssh_cache_get "flappy")
        assert_eq "fail" "$out" "cache: un nouveau _ssh_cache_set remplace l'ancien statut (pas de doublon)"
    )
}

test_ssh_cache_miss_for_unknown_host() {
    (
        _SSH_CHEZMOI_CACHE_FILE=$(mktemp)
        _ssh_cache_set "somehost" fail
        local out
        out=$(_ssh_cache_get "otherhost")
        assert_eq "" "$out" "cache: pas d'entrée pour un hôte jamais vu"
    )
}

test_ssh_cache_expires_after_ttl() {
    (
        _SSH_CHEZMOI_CACHE_FILE=$(mktemp)
        _SSH_CHEZMOI_CACHE_TTL=100
        printf 'stalehost\tfail\t0\n' > "$_SSH_CHEZMOI_CACHE_FILE"
        local out
        out=$(_ssh_cache_get "stalehost")
        assert_eq "" "$out" "cache: une entrée plus vieille que le TTL est traitée comme absente"
    )
}

test_ssh_prompt_filter_keeps_only_selected_theme() {
    (
        local out
        out=$(_ssh_prompt_filter_theme "$_test_repo_dir/prompt.sh" minimal)
        assert_match '_build_ps1_minimal\(\) \{' "$out" "filtre thème minimal: garde _build_ps1_minimal"
        assert_not_match '_build_ps1_default\(\) \{' "$out" "filtre thème minimal: retire la définition de _build_ps1_default"
    )
}

test_ssh_build_payload_prompt_respects_theme() {
    (
        _SSH_CHEZMOI_MODULES="prompt"
        CHEZMOI_PROMPT_THEME="minimal"
        local out
        out=$(_ssh_build_payload)
        assert_match "_build_ps1_minimal\(\) \{" "$out" "payload ssh prompt=minimal: contient le rendu minimal"
        assert_not_match "_build_ps1_default\(\) \{" "$out" "payload ssh prompt=minimal: n'embarque pas le rendu default (charge utile allégée)"
    )
}

test_ssh_build_payload_prompt_forces_theme_literal() {
    (
        _SSH_CHEZMOI_MODULES="prompt"
        CHEZMOI_PROMPT_THEME="minimal"
        local out
        out=$(_ssh_build_payload)
        assert_match "CHEZMOI_PROMPT_THEME='minimal'" "$out" "payload ssh: le thème actif est imposé en littéral (l'hôte distant n'a pas la config locale)"
    )
}

## Comparer minimal vs default n'est plus fiable en soi (les segments -- pkg/duration/time/user --
## sont désormais communs aux 3 thèmes, donc les blocs par-thème filtrés sont de taille proche) :
## on compare plutôt le payload filtré (un seul bloc thème) au fichier prompt.sh source non filtré
## (les 3 blocs thème), qui doit rester strictement plus gros quel que soit le thème actif.
test_ssh_build_payload_prompt_theme_reduces_size() {
    (
        _SSH_CHEZMOI_MODULES="prompt"
        local payload_filtered unfiltered_size theme
        unfiltered_size=$(wc -c < "$_test_repo_dir/prompt.sh")
        for theme in default minimal agnoster; do
            CHEZMOI_PROMPT_THEME="$theme"
            payload_filtered=$(_ssh_build_payload)
            assert_success "filtrer sur le thème '${theme}' réduit la charge utile ssh vs le fichier source non filtré" \
                -- test "${#payload_filtered}" -lt "$unfiltered_size"
        done
    )
}

test_ssh_build_payload_prompt_theme_sanitizes_quote() {
    (
        _SSH_CHEZMOI_MODULES="prompt"
        CHEZMOI_PROMPT_THEME="a'b"
        local out
        out=$(_ssh_build_payload)
        assert_match "CHEZMOI_PROMPT_THEME='default'" "$out" "une valeur de thème avec un guillemet simple retombe sur 'default' (pas d'injection dans le littéral)"
    )
}

test_ssh_build_payload_prompt_forces_segments_literal() {
    (
        _SSH_CHEZMOI_MODULES="prompt"
        CHEZMOI_PROMPT_SEGMENTS="time dir git node"
        local out
        out=$(_ssh_build_payload)
        assert_match "CHEZMOI_PROMPT_SEGMENTS='time dir git node'" "$out" "payload ssh: la liste de segments active est imposée en littéral"
    )
}

test_ssh_build_payload_prompt_segments_sanitizes_unknown_tokens() {
    (
        _SSH_CHEZMOI_MODULES="prompt"
        CHEZMOI_PROMPT_SEGMENTS="dir bogus git"
        local out
        out=$(_ssh_build_payload)
        assert_match "CHEZMOI_PROMPT_SEGMENTS='dir git'" "$out" "payload ssh: un nom de segment inconnu est retiré de la liste embarquée"
    )
}

test_ssh_prompt_segments_sanitize_strips_quote_injection() {
    local out
    ## "git' ; echo pwned #" est un seul token (une fois word-splitté sur les espaces, ça donne
    ## "git'", ";", "echo", "pwned", "#") : aucun ne matche un nom de segment connu -> tous retirés,
    ## seul "dir" (bare word connu) survit.
    out=$(_ssh_prompt_segments_sanitize "dir git' ; echo pwned #")
    assert_eq "dir" "$out" "un token contenant un guillemet/métacaractère shell n'est jamais un nom de segment connu -> retiré"
}

test_ssh_prompt_segments_sanitize_keeps_known_order() {
    local out
    out=$(_ssh_prompt_segments_sanitize "node time dir")
    assert_eq "node time dir" "$out" "l'ordre demandé est préservé pour les segments connus"
}

test_ssh_prompt_theme_is_known_accepts_registered_themes() {
    assert_success "'default' est un thème connu" -- _ssh_prompt_theme_is_known default
    assert_success "'minimal' est un thème connu" -- _ssh_prompt_theme_is_known minimal
    assert_success "'agnoster' est un thème connu" -- _ssh_prompt_theme_is_known agnoster
}

test_ssh_prompt_theme_is_known_rejects_unknown_theme() {
    assert_failure "un thème arbitraire non enregistré est rejeté" -- _ssh_prompt_theme_is_known bogus
}

test_ssh_build_payload_prompt_unknown_theme_falls_back_to_default() {
    ## Régression : un thème inconnu ne doit pas faire sauter TOUS les blocs de thème (aucun ne
    ## matcherait), ce qui laisserait le dispatcheur distant appeler une fonction de rendu absente.
    (
        _SSH_CHEZMOI_MODULES="prompt"
        CHEZMOI_PROMPT_THEME="bogus-theme"
        local out
        out=$(_ssh_build_payload)
        assert_match "CHEZMOI_PROMPT_THEME='default'" "$out" "thème inconnu -> imposé à 'default' dans le littéral"
        assert_match "_build_ps1_default\(\) \{" "$out" "thème inconnu -> le rendu default reste bien présent dans le payload"
    )
}

test_ssh_build_payload_prompt_agnoster_theme() {
    (
        _SSH_CHEZMOI_MODULES="prompt"
        CHEZMOI_PROMPT_THEME="agnoster"
        local out
        out=$(_ssh_build_payload)
        assert_match "CHEZMOI_PROMPT_THEME='agnoster'" "$out" "payload ssh: thème agnoster imposé en littéral"
        assert_match "_build_ps1_agnoster\(\) \{" "$out" "payload ssh prompt=agnoster: contient le rendu agnoster"
        assert_not_match "_build_ps1_default\(\) \{" "$out" "payload ssh prompt=agnoster: n'embarque pas le rendu default"
        assert_not_match "_build_ps1_minimal\(\) \{" "$out" "payload ssh prompt=agnoster: n'embarque pas le rendu minimal"
    )
}

test_ssh_cache_disabled_with_zero_ttl() {
    (
        _SSH_CHEZMOI_CACHE_FILE=$(mktemp)
        _SSH_CHEZMOI_CACHE_TTL=0
        _ssh_cache_set "anyhost" ok
        local out
        out=$(_ssh_cache_get "anyhost")
        assert_eq "" "$out" "_SSH_CHEZMOI_CACHE_TTL=0 désactive le cache (ni lecture ni écriture utiles)"
    )
}

test_ssh_parse_grouped_options() {
    local args
    for args in "-vp 2222 h" "-p2222 h" "-Ai cle h" "-o ServerAliveInterval=5 h" "-4 h" "-A -- h" "h -p 22" "-L 80:a:80 h" "-oRemoteCommand=none h"; do
        # shellcheck disable=SC2086  # découpage voulu
        assert_success "ssh $args -> injection" -- eval "_ssh_parse $args && [ \"\$_SSH_DEST\" = h ]"
    done
    for args in "-fN h" "-NL 80:a:80 h" "-vN h" "-O exit h" "-W a:22 h" "-s h sftp" "-Q cipher" "-o RemoteCommand=ls h" "-oremotecommand=ls h" "-o SessionType=none h" "-o RequestTTY=no h" "-p 22 h ls"; do
        assert_failure "ssh $args -> pas d'injection" -- eval "_ssh_parse $args"
    done
}

## Exécute la charge comme le ferait un serveur, dans un ~ jetable contenant les réglages du compte.
_ssh_serveur() {
    local shell_distant="$1" rc="$2" b64
    HOME_SERVEUR=$(mktemp -d)
    printf '%s\n' "alias maison='echo maison'" "alias grep='grep --couleur-serveur'" 'export VU=oui' > "$HOME_SERVEUR/$rc"
    _SSH_CHEZMOI_SHELL="$shell_distant"
    b64=$(_ssh_build_payload | base64 | tr -d '\n')
    printf '%s\n' 'alias maison' 'alias ga' 'echo "vu=$VU"' 'echo "zdotdir=[$ZDOTDIR]"' 'maison sortie-$((40 + 2))' 'typeset -f gtag | command grep -c couleur-serveur' \
        | HOME="$HOME_SERVEUR" TMPDIR="$HOME_SERVEUR" sh -c "$(_ssh_remote_command "$shell_distant" "$b64")" 2>&1
}

test_ssh_remote_keeps_server_settings() {
    local s rc out
    for s in bash zsh; do
        command -v "$s" >/dev/null 2>&1 || continue
        rc=".${s}rc"
        (
            out=$(_ssh_serveur "$s" "$rc")
            assert_match "echo maison" "$out" "$s distant: alias du serveur conservés"
            assert_match "git add" "$out" "$s distant: alias chezmoi présents"
            assert_match "vu=oui" "$out" "$s distant: ~/$rc chargé"
            assert_match "maison sortie-42" "$out" "$s distant: les alias s'exécutent vraiment"
            assert_match "(^|[^0-9])0([^0-9]|$)" "$(printf '%s\n' "$out" | tail -n 3)" "$s distant: un alias grep du serveur n'entre pas dans nos fonctions"
        )
        (
            CHEZMOI_SSH_NO_BASHRC=1
            out=$(_ssh_serveur "$s" "$rc")
            assert_not_match "vu=oui" "$out" "$s distant, CHEZMOI_SSH_NO_BASHRC=1: ~/$rc non chargé"
            assert_match "git add" "$out" "$s distant, CHEZMOI_SSH_NO_BASHRC=1: alias chezmoi présents"
        )
    done
}

test_ssh_zsh_remote_leaves_no_file() {
    command -v zsh >/dev/null 2>&1 || { _test_skip "zsh absent"; return 0; }
    (
        _ssh_serveur zsh .zshrc >/dev/null
        assert_eq "" "$(find "$HOME_SERVEUR" -mindepth 1 -maxdepth 1 -name 'tmp.*')" "zsh distant: dossier temporaire retiré"
    )
}

test_ssh_payload_of_every_module_is_valid() {
    local s
    for s in bash zsh; do
        command -v "$s" >/dev/null 2>&1 || continue
        (
            _SSH_CHEZMOI_SHELL="$s"
            _SSH_CHEZMOI_MODULES="config history z git-aliases gtag ports extract docker net completion colors prompt"
            local f
            f=$(mktemp)
            _ssh_build_payload > "$f"
            assert_success "charge avec tous les modules: syntaxe $s valide" -- "$s" -n "$f"
            assert_failure "charge avec tous les modules: commentaires retirés ($s)" -- grep -qE '^[[:space:]]*#' "$f"
        )
    done
}

test_ssh_module_loads_over_an_existing_ssh_alias() {
    local s
    for s in bash zsh; do
        command -v "$s" >/dev/null 2>&1 || continue
        assert_success "$s: un alias ssh déjà posé n'empêche pas le chargement" -- \
            env HOME="$(mktemp -d)" "$s" -c "[ -n \"\$BASH_VERSION\" ] && shopt -s expand_aliases
alias ssh='ssh -A'
. '$_test_repo_dir/ssh.sh' 2>&1 && typeset -f ssh-chezmoi-test ssh >/dev/null"
    done
}

test_ssh_unreachable_host_not_cached() {
    (
        local d
        d=$(mktemp -d)
        printf '#!/bin/sh\nexit 255\n' > "$d/ssh"
        chmod +x "$d/ssh"
        PATH="$d:$PATH"
        _SSH_CHEZMOI_CACHE_FILE="$d/cache"
        assert_failure "hôte injoignable: le diagnostic échoue" -- ssh-chezmoi-test hote
        assert_eq "" "$(_ssh_cache_get hote)" "hôte injoignable: rien en cache"
    )
}

test_ssh_payload_of_every_theme_within_standard() {
    (
        local theme
        for theme in default minimal agnoster floriaaan; do
            CHEZMOI_PROMPT_THEME="$theme"
            assert_success "thème $theme: charge sous la limite de STANDARDS.md (22630 octets)" -- test "$(_ssh_build_payload | wc -c)" -le 22630
        done
    )
}
