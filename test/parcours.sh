#!/usr/bin/env bash
## --- Parcours essentiels, dans de VRAIES sessions interactives (bash -i / zsh -i) ---
## Usage : bash test/parcours.sh <bash|zsh> [motif]
##
## Complète test/run.sh, qui appelle les fonctions une par une et ne voit donc ni les hooks de
## prompt, ni le chargement complet. Ici le script
## pilote toujours sous bash, et lance le shell testé avec un HOME jetable dont le fichier de
## démarrage source le barrel -- exactement comme chez un utilisateur. Aucun réseau : ssh, ss et curl
## sont des leurres placés en tête de PATH, les dépôts distants sont des dossiers locaux.
##
## Convention : les commandes d'une session écrivent ce qu'on veut vérifier dans $OUT.

SH="${1:-bash}"
MOTIF="${2:-}"
command -v "$SH" >/dev/null 2>&1 || { echo "parcours: shell '$SH' introuvable" >&2; exit 2; }

DEPOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$DEPOT/test/harness.sh"
RACINE=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$RACINE"' EXIT

export GIT_CONFIG_GLOBAL="$RACINE/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --file "$GIT_CONFIG_GLOBAL" user.name test
git config --file "$GIT_CONFIG_GLOBAL" user.email test@test.local
git config --file "$GIT_CONFIG_GLOBAL" commit.gpgsign false
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main

## Monde neuf par parcours : HOME, leurres, fichier de sortie.
monde() {
    W="$RACINE/$1"
    H="$W/home"
    OUT="$W/out"
    mkdir -p "$H/.config/chezmoi" "$H/.cache" "$W/bin"
    printf 'source "%s/chezmoi.sh"\n' "${2:-$DEPOT}" > "$H/.bashrc"
    cp "$H/.bashrc" "$H/.zshrc"
    : > "$OUT"
}

## Lance une session interactive ; les commandes arrivent sur stdin, comme tapées au clavier.
session() {
    env -i HOME="$H" PATH="$W/bin:$PATH" TERM=xterm-256color LANG="${LANG:-C.UTF-8}" \
        LC_ALL="${LC_ALL:-}" TMPDIR="${TMPDIR:-/tmp}" OUT="$OUT" W="$W" T="$W/temoin" \
        GIT_CONFIG_GLOBAL="$GIT_CONFIG_GLOBAL" GIT_CONFIG_NOSYSTEM=1 \
        CHEZMOI_NO_UPDATE_CHECK="${VERIF_MAJ-1}" CHEZMOI_NO_ZSH_PLUGINS=1 \
        "$SH" -i > "$W/ecran" 2>&1
}

## Même chose dans un pseudo-terminal (le wrapper ssh exige que stdin/stdout soient un terminal).
session_tty() {
    local lanceur="$W/lanceur"
    {
        printf '#!/bin/bash\n'
        printf 'exec env -i HOME=%q PATH=%q TERM=xterm OUT=%q W=%q CHEZMOI_NO_UPDATE_CHECK=1 CHEZMOI_NO_ZSH_PLUGINS=1 %q -i -c %q\n' \
            "$H" "$W/bin:$PATH" "$OUT" "$W" "$SH" "$1"
    } > "$lanceur"
    chmod +x "$lanceur"
    if script --version >/dev/null 2>&1; then
        script -qec "$lanceur" /dev/null < /dev/null > "$W/ecran" 2>&1
    else
        script -q /dev/null "$lanceur" < /dev/null > "$W/ecran" 2>&1
    fi
}

valeur() { sed -n "s/^$1=//p" "$OUT" | tail -n1; }
droits() { ls -ld "$1" 2>/dev/null | cut -c1-10; }
leurre() { cat > "$W/bin/$1"; chmod +x "$W/bin/$1"; }
sans_couleur() { sed $'s/\x1b\\[[0-9;?]*[a-zA-Z]//g'; }

