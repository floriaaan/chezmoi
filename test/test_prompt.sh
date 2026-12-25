# shellcheck disable=SC2088  # les "~/..." de ce fichier sont des textes à afficher, pas des chemins
## --- Tests: prompt.sh / prompt.zsh (troncature de chemin + repère SSH) ---

_test_repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
if [ -n "$ZSH_VERSION" ]; then
    source "$_test_repo_dir/prompt.zsh"
else
    source "$_test_repo_dir/prompt.sh"
fi

test_prompt_path_unchanged_when_short() {
    local out
    out=$(_prompt_truncate_path "~/dev/arr")
    assert_eq "~/dev/arr" "$out" "chemin court: inchangé"
}

test_prompt_path_truncates_on_segment_boundary() {
    (
        _PROMPT_PATH_MAXLEN=25
        local out
        out=$(_prompt_truncate_path "~/dev/monde/atelier/src/components/shared")
        assert_eq "…/src/components/shared" "$out" "chemin long: tronqué sur segments entiers, plus grand suffixe tenant dans la limite"
    )
}

test_prompt_path_keeps_minimum_two_segments() {
    (
        _PROMPT_PATH_MAXLEN=1
        local out
        out=$(_prompt_truncate_path "~/a/b/c/d/e/f/g/h/i/j/k")
        assert_eq "…/j/k" "$out" "toujours au moins les 2 derniers segments, même si ça dépasse la limite"
    )
}

test_prompt_path_never_exceeds_maxlen_when_possible() {
    (
        _PROMPT_PATH_MAXLEN=40
        local out
        out=$(_prompt_truncate_path "~/dev/monde/atelier/src/components/shared")
        assert_success "résultat tient dans la limite quand c'est possible" -- test "${#out}" -le 40
    )
}

test_prompt_ssh_marker_off_locally() {
    (
        unset SSH_CONNECTION SSH_TTY
        if [ -n "$ZSH_VERSION" ]; then source "$_test_repo_dir/prompt.zsh"; else source "$_test_repo_dir/prompt.sh"; fi
        assert_eq "0" "$_CHEZMOI_IS_SSH" "pas de repère SSH en local"
    )
}

test_prompt_ssh_marker_on_remote() {
    (
        export SSH_CONNECTION="1.2.3.4 22 5.6.7.8 22"
        if [ -n "$ZSH_VERSION" ]; then source "$_test_repo_dir/prompt.zsh"; else source "$_test_repo_dir/prompt.sh"; fi
        assert_eq "1" "$_CHEZMOI_IS_SSH" "repère SSH actif quand SSH_CONNECTION est défini"
    )
}

## Les segments se rendent dans _PROMPT_SEG (cf. prompt.sh) : appelle le segment et imprime son rendu.
_prompt_seg() {
    "$@"
    printf '%s' "$_PROMPT_SEG"
}

_prompt_render() {
    if [ -n "$ZSH_VERSION" ]; then
        _chezmoi_precmd
        printf '%s' "$PROMPT"
    else
        _build_ps1
        printf '%s' "$PS1"
    fi
}

test_prompt_theme_floriaaan_has_time_segment() {
    (
        CHEZMOI_PROMPT_THEME=floriaaan
        local out
        out=$(_prompt_render)
        assert_match 'D\{' "$out" "thème floriaaan: le prompt contient un segment heure"
    )
}

test_prompt_theme_minimal_has_no_time_segment() {
    (
        CHEZMOI_PROMPT_THEME=minimal
        local out
        out=$(_prompt_render)
        assert_not_match 'D\{' "$out" "thème minimal: pas de segment heure (1 ligne, compact)"
    )
}

test_prompt_theme_unknown_falls_back_to_default() {
    (
        CHEZMOI_PROMPT_THEME=bogus
        local out
        out=$(_prompt_render)
        assert_match '01;32' "$out" "thème inconnu -> fallback silencieux sur default (PS1 bash)"
    )
}

