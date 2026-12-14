#!/usr/bin/env bash
#
# test-promote-image.sh - rejoue la logique de promote-image.yml en local.
#
#   scripts/ci/test-promote-image.sh
#
# Un workflow appelé ne voit pas les fichiers de ce dépôt : la lecture de
# l'empreinte et le garde-fou vivent donc dans les blocs "run" du workflow. Ce
# test les extrait du fichier (une seule source) et les exécute comme le
# runner, sur des dépôts git et des overlays construits pour l'occasion.
# Prérequis : git, python3 et PyYAML (scripts/ci/requirements.txt).
set -euo pipefail

RACINE="$(cd "$(dirname "$0")/../.." && pwd)"
WORKFLOW="$RACINE/.github/workflows/promote-image.yml"
TRAVAIL="$(mktemp -d)"
trap 'rm -rf "$TRAVAIL"' EXIT

# Extrait le bloc "run" d'une étape, par son nom.
extraire() {
  python3 - "$WORKFLOW" "$1" > "$TRAVAIL/$2" <<'PY'
import sys

import yaml

contenu = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
etapes = [s for s in contenu["jobs"]["promouvoir"]["steps"] if s.get("name") == sys.argv[2]]
assert len(etapes) == 1, f"étape « {sys.argv[2]} » introuvable"
print(etapes[0]["run"])
PY
}
extraire "Lit l'empreinte validée" empreinte.sh
extraire "Garde-fou, la préproduction porte ce qui est tagué" garde-fou.sh

# Exécution comme sur le runner : bash -e -o pipefail.
executer() { bash --noprofile --norc -eo pipefail "$TRAVAIL/$1" >"$TRAVAIL/sortie" 2>&1; }

echecs=0
verifie() {
  local libelle="$1" attendu="$2" obtenu="$3"
  if [ "$attendu" = "$obtenu" ]; then
    echo "ok    $libelle"
  else
    echo "ECHEC $libelle (attendu : $attendu, obtenu : $obtenu)"
    sed 's/^/      /' "$TRAVAIL/sortie"
    echecs=$((echecs + 1))
  fi
}
resultat() { if executer "$1"; then echo succes; else echo echec; fi; }

export GITHUB_OUTPUT="$TRAVAIL/output" GITHUB_STEP_SUMMARY="$TRAVAIL/summary"
: > "$GITHUB_OUTPUT"; : > "$GITHUB_STEP_SUMMARY"

# --- Lecture de l'empreinte dans l'overlay -----------------------------------
D1="sha256:$(printf 'a%.0s' $(seq 64))"
cat > "$TRAVAIL/kustomization.yaml" <<EOF
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources: [deployment.yaml]
images:
  - name: mon-org/autre
    newTag: "1.0.0"
  - name: mon-org/mon-app
    digest: $D1
EOF
export FICHIER="$TRAVAIL/kustomization.yaml"

export IMAGE=mon-org/mon-app
verifie "empreinte : image déclarée avec digest" succes "$(resultat empreinte.sh)"
verifie "empreinte : sortie digest" "digest=$D1" "$(cat "$GITHUB_OUTPUT")"

export IMAGE=mon-org/absente
verifie "empreinte : image absente de l'overlay => échec" echec "$(resultat empreinte.sh)"

export IMAGE=mon-org/autre
verifie "empreinte : image sans digest (tag seul) => échec" echec "$(resultat empreinte.sh)"

# --- Garde-fou ---------------------------------------------------------------
# Dépôt : dev construit en C1, puis release qui ne touche que le changelog et
# les workflows (cas nominal), et autres variantes.
depot="$TRAVAIL/depot"
git init -q -b dev "$depot"
cd "$depot"
git config user.name test; git config user.email test@example.invalid
# Indépendant des hooks globaux du poste (protection de branche, etc.).
git config core.hooksPath /dev/null
mkdir -p src .github/workflows
echo 'print(1)' > src/app.py; echo '# Changelog' > CHANGELOG.md; echo 'on: push' > .github/workflows/ci.yml
git add -A; git commit -q -m c1
construit="$(git rev-parse HEAD)"

export REVISION="$construit" REF_NAME=v1.2.3
export EXCLUSIONS=$'CHANGELOG.md\n.github/\nbadges/\n'

export CIBLE="$construit"
verifie "garde-fou : tag identique au commit construit" succes "$(resultat garde-fou.sh)"

git switch -q -c rel-meta "$construit"
echo '## v1.2.3' >> CHANGELOG.md; echo 'on: [push]' > .github/workflows/ci.yml
git commit -q -am 'docs(changelog): v1.2.3'
CIBLE="$(git rev-parse HEAD)"; export CIBLE
verifie "garde-fou : seuls CHANGELOG.md et .github/ diffèrent" succes "$(resultat garde-fou.sh)"

# Badge de couverture poussé sur main après la fusion : absent de dev et de l'image.
git switch -q -c rel-badge "$construit"
mkdir -p badges; echo '<svg/>' > badges/php-coverage.svg; echo '## v1.2.3' >> CHANGELOG.md
git add -A; git commit -q -m 'chore: badge de couverture'
CIBLE="$(git rev-parse HEAD)"; export CIBLE
verifie "garde-fou : seul le badge de couverture diffère" succes "$(resultat garde-fou.sh)"

git switch -q -c rel-code "$construit"
echo 'print(2)' > src/app.py; echo '## v1.2.3' >> CHANGELOG.md
git commit -q -am 'fix: autre code'
CIBLE="$(git rev-parse HEAD)"; export CIBLE
: > "$GITHUB_STEP_SUMMARY"
verifie "garde-fou : code différent => échec" echec "$(resultat garde-fou.sh)"
grep -q 'src/app.py' "$GITHUB_STEP_SUMMARY" && grep -q 'Promotion refusée' "$GITHUB_STEP_SUMMARY" \
  && r=present || r=absent
verifie "garde-fou : résumé du job avec diff --stat" present "$r"

# Fusion squash : main reçoit un commit neuf au même arbre, dont le commit
# construit n'est pas ancêtre.
git switch -q --orphan main
git checkout -q "$construit" -- .
echo '## v1.2.3' >> CHANGELOG.md
git add -A; git commit -q -m 'feat: squash de dev'
CIBLE="$(git rev-parse HEAD)"; export CIBLE
git merge-base --is-ancestor "$construit" "$CIBLE" && r=ancetre || r=non-ancetre
verifie "squash : la révision n'est pas ancêtre du tag" non-ancetre "$r"
verifie "garde-fou : fusion squash, même code" succes "$(resultat garde-fou.sh)"

export EXCLUSIONS=""
verifie "garde-fou : sans exclusion, le changelog compte" echec "$(resultat garde-fou.sh)"

REVISION="$(printf 'b%.0s' $(seq 40))"; export REVISION EXCLUSIONS=$'CHANGELOG.md\n.github/'
verifie "garde-fou : révision absente du dépôt => échec" echec "$(resultat garde-fou.sh)"

export REVISION="--output=/tmp/x"
verifie "garde-fou : révision mal formée => échec" echec "$(resultat garde-fou.sh)"

echo
if [ "$echecs" -gt 0 ]; then
  echo "$echecs test(s) en échec."
  exit 1
fi
echo "Tous les tests passent."
