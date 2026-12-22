# Extern SN Reusable Workflows

Workflows GitHub Actions réutilisables pour tous les services Extern SN.

> **Le runner de tout le parc se choisit à un seul endroit : la variable
> d'organisation `CI_RUNNER_LABELS`** (depuis `v1.8.0`). Basculer tout le parc
> entre runner self-hosted et GitHub-hosted, c'est une commande, sans aucun
> commit. Voir [Choix du runner](#choix-du-runner-entrée-runner).

## Workflows disponibles

| Fichier | Description |
|---------|-------------|
| `docker-build.yml` | Build Docker + Trivy + push avec attestations |
| `gitops-image.yml` | Inscription de l'empreinte d'une image publiée dans un dépôt d'infrastructure GitOps |
| `promote-image.yml` | Promotion en production de l'image validée en préproduction, sans reconstruction |
| `php-tests.yml` | Tests PHPUnit (sans base de données) |
| `php-tests-db.yml` | Tests PHPUnit avec service de base de données |
| `js-tests.yml` | Tests JavaScript/TypeScript avec couverture |
| `python-tests.yml` | Lint + tests Python (pytest) avec cache pip |
| `release-tag.yml` | Tag SemVer au merge sur `main`, changelog et GitHub Release |
| `validate-pr.yml` | Contrôle du nommage de branche et du label de release |
| `auto-label.yml` | Pose du label de release depuis le préfixe de branche |
| `validate-pr-labelled.yml` | Pose du label **puis** contrôle des conventions, dans cet ordre |
| `php-lint.yml` | Analyse statique PHP (phpstan) |
| `ci-security.yml` | Audit des workflows GitHub Actions (actionlint + zizmor) |
| `debt-report.yml` | Rapport récurrent de dette technique pour les stacks LEGACY ou EOL |

## Scripts d'entretien

Outils de parc, exécutés à la main, hors CI.

| Dossier | Description |
|---------|-------------|
| `scripts/registre/` | Inventaire, purge et politique de rétention des tags d'un dépôt Docker Hub, liste de conservation construite sur les clusters |
| `scripts/labels/` | Pose les cinq labels de release du Groupe sur un dépôt, à l'adoption de la chaîne |

### scripts/labels/creer-labels.sh

```bash
scripts/labels/creer-labels.sh <owner>/<depot>             # simulation
scripts/labels/creer-labels.sh <owner>/<depot> --execute   # crée ce qui manque
```

À lancer **à l'adoption de la chaîne**, avant la première PR. `validate-pr` exige
exactement un des cinq labels de release, et `release-tag` s'en sert pour décider du
chiffre à incrémenter.

> **Pourquoi ce n'est pas facultatif.** `auto-label.yml` s'en sort sans, l'API GitHub
> créant le label au moment de le poser. **Dependabot, lui, ignore un label absent** :
> sa PR arrive sans label et `validate-pr` la refuse. Le kit de remédiation posant
> `dependabot.yml` en même temps que `validate-pr`, tout dépôt qui adopte la chaîne
> sans ses labels verra rougir ses PR de mise à jour de dépendance. Vérifié à l'API le
> 2026-09-18 sur six dépôts du parc : tous n'avaient que `feature`.

Le script est idempotent, ne supprime rien, et simule par défaut.

---

## docker-build.yml

```yaml
jobs:
  docker:
    uses: Extern-SN/github-workflows/.github/workflows/docker-build.yml@v1
    with:
      registry: docker.io                      # ou ghcr.io
      image-name: myorg/myapp
      build-args: |
        APP_ENV=prod
        API_BASE_URL=https://api.example.com
      push: ${{ github.ref == 'refs/heads/main' }}
      with-trivy: true
      notify-on-failure: true
      smoke-test-script: scripts/ci-smoke-test.sh
    secrets:
      registry-username: ${{ secrets.DOCKERHUB_USERNAME }}
      registry-token: ${{ secrets.DOCKERHUB_TOKEN }}
      failure-notification-webhook: ${{ secrets.FAILURE_NOTIFICATION_WEBHOOK }}
```

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_BUILD_RUNNER_LABELS`, sinon `CI_RUNNER_LABELS` | [Runner des builds d'image](#runner-des-builds-dimage--ci_build_runner_labels). Ne pas passer (sauf dépôt public) |
| `registry` | string | — | Registre cible |
| `image-name` | string | — | Nom image sans registre |
| `dockerfile` | string | `Dockerfile` | Chemin du Dockerfile |
| `context` | string | `.` | Contexte de build |
| `build-args` | string | `` | Arguments passés à `docker buildx` via `build-args` |
| `push` | bool | `true` | Pousser après les tests |
| `with-trivy` | bool | `true` | Scan CVE Trivy |
| `notify-on-failure` | bool | `false` | Envoie une notification webhook générique si le workflow échoue |
| `trivy-ignore-file` | string | `.trivyignore` | Fichier d'exceptions Trivy, passé à Trivy seulement s'il existe |
| `free-disk-space` | bool | `false` | Libère l'espace du runner avant le build. À activer pour une image volumineuse : Trivy exporte l'image dans `/tmp` avant de l'analyser, et le cumul image de base + image construite + cache de build + export remplit un runner standard |
| `with-sha-tag` | bool | `false` | Pousse en plus un tag portant le SHA court du commit. Désactivé par défaut : encombre le registre sans usage identifié |
| `smoke-test-script` | string | `scripts/ci-smoke-test.sh` | Script de smoke test exécuté si présent. Reçoit l'image à tester dans `CI_IMAGE` et en premier argument |
| `provenance-mode` | string | `min` | Attestation de provenance de l'image publiée : `min` ou `max` (détail complet du build). Toute autre valeur fait échouer le job avant le build |

**Secret optionnel `build-secrets`** : secrets de build BuildKit, une ligne `id=valeur` par
secret, lus dans le Dockerfile par `RUN --mount=type=secret,id=<id>`. Contrairement à un
`build-args`, la valeur n'entre ni dans les couches, ni dans l'historique de l'image, ni dans
l'attestation de provenance. Usage type : clé de licence d'un composant payant téléchargé au
build. Ce que l'étape télécharge reste dans l'image et dans le cache GHA du dépôt.

```yaml
    secrets:
      registry-username: ${{ secrets.DOCKERHUB_USERNAME }}
      registry-token: ${{ secrets.DOCKERHUB_TOKEN }}
      build-secrets: |
        licence=${{ secrets.LICENCE_COMPOSANT }}
```

**Outputs**

| Nom | Description |
|-----|-------------|
| `digest` | Digest de l'image publiée (`sha256:...`), vide si `push` vaut `false`. Repris aussi dans le résumé du run, sous la forme `registre/image@sha256:...` |

Déployer par digest plutôt que par un tag mobile, qu'un run suivant peut
réécrire :

```yaml
jobs:
  docker:
    uses: Extern-SN/github-workflows/.github/workflows/docker-build.yml@v1
    with:
      registry: docker.io
      image-name: myorg/myapp
    secrets:
      registry-username: ${{ secrets.DOCKERHUB_USERNAME }}
      registry-token: ${{ secrets.DOCKERHUB_TOKEN }}
  deploy:
    needs: docker
    # ...
    env:
      IMAGE_REF: docker.io/myorg/myapp@${{ needs.docker.outputs.digest }}
```

**Secrets**

| Nom | Requis | Description |
|-----|--------|-------------|
| `registry-username` | oui | Identifiant du registre |
| `registry-token` | oui | Token du registre |
| `failure-notification-webhook` | non | Webhook HTTP POST appelé à la fin du workflow si une étape a échoué et que `notify-on-failure` vaut `true` |

**Payload de notification**

Le webhook reçoit un JSON simple, volontairement agnostique du provider:

```json
{
  "status": "failure",
  "repository": "owner/repo",
  "ref": "dev",
  "workflow": "Docker Build & Push",
  "run_url": "https://github.com/owner/repo/actions/runs/123456789",
  "message": "Docker build workflow failed for owner/repo on dev"
}
```

---

## gitops-image.yml

Inscrit l'empreinte d'une image que `docker-build.yml` vient de publier (sa
sortie `digest`) dans un dépôt d'infrastructure GitOps. L'outil GitOps (Fleet,
Argo CD, Flux) déploie ensuite depuis le cluster : la CI de l'application ne détient aucun
identifiant de cluster, et Git sait quelle image tourne.

```yaml
jobs:
  docker:
    uses: Extern-SN/github-workflows/.github/workflows/docker-build.yml@v1
    with:
      registry: docker.io
      image-name: mon-org/mon-app
      push: ${{ github.event_name == 'push' }}
    secrets:
      registry-username: ${{ secrets.DOCKERHUB_USERNAME }}
      registry-token: ${{ secrets.DOCKERHUB_TOKEN }}

  gitops:
    needs: docker
    if: github.event_name == 'push' && github.ref == 'refs/heads/dev'
    uses: Extern-SN/github-workflows/.github/workflows/gitops-image.yml@v1
    with:
      infra-repository: mon-org/infra
      overlay: clusters/preprod/mon-app/app
      image: mon-org/mon-app
      digest: ${{ needs.docker.outputs.digest }}
    secrets:
      app-private-key: ${{ secrets.GITOPS_APP_PRIVATE_KEY }}
      teams-webhook: ${{ secrets.GITOPS_TEAMS_WEBHOOK }}
```

**Identité d'écriture : une GitHub App de l'organisation.** Le workflow
génère à chaque run un jeton d'installation valable une heure, restreint au
seul dépôt d'infrastructure et aux permissions `contents: write` et
`pull-requests: write`, révoqué en fin de job. Les commits portent le nom de
l'App (`<app>[bot]`), pas celui d'une personne. Mise en place, une fois par
organisation :

1. créer l'App (réglages de l'organisation, *Developer settings*, *GitHub
   Apps*) : privée, webhook désactivé, *Contents* et *Pull requests* en
   lecture et écriture ;
2. l'installer sur le seul dépôt d'infrastructure ;
3. variable `GITOPS_APP_CLIENT_ID` (Client ID de l'App, lue par défaut par
   l'entrée `app-client-id`) et secret `GITOPS_APP_PRIVATE_KEY` (clé privée),
   **dans chaque dépôt applicatif concerné**. Au niveau de l'organisation, ils
   ne servent que sur un plan payant : avec GitHub Free, secrets et variables
   d'organisation ne sont pas transmis aux dépôts privés (constaté le
   2026-12-08, le workflow les voit vides).

`infra-token` (jeton fixe) reste accepté pour ne pas casser un appelant
existant, mais il est déprécié : un jeton personnel dépend d'un compte, porte
son nom et expire.

Une application qui déploie en préproduction depuis `dev` et en production
depuis `main` déclare deux jobs `gitops`, un par branche, chacun avec
l'overlay de son environnement.

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `infra-repository` | string | requis | Dépôt d'infrastructure, `organisation/depot` |
| `infra-branch` | string | `main` | Branche suivie par l'outil GitOps |
| `overlay` | string | requis | Overlay Kustomize à faire avancer, relatif à la racine du dépôt d'infrastructure |
| `image` | string | requis | Nom de l'image tel que déclaré dans la section `images:` de l'overlay |
| `digest` | string | requis | Empreinte publiée, `sha256:<64 hexadécimaux>`. Un tag est refusé |
| `script` | string | `scripts/gitops/mettre-a-jour-image.py` | Script du dépôt d'infrastructure qui modifie l'overlay (contrat ci-dessous) |
| `kubectl-version` | string | `v1.31.13` | Version de kubectl, utilisée par le script pour vérifier le rendu |
| `app-client-id` | string | variable `GITOPS_APP_CLIENT_ID` (dépôt ou organisation) | Client ID de la GitHub App qui écrit dans le dépôt d'infrastructure. Ne pas passer |

**Secrets**

| Nom | Requis | Description |
|-----|--------|-------------|
| `app-private-key` | non (l'un des deux) | Clé privée de la GitHub App. Méthode recommandée : jeton d'une heure limité au dépôt d'infrastructure. Aucun accès à un cluster |
| `infra-token` | non (l'un des deux) | **Déprécié.** Jeton fixe limité au dépôt d'infrastructure, avec `contents: write` et `pull-requests: write`. Utilisé seulement sans `app-private-key`, avec un avertissement |
| `teams-webhook` | non | URL d'un webhook Workflows Microsoft Teams. Absent : pas de notification |

**Outputs** : `mode` (`direct` ou `pr`), `cluster`, `modifie` (`oui` ou `non`),
`url` (commit poussé ou pull request ouverte).

**Contrat du script.** Le workflow ne décide pas lui-même de ce qui est permis :
il appelle `python3 <script> <overlay> <image> <digest>` depuis la racine du
dépôt d'infrastructure, avec PyYAML et kubectl disponibles. Le script modifie
l'overlay et écrit sur sa sortie standard trois lignes `clé=valeur` :

| Clé | Valeurs | Effet dans le workflow |
|-----|---------|------------------------|
| `cluster` | nom du cluster | titre du commit, notification |
| `mode` | `direct` ou `pr` | `direct` : commit poussé sur `infra-branch`. `pr` : branche `gitops/<cluster>/<image>-<empreinte>` et pull request |
| `modifie` | `oui` ou `non` | `non` : l'overlay pointait déjà sur cette empreinte, rien n'est poussé |

Le script porte les règles de sécurité du dépôt d'infrastructure : refuser un
overlay qui n'est pas suivi, une image qui n'y est pas déjà déclarée, et
choisir `pr` pour un environnement qui exige une revue. Un code de sortie non
nul fait échouer le job.

**Comportement**

- En mode `direct`, un push refusé (une autre application a poussé entre-temps)
  repart de la tête distante et rejoue le script, trois fois au plus.
- En mode `pr`, une branche déjà présente pour la même empreinte signifie
  qu'un run précédent a ouvert la PR : rien n'est dupliqué.
- Le jeton n'est jamais persisté dans le checkout. Il passe par en-tête aux
  seules commandes qui écrivent.
- La notification Teams part quand l'overlay a changé, et en cas d'échec.
  Une notification refusée par le webhook ne fait pas échouer le job.

**Risque à connaître.** Sans protection de branche sur le dépôt
d'infrastructure, l'App (ou `infra-token`) peut techniquement pousser n'importe quel
contenu sur `infra-branch`, pas seulement une empreinte. Le limiter à ce seul
dépôt, et garder une revue (mode `pr`) pour la production.

---

## promote-image.yml

Promeut en production l'image **déjà validée en préproduction**, sans la
reconstruire. Au tag `vX.Y.Z`, le workflow lit l'empreinte que la
préproduction fait tourner, y pose le tag d'image `X.Y.Z` et la rend en sortie,
pour que `gitops-image.yml` l'inscrive dans l'overlay de production.
Reconstruire au tag donnerait une autre image que celle recettée (couches de
base et dépendances résolues à une autre date) : ce qui part en production
n'aurait jamais tourné nulle part.

Étapes, toutes bloquantes :

1. **Empreinte validée** : champ `digest` de l'entrée `images:` nommée `image`
   dans `kustomization.yaml` (ou `.yml`) de `source-overlay`, lu par l'API avec
   la GitHub App de `gitops-image.yml` (jeton en lecture). Jamais le tag `dev`
   du registre, qu'un push ultérieur déplace. Image absente, déclarée deux
   fois ou sans empreinte : échec.
2. **Commit construit** : étiquette `org.opencontainers.image.revision` de
   cette empreinte (plateforme `linux/amd64`), que pose `docker-build.yml`.
   Absente : échec.
3. **Garde-fou** : `git diff --quiet <commit construit> <tag> -- .
   ':(exclude)CHANGELOG.md' ':(exclude).github/' ':(exclude)badges/'`
   (exclusions par défaut de `garde-fou-exclusions`). Toute autre différence
   refuse la promotion, avec le `git diff --stat` dans le journal et le résumé
   du job : la préproduction ne porte pas ce qui est tagué. Rien n'est
   reconstruit en silence. Le diff compare des arbres : il fonctionne même
   quand la release vers `main` passe par une fusion squash.
4. **Scan Trivy** de l'empreinte, mêmes règles que `docker-build.yml`
   (CRITICAL et HIGH corrigibles bloquants, `trivy-ignore-file` s'il existe).
   `with-trivy: false` le saute, pour une image dont le build le saute déjà.
5. **Tag** : `docker buildx imagetools create -t <image>:X.Y.Z <image>@<empreinte>`,
   puis contrôle que le tag désigne exactement la même empreinte d'index. Un
   run relancé qui trouve le tag déjà posé sur cette empreinte ne le repose
   pas. Posé sur une autre empreinte : échec, rien n'est modifié.

`release-tag.yml` pousse le tag avec le jeton par défaut, qui ne déclenche pas
`on: push: tags`, puis lance le workflow de build du dépôt par
`workflow_dispatch` sur la référence du tag. Le workflow de l'application
sépare donc les deux cas par `github.ref_type` : build et préproduction sur
`dev`, promotion puis production sur tag.

```yaml
# .github/workflows/docker-build.yml du dépôt applicatif
on:
  push:
    branches: [dev]
  workflow_dispatch:   # lancé par release-tag.yml sur le tag vX.Y.Z

jobs:
  docker:
    if: github.ref_type == 'branch'   # plus de build sur tag
    uses: Extern-SN/github-workflows/.github/workflows/docker-build.yml@v1
    with:
      registry: docker.io
      image-name: mon-org/mon-app
    secrets:
      registry-username: ${{ secrets.DOCKERHUB_USERNAME }}
      registry-token: ${{ secrets.DOCKERHUB_TOKEN }}

  gitops-preprod:
    needs: docker
    if: github.ref == 'refs/heads/dev'
    uses: Extern-SN/github-workflows/.github/workflows/gitops-image.yml@v1
    with:
      infra-repository: mon-org/infra
      overlay: clusters/preprod/mon-app/app
      image: mon-org/mon-app
      digest: ${{ needs.docker.outputs.digest }}
    secrets:
      app-private-key: ${{ secrets.GITOPS_APP_PRIVATE_KEY }}

  promote:
    if: github.ref_type == 'tag'
    uses: Extern-SN/github-workflows/.github/workflows/promote-image.yml@v1
    with:
      registry: docker.io
      image-name: mon-org/mon-app
      infra-repository: mon-org/infra
      source-overlay: clusters/preprod/mon-app/app
      image: mon-org/mon-app
    secrets:
      app-private-key: ${{ secrets.GITOPS_APP_PRIVATE_KEY }}
      registry-username: ${{ secrets.DOCKERHUB_USERNAME }}
      registry-token: ${{ secrets.DOCKERHUB_TOKEN }}

  gitops-prod:
    needs: promote
    uses: Extern-SN/github-workflows/.github/workflows/gitops-image.yml@v1
    with:
      infra-repository: mon-org/infra
      overlay: clusters/prod/mon-app/app
      image: mon-org/mon-app
      digest: ${{ needs.promote.outputs.digest }}
    secrets:
      app-private-key: ${{ secrets.GITOPS_APP_PRIVATE_KEY }}
      teams-webhook: ${{ secrets.GITOPS_TEAMS_WEBHOOK }}
```

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public). Le runner doit disposer de `docker` (buildx) |
| `registry` | string | requis | Registre de l'image, comme pour `docker-build.yml` |
| `image-name` | string | requis | Nom de l'image sans le registre, comme pour `docker-build.yml` |
| `infra-repository` | string | requis | Dépôt d'infrastructure, `organisation/depot` |
| `infra-branch` | string | `main` | Branche suivie par l'outil GitOps |
| `source-overlay` | string | requis | Overlay Kustomize de préproduction, relatif à la racine du dépôt d'infrastructure |
| `image` | string | requis | Nom de l'image tel que déclaré dans la section `images:` de l'overlay |
| `garde-fou-exclusions` | string | `CHANGELOG.md`, `.github/` et `badges/`, un par ligne | Pathspecs git dont une différence n'empêche pas la promotion. Le défaut couvre ce que `release-tag.yml` modifie avant de taguer et les badges de couverture, poussés sur `main` seulement et absents de l'image |
| `with-trivy` | boolean | `true` | Scan Trivy de l'empreinte avant la pose du tag. Le passer à `false` seulement si le build de l'image le passe déjà à `false` (pile EOL documentée dans le dépôt appelant) |
| `trivy-ignore-file` | string | `.trivyignore` | Fichier d'exceptions Trivy, passé à Trivy seulement s'il existe |
| `app-client-id` | string | variable `GITOPS_APP_CLIENT_ID` (dépôt ou organisation) | Client ID de la GitHub App de `gitops-image.yml`. Ne pas passer |

**Secrets**

| Nom | Requis | Description |
|-----|--------|-------------|
| `app-private-key` | oui | Clé privée de la GitHub App. Le jeton généré lit seulement le dépôt d'infrastructure (`contents: read`) |
| `registry-username` | oui | Identifiant du registre |
| `registry-token` | oui | Token du registre, avec droit d'écriture (pose du tag) |

**Outputs** : `digest` (empreinte promue, à passer à `gitops-image.yml`) et
`tag` (`X.Y.Z`, sans le `v`).

**Limites**

- L'image promue garde l'étiquette `org.opencontainers.image.version` de son
  build, `dev` : ses étiquettes font partie de l'image, et les changer en
  changerait l'empreinte. La version se lit dans le tag du registre et dans
  l'historique du dépôt d'infrastructure.
- L'image doit être un index (ce que publie `docker-build.yml`, attestations
  comprises). Sur un manifeste simple, `imagetools create` créerait un nouvel
  index d'une autre empreinte : le contrôle final refuse alors la promotion.
- Le commit construit doit être présent dans le dépôt (historique complet
  récupéré au checkout) : une branche de dev supprimée ou réécrite fait
  échouer le garde-fou.

**Hotfix : hors promotion.** Un hotfix est prioritaire : il part de `main`, la
préproduction ne porte pas son code et le garde-fou refuserait la promotion.
Avec `hotfix-input: true` sur `release-tag.yml`, une PR étiquetée `hotfix` lance
le workflow de build avec `hotfix=true`, et celui-ci construit l'image au tag à
la place de `promote` :

```yaml
on:
  workflow_dispatch:
    inputs:
      hotfix:
        description: Build au tag d'un hotfix, hors promotion (release-tag.yml)
        type: boolean
        default: false

jobs:
  docker:
    # Sur tag, seulement pour un hotfix.
    if: github.ref_type == 'branch' || inputs.hotfix
    uses: Extern-SN/github-workflows/.github/workflows/docker-build.yml@v1
    with:
      push: ${{ github.ref == 'refs/heads/dev' || (github.ref_type == 'tag' && inputs.hotfix) }}
      # …

  promote:
    if: github.ref_type == 'tag' && !inputs.hotfix
    # …

  gitops-prod:
    needs: [docker, promote]
    # Une seule des deux sources tourne : l'autre est sautée.
    if: >-
      always() && github.ref_type == 'tag' &&
      (needs.promote.result == 'success' || needs.docker.result == 'success')
    uses: Extern-SN/github-workflows/.github/workflows/gitops-image.yml@v1
    with:
      digest: ${{ needs.promote.outputs.digest || needs.docker.outputs.digest }}
      # …
```

Après le hotfix, fusionner `main` dans la branche de développement : la
préproduction rattrape le correctif, et la release suivante repasse par la
promotion.

---

## php-tests.yml

```yaml
jobs:
  tests:
    uses: Extern-SN/github-workflows/.github/workflows/php-tests.yml@v1
    with:
      php-version: '8.2'
      test-command: 'composer test:coverage'
      coverage-type: badge        # badge | none
```

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `php-version` | string | — | Version PHP |
| `extensions` | string | `mbstring, intl, xml, dom, curl, zip` | Extensions PHP installées, séparées par des virgules |
| `install-command` | string | `composer install --prefer-dist ...` | Installation des dépendances |
| `test-command` | string | — | Commande de test |
| `coverage-type` | string | `none` | `badge` ou `none` |
| `coverage-xml-path` | string | `coverage.xml` | Rapport de couverture au format clover |
| `badge-output` | string | `badges/php-coverage.svg` | Chemin du badge généré |
| `badge-branch` | string | `main` | Branche sur laquelle le badge est commité |

---

## php-tests-db.yml

```yaml
jobs:
  tests:
    uses: Extern-SN/github-workflows/.github/workflows/php-tests-db.yml@v1
    with:
      php-version: '8.4'
      test-command: 'composer test-with-coverage'
      bootstrap-command: 'composer bootstrap-test-environment'
      db-image: 'mysql:8.4'
      db-name: 'myapp_test'
      database-url: 'mysql://root:test@127.0.0.1:3306/myapp_test?serverVersion=8.4'
      coverage-type: badge
```

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `php-version` | string | — | Version PHP |
| `extensions` | string | `mbstring, intl, xml, dom, curl, zip` | Extensions PHP installées |
| `install-command` | string | `composer install --prefer-dist ...` | Installation des dépendances |
| `bootstrap-command` | string | `` | Commande jouée avant les tests (migrations, fixtures) |
| `test-command` | string | — | Commande de test |
| `db-image` | string | — | Image du service de base (`mysql:8.4`, `postgres:16`) |
| `db-name` | string | `test_db` | Base créée pour les tests |
| `db-root-password` | string | `test` | Mot de passe root du service de test. **Valeur de test, jamais un secret de production** : elle vit le temps du job, dans un service qui n'est joignable que depuis le runner |
| `database-url` | string | — | `DATABASE_URL` passée aux commandes de bootstrap et de test |
| `coverage-type` | string | `none` | `badge` ou `none` |
| `coverage-xml-path` | string | `coverage.xml` | Rapport de couverture au format clover |
| `badge-output` | string | `badges/php-coverage.svg` | Chemin du badge généré |
| `badge-branch` | string | `main` | Branche sur laquelle le badge est commité |

---

## php-lint.yml

```yaml
jobs:
  lint:
    uses: Extern-SN/github-workflows/.github/workflows/php-lint.yml@v1
    with:
      php-version: '8.2'
      lint-command: 'vendor/bin/phpstan analyse --no-progress'
```

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `php-version` | string | — | Version PHP |
| `extensions` | string | `mbstring, intl, xml, dom, curl, zip` | Extensions PHP installées |
| `install-command` | string | `composer install --prefer-dist ...` | Installation des dépendances |
| `lint-command` | string | `vendor/bin/phpstan analyse --no-progress` | Commande d'analyse statique. Le périmètre analysé se règle dans la configuration du projet (`phpstan.neon`), pas ici |

---

## js-tests.yml

```yaml
jobs:
  tests:
    uses: Extern-SN/github-workflows/.github/workflows/js-tests.yml@v1
    with:
      node-version: '22'
      test-command: 'npm run test:coverage'
      coverage-type: badge
```

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `node-version` | string | `22` | Version Node |
| `install-command` | string | `npm ci` | Installation des dépendances |
| `test-command` | string | `npm run test:coverage` | Commande de test |
| `coverage-type` | string | `none` | `badge`, `codecov` ou `none` |
| `coverage-summary-path` | string | `coverage/coverage-summary.json` | Résumé de couverture au format Istanbul/V8 |
| `badge-output` | string | `badges/js-coverage.svg` | Chemin du badge généré |
| `badge-branch` | string | `main` | Branche sur laquelle le badge est commité |

**Secrets**

| Nom | Requis | Description |
|-----|--------|-------------|
| `codecov-token` | non | Jeton Codecov, nécessaire seulement si `coverage-type: codecov` |

---

## python-tests.yml

```yaml
jobs:
  tests:
    uses: Extern-SN/github-workflows/.github/workflows/python-tests.yml@v1
    with:
      python-version: '3.12'
      install-command: 'pip install -e .[dev]'
      lint-command: 'ruff check src tests'
      test-command: 'pytest -q'
```

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `python-version` | string | `3.12` | Version Python |
| `install-command` | string | `pip install -e .[dev]` | Installation des dépendances |
| `lint-command` | string | `` | Lint (ignoré si vide) |
| `test-command` | string | `pytest -q` | Commande de test |
| `cache-dependency-path` | string | `**/pyproject.toml` | Fichier(s) dont le hash invalide le cache pip ; doit matcher au moins un fichier |

---

## release-tag.yml

```yaml
on:
  push:
    branches: [main]
    paths-ignore: ['CHANGELOG.md', 'badges/**']

jobs:
  release:
    permissions:
      contents: write
      pull-requests: read
      actions: write
    uses: Extern-SN/github-workflows/.github/workflows/release-tag.yml@v1
    with:
      changelog-file: CHANGELOG.md
      create-release: true
```

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `docker-workflow-file` | string | `docker-build.yml` | Workflow déclenché en `workflow_dispatch` après la création du tag. **Chaîne vide pour un dépôt qui ne construit pas d'image** : l'étape est sautée au lieu d'échouer sur un workflow absent |
| `changelog-file` | string | `` | Changelog Keep a Changelog. Sa section `## [Non publié]` est promue en version datée avant le tag. Vide pour désactiver |
| `create-release` | boolean | `false` | Publie une GitHub Release, corps repris de la section promue |
| `sync-branch` | string | `` | Branche de développement vers laquelle reporter le commit de promotion du changelog. Sans ce report, la branche de développement garde en « Non publié » des entrées déjà publiées, et la release suivante les republie sous un nouveau numéro |
| `hotfix-input` | boolean | `false` | Une PR étiquetée `hotfix` lance le build avec l'entrée `hotfix=true` : l'image est construite au tag, hors promotion ([`promote-image.yml`](#promote-imageyml), « Hotfix : hors promotion »). Le workflow de build doit déclarer l'entrée booléenne `hotfix` sous `workflow_dispatch`, sinon GitHub refuse le déclenchement |
| `major-alias` | boolean | `false` | Repositionne le tag majeur mobile (`v1` pour `v1.4.2`) sur la version publiée. À n'activer que sur un dépôt dont les consommateurs appellent ce tag mobile : le déplacement les met à jour immédiatement, sans revue de leur côté |

### Deux façons de dater le changelog

**La PR porte sa section** (recommandé). Chaque PR écrit elle-même
`## [vX.Y.Z]`, et `validate-pr.yml` refuse la PR si la section manque, en disant
quel numéro écrire. Au merge, `release-tag.yml` trouve la section déjà là : il ne
promeut rien, **ne pousse rien**, et se contente de taguer et publier.

C'est le seul mode qui fonctionne sur un dépôt dont la branche par défaut exige une
PR, ce que l'audit interne amène chaque dépôt à faire. Le 2026-09-18, le mode
historique a coûté quatre publications manuelles au dépôt socle, chacune passant par
une PR de deux lignes.

**Le workflow promeut « Non publié »** (mode d'origine, conservé). Si la section de
la version n'existe pas, `release-tag.yml` promeut `## [Non publié]` en version datée
et pousse ce commit sur la branche par défaut. **Le dépôt appelant doit alors exclure
ce fichier de son propre déclencheur** (`paths-ignore`), sans quoi ce push relance un
run qui échouera faute de PR mergée associée. Ce mode suppose que le workflow puisse
pousser sur la branche par défaut.

Dans ce mode, un commit poussé sur la branche par défaut entre la fusion et la
release ferait refuser le push du changelog. Si ces commits ne touchent que
`badges/` (badge de couverture des workflows de tests), le workflow repart de
`origin/main` et le tag les inclut. Tout autre commit, ou une branche réécrite,
arrête la release avant le tag, avec la liste des fichiers en cause.

Le choix ne se déclare pas : `release-tag.yml` regarde si la section existe déjà.

---

## validate-pr.yml

```yaml
on:
  pull_request:
    branches: [dev, main]
    types: [opened, edited, synchronize, labeled, unlabeled]

jobs:
  validate:
    uses: Extern-SN/github-workflows/.github/workflows/validate-pr.yml@v1
```

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `enforce-naming-on-base` | string | `dev` | Branche de base sur laquelle la règle de nommage s'applique. `*` pour toutes |
| `branch-pattern` | string | `^(feature\|fix\|hotfix)/.+$` | Motif que doit respecter la branche source |
| `enforce-naming-on-bots` | boolean | `false` | Applique aussi la règle de nommage aux PR d'automates |
| `changelog-file` | string | `` | Changelog dont la PR doit porter la section de la version que son merge publiera. Vide pour désactiver |
| `labels` | string | les 5 labels du Groupe | Labels de release acceptés, un par ligne |

### Pose du label et contrôle : `validate-pr-labelled.yml`

`validate-pr.yml` ne pose aucun label : il contrôle seulement ce qui est déjà posé.
Pour poser le label puis contrôler, dans cet ordre, appeler `validate-pr-labelled.yml`
(section suivante). Appelés séparément, `auto-label.yml` et `validate-pr.yml`
courent en parallèle sur le même événement, et le contrôle peut échouer sur une PR
conforme dont le label arrive trop tard.

> **Les PR d'automates échappent à la règle de nommage.** Dependabot et Renovate
> nomment leurs branches eux-mêmes (`dependabot/github_actions/...`) et ne se
> configurent pas sur ce point. Comme le kit de remédiation pose `dependabot.yml` en même
> temps que ce contrôle, toute PR de mise à jour partait rouge pour un nom que
> personne ne peut changer. Le **label de release reste exigé** : le poser revient
> à la configuration de l'automate, par exemple `labels: ["chore"]` dans
> `dependabot.yml`, `auto-label.yml` ne sachant rien déduire de ces noms de branche.

---

## validate-pr-labelled.yml

Pose le label de release, **puis** contrôle les conventions. À préférer à l'appel
séparé de `auto-label.yml` et `validate-pr.yml`, qui courent en parallèle quand ils
écoutent le même événement : le contrôle échoue alors sur des PR conformes dont le
label arrive une seconde trop tard.

```yaml
on:
  pull_request:
    branches: [dev, main]
    types: [opened, edited, synchronize, labeled, unlabeled]

jobs:
  validate:
    permissions:
      contents: read
      pull-requests: write
    uses: Extern-SN/github-workflows/.github/workflows/validate-pr-labelled.yml@v1
```

Le dépôt appelant **retire son appel à `auto-label.yml`** et accorde
`pull-requests: write` : un workflow appelé n'obtient jamais plus de droits que ce
que son appelant lui accorde.

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `enforce-naming-on-base` | string | `dev` | Transmis à `validate-pr.yml` |
| `branch-pattern` | string | `^(feature\|fix\|hotfix)/.+$` | Transmis à `validate-pr.yml` |
| `enforce-naming-on-bots` | boolean | `false` | Transmis à `validate-pr.yml` |
| `changelog-file` | string | `` | Transmis à `validate-pr.yml` |
| `labels` | string | les 5 labels du Groupe | Transmis à `validate-pr.yml` |
| `prefix-map` | string | voir `auto-label.yml` | Transmis à `auto-label.yml` |
| `integration-branch` | string | `dev` | Transmis à `auto-label.yml` |
| `label-ranking` | string | voir `auto-label.yml` | Transmis à `auto-label.yml` |

> **Pourquoi un workflow séparé, et non une entrée de `validate-pr.yml`.** GitHub
> valide les permissions des jobs imbriqués **à la création du run**, avant
> d'évaluer le moindre `if`. Un job de pose optionnel logé dans `validate-pr.yml`
> imposait `pull-requests: write` à tous ses appelants, même à ceux qui ne
> l'utilisaient pas, et faisait échouer les autres au démarrage :
> `The nested job 'label' is requesting 'pull-requests: write', but is only allowed 'pull-requests: read'`.
> Constaté le 2026-09-18. `validate-pr.yml` reste donc strictement en lecture.

---

## auto-label.yml

```yaml
on:
  pull_request:
    types: [opened, reopened, synchronize]

jobs:
  label:
    permissions:
      contents: read        # obligatoire, voir ci-dessous
      pull-requests: write
    uses: Extern-SN/github-workflows/.github/workflows/auto-label.yml@v1
```

> **Les deux permissions sont nécessaires.** Un bloc `permissions` sur un job met
> à `none` tout ce qu'il ne nomme pas, et ce workflow exige `contents: read` pour
> se charger. Un appelant qui n'accorde que `pull-requests: write` échoue **au
> démarrage**, sans aucun job créé et sans log exploitable :
> `The workflow is requesting 'contents: read', but is only allowed 'contents: none'`.
> L'exemple de ce README a porté ce défaut jusqu'au 2026-09-18.

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `prefix-map` | string | `{"feature/": "feature", "fix/": "fix", "hotfix/": "hotfix"}` | Correspondance préfixe de branche vers label, en JSON |
| `integration-branch` | string | `dev` | Branche dont le label se déduit des PR transportées. Vide pour désactiver |
| `label-ranking` | string | `["breaking", "feature", "fix", "hotfix", "chore"]` | Labels de version du plus fort au plus faible |

`chore` et `breaking` ne se déduisent pas d'un nom de branche et restent à poser
à la main sur une PR ordinaire.

Le déclencheur inclut `synchronize` parce qu'une PR d'intégration s'enrichit après
son ouverture : les PR qu'elle transporte sont fusionnées dans la branche pendant
qu'elle reste ouverte. Sur le seul `opened`, son label serait déduit au moment où
elle est vide. Quand une PR plus forte arrive ensuite, le label posé est relevé ;
il n'est jamais abaissé, de sorte qu'un `breaking` mis à la main survit à une
intégration qui ne porte que des correctifs.

**Les PR d'intégration**

Une branche d'intégration s'appelle `dev` et ne dit donc **rien de son contenu**.
Le préfixe ne peut rien en déduire, et une PR `dev` vers `main` échouait de ce
fait **systématiquement** au contrôle des conventions. Pire, `release-tag.yml`
se rabattait alors sur un incrément de correctif : une fonctionnalité sortait
sous un numéro de patch.

Les PR que l'intégration transporte, elles, sont toutes labellisées, c'est la
règle du dépôt. L'information existe déjà, ce workflow la lit : il relève les
numéros de PR dans les messages de commit (commit de fusion ou titre suffixé
après un squash) et, pour les autres commits, auprès de GitHub, qui relie
chaque commit à la PR dont il provient. Cette seconde voie couvre le **rebase**,
qui conserve les titres d'origine sans numéro. Il récupère ensuite leurs labels
et retient **le plus fort** selon `label-ranking`.

Une seule `feature` parmi dix `fix` impose donc un incrément mineur, ce qui est
le comportement attendu : la fonctionnalité ne doit pas sortir sous un numéro de
correctif.

Si aucune PR transportée ne porte de label, le job **n'échoue pas**, il émet un
avertissement. C'est `validate-pr.yml` qui bloque la fusion, avec son message à
lui. Deux checks rouges pour une même cause n'aident personne.

> [!note]
> Le job ne pose jamais un second label sur une PR qui en porte déjà un de
> version : `validate-pr.yml` en exige **exactement un**, et un second ferait
> échouer le contrôle au lieu de le satisfaire.

---

## debt-report.yml

```yaml
on:
  schedule:
    - cron: '0 8 1 * *'   # le 1er de chaque mois, 08:00 UTC
  workflow_dispatch:

jobs:
  dette:
    permissions:
      issues: write
    uses: Extern-SN/github-workflows/.github/workflows/debt-report.yml@v1
    with:
      stack: PHP 5.6
      motif: >
        Debian buster est EOL, ses dépôts APT sont servis depuis l'archive.
        Le scan Trivy est désactivé dans docker-build.yml, il échouerait
        quasi systématiquement sur cette base.
      echeance: Montée en PHP 8.3 à planifier, non arbitrée à ce jour.
```

Le référentiel d'audit interne rend ce workflow **obligatoire dès qu'une stack est LEGACY ou EOL**. La
logique du référentiel mérite d'être comprise avant d'être appliquée : un projet
EOL n'est pas pénalisé parce qu'il est vieux, il l'est parce qu'il est vieux
**sans être traité comme tel**. Le traitement attendu tient en deux choses,
l'image applicative gelée sur un tag `legacy-frozen-<version>`, et la dette
suivie par ce rapport. Sans elles, la note du projet est plafonnée au grade C
quel que soit le reste de la chaîne.

Le workflow crée une issue de suivi, puis la met à jour à chaque exécution en y
ajoutant un rappel numéroté. **C'est le compteur qui fait la valeur du ticket** :
une issue portant 14 rappels dit en un coup d'oeil que la dette a 14 mois, ce
qu'aucun ticket ouvert une seule fois ne dira jamais.

Le job ne fait **aucun checkout** : il ne lit pas le dépôt, il n'écrit qu'une
issue. Ne pas cloner évite de laisser un jeton dans le répertoire de travail.

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `stack` | string | — | Stack concernée, nommée comme au référentiel d'audit |
| `statut` | string | `EOL` | Statut de la stack au référentiel : `EOL` ou `LEGACY` |
| `motif` | string | `` | Ce qui bloque ou ce que la situation impose |
| `echeance` | string | `` | Échéance de sortie de dette, si elle est arbitrée |
| `label` | string | `dette-technique` | Label posé sur l'issue, créé s'il manque. Vide pour aucun label |
| `titre` | string | `` | Titre de l'issue. Par défaut construit depuis la stack |

Laisser `echeance` vide n'est pas un oubli, c'est une information : le ticket
écrit alors noir sur blanc qu'aucune échéance n'est arbitrée.

Le titre est la **clé de rapprochement** entre deux exécutions. Le changer après
coup fait repartir le compteur de rappels à zéro et perd l'historique de la
dette.

**Dependabot et les stacks EOL**

Sur un dépôt en stack EOL, ne pas activer les écosystèmes `composer` et `docker`
de Dependabot : le premier proposera des paquets exigeant un runtime plus récent,
le second proposera de sortir de l'image gelée, ce qui **contredit le traitement
EOL**. Seul l'écosystème `github-actions` est utilisable tel quel, et il suffit à
satisfaire le contrôle OpenSSF `Dependency-Update-Tool`, qui est un contrôle de
présence.


## ci-security.yml

```yaml
on:
  pull_request:
    paths: ['.github/workflows/**']
  push:
    branches: [main, dev]
    paths: ['.github/workflows/**']

jobs:
  security:
    uses: Extern-SN/github-workflows/.github/workflows/ci-security.yml@v1
```

Audite les workflows du dépôt appelant avec **actionlint** (validité, expressions,
shellcheck sur les blocs `run`) et **zizmor** (injection de template, déclencheurs
dangereux, permissions trop larges, actions non épinglées).

Aucun SAST applicatif ne couvre ce périmètre : PHPStan analyse du PHP, pas le YAML
de `.github/workflows`. C'est pourtant là que se logent les injections de script,
qui s'exécutent dans le runner avec le jeton du dépôt.

**Inputs**

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | variable d'org `CI_RUNNER_LABELS` | [Runner d'exécution](#choix-du-runner-entrée-runner). Ne pas passer (sauf dépôt public) |
| `min-severity` | string | `high` | Sévérité zizmor à partir de laquelle le job échoue |
| `zizmor-config` | string | `zizmor.yml` | Configuration zizmor du dépôt appelant, ignorée si absente |
| `actionlint-version` | string | `1.7.7` | Version d'actionlint installée |
| `shellcheck-min-severity` | string | `warning` | Sévérité shellcheck à partir de laquelle actionlint remonte un constat sur les blocs `run` : `style`, `info`, `warning` ou `error`. Le défaut écarte les constats de style, souvent faux sur du php, du awk ou du python passé en ligne de commande. Les erreurs propres à actionlint ne sont pas concernées |

Une configuration `zizmor.yml` à la racine permet d'assouplir la politique
d'épinglage. Celle de ce dépôt accepte les tags pour `actions/*` et `Extern-SN/*`,
et exige un SHA pour toute action tierce :

```yaml
rules:
  unpinned-uses:
    config:
      policies:
        "actions/*": ref-pin
        "Extern-SN/*": ref-pin
        "*": hash-pin
```

---

## Choix du runner (entrée `runner`)

### Le point unique de bascule : `CI_RUNNER_LABELS`

Tous les workflows réutilisables de ce dépôt ont une entrée `runner` dont le
défaut lit la **variable d'organisation `CI_RUNNER_LABELS`** (Extern-SN,
visibilité : tous les dépôts). Changer sa valeur change le runner de tous les
jobs du parc au run suivant, **sans commit ni déplacement de tag** :

```bash
# Tout le parc sur GitHub-hosted
gh variable set CI_RUNNER_LABELS --org Extern-SN --visibility all --body '"ubuntu-22.04"'

# Tout le parc sur le runner self-hosted du Groupe
gh variable set CI_RUNNER_LABELS --org Extern-SN --visibility all --body '["self-hosted","Linux","X64","pilot"]'

# Valeur en cours
gh variable get CI_RUNNER_LABELS --org Extern-SN
```

> **Offre GitHub Free : les variables d'organisation n'atteignent pas les
> dépôts privés.** L'API les liste comme visibles, mais `vars` les rend vides à
> l'exécution (sonde du 2026-12-07 : variables d'organisation vides, variable
> de dépôt lue). Tant que l'organisation reste sur Free, un dépôt privé suit le
> repli écrit en dur, et la bascule se fait **par variable de dépôt** (règle 2
> ci-dessous), dépôt par dépôt. Le test du 2026-09-29 ne l'avait pas montré : le
> repli valait déjà la valeur de la variable d'organisation.

| Nom | Type | Défaut | Description |
|-----|------|--------|-------------|
| `runner` | string | `vars.CI_RUNNER_LABELS`, sinon `'["self-hosted","Linux","X64","pilot"]'` | Labels du runner, au format JSON |

Exception : `docker-build.yml` lit d'abord `CI_BUILD_RUNNER_LABELS` (voir
[Runner des builds d'image](#runner-des-builds-dimage--ci_build_runner_labels)).

Trois règles :

1. **Un dépôt appelant ne passe pas `runner:`.** Le passer fige ce dépôt et le
   soustrait à la bascule. Seule exception : un dépôt **public** passe
   `runner: '"ubuntu-22.04"'` (minutes gratuites, et le groupe de runners
   refuse les dépôts publics ; voir plus bas).
2. **Exception pour un seul dépôt : une variable de dépôt du même nom.** Elle
   surcharge celle de l'organisation, y compris dans les workflows de ce kit
   (le contexte `vars` d'un workflow réutilisable est celui de l'appelant).
   C'est aussi le moyen de tester une bascule sur un dépôt sans toucher au parc :

   ```bash
   gh variable set CI_RUNNER_LABELS -R Extern-SN/<depot> --body '"ubuntu-22.04"'
   gh variable delete CI_RUNNER_LABELS -R Extern-SN/<depot>   # retour au parc
   ```

3. **Variable absente : repli sur le runner self-hosted**, écrit en dur dans
   chaque défaut. La CI ne s'arrête pas si la variable est supprimée par erreur.

Ces trois comportements ont été vérifiés par de vrais runs le 2026-09-29
(tableau self-hosted, chaîne `"ubuntu-22.04"` en variable de dépôt, variable
absente).

### Format de la valeur

La valeur est dépliée par `fromJSON`, ce qui autorise les deux formes :

```text
["self-hosted","Linux","X64","pilot"]   liste de labels
"ubuntu-22.04"                            runner unique
```

> **Les guillemets doubles ne sont pas une coquille.** `fromJSON` attend du
> JSON : `"ubuntu-22.04"` est une chaîne JSON, `ubuntu-22.04` n'en est pas une
> et fait échouer tous les jobs au démarrage. D'où les guillemets simples
> autour de `--body` dans les commandes ci-dessus.

### Jobs écrits directement dans un dépôt

Un job qui n'appelle pas ce kit ne peut pas écrire
`runs-on: ${{ fromJSON(vars.CI_RUNNER_LABELS) }}` : **GitHub refuse l'appel
`fromJSON(vars....)` dans `runs-on`**, et le workflow entier est rejeté (aucun
job créé, "workflow file issue"). Contrairement à ce qu'affirmait une version
précédente de cette page, le contexte `vars` y est bien disponible, comme le
dit la table officielle des contextes : `runs-on: ${{ vars.X }}` et
`runs-on: ${{ vars.X || 'un-label' }}` fonctionnent (vérifié par de vrais runs
le 2026-09-30), mais un `vars` nu ne porte qu'un label unique, pas la liste de
labels de ce parc. `fromJSON` reste accepté sur `inputs` et sur `matrix` dans
`runs-on`. Le motif du parc est donc une matrice à une valeur :

```yaml
jobs:
  lint:
    name: ${{ matrix.runner && 'Lint' }}
    strategy:
      matrix:
        runner: ["${{ vars.CI_RUNNER_LABELS || '[\"self-hosted\",\"Linux\",\"X64\",\"pilot\"]' }}"]
    runs-on: ${{ fromJSON(matrix.runner) }}
```

`name: ${{ matrix.runner && '...' }}` n'est pas décoratif : sans référence à
`matrix` dans le nom, GitHub ajoute la valeur de la matrice au nom du check
(`Lint (["self-hosted",...])`), même avec un `name:` explicite.

### Runner des builds d'image : `CI_BUILD_RUNNER_LABELS`

Les builds d'image coûtent l'essentiel du temps de CI : sur GitHub-hosted, ils
épuisent le quota de minutes, et sur un runner léger, ils sont lents. Une
seconde variable d'organisation les envoie sur des runners dédiés, sans
toucher au reste du parc :

```bash
# Builds d'image sur les runners portant le label "build"
gh variable set CI_BUILD_RUNNER_LABELS --org Extern-SN --visibility all --body '["self-hosted","Linux","X64","build"]'

# Retour : les builds suivent à nouveau CI_RUNNER_LABELS
gh variable delete CI_BUILD_RUNNER_LABELS --org Extern-SN
```

Seul `docker-build.yml` la lit, dans cet ordre :

| Ordre | Source |
|-------|--------|
| 1 | `vars.CI_BUILD_RUNNER_LABELS` |
| 2 | `vars.CI_RUNNER_LABELS` |
| 3 | `'["self-hosted","Linux","X64","pilot"]'` |

Tant que `CI_BUILD_RUNNER_LABELS` n'existe pas, rien ne change. Elle se
surcharge par dépôt comme `CI_RUNNER_LABELS`, et prend le même format JSON.
Sur l'offre Free, seule la variable de dépôt agit sur un dépôt privé (voir
l'avertissement plus haut) :

```bash
gh variable set CI_BUILD_RUNNER_LABELS -R Extern-SN/<depot> --body '["self-hosted","Linux","X64","build"]'
```

Les deux variables se combinent, par exemple les jobs légers sur GitHub-hosted
(`CI_RUNNER_LABELS='"ubuntu-22.04"'`) et les builds sur un runner self-hosted
(`CI_BUILD_RUNNER_LABELS`).

**Le build n'attend pas les tests de lui-même.** Un appelant qui veut construire
seulement après ses tests le déclare par `needs:` sur le job qui appelle
`docker-build.yml` :

```yaml
jobs:
  tests:
    uses: Extern-SN/github-workflows/.github/workflows/php-tests.yml@v1
  docker:
    needs: tests
    uses: Extern-SN/github-workflows/.github/workflows/docker-build.yml@v1
```

Un job de build écrit directement dans un dépôt reprend le motif matrice avec
la même chaîne de repli :

```yaml
    strategy:
      matrix:
        runner: ["${{ vars.CI_BUILD_RUNNER_LABELS || vars.CI_RUNNER_LABELS || '[\"self-hosted\",\"Linux\",\"X64\",\"pilot\"]' }}"]
    runs-on: ${{ fromJSON(matrix.runner) }}
```

### Ce qu'il n'y a pas : un repli automatique

GitHub ne reroute pas un job. Un job envoyé sur `ubuntu-22.04` quand le quota
est épuisé échoue ("recent account payments have failed or your spending limit
needs to be increased") ; un job envoyé sur le runner self-hosted quand il est
hors ligne reste en file d'attente. La bascule est donc manuelle, mais tient en
une commande. Si le runner self-hosted tombe alors que le quota est épuisé,
aucune bascule ne sauve la CI.

L'exploitation du runner self-hosted (hébergement, état, redémarrage,
réenregistrement) est documentée en interne, hors de ce dépôt public.

### Prérequis du runner self-hosted

Un runner self-hosted n'est pas une image GitHub-hosted : **rien n'y est garanti
préinstallé**, et les jobs de cette chaîne n'installent rien au niveau système —
aucun `sudo apt-get`, un runner partagé ne se modifie pas depuis un job. Les
workflows vérifient la présence des outils dont ils ont besoin et échouent avec
un message explicite plutôt que sur un `command not found`.

| Outil | Requis par |
|-------|------------|
| `git`, `curl`, `tar` | toute la chaîne |
| `docker` + `buildx` | `docker-build.yml` |
| `docker` (services) | `php-tests-db.yml` |
| `gh` (GitHub CLI) | `release-tag.yml`, `debt-report.yml`, `validate-pr.yml` (si `changelog-file`) |
| `shellcheck` | `ci-security.yml` |
| `python3` + `pip` (ou `pipx`) | `ci-security.yml` (installation de zizmor) |

`php-tests-db.yml` garde ses `services:`, démarrés par le runner **avant** le
premier pas du job : sans Docker fonctionnel, le job échoue à l'initialisation,
avant tout log exploitable, et aucune étape ne peut le rattraper.

Les runtimes applicatifs (PHP, Node, Python) restent installés par les actions
`setup-*` et n'ont pas à être présents sur la machine.

Le job n'a besoin d'aucun droit root : `ci-security.yml` installe actionlint
dans `$RUNNER_TEMP/bin` et zizmor via `pip install --user` (avec
`--break-system-packages` en second essai sur un Python système protégé par la
PEP 668, Debian 12 et Ubuntu 23.04+).

### Ce dépôt reste sur GitHub-hosted, délibérément

`ci.yml`, `self-pr.yml` et `self-release.yml` — les workflows propres à ce dépôt
— restent sur `ubuntu-22.04` et passent explicitement `runner: '"ubuntu-22.04"'`
à leurs appels internes. Deux raisons :

1. ce dépôt est **public**, ses minutes GitHub-hosted sont donc gratuites ;
2. surtout, **un runner self-hosted ne doit jamais exécuter le code d'une PR
   venant d'un fork**. Le runner est une machine durable et partagée : du code
   non relu y accéderait au disque, au cache et au réseau des autres jobs.

Le groupe de runners de l'organisation n'autorise d'ailleurs pas les dépôts
publics (`allows_public_repositories: false`), ce qui rend cette règle
structurelle et pas seulement conventionnelle. Tous les dépôts appelants du parc
sont privés et ne sont pas concernés par cette restriction.

---

## Épinglage de version

Les nouveaux exemples pointent sur `@v1`, pas sur `@main`. Ces workflows
s'exécutent avec `contents: write` sur la branche de production des dépôts
appelants : un commit sur `main` de ce dépôt se propagerait autrement à tout le
parc sans revue côté consommateur.

- `@v1` est un tag mobile, avancé délibérément après relecture.
- `@vX.Y.Z` épingle une version précise.
- `@main` ne devrait plus être utilisé par un nouveau dépôt.

Depuis la version `v1.3.0`, le tag `v1` est déplacé par la chaîne elle-même à
chaque publication (entrée `major-alias` de `release-tag.yml`). Il pointe donc
toujours sur la dernière version `v1.x.y` relue et taguée, sans manœuvre
manuelle : le 2026-09-18, `v1` était resté six commits en arrière, et les
correctifs publiés la veille n'atteignaient aucun dépôt du parc.

Tous les exemples de ce README sont en `@v1`. Un dépôt encore en `@main` est à
migrer.

---

## Triggers recommandés (éviter les doublons)

Pour les workflows de **validation** (lint, tests, build d'image) :

```yaml
on:
  pull_request:
    paths-ignore: ['**/*.md', 'docs/**', 'badges/**', 'LICENSE']
  push:
    branches: [main, dev]
    paths-ignore: ['**/*.md', 'docs/**', 'badges/**', 'LICENSE']

concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
```

- Un changement qui ne touche que de la documentation ne lance aucun contrôle
  de code : pas de minute consommée, pas de file d'attente sur le runner.
- `concurrency` annule le run devenu obsolète quand un nouveau push arrive sur
  la même branche.
- Les badges ne sont commités que sur `push` (jamais sur `pull_request`).

Ne pas mettre ce filtre sur :

- `validate-pr` / `auto-label` : ils contrôlent la PR elle-même (titre, label,
  changelog), utile aussi pour une PR de documentation ;
- `release-tag`, `deploy-*`, `cleanup-dev`, les déclenchements planifiés ;
- un dépôt dont la documentation est vérifiée en CI (ce dépôt, dont le job
  `contrat` contrôle le README ; ou un dépôt dont la documentation est
  générée).

Ni `concurrency` sur `release-tag` et `deploy-*` : annuler une publication en
cours laisserait un tag ou un déploiement à moitié fait.

> Aucune vérification obligatoire n'est imposée sur les dépôts privés du parc
> (le plan GitHub ne le permet pas). Si une protection de branche exige un jour
> un check filtré par `paths-ignore`, les PR de documentation resteront en
> attente de ce check : il faudra alors passer à un filtre dans le job.
