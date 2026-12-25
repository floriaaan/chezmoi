## --- Tests: gtag.sh ---

_test_repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
source "$_test_repo_dir/gtag.sh"

test_gtag_requires_git_repo() {
    (
        cd "$(mktemp -d)" || exit 1
        assert_failure "gtag hors dépôt git échoue" -- gtag patch --dry-run
    )
}

test_gtag_dry_run_first_patch() {
    (
        local tmp
        tmp=$(mktemp -d)
        cd "$tmp" || exit 1
        git init -q
        git config user.email "test@test.local"
        git config user.name "test"
        git commit -q --allow-empty -m "init"
        local out
        out=$(gtag patch --dry-run)
        assert_match "0\.0\.1" "$out" "premier tag patch = 0.0.1 en dry-run"
    )
}

test_gtag_unknown_option_fails() {
    (
        cd "$(mktemp -d)" || exit 1
        git init -q
        assert_failure "option inconnue échoue" -- gtag --bogus
    )
}

test_gtag_list_no_tags() {
    (
        cd "$(mktemp -d)" || exit 1
        git init -q
        local out
        out=$(gtag list)
        assert_match "aucun tag" "$out" "gtag list sans tags affiche message vide"
    )
}

test_gtag_confirm_empty_answer_defaults_yes() {
    local rc
    printf '\n' | _gtag_confirm "test" >/dev/null
    rc=$?
    assert_eq "0" "$rc" "_gtag_confirm: réponse vide = oui (défaut Y)"
}

test_gtag_confirm_explicit_no_rejects() {
    local rc
    printf 'n\n' | _gtag_confirm "test" >/dev/null
    rc=$?
    assert_eq "1" "$rc" "_gtag_confirm: réponse 'n' explicite refuse"
}

test_gtag_rc_checks_staging_not_main() {
    (
        local tmp
        tmp=$(mktemp -d)
        cd "$tmp" || exit 1
        git init -q
        git config user.email "test@test.local"
        git config user.name "test"
        git commit -q --allow-empty -m "init"
        local out
        out=$(printf 'n\n' | gtag patch --rc 2>&1)
        assert_match "pas staging" "$out" "gtag --rc hors branche 'staging' avertit"
    )
}

test_gtag_no_rc_checks_main_not_staging() {
    (
        local tmp
        tmp=$(mktemp -d)
        cd "$tmp" || exit 1
        git init -q
        git config user.email "test@test.local"
        git config user.name "test"
        git commit -q --allow-empty -m "init"
        git checkout -q -b staging
        local out
        out=$(printf 'n\n' | gtag patch 2>&1)
        assert_match "pas main/master" "$out" "gtag sans --rc sur 'staging' avertit (pas main/master)"
    )
}

test_gtag_rc_on_staging_no_warning() {
    (
        local tmp
        tmp=$(mktemp -d)
        cd "$tmp" || exit 1
        git init -q
        git config user.email "test@test.local"
        git config user.name "test"
        git commit -q --allow-empty -m "init"
        git checkout -q -b staging
        local out
        out=$(printf 'n\n' | gtag patch --rc 2>&1)
        assert_not_match "pas staging" "$out" "gtag --rc sur 'staging' ne prévient pas"
    )
}

## Dépôt jetable avec un "origin" local et les tags donnés ; se place dedans.
_gtag_depot() {
    local d t
    d=$(mktemp -d)
    git init -q --bare "$d/origin.git"
    git init -q "$d/depot"
    cd "$d/depot" || exit 1
    git symbolic-ref HEAD refs/heads/main
    git config user.email "test@test.local"
    git config user.name "test"
    git commit -q --allow-empty -m "init"
    git remote add origin "$d/origin.git"
    for t in "$@"; do git tag "$t"; done
}

