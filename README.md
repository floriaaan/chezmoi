# chezmoi

Personal shell config, modular. Barrel file `chezmoi.sh` sources modules, checks for updates, self-updates via git. Works under bash and zsh.

Plus de bannière `chezmoi vX.Y.Z chargé` au chargement : la version est injectée dans le **premier prompt** de la session, en bout de ligne d'infos (`... ⚡80% chezmoi v1.9.1`), puis disparaît — les prompts suivants sont inchangés. Prompt mono-ligne (thèmes `default`/`minimal`) : la notice prend sa propre ligne juste au-dessus. Rien n'est imprimé dans les shells non interactifs (scripts, `ssh <commande>`). `CHEZMOI_NO_BANNER=1` la supprime. Auto-scan de mise à jour : le premier shell de la journée interroge en arrière-plan le `VERSION` de origin/main ; si une version plus récente existe, le premier prompt des shells suivants ajoute `⬆ vX.Y.Z dispo (chezmoi update)` jusqu'à la mise à jour. `CHEZMOI_NO_UPDATE_CHECK=1` le désactive.

Built with zero-install constraint in mind: no ability to install packages (no sudo / no admin rights) on target machines. Pure bash/zsh + core POSIX utils (`awk`, `sed`, `grep`, `curl`, `git`) only — no external deps, no package managers, no compiled binaries. Everything works by just cloning and sourcing.

## Modules

Ordre de chargement (barrel `chezmoi.sh`) : `config → history → z → git-aliases → gtag → ports → extract → ssh → docker → net → completion → colors → prompt(.sh|.zsh)`. Chaque module (hors `config`) peut être désactivé sans éditer `chezmoi.sh`, via `chezmoi modules disable <nom>` (cf. `chezmoi.sh` plus bas).