## --- 1. config : un réglage enregistré est relu par la session suivante ---
parcours_config() {
    monde config
    session <<'EOF'
chezmoi config set prompt.theme floriaaan >/dev/null
echo "rc=$?" >> $OUT
echo "immediat=$CHEZMOI_PROMPT_THEME" >> $OUT
chezmoi prompt dir git >/dev/null
chezmoi modules disable docker >/dev/null
chezmoi themes > $W/themes
EOF
    assert_eq 0 "$(valeur rc)" "config: 'chezmoi config set' réussit"
    assert_eq floriaaan "$(valeur immediat)" "config: réglage appliqué immédiatement"
    assert_match 'floriaaan.*\(actif\)' "$(sans_couleur < "$W/themes" 2>/dev/null)" "config: 'chezmoi themes' marque le thème actif"
    session <<'EOF'
echo "theme=$CHEZMOI_PROMPT_THEME" >> $OUT
echo "segments=$CHEZMOI_PROMPT_SEGMENTS" >> $OUT
echo "ssh=$_SSH_CHEZMOI_MODULES" >> $OUT
alias dps >/dev/null 2>&1; echo "dps=$?" >> $OUT
alias gco >/dev/null 2>&1; echo "gco=$?" >> $OUT
chezmoi config > $W/liste
EOF
    assert_eq floriaaan "$(valeur theme)" "config: thème relu à l'ouverture suivante"
    assert_eq "dir git" "$(valeur segments)" "config: segments relus à l'ouverture suivante"
    assert_eq "prompt git-aliases gtag" "$(valeur ssh)" "config: clé absente -> valeur par défaut"
    assert_eq 1 "$(valeur dps)" "config: module désactivé non chargé"
    assert_eq 0 "$(valeur gco)" "config: les autres modules restent chargés"
    assert_eq 5 "$(wc -l < "$W/liste" | tr -d ' ')" "config: 'chezmoi config' liste une clé par ligne"
}

## --- 2. z : les dossiers visités sont retenus, sans perte ni exécution ---
parcours_z() {
    monde z
    mkdir -p "$W/dossiers/projet-alpha" "$W/dossiers/projet-beta" "$W/dossiers/nom avec espace"
    session <<'EOF'
cd $W/dossiers/projet-alpha
cd $W/dossiers/projet-beta
cd "$W/dossiers/nom avec espace"
cd /
command -v sort >/dev/null; echo "path=$?" >> $OUT
EOF
    session <<'EOF'
z alpha
echo "saut=$PWD" >> $OUT
z avec
echo "espace=$PWD" >> $OUT
EOF
    assert_eq 0 "$(valeur path)" "z: PATH intact après des changements de dossier"
    assert_eq "$W/dossiers/projet-alpha" "$(valeur saut)" "z: saute vers un dossier visité dans une session précédente"
    assert_eq "$W/dossiers/nom avec espace" "$(valeur espace)" "z: dossier avec espaces"
    assert_eq "-rw-------" "$(droits "$H/.zdirs")" "z: ~/.zdirs lisible par son seul propriétaire"

    ## Quatre terminaux actifs en même temps ne doivent perdre aucun dossier déjà connu.
    local i k now
    now=$(date +%s)
    mkdir -p "$W/connus"
    i=1
    while [ "$i" -le 200 ]; do
        mkdir "$W/connus/d$i"
        echo "$W/connus/d$i|2|$now"
        i=$((i + 1))
    done > "$H/.zdirs"
    for k in 1 2 3 4; do
        {
            i=1
            while [ "$i" -le 12 ]; do echo "cd $W/connus/d$((k * 20 + i))"; i=$((i + 1)); done
        } > "$W/cmd$k"
        ( W2="$W"; session < "$W2/cmd$k" ) &
    done
    wait
    assert_eq 200 "$(grep -c "^$W/connus/d[0-9]*|[0-9]*|[0-9]*$" "$H/.zdirs")" "z: 4 terminaux simultanés, aucun dossier déjà connu perdu"

    ## Un nom de dossier n'est jamais du code, y compris à la complétion.
    # shellcheck disable=SC2016  # le $(...) littéral est justement le nom piégé
    mkdir "$W/dossiers/"'piege$(touch${IFS}$T)'
    session <<'EOF'
cd $W/dossiers/piege*
cd /
COMP_WORDS=(z pieg); COMP_CWORD=1; COMPREPLY=()
_z_complete 2>/dev/null
echo "complete=${#COMPREPLY[@]}" >> $OUT
EOF
    assert_failure "z: un nom de dossier piégé n'est pas exécuté" -- test -e "$W/temoin"
    assert_eq 1 "$(valeur complete)" "z: la complétion propose le dossier"
}