test_prompt_theme_agnoster_has_no_time_segment_but_has_separator() {
    (
        CHEZMOI_PROMPT_THEME=agnoster
        local out
        out=$(_prompt_render)
        assert_not_match 'D\{' "$out" "thème agnoster: pas de segment heure"
        assert_match '▶' "$out" "thème agnoster: contient le séparateur de segment ▶"
    )
}

test_prompt_theme_default_matches_real_bash_defaults() {
    (
        CHEZMOI_PROMPT_THEME=default
        local out
        out=$(_prompt_render)
        assert_match '01;32' "$out" "thème default: vert vif (bold), couleur ANSI brute du vrai bash"
        assert_match '01;34' "$out" "thème default: bleu vif (bold), couleur ANSI brute du vrai bash"
        assert_not_match '38;5;' "$out" "thème default: pas la palette 256 adoucie des autres thèmes"
        assert_not_match 'D\{' "$out" "thème default: pas de segment heure (fidèle au PS1 bash minimal)"
    )
}

test_agnoster_context_hidden_locally_non_root() {
    (
        if [ "${EUID:-1000}" -eq 0 ]; then
            _test_skip "root"
            return 0
        fi
        _CHEZMOI_IS_SSH=0
        local out
        out=$(_prompt_seg _agnoster_context_segment)
        assert_eq "" "$out" "contexte masqué en local (non-ssh, non-root), comme le vrai agnoster"
    )
}

test_agnoster_context_shown_over_ssh() {
    (
        _CHEZMOI_IS_SSH=1
        local out
        out=$(_prompt_seg _agnoster_context_segment)
        assert_match '▶' "$out" "contexte affiché en session ssh"
    )
}

test_agnoster_dir_segment_always_shown() {
    local out
    out=$(_prompt_seg _agnoster_dir_segment)
    assert_match '▶' "$out" "le segment chemin est toujours affiché"
}

test_agnoster_status_segment_hidden_on_success() {
    local out
    out=$(_prompt_seg _agnoster_status_segment 0)
    assert_eq "" "$out" "pas de segment statut quand la commande précédente a réussi"
}

test_agnoster_status_segment_shown_on_failure() {
    local out
    out=$(_prompt_seg _agnoster_status_segment 1)
    assert_match '✘ 1' "$out" "segment statut affiché avec le code de sortie en cas d'échec"
}

test_exitcode_segment_hidden_on_success() {
    local out
    out=$(_prompt_seg _exitcode_segment 0)
    assert_eq "" "$out" "segment exitcode: rien affiché quand la commande précédente a réussi"
}

test_exitcode_segment_shown_on_failure() {
    local out
    out=$(_prompt_seg _exitcode_segment 1)
    assert_match '✘ 1' "$out" "segment exitcode: code de sortie affiché en cas d'échec"
}

test_node_segment_hidden_outside_node_project() {
    (
        local tmp
        tmp=$(mktemp -d)
        cd "$tmp" || exit 1
        local out
        out=$(_prompt_seg _node_segment)
        assert_eq "" "$out" "segment node: rien affiché hors répertoire projet node (pas de package.json/.nvmrc)"
    )
}

test_node_segment_shown_with_package_json() {
    (
        command -v node >/dev/null 2>&1 || { _test_skip "node absent"; return 0; }
        local tmp
        tmp=$(mktemp -d)
        cd "$tmp" || exit 1
        : > package.json
        local out
        out=$(_prompt_seg _node_segment)
        _node_segment
        assert_match '^v[0-9]' "$_PV_NODE" "segment node: affiche la version quand package.json est présent"
        assert_match '\$\{_PV_NODE\}' "$out" "segment node: version référencée dans le segment"
    )
}

test_prompt_segments_config_overrides_theme_default_order() {
    (
        CHEZMOI_PROMPT_THEME=floriaaan
        CHEZMOI_PROMPT_SEGMENTS="dir"
        local out
        out=$(_prompt_render)
        assert_not_match 'D\{' "$out" "prompt.segments personnalisé: n'affiche que les segments demandés (pas 'time')"
    )
}

