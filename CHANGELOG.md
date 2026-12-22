# Changelog

Toutes les évolutions notables de ce dépôt sont consignées ici, au format
[Keep a Changelog](https://keepachangelog.com/fr/1.1.0/), versionné selon
[SemVer](https://semver.org/lang/fr/).

Les dépôts consommateurs appellent ces workflows par le tag mobile `v1`, qui
suit la dernière version `v1.x.y` publiée. Lire une entrée ci-dessous, c'est
donc lire un changement qui s'applique à tout le parc.

Ce changelog a été reconstitué le 2026-09-18 à partir des tags et des PR
mergées. Les versions antérieures à `v1.0.0` n'ont jamais été taguées : la
mutualisation des workflows a commencé en juillet 2026 et la série git démarre
au 2026-09-14.

## [Non publié]

## [v1.16.0] - 2026-12-22

### Ajouté

- `promote-image.yml`, entrée `with-trivy` (activée par défaut) : permet de sauter le scan Trivy pour une image dont le build le saute déjà. Sans elle, une image en fin de vie dont le build tourne avec `with-trivy: false` échouait à chaque promotion. Aucun changement pour les appelants qui ne passent pas l'entrée.

## [v1.15.1] - 2026-12-17

### Corrigé

- `php-tests.yml`, `php-tests-db.yml`, `js-tests.yml` : l'étape "Commit coverage badge" se rebase sur la branche avant de pousser (3 essais). Quand JS et PHP publient leur badge sur le même push, le second était refusé (non-fast-forward) et le workflow échouait alors que les tests passaient. L'action `stefanzweifel/git-auto-commit-action` n'est plus utilisée.

## [v1.15.0] - 2026-12-16

### Ajouté

- `release-tag.yml`, entrée `hotfix-input` (désactivée par défaut) : une PR étiquetée `hotfix` déclenche le workflow de build avec `hotfix=true`, pour construire l'image au tag au lieu de la promouvoir depuis la préproduction. Un hotfix part de `main` : la promotion le refuserait (garde-fou). Exemple de branchement dans le README, section `promote-image.yml`.
- `scripts/ci/test-release-tag-hotfix.sh` : rejoue l'étape de déclenchement avec un faux `gh` (5 cas), appelé par `ci.yml`.

## [v1.14.3] - 2026-12-16

### Documentation

- `README.md`, section `validate-pr.yml` : les entrées `auto-label`, `prefix-map`, `integration-branch` et `label-ranking` n'existent pas sur ce workflow (elles sont passées à `validate-pr-labelled.yml` en v1.4.0). Elles sont retirées de la table, et l'exemple `auto-label: true` est remplacé par le renvoi vers `validate-pr-labelled.yml`, seul workflow qui pose le label avant le contrôle.
- `scripts/registre/README.md` : la commande `kubectl set image` pour épingler un digest est remplacée par le renvoi au dépôt d'infrastructure GitOps, qui déploie.

## [v1.14.2] - 2026-12-14

### Corrigé

- `promote-image.yml` : `badges/` rejoint les exclusions par défaut du garde-fou. Le badge
  de couverture est poussé sur `main` seulement et n'entre pas dans l'image : un écart limité
  au badge ne bloque plus la promotion.

## [v1.14.1] - 2026-12-14

### Corrigé

- `release-tag.yml` : si des commits ne touchant que `badges/` ont été poussés sur `main`
  entre la fusion et la release (badge de couverture), le workflow repart de `origin/main`
  au lieu de voir son push de changelog refusé. Tout autre commit intercalé, ou un `main`
  réécrit, arrête la release avec un message clair, avant tout tag. Test :
  `scripts/ci/test-release-tag.sh`, rejoué en CI.

## [v1.14.0] - 2026-12-09

### Ajouté

- `docker-build.yml` : secret optionnel `build-secrets` (une ligne `id=valeur` par secret),
  passé aux deux builds par les secrets BuildKit. Permet de télécharger au build un composant
  sous licence sans que la clé entre dans l'image ni dans la provenance.

## [v1.13.1] - 2026-12-09

### Corrigé

- `gitops-image.yml`, mode `pr` : un run interrompu entre le push de la branche
  `gitops/...` et la création de la PR laissait une branche sans PR, et la
  relance se terminait en succès sans l'ouvrir. La relance vérifie maintenant
  par l'API qu'une PR existe pour cette branche (ouverte, fusionnée ou fermée)
  et l'ouvre sinon. Une PR fermée n'est pas rouverte. Effet pour les dépôts
  consommateurs : aucun changement d'entrée, la GitHub App lit déjà les PR.

## [v1.13.0] - 2026-12-08

### Ajouté

- `promote-image.yml` : nouveau workflow réutilisable qui promeut en
  production l'image validée en préproduction, **sans la reconstruire**. Au
  tag `vX.Y.Z`, il lit l'empreinte inscrite dans l'overlay de préproduction du
  dépôt d'infrastructure (GitHub App de `gitops-image.yml`, en lecture), vérifie
  que le commit construit porte le même code que le tag (hors `CHANGELOG.md` et
  `.github/`), scanne l'empreinte avec Trivy, pose le tag d'image `X.Y.Z` sur
  cette même empreinte et la rend en sortie `digest` pour `gitops-image.yml`.
  Effet pour les dépôts consommateurs : aucun tant qu'ils ne l'appellent pas.
  Pour l'adopter, le job de build ne tourne plus sur tag (README, section
  `promote-image.yml`).
- CI du dépôt : job `tests`, qui rejoue la lecture de l'empreinte et le
  garde-fou de `promote-image.yml` (`scripts/ci/test-promote-image.sh`).

## [v1.12.0] - 2026-12-07

### Ajouté

- `gitops-image.yml` : écriture dans le dépôt d'infrastructure par une
  **GitHub App** de l'organisation (secret `app-private-key`, entrée
  `app-client-id` lue par défaut dans la variable `GITOPS_APP_CLIENT_ID`, de
  dépôt ou d'organisation). Jeton d'installation d'une heure, restreint au
  dépôt d'infrastructure et à `contents` et `pull-requests` en écriture,
  commits signés `<app>[bot]`. Effet pour les dépôts consommateurs : aucun,
  `infra-token` reste accepté.

### Déprécié

- `gitops-image.yml` : `infra-token` n'est plus requis. Il sert encore en
  l'absence de `app-private-key`, avec un avertissement dans le run.

## [v1.11.0] - 2026-12-07

### Ajouté

- `gitops-image.yml` : nouveau workflow réutilisable qui inscrit l'empreinte
  d'une image publiée dans un dépôt d'infrastructure GitOps. Il appelle le
  script de ce dépôt, puis pousse un commit (préproduction) ou ouvre une PR
  (production) selon sa réponse, et notifie Teams. La CI d'une application
  ne détient ainsi aucun identifiant de cluster : c'est l'outil GitOps qui
  déploie. Effet pour les dépôts consommateurs : aucun tant qu'ils ne
  l'appellent pas. Il consomme la sortie `digest` de `docker-build.yml`
  publiée en v1.9.0.

## [v1.10.0] - 2026-12-07

### Modifié

- `docker-build.yml` : **le tag `latest` n'est plus publié**, ni par la ligne
  explicite ni par l'ajout automatique de `metadata-action` (`flavor:
  latest=false`). La politique de rétention le retirait à chaque passage. Un
  workload sur `:latest` doit passer sur une version ou un digest : son tag
  `latest` ne sera plus mis à jour.

### Corrigé

- `docker-build.yml` : le binaire Trivy n'est plus mis en cache par
  `trivy-action` (`cache: false`). Restauré sur un runner dont le dossier de
  travail est à une autre profondeur, il atterrissait hors du `PATH` et le scan
  échouait (`trivy: command not found`). La base de vulnérabilités reste en
  cache.
- `scripts/registre/registre-references.sh` : les conteneurs d'init des
  CronJob sont lus. Mode strict (`REGISTRE_STRICT=1`) qui échoue quand une
  lecture `kubectl get` échoue, au lieu de rendre une liste vide.
- `scripts/registre/registre-retention.sh` : lit les clusters en mode strict.
  Un cluster qui tombait entre le contrôle des droits et la lecture passait
  pour un cluster sans déploiement, et ses tags partaient. Un digest déployé
  ou déclaré qu'aucun tag ne désigne plus est signalé SANS TAG, avec ses
  workloads. Un digest de manifeste d'architecture (contenu dans un index) est
  reconnu sous les tags de son index, et protège donc la version qui le porte.

### Documentation

- README, section "Choix du runner" : avec l'offre GitHub Free, les variables
  d'organisation (`CI_RUNNER_LABELS`, `CI_BUILD_RUNNER_LABELS`) ne sont pas
  transmises aux dépôts privés. Le parc privé suivait le repli écrit en dur,
  ce que masquait l'égalité des deux valeurs. La bascule passe par une
  variable de dépôt.
- `scripts/registre/README.md` : objets du cluster non lus (ReplicaSets
  d'historique, Jobs, Pods sans contrôleur), cas SANS TAG, phrase sur le cas
  SANS VERSION corrigée.

## [v1.9.0] - 2026-12-02

### Ajouté

- `docker-build.yml` : le défaut de l'entrée `runner` lit d'abord la variable
  d'organisation `CI_BUILD_RUNNER_LABELS`, puis `CI_RUNNER_LABELS`, puis le
  runner self-hosted du Groupe. Les builds d'image peuvent ainsi partir sur des
  runners dédiés pendant que les autres jobs restent sur `CI_RUNNER_LABELS`,
  par exemple sur GitHub-hosted sans que les builds consomment le quota de
  minutes. Comportement inchangé tant que la variable n'existe pas. Aucun
  appelant n'a à être modifié.
- `docker-build.yml` : sortie `digest`, le digest de l'image publiée (vide si
  `push` vaut `false`). Un appelant peut déployer par digest, la seule
  référence qu'un run suivant ne peut pas réécrire. Le résumé du run donne
  l'image, son digest, ses tags et la référence `image@sha256:...` à déployer.
- `docker-build.yml` : entrée `provenance-mode` (`min` par défaut, ou `max`)
  pour le niveau de l'attestation de provenance. Le défaut reproduit
  `provenance: true`. Une valeur inconnue fait échouer le job avant le build.
- `scripts/registre/registre-retention.sh` : applique une politique de
  rétention à un dépôt Docker Hub qui ne garde que `dev` et les versions : les
  5 dernières de la majeure en cours, la dernière de chaque majeure précédente,
  et celles qui portent un digest déployé. Tout le reste est retiré, tags de
  commit et autres pointeurs (`latest`, `prod`, tags d'essai) compris. Un tag
  encore déployé n'est jamais retiré : il est signalé comme bloqué, avec les
  workloads à repasser sur une version ou un digest. Un digest déployé
  qu'aucune version ne porte garde aussi ses tags, pour ne jamais devenir un
  manifeste sans tag. Chaque seuil se règle. Le script s'arrête si un cluster
  ne peut pas être lu entièrement, puis confie la suppression à
  `registre-purge.sh`, en simulation par défaut.
- `scripts/registre/registre-purge.sh` : option `--connus-fichier`, la liste
  des tags vus par l'appelant. Un tag absent de cette liste est gardé :
  `registre-retention.sh` la passe, pour qu'une version publiée pendant son
  calcul ne soit pas retirée.
- `scripts/registre/registre-tag-digest.sh` : pose un tag sur une image
  existante en republiant son manifeste à l'identique, et vérifie que le tag
  rend le même digest. Sert à donner une version à une image déployée qui n'en
  a pas.

### Modifié

- `docker-build.yml` : le script de smoke test reçoit l'image à tester en
  premier argument, en plus de `CI_IMAGE`. Les scripts qui prennent l'image sur
  la ligne de commande s'utilisent sans adaptation. Ceux qui ignorent leurs
  arguments ne voient aucune différence.

### Corrigé

- `scripts/registre/registre-references.sh` : une image déployée par digest
  (`depot@sha256:...` ou `depot:tag@sha256:...`) rendait un morceau de
  l'empreinte au lieu du tag. Le script rend désormais le tag s'il y en a un,
  et le digest sur une ligne `sha256:...`, que `registre-purge.sh` ignore.
- `scripts/registre/` : le mot de passe Docker Hub et les jetons ne passent
  plus en argument de `curl` (lisibles par tout utilisateur de la machine avec
  `ps`), mais par son fichier de configuration (`-K`) et par l'entrée standard.

### Documentation

- README, section "Choix du runner" : variable `CI_BUILD_RUNNER_LABELS`, ordre
  de repli, `needs:` pour construire après les tests. Exemple de déploiement
  par digest.
- `scripts/registre/README.md` : politique de rétention, tags bloqués et sans
  version, règle des tags immuables étendue aux versions candidates et route
  d'API qui l'active réellement.

## [v1.8.4] - 2026-10-22

### Corrigé

- `auto-label.yml` : la PR d'intégration (`dev` vers `main`) retrouve les PR
  qu'elle transporte même quand elles ont été fusionnées en **rebase**. Le
  workflow ne lisait que les numéros écrits dans les titres de commit (commit de
  merge, ou suffixe `(#N)` après un squash) : un rebase conserve les titres
  d'origine, aucune PR n'était trouvée, aucun label n'était posé et le contrôle
  des conventions échouait à chaque intégration avec « Requires exactly 1 of ».
  Les commits sans numéro sont désormais rattachés à leur PR par l'API GitHub
  (`listPullRequestsAssociatedWithCommit`), limitée aux PR fusionnées dans la
  branche d'intégration. Effet pour les dépôts consommateurs : plus de label à
  poser à la main après un rebase ; aucun changement pour les modes merge et
  squash.

## [v1.8.3] - 2026-10-21

### Corrigé

- `docker-build.yml` : le cache de la base Trivy passe de `~/.cache/trivy` à
  `${{ runner.temp }}/trivy`. `trivy-action` transmet `cache-dir` tel quel à
  `TRIVY_CACHE_DIR`, sans développer `~` : Trivy créait un dossier `~` dans
  l'espace de travail, et l'étape de publication, qui reconstruit depuis ce
  contexte, l'embarquait dans l'image si le `.dockerignore` du dépôt ne
  l'excluait pas (1,6 Go dans une image). Le
  fichier `trivyignores` écrit par l'action est aussi retiré avant la
  publication. Effet pour les dépôts consommateurs : images plus légères au
  prochain build, sans changement de leur côté.

## [v1.8.2] - 2026-09-30

### Documentation

- README, "Jobs écrits directement dans un dépôt" : corrige le diagnostic.
  GitHub ne refuse pas le contexte `vars` dans `runs-on` (la table officielle
  des contextes le liste, et un `vars` nu y fonctionne, vérifié par de vrais
  runs) ; ce qui est refusé est l'appel `fromJSON(vars....)` à cet endroit.
  Le motif matrice du parc reste inchangé : la valeur est une liste de labels,
  qu'un `vars` nu ne sait pas porter.
- Discrétion du dépôt public, suite : les exemples de `stack` de
  `debt-report.yml` et du README ne reprennent plus une stack réelle du parc,
  et les commentaires de `docker-build.yml` et du README des scripts de
  registre ne nomment plus de dépôt privé, et le nom du référentiel d'audit
  interne n'apparaît plus (« audit interne » suffit au lecteur public).

## [v1.8.1] - 2026-09-30

### Modifié

- README et CHANGELOG : retrait des informations d'exploitation interne
  (situation du parc, référence au dépôt d'infrastructure et à
  sa documentation, commande d'état du parc de runners). Ce dépôt est public :
  il documente le mécanisme, pas la situation du parc. L'exploitation du
  runner self-hosted est documentée en interne.

## [v1.8.0] - 2026-09-29

### Modifié

- Le défaut de l'entrée `runner` de tous les workflows réutilisables lit la
  variable d'organisation `CI_RUNNER_LABELS`, et se rabat sur
  `["self-hosted","Linux","X64","pilot"]` si elle est absente. Basculer tout
  le parc entre runner self-hosted et GitHub-hosted devient une commande
  (`gh variable set CI_RUNNER_LABELS --org Extern-SN ...`), sans commit ni
  déplacement de tag. Une variable de dépôt du même nom surcharge celle de
  l'organisation pour un seul dépôt. Comportement inchangé à la publication :
  la variable vaut le défaut précédent.

- `ci-security.yml` : l'installation de zizmor par `pip install --user`
  retente avec `--break-system-packages` quand le Python système est protégé
  par la PEP 668 (Debian 12, Ubuntu 23.04+), au lieu d'échouer sur un runner
  self-hosted sans pipx.

### Documentation

- README, section "Choix du runner" : procédure de bascule, surcharge par
  dépôt, repli, motif matrice pour les jobs écrits directement dans un dépôt
  (le contexte `vars` est refusé dans `runs-on`), absence de repli automatique.
- README, "Triggers recommandés" : filtre des changements de documentation
  (`**/*.md`, `docs/**`, `badges/**`, `LICENSE`) et `concurrency` pour les
  workflows de validation, avec les workflows à ne pas filtrer.

## [v1.7.0] - 2026-09-28

### Ajouté

- Tous les workflows réutilisables acceptent une entrée `runner`, dépliée par
  `fromJSON`, dont le défaut cible le runner self-hosted du Groupe
  (`["self-hosted","Linux","X64","pilot"]`). Les dépôts appelants basculent
  au déplacement du tag `v1`, sans modification chez eux. Passer
  `runner: '"ubuntu-22.04"'` force un runner GitHub-hosted.

- Chaque workflow vérifie la présence des outils dont il a besoin (`gh`, `git`,
  `docker`, `shellcheck`, `python3`) et échoue avec un message nommant ce qui
  manque, plutôt que sur un `command not found` en cours de job. Un runner
  self-hosted ne garantit rien de préinstallé, contrairement aux images
  GitHub-hosted.

### Modifié

- `ci-security.yml` n'exige plus de droit root : actionlint est installé dans
  `$RUNNER_TEMP/bin` ajouté à `$GITHUB_PATH` au lieu d'un `sudo mv` vers
  `/usr/local/bin`, et zizmor via `pipx` s'il est présent, sinon
  `pip install --user`. L'ancien `pipx install` sec supposait pipx préinstallé,
  ce que seules les images GitHub-hosted garantissent.

- `docker-build.yml` : l'option `free-disk-space` ne lance ses `sudo rm` de
  `/usr/share/dotnet`, `/usr/local/lib/android` et `/opt/ghc` que sur un runner
  GitHub-hosted (`runner.environment`). Ces chemins n'existent que dans leurs
  images, et effacer des dossiers système d'une machine partagée et durable n'a
  pas le même sens qu'effacer ceux d'une VM jetable. Sur self-hosted, un
  `docker image prune` / `builder prune` rend la place sans toucher au système.

### Sécurité

- `ci.yml`, `self-pr.yml` et `self-release.yml` — les workflows propres à ce
  dépôt **public** — restent sur `ubuntu-22.04` et passent explicitement
  `runner: '"ubuntu-22.04"'` à leurs appels internes : un runner self-hosted ne
  doit jamais exécuter le code d'une PR venant d'un fork. Le groupe de runners
  de l'organisation n'autorise d'ailleurs pas les dépôts publics
  (`allows_public_repositories: false`). Les dépôts appelants du parc sont tous
  privés et ne sont pas concernés.

## [v1.6.0] - 2026-09-18

### Ajouté

- `validate-pr.yml` : entrée `changelog-file`. Quand elle est renseignée, la PR doit
  porter elle-même la section de la version que son merge publiera, et le contrôle
  dit quel numéro écrire si elle manque. Transmise par
  `validate-pr-labelled.yml`.

### Modifié

- `release-tag.yml` ne promeut plus rien quand le changelog porte déjà la section de
  la version : il lit son corps pour les notes de release, sans commit ni push. La
  publication cesse alors de dépendre d'un droit d'écriture sur la branche par
  défaut, que toute branche protégée refuse.

  C'est la sortie du défaut qui a coûté quatre publications manuelles le
  2026-09-18, chacune passant par une PR de deux lignes. Les dépôts qui laissent
  leur section « Non publié » gardent le comportement d'origine : le mode n'est pas
  déclaré, il est déduit du fichier.

  Cette version est la première à se publier par ce chemin : la section que vous
  lisez a été écrite dans la PR qui l'apporte.

## [v1.5.0] - 2026-09-18

### Ajouté

- `scripts/labels/creer-labels.sh` : pose les cinq labels de release du Groupe sur
  un dépôt, en simulation par défaut. Sans eux, Dependabot ouvre des PR sans label,
  qu'`auto-label` ne rattrape pas et que `validate-pr` refuse. Les six dépôts du
  parc vérifiés le 2026-09-18 n'avaient que `feature`.
- `ci.yml` : shellcheck couvre désormais tous les scripts, et non le seul
  répertoire `registre`.

## [v1.4.0] - 2026-09-18

### Ajouté

- `validate-pr-labelled.yml` : pose le label de release puis contrôle les
  conventions, dans cet ordre. C'est la forme sous laquelle l'entrée `auto-label`
  de #22 est livrée, après que la version mergée s'est révélée imposer
  `pull-requests: write` à tous les appelants de `validate-pr.yml`.
- `validate-pr.yml` : entrée `enforce-naming-on-bots`, et exemption par défaut des
  PR d'automates (#29).

### Corrigé

- `validate-pr.yml` redevient strictement en lecture seule. GitHub valide les
  permissions des jobs imbriqués à la création du run, avant tout `if` : le job de
  pose optionnel ajouté par #22 faisait échouer au démarrage, sans job ni log
  exploitable, tout appelant n'accordant que `pull-requests: read`, ce qui est le
  cas des dix-huit dépôts en cours de mise en conformité.
- L'appel local ajouté par #22 faisait échouer `ci-security` sur le dépôt lui-même,
  qui s'audite au seuil `low` : la dérogation motivée `self-repository` manquait.
- Montée des actions officielles : `actions/checkout` 5 vers 7,
  `actions/setup-python` 6 vers 7, `codecov/codecov-action` 5.5.5 vers 7.1.0
  (#25, #24, #26). Ces trois majeures correspondent au passage à Node 24, déjà
  engagé par #19.
- Les cinq labels de release de la convention du Groupe n'existaient pas tous sur
  ce dépôt : `chore`, `hotfix` et `breaking` manquaient, et `validate-pr` échouait
  donc sur des PR par ailleurs conformes. Créés le 2026-09-18.

## [v1.3.1] - 2026-09-18

### Corrigé

- `validate-pr.yml` : les PR d'automates échappent à la règle de nommage de
  branche, par la nouvelle entrée `enforce-naming-on-bots` (défaut `false`).
  Dependabot nomme ses branches `dependabot/github_actions/...` et ne se
  configure pas sur ce point ; le kit de remédiation posant `dependabot.yml` en même temps
  que ce contrôle, toute PR de mise à jour de dépendance partait rouge pour un
  nom que personne ne peut changer. Le label de release reste exigé.

## [v1.3.0] - 2026-09-18

### Ajouté

- Le dépôt applique désormais à lui-même la chaîne qu'il fournit au parc :
  `ci.yml` (audit des workflows, contrôle des scripts et du contrat de
  documentation), `validate-pr.yml` et `release-tag.yml` en appelants.
- `release-tag.yml` : entrée `major-alias`, qui repositionne le tag majeur
  mobile (`v1`) sur la version qui vient d'être publiée. Sans elle, ce
  déplacement est une manœuvre manuelle, et une manœuvre manuelle finit par ne
  pas être faite : le 2026-09-18, `v1` pointait encore six commits en arrière,
  et aucun dépôt du parc ne recevait les correctifs publiés la veille.
- `CHANGELOG.md`, `SECURITY.md`, `.gitignore` et `dependabot.yml`, ce dernier
  parce qu'une action épinglée par SHA ne reçoit plus ses correctifs de sécurité
  sans mise à jour explicite.

### Corrigé

- L'exemple d'appel d'`auto-label.yml`, dans le README comme dans l'en-tête du
  workflow, n'accordait que `pull-requests: write`. Un bloc `permissions` sur un
  job met à `none` tout ce qu'il ne nomme pas, et le workflow appelé exige
  `contents: read` : tout consommateur suivant l'exemple échouait **au
  démarrage**, sans job créé et sans log exploitable.
- `persist-credentials: false` sur les `actions/checkout` qui n'ont pas besoin
  d'écrire (zizmor `artipacked`, 7 occurrences).
- `php-tests-db.yml` : image de service de base de données épinglée (zizmor
  `unpinned-images`).
- `self-security.yml` : syntaxe d'appel interne `$/...` (zizmor
  `self-repository`).

## [v1.2.0] - 2026-09-15

### Ajouté

- `release-tag.yml` : deux garde-fous après deux releases erronées. Une PR sans
  label de version fait échouer le workflow au lieu d'être traitée comme un
  correctif ; une section de changelog promue sans contenu le fait échouer avant
  tout commit, tag ou release (#13).

### Corrigé

- `ci-security.yml` : zizmor tourne même quand actionlint relève un constat, les
  deux outils étant indépendants (#14).

## [v1.1.0] - 2026-09-15

### Ajouté

- `ci-security.yml` : audit des workflows GitHub Actions par actionlint et
  zizmor, et épinglage de l'action de pose de labels (#12).

## [v1.0.0] - 2026-09-14

Première version taguée de la chaîne mutualisée.

### Ajouté

- `validate-pr.yml` et `auto-label.yml` mutualisés : contrôle du nommage de
  branche et du label de release, pose du label depuis le préfixe de branche.
- `release-tag.yml` : promotion de la section « Non publié » du changelog et
  publication d'une GitHub Release en plus du tag (#11).
- `release-tag.yml` mutualisé en workflow réutilisable, corrigeant le bug du
  premier tag (#10).
- `php-lint.yml` (phpstan) et `python-tests.yml` (lint + pytest avec cache pip)
  (#5, #7).
- `docker-build.yml`, `php-tests.yml`, `php-tests-db.yml` et `js-tests.yml`,
  socle initial de la chaîne.

### Corrigé

- Cache Composer inopérant, couverture pcov conditionnelle, épinglage de
  `trivy-action` (#4, #6).
- Tag SHA désactivé par défaut, qui encombrait le registre (#1).