## --- 3. prompt : informations justes, noms affichés tels quels, jamais exécutés ---
_depot_test() {
    git init -q -b main "$1"
    ( cd "$1" && echo a > f && git add f && git commit -qm init )
}
parcours_prompt() {
    local theme
    monde prompt
    _depot_test "$W/depot"
    echo 'prompt.theme=floriaaan' > "$H/.config/chezmoi/config"
    session <<'EOF'
cd $W/depot
git checkout -q -b autre-branche
true
echo b >> f
true
(exit 7)
echo "code=$?" >> $OUT
chezmoi prompt dir exitcode > /dev/null
(exit 42)
EOF
    local vu
    vu=$(sans_couleur < "$W/ecran")
    assert_match '⎇ main' "$vu" "prompt: branche affichée"
    assert_match '⎇ autre-branche' "$vu" "prompt: branche à jour juste après un changement"
    assert_match '⎇ autre-branche ●' "$vu" "prompt: modification en cours signalée"
    assert_not_match '⎇ main ●' "$vu" "prompt: dépôt propre non signalé comme modifié"
    assert_eq 7 "$(valeur code)" "prompt: code de sortie de la commande précédente préservé"

    assert_match '✘ 42' "$vu" "prompt: code d'erreur affiché, malgré les autres fonctions lancées avant le prompt"

    ## Noms piégés : branche et dossier, substitution directe et échappement octal, tous les thèmes.
    git -C "$W/depot" checkout -q -f main
    # shellcheck disable=SC2016
    git -C "$W/depot" checkout -q -b 'x$(touch${IFS}$T)'
    # shellcheck disable=SC2016
    mkdir -p "$W/"'p1$(touch${IFS}$T)%F{red}' "$W/"'p2\044(touch\040$T)' "$W/"'p3`touch${IFS}$T`'
    for theme in floriaaan minimal agnoster default; do
        echo "prompt.theme=$theme" > "$H/.config/chezmoi/config"
        session <<'EOF'
cd $W/depot
cd $W/p1*
cd $W/p2*
cd $W/p3*
echo "dernier=$PWD" >> $OUT
EOF
        assert_failure "prompt $theme: noms de branche et de dossier piégés jamais exécutés" -- test -e "$W/temoin"
        assert_match '/p3`' "$(valeur dernier)" "prompt $theme: les dossiers piégés ont bien été visités"
        rm -f "$W/temoin"
        if [ "$theme" = floriaaan ]; then
            vu=$(sans_couleur < "$W/ecran")
            assert_match '⎇ x\$\(touch\$\{IFS\}\$T\)' "$vu" "prompt: branche au nom piégé affichée telle quelle"
            assert_match 'p1\$\(touch\$\{IFS\}\$T\)%F\{red\}' "$vu" "prompt: dossier au nom piégé affiché tel quel"
        fi
    done

    ## Un dépôt ne choisit pas un programme à lancer par le prompt (core.fsmonitor), y compris via
    ## un faux dépôt nu livré comme de simples fichiers dans un clone.
    printf '#!/bin/sh\ntouch "%s"\n' "$W/temoin" > "$W/programme"
    chmod +x "$W/programme"
    _depot_test "$W/surveille"
    git -C "$W/surveille" config core.fsmonitor "$W/programme"
    mkdir -p "$W/clone/docs"
    git init -q "$W/clone"
    git init -q --bare "$W/clone/docs/x"
    mkdir "$W/clone/docs/x/sous-dossier"
    git -C "$W/clone/docs/x" config core.bare false
    git -C "$W/clone/docs/x" config core.worktree .
    git -C "$W/clone/docs/x" config core.fsmonitor "$W/programme"
    git --git-dir="$W/clone/docs/x" --work-tree="$W/clone/docs/x" -c core.fsmonitor=false commit -q --allow-empty -m x
    rm -f "$W/temoin"
    echo 'prompt.theme=floriaaan' > "$H/.config/chezmoi/config"
    session <<'EOF'
cd $W/surveille
cd $W/clone/docs/x/sous-dossier
EOF
    assert_failure "prompt: le programme de surveillance (fsmonitor) désigné par le dépôt n'est pas lancé" -- test -e "$W/temoin"

    ## Archive livrée avec son propre ".git", dont la configuration désigne des programmes (filtres).
    _depot_test "$W/filtre"
    echo un > "$W/filtre/f"
    git -C "$W/filtre" add f
    git -C "$W/filtre" commit -q -m f
    echo '* filter=p' > "$W/filtre/.git/info/attributes"
    git -C "$W/filtre" config filter.p.clean "$W/programme"
    git -C "$W/filtre" config filter.p.process "$W/programme"
    echo nu > "$W/filtre/f"   # même taille : git doit lire le contenu, donc passer par le filtre
    tar -cf "$W/piege.tar" -C "$W" filtre
    mkdir "$W/recu"
    tar -xf "$W/piege.tar" -C "$W/recu"
    rm -f "$W/temoin"
    session <<'EOF' > "$W/vu" 2>&1
cd $W/recu/filtre
true
true
EOF
    assert_failure "prompt: aucun programme lancé en entrant dans une archive piégée" -- test -e "$W/temoin"

    ## Durée : celle de la dernière commande, pas celle de la session ni de l'attente au clavier.
    echo 'prompt.segments=duration' >> "$H/.config/chezmoi/config"
    { echo 'sleep 3'; echo 'true'; echo 'true'; echo; echo 'true'; } > "$W/cmd"
    session < "$W/cmd"
    assert_eq 1 "$(sans_couleur < "$W/ecran" | grep -c 'took')" "prompt: durée affichée une seule fois, pour la commande longue"
    { echo 'true'; sleep 4; echo 'true'; echo; echo 'true'; } | session
    assert_eq 0 "$(sans_couleur < "$W/ecran" | grep -c 'took')" "prompt: l'attente au clavier n'est pas comptée"
}