test_prompt_segments_config_unknown_segment_is_silently_ignored() {
    (
        CHEZMOI_PROMPT_THEME=floriaaan
        CHEZMOI_PROMPT_SEGMENTS="dir bogus git"
        local out
        out=$(_prompt_render)
        assert_not_match 'bogus' "$out" "segment inconnu dans prompt.segments: ignoré silencieusement"
    )
}

test_prompt_segments_config_ignored_by_default_theme() {
    (
        CHEZMOI_PROMPT_THEME=default
        CHEZMOI_PROMPT_SEGMENTS="dir"
        local out
        out=$(_prompt_render)
        assert_match '01;32' "$out" "thème default: prompt.segments n'a aucun effet, le PS1 bash reste fixe"
    )
}

test_prompt_segments_config_applies_to_agnoster_theme_too() {
    (
        CHEZMOI_PROMPT_THEME=agnoster
        CHEZMOI_PROMPT_SEGMENTS="dir"
        local out
        out=$(_prompt_render)
        assert_not_match '✘' "$out" "prompt.segments personnalisé s'applique aussi au thème agnoster (pas de segment exitcode ici)"
    )
}

test_git_segment_minimal_shows_branch_no_ahead_behind() {
    (
        local tmp branch out
        tmp=$(mktemp -d)
        cd "$tmp" || exit 1
        git init -q
        git config user.email "test@test.local"
        git config user.name "test"
        git commit -q --allow-empty -m "init"
        branch=$(git symbolic-ref --short HEAD)
        out=$(_prompt_seg _git_segment_minimal)
        _git_segment_minimal
        assert_eq "$branch" "$_PV_GIT" "segment git minimal affiche la branche"
        assert_match '\$\{_PV_GIT\}' "$out" "segment git minimal: branche référencée, jamais recopiée dans le prompt"
        assert_not_match "↑" "$out" "segment git minimal n'affiche pas ahead/behind"
    )
}

## --- Notice de version injectée dans le premier prompt (cf. chezmoi.sh, _CHEZMOI_PROMPT_NOTICE) ---

if [ -n "$ZSH_VERSION" ]; then

test_prompt_notice_appended_to_info_line_zsh() {
    (
        PROMPT=$'\n''infos'$'\n''%F{108}❯%f '
        _CHEZMOI_PROMPT_NOTICE="chezmoi v9.9.9"
        _chezmoi_prompt_inject_notice
        assert_eq $'\n''infos chezmoi v9.9.9'$'\n''%F{108}❯%f ' "$PROMPT" \
            "zsh: la notice est collée en fin de ligne d'infos, la ligne de saisie est intacte"
    )
}

test_prompt_notice_consumed_after_first_prompt_zsh() {
    (
        PROMPT=$'\n''infos'$'\n''❯ '
        _CHEZMOI_PROMPT_NOTICE="chezmoi v9.9.9"
        _chezmoi_prompt_inject_notice
        assert_match "v9\.9\.9" "$PROMPT" "zsh: le premier prompt porte la notice"
        PROMPT=$'\n''infos'$'\n''❯ '
        _chezmoi_prompt_inject_notice
        assert_eq $'\n''infos'$'\n''❯ ' "$PROMPT" "zsh: les prompts suivants ne portent plus la notice"
    )
}

else

## Les thèmes bash écrivent le saut de ligne en échappement "\n" (deux caractères), pas en newline
## littéral : c'est cette forme qu'il faut savoir découper.
test_prompt_notice_appended_to_info_line_bash() {
    (
        PS1='\n'"infos"'\n'"❯ "
        _CHEZMOI_PROMPT_NOTICE="chezmoi v9.9.9"
        _chezmoi_prompt_inject_notice
        assert_eq '\n'"infos chezmoi v9.9.9"'\n'"❯ " "$PS1" \
            "bash: la notice est collée en fin de ligne d'infos, la ligne de saisie est intacte"
    )
}

test_prompt_notice_on_own_line_for_single_line_prompt_bash() {
    (
        PS1='\u@\h:\w\$ '
        _CHEZMOI_PROMPT_NOTICE="chezmoi v9.9.9"
        _chezmoi_prompt_inject_notice
        assert_eq "chezmoi v9.9.9"'\n''\u@\h:\w\$ ' "$PS1" \
            "bash: prompt mono-ligne (thème default) -> notice sur sa propre ligne au-dessus"
    )
}

