## --- Tests: z.sh (enregistrement, format du fichier, cas limites) ---

_test_repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"

## Monde jetable : HOME neuf, z.sh rechargé dedans. À appeler dans un sous-shell.
_test_z_setup() {
    HOME=$(cd "$(mktemp -d)" && pwd -P)
    mkdir -p "$HOME/d/a" "$HOME/d/b"
    source "$_test_repo_dir/z.sh"
}
_test_z_rank_of() { sed -n "s#^$1|\([0-9]*\)|[0-9]*\$#\1#p" "$_Z_DATA"; }

test_z_counts_each_prompt_and_writes_on_directory_change() {
    (
        _test_z_setup
        cd "$HOME/d/a" || exit 1
        _z_add; _z_add; _z_add
        assert_eq 1 "$(_test_z_rank_of "$HOME/d/a")" "z: arrivée dans un dossier enregistrée tout de suite"
        cd "$HOME/d/b" || exit 1
        _z_add
        assert_eq 3 "$(_test_z_rank_of "$HOME/d/a")" "z: un point par prompt affiché, reporté en quittant le dossier"
        assert_eq 1 "$(_test_z_rank_of "$HOME/d/b")" "z: nouveau dossier ajouté"
    )
}

test_z_ignores_home_and_unsafe_names() {
    (
        _test_z_setup
        mkdir "$HOME/d/x|9|1"
        cd "$HOME" || exit 1; _z_add
        cd "$HOME/d/x|9|1" || exit 1; _z_add
        cd "$HOME" || exit 1; _z_add
        assert_eq "" "$(cat "$_Z_DATA")" "z: HOME et les noms contenant le séparateur ne sont pas enregistrés"
    )
}

test_z_skips_corrupted_lines_without_evaluating_them() {
    (
        _test_z_setup
        printf '%s\n' "$HOME/d/b|08|1700000000" "$HOME/d/a|x[\$(touch $HOME/temoin)]|1" "n'importe quoi" > "$_Z_DATA"
        cd "$HOME/d/b" || exit 1; _z_add
        assert_eq 9 "$(_test_z_rank_of "$HOME/d/b")" "z: un rang à zéro initial reste décimal"
        assert_eq 1 "$(grep -c . "$_Z_DATA")" "z: lignes illisibles écartées"
        assert_failure "z: contenu du fichier jamais évalué" -- test -e "$HOME/temoin"
    )
}

test_z_caps_at_500_and_keeps_the_newcomer() {
    (
        _test_z_setup
        local i=1 now
        now=$(date +%s)
        while [ "$i" -le 500 ]; do printf '%s\n' "/vieux/$i|2|$((now - 864000))"; i=$((i + 1)); done > "$_Z_DATA"
        _z_purged=1   # ces dossiers fictifs n'existent pas : la purge les retirerait
        cd "$HOME/d/a" || exit 1; _z_add
        assert_eq 500 "$(grep -c . "$_Z_DATA")" "z: 500 dossiers au plus"
        assert_eq 1 "$(_test_z_rank_of "$HOME/d/a")" "z: liste pleine, le dossier visité à l'instant est quand même retenu"
    )
}

test_z_purges_deleted_directories() {
    (
        _test_z_setup
        printf '%s\n' "$HOME/disparu|50|1700000000" "$HOME/d/b|5|1700000000" > "$_Z_DATA"
        cd "$HOME/d/a" || exit 1; _z_add
        assert_not_match "disparu" "$(cat "$_Z_DATA")" "z: dossier supprimé purgé"
        assert_eq 5 "$(_test_z_rank_of "$HOME/d/b")" "z: les autres gardent leur rang"
    )
}

test_z_keeps_list_when_it_cannot_write() {
    (
        _test_z_setup
        echo "$HOME/d/b|5|1700000000" > "$_Z_DATA"
        mktemp() { return 1; }
        cd "$HOME/d/a" || exit 1; _z_add
        assert_eq 5 "$(_test_z_rank_of "$HOME/d/b")" "z: écriture impossible (disque plein) -> liste intacte"
    )
}

test_z_follows_symlinked_data_file() {
    (
        _test_z_setup
        mkdir "$HOME/dotfiles"
        mv "$_Z_DATA" "$HOME/dotfiles/zdirs"
        ln -s "$HOME/dotfiles/zdirs" "$_Z_DATA"
        cd "$HOME/d/a" || exit 1; _z_add
        assert_success "z: un ~/.zdirs en lien symbolique le reste" -- test -L "$_Z_DATA"
        assert_match "d/a\|1\|" "$(cat "$HOME/dotfiles/zdirs")" "z: et sa cible est mise à jour"
    )
}

test_z_jump_prefers_best_score_and_accepts_literal_names() {
    (
        _test_z_setup
        mkdir "$HOME/d/projet (copie" "$HOME/d/projet"
        local now
        now=$(date +%s)
        printf '%s\n' "$HOME/d/projet (copie|1|$now" "$HOME/d/projet|9|$now" > "$_Z_DATA"
        z projet
        assert_eq "$HOME/d/projet" "$PWD" "z: meilleur score d'abord"
        z "(copie"
        assert_eq "$HOME/d/projet (copie" "$PWD" "z: motif qui n'est pas une expression régulière valide"
        assert_failure "z: motif inconnu -> échec" -- z introuvable
    )
}

test_z_visits_saved_when_terminal_closes() {
    local s h
    for s in bash zsh; do
        command -v "$s" >/dev/null 2>&1 || continue
        h=$(mktemp -d)
        mkdir "$h/projet"
        printf '%s\n' "export CHEZMOI_NO_UPDATE_CHECK=1 CHEZMOI_NO_ZSH_PLUGINS=1" "source '$_test_repo_dir/chezmoi.sh'" | tee "$h/.bashrc" > "$h/.zshrc"
        printf '%s\n' "cd $h/projet" true true true true | HOME="$h" ZDOTDIR="$h" "$s" -i >/dev/null 2>&1
        assert_eq 5 "$(grep '/projet|' "$h/.zdirs" | cut -d'|' -f2)" "$s: visites du dernier dossier enregistrées à la fermeture"
    done
}

test_z_noclobber() {
    (
        local d
        d=$(mktemp -d)
        _Z_DATA="$d/zdirs"
        : > "$_Z_DATA"
        set -o noclobber
        _z_write "" 0 "$d"
        assert_match "$d" "$(cat "$_Z_DATA")" "z enregistre aussi avec 'set -o noclobber'"
    )
}