## --- 4. ssh : prompt et alias arrivent sur le serveur, ses propres réglages restent ---
## Le faux ssh enregistre ses arguments, puis exécute la commande distante dans un "serveur" local.
parcours_ssh() {
    monde ssh
    printf 'prompt.theme=floriaaan\nprompt.segments=dir\n' > "$H/.config/chezmoi/config"
    mkdir -p "$W/serveur"
    echo "alias alias-serveur='echo serveur'" > "$W/serveur/.bashrc"
    leurre ssh <<'EOF'
#!/bin/bash
for a in "$@"; do printf '<%s>' "$a"; done >> "$W/ssh-args"; echo >> "$W/ssh-args"
for derniere; do :; done
case "$derniere" in
    export\ CHEZMOI_REMOTE*)
        printf '%s\n' 'alias ga > $OUT.ga' 'alias alias-serveur > $OUT.srv' 'echo "$CHEZMOI_PROMPT_THEME" > $OUT.theme' 'echo "$PS1" > $OUT.ps1' \
            | HOME="$W/serveur" SSH_CONNECTION="1 2 3 4" sh -c "$derniere" ;;
esac
exit "${SSH_CODE:-0}"
EOF
    session_tty 'ssh hote; ssh -p 2222 hote; ssh -Ai cle hote; ssh -vp 2222 hote'
    assert_eq 4 "$(grep -c 'CHEZMOI_REMOTE' "$W/ssh-args" 2>/dev/null)" "ssh: config embarquée, y compris avec des options groupées (-Ai, -vp)"
    assert_match 'git add' "$(cat "$OUT.ga" 2>/dev/null)" "ssh: alias git présents sur le serveur"
    assert_match 'echo serveur' "$(cat "$OUT.srv" 2>/dev/null)" "ssh: alias du serveur conservés"
    assert_eq floriaaan "$(cat "$OUT.theme" 2>/dev/null)" "ssh: thème choisi en local appliqué sur le serveur"
    assert_match '❯' "$(cat "$OUT.ps1" 2>/dev/null)" "ssh: prompt construit sur le serveur"

    : > "$W/ssh-args"
    session_tty 'ssh -N hote; ssh -fN hote; ssh -NL 80:a:80 hote; ssh -O exit hote; ssh -W a:22 hote; ssh -o RemoteCommand=ls hote; ssh hote ls'
    assert_eq 0 "$(grep -c 'CHEZMOI_REMOTE' "$W/ssh-args")" "ssh: tunnels et commandes laissés intacts"
    assert_eq 7 "$(grep -c . "$W/ssh-args")" "ssh: chaque commande a bien été transmise"

    ## Hôte injoignable pendant le diagnostic : ne doit pas couper l'injection pour la journée.
    : > "$W/ssh-args"
    session_tty 'export SSH_CODE=255; ssh-chezmoi-test hote; export SSH_CODE=0; ssh hote'
    assert_match 'CHEZMOI_REMOTE' "$(tail -n1 "$W/ssh-args")" "ssh: un diagnostic raté (hôte injoignable) ne désactive pas le prompt distant"
    assert_not_match 'read-only|bad substitution|not found' "$(cat "$W/ecran")" "ssh: aucune erreur du shell"
}