test_prompt_notice_consumed_after_first_prompt_bash() {
    (
        PS1='\n'"infos"'\n'"❯ "
        _CHEZMOI_PROMPT_NOTICE="chezmoi v9.9.9"
        _chezmoi_prompt_inject_notice
        PS1='\n'"infos"'\n'"❯ "
        _chezmoi_prompt_inject_notice
        assert_eq '\n'"infos"'\n'"❯ " "$PS1" "bash: les prompts suivants ne portent plus la notice"
    )
}

fi

test_prompt_notice_noop_when_empty() {
    (
        _CHEZMOI_PROMPT_NOTICE=""
        assert_success "notice vide (CHEZMOI_NO_BANNER=1) -> injection no-op" \
            -- _chezmoi_prompt_inject_notice
    )
}

## --- Accroches bash : ordre et cohabitation avec les réglages existants ---

## Session bash interactive (config chezmoi chargée après les réglages $1), commandes sur stdin.
_prompt_bash_session() {
    local h
    h=$(mktemp -d)
    printf '%s\n' "$1" "export CHEZMOI_NO_UPDATE_CHECK=1" "source '$_test_repo_dir/chezmoi.sh'" "$2" > "$h/.bashrc"
    HOME="$h" XDG_CONFIG_HOME="$h/.config" CHEZMOI_REMOTE="$3" bash --rcfile "$h/.bashrc" -i 2>&1
}

test_prompt_command_accepts_trailing_semicolon() {
    local out pc
    for pc in 'mon_hook; ' 'mon_hook;' 'mon_hook' ''; do
        out=$(printf 'true\necho "pc=$PROMPT_COMMAND"\n' | _prompt_bash_session "mon_hook() { :; }; PROMPT_COMMAND='$pc'")
        assert_not_match "syntax error|erreur de syntaxe" "$out" "PROMPT_COMMAND='$pc' avant chargement: aucune erreur"
        assert_match "pc=_build_ps1;.*;_prompt_ready" "$out" "PROMPT_COMMAND='$pc': nos accroches encadrent le reste"
    done
}

test_prompt_timer_both_mechanisms() {
    local force out
    for force in "" "_CMD_TIMER_PS0=0; PS0="; do
        out=$({ printf 'true\n'; sleep 4; printf 'sleep 3\necho "duree=[$_duration_text]"\ntrue\necho "ensuite=[$_duration_text]"\n'; } \
            | _prompt_bash_session "autre_hook() { true; }; PROMPT_COMMAND='autre_hook;'" "$force")
        ## 3 ou 4 : horloge en secondes entières. L'attente au clavier comptée donnerait au moins 7.
        assert_match "duree=\[[34]s\]" "$out" "durée: la commande seule est comptée, pas l'attente au clavier (${force:-PS0})"
        assert_match "ensuite=\[\]" "$out" "durée: effacée à la commande suivante (${force:-PS0})"
    done
}

test_prompt_remote_wins_over_server_ps1() {
    local out
    out=$(printf 'true\necho "ps1=$PS1"\n' | _prompt_bash_session "PROMPT_COMMAND='PS1=SERVEUR'" "CHEZMOI_PROMPT_THEME=floriaaan" 1)
    assert_match "ps1=.*❯" "$out" "session distante: le PROMPT_COMMAND du serveur n'écrase pas le prompt"
}

## --- git : flèches, vieux git, et rien d'exécuté ni de verrouillé par le prompt ---

## Dépôt en avance de 2 et en retard de 1 sur son amont, avec un fichier modifié ; se place dedans.
_prompt_depot_decale() {
    local d
    d=$(mktemp -d)
    export GIT_CONFIG_GLOBAL="$d/gitconfig"
    git config --file "$GIT_CONFIG_GLOBAL" user.name test
    git config --file "$GIT_CONFIG_GLOBAL" user.email test@test.local
    git init -q --bare "$d/amont"
    git init -q "$d/depot"
    cd "$d/depot" || exit 1
    git symbolic-ref HEAD refs/heads/main
    echo a > f; git add f; git commit -qm 1; git commit -q --allow-empty -m 2
    git remote add origin "$d/amont"
    git push -q -u origin main 2>/dev/null
    git reset -q --hard HEAD~1
    git commit -q --allow-empty -m 3; git commit -q --allow-empty -m 4
    echo b > f
}

