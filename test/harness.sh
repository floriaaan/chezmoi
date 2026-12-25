## --- Mini harness de test, pure bash/zsh, zero dépendance ---

_TEST_OK='\033[38;5;108m'
_TEST_ERR='\033[38;5;196m'
_TEST_SKIP='\033[38;5;179m'
_TEST_RESET='\033[0m'

## Beaucoup de tests s'isolent dans un sous-shell "( ... )" (cd temporaire, overrides de fonctions...).
## Un compteur en mémoire (_t_pass/_t_fail) ne survit pas à ce sous-shell : on tallie donc sur disque,
## seul mécanisme qui traverse fork() de façon fiable.
_TEST_TALLY_FILE=$(mktemp)
: > "$_TEST_TALLY_FILE"

_test_tally() {
    printf '%s\n' "$1" >> "$_TEST_TALLY_FILE"
}

assert_eq() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local expected="$1" actual="$2" msg="${3:-}"
    if [ "$expected" = "$actual" ]; then
        printf "%b\n" "${_TEST_OK}ok${_TEST_RESET} ${msg}"
        _test_tally P
    else
        printf "%b (attendu: '%s', obtenu: '%s')\n" "${_TEST_ERR}not ok${_TEST_RESET} ${msg}" "$expected" "$actual"
        _test_tally F
    fi
}

assert_match() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local pattern="$1" string="$2" msg="${3:-}"
    if [[ "$string" =~ $pattern ]]; then
        printf "%b\n" "${_TEST_OK}ok${_TEST_RESET} ${msg}"
        _test_tally P
    else
        printf "%b ('%s' ne matche pas '%s')\n" "${_TEST_ERR}not ok${_TEST_RESET} ${msg}" "$string" "$pattern"
        _test_tally F
    fi
}

assert_not_match() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local pattern="$1" string="$2" msg="${3:-}"
    if [[ "$string" =~ $pattern ]]; then
        printf "%b ('%s' matche '%s', ne devrait pas)\n" "${_TEST_ERR}not ok${_TEST_RESET} ${msg}" "$string" "$pattern"
        _test_tally F
    else
        printf "%b\n" "${_TEST_OK}ok${_TEST_RESET} ${msg}"
        _test_tally P
    fi
}

assert_success() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local msg="$1"; shift
    [ "$1" = "--" ] && shift
    if "$@" >/dev/null 2>&1; then
        printf "%b\n" "${_TEST_OK}ok${_TEST_RESET} ${msg}"
        _test_tally P
    else
        printf "%b\n" "${_TEST_ERR}not ok${_TEST_RESET} ${msg} (exit != 0: $*)"
        _test_tally F
    fi
}

assert_failure() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local msg="$1"; shift
    [ "$1" = "--" ] && shift
    if ! "$@" >/dev/null 2>&1; then
        printf "%b\n" "${_TEST_OK}ok${_TEST_RESET} ${msg}"
        _test_tally P
    else
        printf "%b\n" "${_TEST_ERR}not ok${_TEST_RESET} ${msg} (exit == 0, attendu échec: $*)"
        _test_tally F
    fi
}

## Test impossible sur cette machine (outil absent, exécution en root...) : compté à part, visible.
_test_skip() {
    printf "%b\n" "${_TEST_SKIP}sauté${_TEST_RESET} $1"
    _test_tally S
}

## Sous zsh, le test s'exécute dans les options natives de zsh, comme dans le terminal de
## l'utilisateur : ne pas ajouter "emulate" ici, cela cacherait les fautes propres à zsh.
## Un test qui n'atteint aucune assertion (arrêté en route, ou vide) est un échec.
run_test() {
    local name="$1" avant
    printf "%b\n" "${_TEST_OK}# ${name}${_TEST_RESET}"
    avant=$(wc -l < "$_TEST_TALLY_FILE")
    "$name"
    if [ "$(wc -l < "$_TEST_TALLY_FILE")" -eq "$avant" ]; then
        printf "%b\n" "${_TEST_ERR}not ok${_TEST_RESET} ${name}: aucune assertion exécutée"
        _test_tally F
    fi
}

_test_report_summary() {
    [ -n "$ZSH_VERSION" ] && emulate -L bash
    local pass fail skip
    pass=$(grep -c '^P$' "$_TEST_TALLY_FILE" 2>/dev/null)
    fail=$(grep -c '^F$' "$_TEST_TALLY_FILE" 2>/dev/null)
    skip=$(grep -c '^S$' "$_TEST_TALLY_FILE" 2>/dev/null)
    pass=${pass:-0}
    fail=${fail:-0}
    [ "${skip:-0}" -gt 0 ] && printf "%b\n" "${_TEST_SKIP}${skip} sauté(s)${_TEST_RESET}"
    printf "%b\n" "${_TEST_OK}${pass} passed${_TEST_RESET}, ${_TEST_ERR}${fail} failed${_TEST_RESET}"
    rm -f "$_TEST_TALLY_FILE"
    [ "$fail" -eq 0 ] && [ "$pass" -gt 0 ]
}