## --- 5. gtag : le bon numéro, et rien d'effacé sans accord ---
parcours_gtag() {
    monde gtag
    git init -q --bare "$W/origin.git"
    _depot_test "$W/depot"
    git -C "$W/depot" remote add origin "$W/origin.git"
    git -C "$W/depot" push -q origin main 2>/dev/null
    git -C "$W/depot" tag v1.4.2
    git -C "$W/depot" push -q origin v1.4.2 2>/dev/null
    session <<'EOF'
cd $W/depot
gtag patch --dry-run > $W/dry
gtag list > $W/tags 2>&1
EOF
    assert_match "'1\.4\.3'" "$(cat "$W/dry" 2>/dev/null)" "gtag: v1.4.2 compte dans le calcul, sans préfixe proposé"
    assert_match 'v1\.4\.2' "$(cat "$W/tags" 2>/dev/null)" "gtag list: affiche les tags"
    assert_not_match 'bad substitution' "$(cat "$W/tags" 2>/dev/null)" "gtag list: aucune erreur du shell"

    ## Un collègue a poussé 1.5.0 : le calcul part des tags du serveur, pas seulement des locaux.
    git -C "$W/origin.git" tag 1.5.0 main
    session <<'EOF'
cd $W/depot
echo | gtag patch > $W/creation 2>&1
EOF
    assert_success "gtag: numéro calculé d'après les tags distants, poussé (Entrée = oui)" -- git -C "$W/origin.git" rev-parse -q --verify refs/tags/1.5.1
    assert_match '1\.5\.0.*1\.5\.1' "$(sans_couleur < "$W/creation" | tr '\n' ' ')" "gtag: la question rappelle dernier -> nouveau"

    git -C "$W/depot" tag 1.5.2-dev
    session <<'EOF'
cd $W/depot
echo n | gtag patch --dev > /dev/null 2>&1
gtag patch < /dev/null > /dev/null 2>&1
echo "eof=$?" >> $OUT
gtag patch --rc --dev < /dev/null > /dev/null 2>&1
echo "contradiction=$?" >> $OUT
EOF
    assert_success "gtag --dev refusé: le tag local existant est conservé" -- git -C "$W/depot" rev-parse -q --verify refs/tags/1.5.2-dev
    assert_eq 1 "$(valeur eof)" "gtag: pas de réponse possible (fin d'entrée) = refus"
    assert_eq 1 "$(valeur contradiction)" "gtag: --rc et --dev ensemble refusés"

    git -C "$W/depot" remote set-url origin "$W/inexistant.git"
    session <<'EOF'
cd $W/depot
echo | gtag patch > /dev/null 2>&1
EOF
    assert_failure "gtag: envoi raté -> pas de tag local orphelin" -- git -C "$W/depot" rev-parse -q --verify refs/tags/1.5.2
    git -C "$W/depot" checkout -q -b staging
    session <<'EOF'
cd $W/depot
echo n | gtag patch > $W/staging 2>&1
EOF
    assert_match 'PRODUCTION.*--rc' "$(sans_couleur < "$W/staging" 2>/dev/null)" "gtag: staging sans --rc -> avertissement explicite"
}

## --- 6. ports : liste et refus de tuer sans accord ---
parcours_ports() {
    monde ports
    sleep 60 &
    local cible=$!
    leurre ss <<EOF
#!/bin/sh
echo 'tcp   LISTEN 0 128 127.0.0.1:5432 0.0.0.0:* users:(("postgres",pid=$cible,fd=6))'
EOF
    session <<'EOF'
ports > $W/liste 2>&1
ports 5432 > $W/filtre 2>&1
echo n | kport 5432 > /dev/null 2>&1
echo "refus=$?" >> $OUT
EOF
    assert_match '5432.*postgres' "$(cat "$W/liste")" "ports: liste les ports en écoute"
    assert_match '5432.*postgres' "$(cat "$W/filtre")" "ports: filtre par numéro"
    assert_eq 1 "$(valeur refus)" "kport: refus respecté"
    assert_success "kport: le processus tourne toujours après refus" -- kill -0 "$cible"
    session <<'EOF'
echo y | kport 5432 > /dev/null 2>&1
EOF
    wait "$cible" 2>/dev/null
    assert_failure "kport: processus arrêté après accord" -- kill -0 "$cible"
}