test_prompt_git_arrows_and_dirty() {
    (
        _prompt_depot_decale
        _git_refresh
        assert_eq "main 1 2 1" "$_git_branch $_git_dirty $_git_ahead $_git_behind" "git: branche, modifié, avance 2, retard 1"
        _GIT_STATUS_V2=0
        _git_refresh
        assert_eq "main 1 2 1" "$_git_branch $_git_dirty $_git_ahead $_git_behind" "vieux git (repli): mêmes valeurs"
    )
}

test_prompt_git_runs_no_hook_and_takes_no_lock() {
    (
        _prompt_depot_decale
        local vu="$PWD/../vu"
        printf '#!/bin/sh\ntouch "%s"\n' "$vu" > .git/hooks/post-index-change
        chmod +x .git/hooks/post-index-change
        ## Même contenu, date différente : un "git status" ordinaire réécrirait l'index.
        git checkout -q f
        rm -f "$vu"
        touch -t 200001010000 f
        local avant
        avant=$(cksum < .git/index)
        _git_refresh
        assert_eq "$avant" "$(cksum < .git/index)" "le prompt ne réécrit pas l'index (pas de verrou)"
        _prompt_git update-index --refresh >/dev/null
        assert_failure "le prompt ne lance pas les hooks du dépôt" -- test -e "$vu"
    )
}

test_prompt_ready_last_in_command_array() {
    if ! bash -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 51 ]'; then
        _test_skip "PROMPT_COMMAND en tableau: bash < 5.1"
        return 0
    fi
    local out
    out=$(printf 'true\necho "ps1=$PS1"\n' | _prompt_bash_session "f1() { :; }; f2() { PS1='SERVEUR>'; }; PROMPT_COMMAND=(f1 f2)" "CHEZMOI_PROMPT_THEME=floriaaan" 1)
    assert_match "ps1=.*❯" "$out" "PROMPT_COMMAND en tableau: notre prompt reste le dernier mot en session distante"
}

test_prompt_update_from_old_version_same_session() {
    local out
    out=$({ printf 'true\n'; sleep 4; printf 'true\necho "duree=[$_duration_text] pc=$PROMPT_COMMAND"\n'; } \
        | _prompt_bash_session '_cmd_timer_trap() { [ -z "$_cmd_timer_start" ] && _cmd_timer_start=$SECONDS; }; trap _cmd_timer_trap DEBUG; PROMPT_COMMAND="_build_ps1;_z_add;_chezmoi_history_sync"')
    assert_match "duree=\[\]" "$out" "mise à jour en cours de session: l'ancien chronomètre ne compte plus l'attente"
    assert_not_match "not found|introuvable" "$out" "mise à jour en cours de session: aucune erreur"
    assert_match "pc=_build_ps1;_z_add;_chezmoi_history_sync;_prompt_ready" "$out" "mise à jour en cours de session: accroche finale ajoutée"
}

test_prompt_readonly_prompt_command() {
    local out
    out=$(printf 'true\necho "ps1=$PS1"\n' | _prompt_bash_session "readonly PROMPT_COMMAND='echo AUDIT'" "" 1)
    assert_match "ps1=.*❯" "$out" "PROMPT_COMMAND en lecture seule: prompt fixe"
    assert_not_match "readonly variable|lecture seule" "$out" "PROMPT_COMMAND en lecture seule: aucune erreur affichée"
}

test_prompt_folder_that_looks_like_a_bare_repo() {
    (
        _prompt_depot_decale
        mkdir sub; : > sub/HEAD; : > sub/objects
        cd sub || exit 1
        _git_refresh
        assert_eq main "$_git_branch" "dossier contenant HEAD et objects: la branche reste affichée"
    )
}