- **config.sh** — `chezmoi config` : préférences persistantes (`~/.config/chezmoi/config`, ou `$XDG_CONFIG_HOME/chezmoi/config`). Sourcé en premier pour que `ssh.sh`/`prompt.sh`/`prompt.zsh`/le barrel lui-même lisent la valeur dès le démarrage. Clés connues : `prompt.theme` (`default`/`minimal`/`agnoster`/`floriaaan`, cf. `prompt.sh`), `prompt.segments` (liste ordonnée/espacée des segments affichés, ex: `"time dir git node"`, appliquée quel que soit le thème actif — vide = liste par défaut du thème), `ssh.modules` (modules embarqués par le wrapper ssh, défaut `"prompt git-aliases gtag"`), `modules.disabled` (modules du barrel désactivés, piloté par `chezmoi modules`). `chezmoi config set` persiste et applique tout de suite (pas besoin de relancer le shell) ; `chezmoi config set <clé>` sans valeur liste les choix possibles pour une clé à choix fermé (le choix actif est marqué) au lieu d'échouer — pour `prompt.theme`, chaque choix est accompagné d'un aperçu coloré de son rendu ; pour `prompt.segments`, le catalogue de segments valides est listé. `chezmoi config edit` ouvre le fichier brut dans `$EDITOR` (repli `vi`), recharge au retour.
- **history.sh** — historique partagé, dédupliqué (`erasedups`/`HIST_IGNORE_ALL_DUPS`), avec timestamps, écrit immédiatement (synchro temps réel entre terminaux). Ignore les commandes préfixées d'un espace et les commandes triviales (`ls`, `cd`, `pwd`, `exit`, `clear`, `history`). Recherche par préfixe sur ↑/↓ (bindings `\e[A`/`\eOA` etc, les deux variantes de séquence selon le mode du terminal).
- **z.sh** — mini `z` jump command. Tracks visited dirs (`~/.zdirs`), ranks by frequency, `z <pattern>` cd to best match. The list survives several terminals writing at once (a simultaneous visit may go uncounted). Tab-completion included (bash + zsh via `bashcompinit`).
- **prompt.sh** — powerlevel10k-style PS1 for bash, no nerd fonts, four themes selectable via `chezmoi config set prompt.theme <default|minimal|agnoster|floriaaan>` (cf. `chezmoi config set prompt.theme` sans valeur pour la liste avec aperçu). Every theme's segment list is overridable, in any order, via `chezmoi config set prompt.segments "<liste>"` — catalogue : `time`, `user` (user@host, `[ssh]`-prefixed remotely), `dir` (troncature intelligente sur segments entiers, `_PROMPT_PATH_MAXLEN=60`), `git` (branche + dirty + ahead/behind, rendu compact en thème minimal), `pkg` (version `package.json`/`composer.json`), `node` (`node -v`, si projet node détecté), `duration` (>=3s), `exitcode` (code de sortie si échec), `docker` (contexte docker actif, masqué si absent/`default`), `battery` (charge batterie, Linux/macOS, masqué si pas de batterie). Nom de segment inconnu → ignoré silencieusement. Le repère `[ssh]` du thème minimal reste géré à part (pas un segment).
- **prompt.zsh** — same prompt + themes + segments, zsh flavor (`precmd` + `PROMPT_SUBST`).
- **git-aliases.sh** — short git aliases (`ga`, `gc`, `gp`, `gco`, `gcb`, `glog`, `gs`, `grh`, `gcp`, `gm`, `grb`, etc).
- **gtag.sh** — `gtag` command: create/push semver git tags. Supports `major|minor|patch`, `--rc`, `--dev`, `--prefix=`, `--force`. No args shows tag tree (prod/rc/dev). The next number is computed from local **and** origin tags (read-only `git ls-remote`; warns when offline), `v1.4.2` counting as `1.4.2`; the question recalls « dernier → nouveau ». Branch guard: `--rc` expects branch `staging`, everything else (prod, `--dev`) expects `main`/`master` ; confirmations default to yes (`[Y/n]`, Enter = oui ; no possible answer, e.g. in a script = non). Nothing is deleted before the answer ; a failed push leaves no local tag behind.
- **ports.sh** — `ports [PORT|PATTERN]` liste les sockets en écoute (TCP+UDP), via `ss` (repli `netstat`, puis `lsof` sur macOS). `kport <PORT> [--force]` tue le process associé, avec confirmation (refuse PID 1 et les process d'un autre utilisateur, sauf root).
- **extract.sh** — `extract <archive> [dest]` décompresse selon l'extension (`.tar.gz`, `.tgz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`, `.tar`, `.gz`, `.bz2`, `.xz`, `.zip`, `.7z`, `.rar`), avec protection anti-tarbomb (propose un dossier dédié si l'archive a plusieurs entrées racine) et demande avant de remplacer un fichier existant. `compress <dest.ext> <fichiers...>` fait l'inverse, et demande avant de remplacer (ou compléter, pour `.zip`/`.7z`/`.rar`) une archive existante.
- **ssh.sh** — wrapper `ssh` qui embarque `prompt`/`git-aliases`/`gtag` sur l'hôte distant sans rien y écrire (config base64 embarquée en littéral dans la commande distante exécutée par ssh — pas de variable d'env, donc aucune dépendance à `AcceptEnv`/`SetEnv` côté serveur, ni à un client OpenSSH récent). Le module `prompt` n'embarque que le rendu du thème actif (`prompt.theme`, imposé en littéral pour l'hôte distant), pas les autres thèmes — allège la charge utile. Le `~/.bashrc` du compte distant est chargé d'abord (mais pas son `~/.bash_profile`) ; `CHEZMOI_SSH_NO_BASHRC=1` (en local) ne charge que chezmoi. Session `ssh` normale, sans rien embarquer : commande distante, tunnel (`-N`, `-f`, `-W`, `-O`...), charge trop grosse, `base64` ou `bash` absent côté distant. Un serveur qui impose sa propre commande n'est pas détecté tout seul : lancer `ssh-chezmoi-test <host>`, qui le note comme incompatible pour la journée (`~/.cache/chezmoi_ssh_hosts`, `_SSH_CHEZMOI_CACHE_TTL=86400`). Un `RemoteCommand` posé dans `~/.ssh/config` est refusé par ssh avec ce wrapper : utiliser `ssh-raw`. `command ssh`/`ssh-raw` pour contourner. `ssh-chezmoi-test <host>` diagnostique la config sans ouvrir de session (et rafraîchit le cache).
- **docker.sh** — short docker/docker-compose aliases (`dps`, `dpsa`, `dimg`, `dex`, `dlog`, `dstop`, `drm`, `drmi`, `dprune`, `dcu`, `dcd`, `dcb`, `dcl`, `dcps`) — `dprune` laisse docker demander confirmation (`dprune -f` pour s'en passer) — inertes si `docker` n'est pas sur la machine, comme `git-aliases.sh` vis-à-vis de `git`.
- **net.sh** — `myip` (IP publique, plusieurs fournisseurs en repli), `localip` (IP locale de sortie, `ip route`/`ifconfig`/`ipconfig` selon la machine), `weather [ville]` (une ligne via wttr.in). Timeout court partout, jamais bloquant.
- **completion.sh** — tab-completion for `gtag`/`chezmoi` (incl. `chezmoi modules`, `chezmoi config set <clé> <valeur><TAB>`) subcommands; hooks git's own completion onto every alias defined in `git-aliases.sh` (`gco sta<TAB>` → `gco staging`, same for `ga`/`gp`/`gd`/`gs`/`glog`/...), the alias → git subcommand table being derived from `git-aliases.sh` itself. Sous **zsh**, ces alias réutilisent la complétion native compsys (`compdef _git gco=git-checkout`) — aucune dépendance à `git-completion.bash` (absent par défaut sur macOS) ; sous **bash**, `git-completion.bash` est cherché aux chemins connus et le hookup est **chargé paresseusement** (stub au démarrage, vrai chargement au premier `<TAB>`), et aucun stub n'est posé s'il est introuvable (la complétion par défaut des alias est préservée). Idem pour go-task et docker (`task`/`docker completion bash`/`zsh`), sautés sous zsh si une complétion native existe déjà ; sous bash, leurs scripts générés dépendent de `_init_completion` (paquet bash-completion) : il est sourcé à la demande aux chemins connus, et à défaut le hookup est abandonné plutôt que d'enregistrer une complétion qui échoue à chaque `<TAB>`. `CHEZMOI_NO_LAZY_COMPLETION=1` revient au chargement eager (tout au démarrage).
- **colors.sh** — `LS_COLORS`/`GREP_COLORS` + colored `ls`/`grep`/`diff` aliases (GNU/BSD auto-detected). Also auto-sources `zsh-syntax-highlighting`/`zsh-autosuggestions` under zsh if already installed on the machine (no install forced; opt out with `CHEZMOI_NO_ZSH_PLUGINS=1`).
- **chezmoi.sh** — barrel: detects bash/zsh, sources common modules + right prompt file, daily update check against GitHub, `chezmoi update|reload|version|doctor|config|modules|themes|prompt|bench|help` commands. `chezmoi modules [list|disable <mod>|enable <mod>]` active/désactive un module du barrel (façon apt/brew) sans éditer `chezmoi.sh` — persisté via `modules.disabled`, `config` non désactivable ; strict équivalent de `chezmoi config set modules.disabled "<liste>"`. `chezmoi themes [<thème>|unset]` et `chezmoi prompt [<segment>...|unset]` sont des raccourcis en lecture/écriture pour `prompt.theme`/`prompt.segments` — délèguent entièrement à `config.sh`, donc `chezmoi themes minimal` et `chezmoi config set prompt.theme minimal` sont deux chemins vers le même état, dans les deux sens (l'un écrit ce que l'autre lit). `chezmoi bench` mesure le temps de chargement (source) de chaque module, dans l'ordre réel du barrel, dans un sous-shell dédié. `CHEZMOI_REMOTE=1` (posé par `ssh.sh` côté distant) désactive le check de version et l'écriture de cache.

## Install

Clone anywhere, source barrel file in your `~/.bashrc` or `~/.zshrc`:

```bash
source /path/to/chezmoi.sh
```

## Usage

```bash
chezmoi version   # show installed version
chezmoi update    # git pull origin main, reload
chezmoi reload    # re-source files from disk, no git pull (picks up a local edit)
chezmoi doctor    # check dependencies/modules
chezmoi config                          # list preferences (prompt theme, ssh modules) and current values
chezmoi config set ssh.modules "prompt gtag"   # persisted + applied immediately
chezmoi config set prompt.theme minimal        # switch to the 1-line prompt, persisted + applied on the very next prompt
chezmoi config set prompt.theme                # no value: lists the available themes (active one marked)
chezmoi config set prompt.segments "time dir git node"   # customize which segments show, in any order, on any theme
chezmoi config set prompt.segments             # no value: lists the segment catalogue
chezmoi config unset prompt.segments           # back to the active theme's default segment list
chezmoi config edit                            # open the raw config file in $EDITOR, reload on return
chezmoi modules                                # list barrel modules and their enabled/disabled state
chezmoi modules disable docker                 # skip a module without editing chezmoi.sh (next reload/shell)
chezmoi modules enable docker                  # re-enable it
chezmoi themes                                 # shortcut: same listing as `chezmoi config set prompt.theme`
chezmoi themes minimal                         # shortcut: same as `chezmoi config set prompt.theme minimal`
chezmoi prompt time dir git                    # shortcut: same as `chezmoi config set prompt.segments "time dir git"`
chezmoi prompt unset                           # shortcut: same as `chezmoi config unset prompt.segments`
chezmoi bench                                  # per-module load time of the barrel, in real load order
chezmoi help       # usage

z <pattern>        # jump to frequent dir matching pattern
gtag patch --rc     # tag+push new release candidate

ports 3000          # who's listening on port 3000
kport 3000           # kill it (asks for confirmation)

extract foo.tar.gz          # detects format, anti-tarbomb prompt if needed
compress out.tar.gz src/    # inverse

dps                  # docker ps ; dex mycontainer bash ; dcu ; dcd ; dprune ...
myip                  # public IP (fallback across providers)
localip               # local outbound IP
weather Paris          # one-line weather via wttr.in

ssh myhost           # prompt/git-aliases/gtag available remotely, nothing written to disk there
ssh-chezmoi-test myhost   # diagnose without opening a session
```

## Connexions applicatives : `appssh`

Disponible en Bash et zsh dès que `chezmoi.sh` est sourcé (module `ssh` activé).
Après une mise à jour locale, lancer `chezmoi reload`. Ce dépôt est une config shell
à sourcer, pas un répertoire source de l'outil de dotfiles `chezmoi` : il n'a pas de
commande `chezmoi apply`. Le CLI peut aussi être lancé par `bash /path/to/appssh.sh`.
Il utilise uniquement les builtins Bash et le client OpenSSH, sans framework ni installation.

```bash
appssh exemple -r                    # ssh apiexemple-recette, si cet alias existe
appssh portail --production         # ssh portail-production
appssh exemple -r db                 # ssh apiexemple-recette-db-tunnel
appssh exemple portail -r db         # deux tunnels DB, même environnement
appssh exemple -p logs               # ssh apiexemple-production 'pm2 logs'
appssh exemple -p logs --lines 100    # -n 100 est équivalent
appssh exemple --resolve             # aliases de ce service, tous environnements/tunnels
appssh --services                  # services dédupliqués, préfixe api retiré
appssh --help
```

Un environnement est obligatoire : `-d`/`--dev`, `-r`/`--recette`, `-p`/`--production`.
La production n'est jamais implicite ; sa cible et la commande distante éventuelle
sont affichées sur stderr, sans confirmation. Le nombre de lignes doit être un entier
strictement positif. Codes de sortie : `2` pour les arguments invalides, `1` pour les
erreurs de découverte/résolution ; sinon, le statut du client SSH est conservé.

Avec deux services et l'action `db`, les deux aliases sont résolus avant de lancer
les connexions. Les tunnels restent au premier plan ; Ctrl+C les ferme ensemble.
Si l'un se termine ou échoue, l'autre est fermé et le statut du premier tunnel
terminé est conservé. OpenSSH reçoit `-N` et `ExitOnForwardFailure=yes` ; les sessions
ne se détachent pas et n'utilisent pas de connexion multiplexée. Les ports locaux
des deux configurations `LocalForward` doivent être distincts.

La source de vérité est `~/.ssh/config`. Le script découvre les aliases littéraux des
directives `Host` (plusieurs aliases par ligne possibles), sans mapping. Il cherche
`<service>-<environnement>` et `api<service>-<environnement>`, avec `-db-tunnel` pour
`db`. Deux candidats provoquent une erreur qui les liste : utiliser alors le préfixe
complet, par exemple `appssh apiexemple -p`. `--resolve` affiche les deux familles si
elles existent ; `--services` est une liste indicative, pas un mapping de résolution.

Les `Include` globaux sont parcourus récursivement : chemins absolus, `~/`, chemins
relatifs à `~/.ssh`, guillemets, commentaires et globs. Les répétitions d'aliases sont
dédupliquées ; la profondeur est limitée à 16 pour détecter les cycles. Placer les
`Include` définissant des aliases avant les blocs `Host`/`Match`, ou sous `Host *` seul.
Les `Include` conditionnels sont ignorés avec un avertissement. Les expansions `~autre`
et les expressions avancées de chemins ne sont pas prises en charge ; les fichiers
système `/etc/ssh/ssh_config` ne sont pas énumérés. Les aliases reconnus sont des noms
littéraux ASCII alphanumériques avec `.`, `_` ou `-`.

Les règles `Host *`, les wildcards et les motifs négatifs ne créent aucun alias dans
la découverte. Un alias littéral exclu par une négation dans sa propre directive
`Host` est ignoré. Le script n'utilise pas `ssh -G` comme preuve d'existence : OpenSSH
produit aussi une configuration pour des noms non déclarés. La configuration finale
(options, `Match`, proxy, etc.) reste interprétée par OpenSSH lors de `exec ssh`.
`appssh` utilise directement ce client ; le wrapper interactif `ssh.sh` n'est pas injecté.
Les modules locaux `appssh` et `ssh` sont explicitement exclus du payload envoyé par
le wrapper SSH, même s'ils sont sélectionnés dans `ssh.modules`.

Pour ajouter une action distante, ajouter son nom aux actions acceptées dans le parsing
de `appssh.sh`, une fonction sœur de `run_logs`, puis une branche dans le dispatch final.
Construire une commande fixe, valider ses paramètres et terminer par `exec ssh` ; aucune
modification de la découverte des services n'est nécessaire.

## Requirements

bash or zsh, git, curl (for update check).

## Tests / CI

Zero-dependency test harness in `test/` (no bats, no install needed):

```bash
bash test/run.sh             # fonctions, une par une
zsh test/run.sh
bash test/parcours.sh bash   # parcours essentiels, dans de vraies sessions
bash test/parcours.sh zsh
```

CI (`.github/workflows/ci.yml`) runs `shellcheck`, `zsh -n` and both suites under both shells, on Linux and macOS, on every push/PR. Quality rules and limits: `STANDARDS.md`.

## Version

See `VERSION` file.