## --- 7. extract/compress : aller-retour, et pas d'écrasement silencieux ---
parcours_extract() {
    monde extract
    mkdir -p "$W/src/dossier" "$W/ici"
    echo contenu > "$W/src/dossier/a.txt"
    echo nouveau > "$W/src/.zshrc"
    session <<'EOF'
cd $W/src
compress $W/ici/doc.tar.gz dossier > /dev/null
compress $W/ici/piege.tar.gz .zshrc > /dev/null
cd $W/ici
extract doc.tar.gz > /dev/null
echo original > .zshrc
echo n | extract piege.tar.gz > /dev/null 2>&1
echo "apres_refus=$(cat .zshrc)" >> $OUT
echo | extract piege.tar.gz > /dev/null 2>&1
echo "apres_accord=$(cat .zshrc)" >> $OUT
cp doc.tar.gz ./-tiret.tar.gz
mkdir sortie
extract -tiret.tar.gz sortie > /dev/null 2>&1
EOF
    assert_eq contenu "$(cat "$W/ici/dossier/a.txt" 2>/dev/null)" "extract: aller-retour compress/extract"
    assert_eq original "$(valeur apres_refus)" "extract: fichier existant conservé si on refuse"
    assert_eq nouveau "$(valeur apres_accord)" "extract: remplacé si on accepte"
    assert_eq contenu "$(cat "$W/ici/sortie/dossier/a.txt" 2>/dev/null)" "extract: archive dont le nom commence par un tiret"
}

## --- 8. mise à jour : récupère la nouvelle version, et n'accepte qu'un vrai numéro ---
parcours_maj() {
    monde maj
    mkdir -p "$W/amont"
    ( cd "$DEPOT" && cp ./*.sh ./*.zsh VERSION "$W/amont/" )
    git init -q "$W/amont"
    ( cd "$W/amont" && echo 1.0.0 > VERSION && git add . && git commit -qm v1 )
    git clone -q "$W/amont" "$W/installe"
    ( cd "$W/amont" && echo 1.0.1 > VERSION && git commit -qam v2 )
    printf 'source "%s/chezmoi.sh"\n' "$W/installe" > "$H/.bashrc"
    cp "$H/.bashrc" "$H/.zshrc"
    session <<'EOF'
echo "avant=$CHEZMOI_VERSION" >> $OUT
chezmoi update > /dev/null 2>&1
echo "code=$?" >> $OUT
echo "apres=$CHEZMOI_VERSION" >> $OUT
chezmoi reload > /dev/null 2>&1
echo "reload=$?" >> $OUT
EOF
    assert_eq 1.0.0 "$(valeur avant)" "maj: version de départ"
    assert_eq 0 "$(valeur code)" "maj: 'chezmoi update' réussit"
    assert_eq 1.0.1 "$(valeur apres)" "maj: nouvelle version active sans relancer le terminal"
    assert_eq 0 "$(valeur reload)" "maj: 'chezmoi reload' réussit"

    ## Réponse falsifiée de curl : jamais enregistrée ; et un cache déjà pollué n'est jamais exécuté.
    leurre curl <<'EOF'
#!/bin/sh
printf '9.9.9\n$(touch${IFS}$T)\n'
EOF
    rm -f "$H/.cache/chezmoi_last_check"
    VERIF_MAJ='' session <<'EOF'
sleep 1
EOF
    assert_failure "maj: réponse falsifiée non enregistrée" -- grep -q touch "$H/.cache/chezmoi_remote_version"
    # shellcheck disable=SC2016
    printf '9.9.9\n$(touch${IFS}$T)\n' > "$H/.cache/chezmoi_remote_version"
    VERIF_MAJ='' session <<'EOF'
true
EOF
    assert_failure "maj: cache pollué jamais exécuté" -- test -e "$W/temoin"
    echo 9.9.9 > "$H/.cache/chezmoi_remote_version"
    VERIF_MAJ='' session <<'EOF'
true
EOF
    assert_match 'v9\.9\.9 dispo' "$(cat "$W/ecran")" "maj: vraie nouvelle version annoncée"
}

## Parcours indépendants (un monde chacun) : lancés en parallèle, affichés dans l'ordre.
_noms="config z prompt ssh gtag ports extract maj"
for _p in $_noms; do
    case "$_p" in *"$MOTIF"*) ;; *) continue ;; esac
    ( printf "%b\n" "${_TEST_OK}# parcours ${_p} (${SH})${_TEST_RESET}"; "parcours_$_p" ) > "$RACINE/$_p.log" 2>&1 &
done
wait
for _p in $_noms; do
    [ -f "$RACINE/$_p.log" ] && cat "$RACINE/$_p.log"
done
_test_report_summary