test_prompt_battery_macos_discharging() {
    (
        pmset() { echo " -InternalBattery-0 (id=1)	80%; $etat; 3:00 remaining present: true"; }
        local etat
        etat="discharging"; assert_match "Discharging" "$(_battery_read_macos)" "batterie macOS: en décharge"
        etat="charging"; assert_match "	Charging" "$(_battery_read_macos)" "batterie macOS: en charge"
    )
}

## Le dépôt courant désigne un programme via le filtre $1 (clés $2...) ; se rafraîchit, compte les lancements.
_prompt_filtre_piege() {
    local nom="$1" cle
    shift
    for cle in "$@"; do git config "filter.$nom.$cle" "$PWD/../programme"; done
    git config "filter.$nom.required" true
    echo "* filter=$nom" > .git/info/attributes
    : > ../lancements
    _git_refresh
    wc -l < ../lancements | tr -d ' '
}

test_prompt_runs_no_filter_from_the_repo() {
    local v2 cas nom
    for v2 in 1 0; do
        for cas in clean process "clean process"; do
            for nom in p 'a b"c' "tab	bis" 'eg=al'; do
                (
                    _prompt_depot_decale
                    _GIT_STATUS_V2=$v2
                    printf '#!/bin/sh\necho x >> "%s"\ncat\n' "$PWD/../lancements" > ../programme
                    chmod +x ../programme
                    # shellcheck disable=SC2086  # liste de clés
                    case "$cas" in
                        "clean process") assert_eq 0 "$(_prompt_filtre_piege "$nom" clean process)" "filtre '$nom' (clean+process, v2=$v2): rien lancé" ;;
                        *) assert_eq 0 "$(_prompt_filtre_piege "$nom" "$cas")" "filtre '$nom' ($cas, v2=$v2): rien lancé" ;;
                    esac
                    _git_refresh
                    assert_eq "main 2 1" "$_git_branch $_git_ahead $_git_behind" "filtre '$nom': branche et flèches gardées"
                    [ "$nom" = 'eg=al' ] || assert_eq 1 "$_git_dirty" "filtre '$nom': fichier modifié toujours signalé"
                )
            done
        done
    done
}

test_prompt_filters_old_git_and_included_file() {
    (
        _prompt_depot_decale
        printf '#!/bin/sh\necho x >> "%s"\ncat\n' "$PWD/../lancements" > ../programme
        chmod +x ../programme
        printf '[filter "inclus"]\n\tclean = %s\n' "$PWD/../programme" > .git/autre
        git config include.path autre
        echo '* filter=inclus' > .git/info/attributes
        : > ../lancements
        _git_refresh
        assert_eq 0 "$(wc -l < ../lancements | tr -d ' ')" "filtre d'un fichier inclus: rien lancé"
        ## Faux git ancien : sans --show-scope (< 2.26), puis sans --name-only non plus (< 2.6).
        local vrai option
        vrai=$(command -v git)
        mkdir ../bin
        for option in --show-scope '--show-scope|--name-only'; do
            printf '#!/bin/sh\nfor a; do case "$a" in %s) exit 129 ;; esac; done\nexec "%s" "$@"\n' "$option" "$vrai" > ../bin/git
            chmod +x ../bin/git
            PATH="$PWD/../bin:$PATH" _git_refresh
            assert_eq "0 main" "$(wc -l < ../lancements | tr -d ' ') $_git_branch" "vieux git sans $option: rien lancé, branche affichée"
        done
    )
}

test_prompt_user_filter_still_used() {
    (
        _prompt_depot_decale
        ## Comme git-lfs : filtre de ~/.gitconfig, contenu enregistré différent du fichier.
        git config --file "$GIT_CONFIG_GLOBAL" filter.moi.clean "tr a-z A-Z"
        echo 'f filter=moi' > .git/info/attributes
        git add f; git commit -qm filtre
        touch -t 200001010000 f
        _git_refresh
        assert_eq "" "$_git_dirty" "filtre de l'utilisateur: toujours appliqué, pas de faux « modifié »"
    )
}
