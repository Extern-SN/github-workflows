#!/usr/bin/env bash
#
# test-release-tag-hotfix.sh - rejoue le déclenchement du build de release-tag.yml.
#
#   scripts/ci/test-release-tag-hotfix.sh
#
# Le bloc "run" de l'étape "Trigger Docker build" est extrait du workflow (une
# seule source) et exécuté avec un faux gh qui consigne ses arguments.
# Prérequis : python3 et PyYAML (scripts/ci/requirements.txt).
set -euo pipefail

RACINE="$(cd "$(dirname "$0")/../.." && pwd)"
WORKFLOW="$RACINE/.github/workflows/release-tag.yml"
TRAVAIL="$(mktemp -d)"
trap 'rm -rf "$TRAVAIL"' EXIT

python3 - "$WORKFLOW" > "$TRAVAIL/declenche.sh" <<'PY'
import sys

import yaml

contenu = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
nom = "Trigger Docker build"
etapes = [s for s in contenu["jobs"]["release"]["steps"] if s.get("name") == nom]
assert len(etapes) == 1, f"étape « {nom} » introuvable"
print(etapes[0]["run"])
PY

# Faux gh : consigne ses arguments, ne contacte rien.
mkdir -p "$TRAVAIL/bin"
cat > "$TRAVAIL/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" > "$APPEL"
GH
chmod +x "$TRAVAIL/bin/gh"

echecs=0
cas() {
  local libelle="$1" entree="$2" labels="$3" attendu="$4"
  export APPEL="$TRAVAIL/appel" HOTFIX_INPUT="$entree" LABELS="$labels"
  export WORKFLOW_FILE=docker-build.yml NEXT_TAG=v1.2.3
  rm -f "$APPEL"
  PATH="$TRAVAIL/bin:$PATH" bash --noprofile --norc -eo pipefail "$TRAVAIL/declenche.sh" >/dev/null
  local obtenu; obtenu="$(cat "$APPEL")"
  if [ "$obtenu" = "$attendu" ]; then
    echo "ok    $libelle"
  else
    echo "ECHEC $libelle (attendu : $attendu, obtenu : $obtenu)"
    echecs=$((echecs + 1))
  fi
}

normal="workflow run docker-build.yml --ref v1.2.3"
hotfix="workflow run docker-build.yml --ref v1.2.3 -f hotfix=true"

cas "sans l'option, un hotfix garde l'appel d'origine" false "hotfix" "$normal"
cas "option active, PR hotfix : build au tag"            true  "hotfix" "$hotfix"
cas "option active, PR fix : appel d'origine"            true  "fix"    "$normal"
cas "option active, hotfix parmi d'autres labels"        true  "$(printf 'documentation\nhotfix')" "$hotfix"
cas "option active, label qui contient hotfix"           true  "not-hotfix" "$normal"

if [ "$echecs" -ne 0 ]; then
  echo "$echecs cas en échec"
  exit 1
fi
echo "5 cas, tous verts"