test_gtag_next_number() {
    (
        _gtag_depot v1.4.2 1.4.1 1.4.10-rc.1
        assert_match "'1\.4\.3' .PROD" "$(gtag patch --dry-run)" "v1.4.2 compte, sans préfixe proposé"
        assert_match "'v1\.5\.0' .PROD" "$(gtag minor --prefix=v --dry-run)" "--prefix=v explicite respecté"
    )
    (
        _gtag_depot 1.08.09 1.9.0
        assert_match "'1\.9\.1'" "$(gtag patch --dry-run 2>&1)" "08 et 09 lus en base 10"
    )
    (
        _gtag_depot 2.0.9 2.0.10
        assert_match "'2\.0\.11'" "$(gtag patch --dry-run)" "2.0.10 est après 2.0.9"
    )
    (
        _gtag_depot release/1.0.0 release/1.0.1-rc.1 release/1.0.1-rc.2 1.0.1-rc.7
        assert_match "'release/1\.0\.1-rc\.3'" "$(gtag patch --prefix=release/ --rc --dry-run)" "préfixe avec / : le compteur rc avance"
    )
}

test_gtag_contradictions_refused() {
    (
        _gtag_depot 1.0.0
        assert_failure "major et patch ensemble refusés" -- gtag major patch --dry-run
        assert_failure "--rc et --dev ensemble refusés" -- gtag patch --rc --dev --dry-run
        assert_failure "nom de tag invalide refusé" -- gtag patch "--prefix=a b" --dry-run
    )
}

test_gtag_offline_warns() {
    (
        _gtag_depot 1.0.0
        git remote set-url origin "$PWD/absent.git"
        assert_match "seuls tags locaux" "$(gtag patch --dry-run 2>&1)" "origin injoignable: prévient que le calcul est local"
    )
}

test_gtag_replace_only_after_yes_and_restored_on_push_failure() {
    (
        _gtag_depot 1.0.0 1.0.1-dev
        git push -q origin --tags 2>/dev/null
        local avant
        avant=$(git rev-parse 1.0.1-dev)
        git commit -q --allow-empty -m "suite"
        printf 'n\n' | gtag patch --dev >/dev/null 2>&1
        assert_eq "$avant" "$(git rev-parse 1.0.1-dev)" "refus: tag local intact"
        assert_eq "$avant" "$(git ls-remote origin refs/tags/1.0.1-dev | cut -f1)" "refus: tag distant intact"
        printf '\n' | gtag patch --dev >/dev/null 2>&1
        assert_eq "$(git rev-parse HEAD)" "$(git ls-remote origin refs/tags/1.0.1-dev | cut -f1)" "accord: tag distant remplacé"
        avant=$(git rev-parse 1.0.1-dev)
        git commit -q --allow-empty -m "encore"
        git remote set-url origin "$PWD/absent.git"
        printf '\n' | gtag patch --dev >/dev/null 2>&1
        assert_eq "$avant" "$(git rev-parse 1.0.1-dev)" "envoi raté: ancien tag local remis"
    )
}

test_gtag_ignores_column_setting() {
    (
        _gtag_depot v1.4.2 9.9.9
        git config column.ui always
        assert_match "'9\.9\.10'" "$(gtag patch --dry-run 2>/dev/null)" "column.ui=always ne trouble pas la lecture des tags"
    )
}

test_gtag_refused_replacement_keeps_remote_tag() {
    (
        _gtag_depot 1.0.0 1.0.1-dev
        git push -q origin --tags 2>/dev/null
        local avant
        avant=$(git rev-parse HEAD)
        git commit -q --allow-empty -m "suite"
        printf '#!/bin/sh\nexit 1\n' > ../origin.git/hooks/pre-receive
        chmod +x ../origin.git/hooks/pre-receive
        printf '\n' | gtag patch --dev >/dev/null 2>&1
        assert_eq "$avant" "$(git ls-remote origin refs/tags/1.0.1-dev | cut -f1)" "envoi refusé par origin: l'ancien tag distant y reste"
    )
}

test_gtag_same_commit_is_sent_again() {
    (
        _gtag_depot 1.0.0 1.0.1-dev
        git push -q origin --tags 2>/dev/null
        printf '#!/bin/sh\ncat >> recus\n' > ../origin.git/hooks/pre-receive
        chmod +x ../origin.git/hooks/pre-receive
        printf '\n' | gtag patch --dev >/dev/null 2>&1
        assert_eq 2 "$(wc -l < ../origin.git/recus | tr -d ' ')" "même commit: supprimé puis renvoyé, origin voit un nouveau tag"
    )
}
