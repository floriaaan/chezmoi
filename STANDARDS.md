# Standards du projet

Ce que chaque modification doit respecter. Outil interne d'équipe, utilisé sur macOS (zsh, bash 3.2), Windows/WSL et serveurs via ssh. Priorité : la fiabilité.

## À ne pas changer

- Noms et options des commandes, alias et réglages.
- Aucune installation requise : bash 3.2, zsh, outils POSIX et `git` seulement.
- Format des fichiers de l'utilisateur : `~/.config/chezmoi/config`, historique, `~/.zdirs`.
- `gtag` : la touche Entrée vaut oui.

## Fiabilité

| Standard | Contrôle |
|---|---|
| Les 8 parcours essentiels passent en session réelle, bash et zsh | `bash test/parcours.sh bash` et `zsh` |
| Les tests unitaires passent, bash et zsh, Linux et macOS | `bash test/run.sh`, `zsh test/run.sh`, CI |
| 0 avertissement ; toute exception est justifiée sur sa ligne | `shellcheck -S warning -s bash *.sh test/*.sh`, `zsh -n` |
| Rien n'est supprimé ni remplacé avant l'accord de l'utilisateur ; sans réponse possible, c'est non | parcours `gtag`, `ports`, `extract` |
| Un fichier de l'utilisateur est écrit à côté puis renommé, jamais modifié sur place | tests `z`, `config` |

## Sécurité

- Un texte venu d'ailleurs (dossier, branche, contexte docker, réponse réseau) n'est jamais recopié dans `PS1`/`PROMPT` : il est rangé dans une variable `_PV_*` par `_prompt_clean`, et le prompt n'en contient que la référence. Voir l'en-tête de cette section dans `prompt.sh`.
- Les appels git du prompt passent par `_prompt_git` : surveillance de fichiers, hooks, filtres définis par le dépôt et téléchargements désactivés, index jamais verrouillé.
- Ni secret ni nom réel (client, projet, machine) dans le dépôt : il est public.
- Fichiers personnels créés en lecture par leur seul propriétaire (600).
- CI : actions figées par empreinte, jeton en lecture seule.

## Vitesse

Mesurée sur une machine Linux ; comparer avant/après sur la même machine.

| Mesure | Limite |
|---|---|
| Ouverture d'un terminal | 40 ms |
| Retour du prompt (thème `floriaaan`, dans un dépôt git) | zsh 16 ms, bash 25 ms |
| Préparation locale d'une connexion ssh | 15 ms |
| Configuration envoyée par ssh | 22 630 octets |

## Pièges connus

- zsh ne découpe pas `$VAR` sur les espaces : pas de `for x in $LISTE` sans `emulate -L bash`.
- zsh réserve `path`, `status` et `functions` ; il ne connaît ni `${!tableau[@]}` ni `PROMPT_COMMAND` (utiliser `add-zsh-hook precmd`).
- `emulate` n'existe que sous zsh : écrire `[ -n "$ZSH_VERSION" ] && emulate -L bash`.
- Dans le prompt, éviter `$(...)` : un processus de plus à chaque affichage. Rendre le résultat dans une variable.
- Les commentaires sont retirés de ce qui part par ssh : ils peuvent être aussi longs que nécessaire, mais pas de ligne commençant par `#` dans un texte multi-ligne. L'indentation est retirée aussi.
