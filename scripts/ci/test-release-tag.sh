#!/usr/bin/env bash
#
# test-release-tag.sh - rejoue le recalage sur main de release-tag.yml en local.
#
#   scripts/ci/test-release-tag.sh
#
# Le bloc "run" de l'étape est extrait du workflow (une seule source) et
# exécuté sur un dépôt et un distant construits pour l'occasion.
# Prérequis : git, python3 et PyYAML (scripts/ci/requirements.txt).
set -euo pipefail

RACINE="$(cd "$(dirname "$0")/../.." && pwd)"
WORKFLOW="$RACINE/.github/workflows/release-tag.yml"
TRAVAIL="$(mktemp -d)"
trap 'rm -rf "$TRAVAIL"' EXIT

python3 - "$WORKFLOW" > "$TRAVAIL/recale.sh" <<'PY'
import sys

import yaml

contenu = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
nom = "Recale sur main si seuls des badges ont été poussés"
etapes = [s for s in contenu["jobs"]["release"]["steps"] if s.get("name") == nom]
assert len(etapes) == 1, f"étape « {nom} » introuvable"
print(etapes[0]["run"])
PY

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
# Exécution comme sur le runner (bash -e -o pipefail), dans le clone.
resultat() {
  if (cd "$clone" && bash --noprofile --norc -eo pipefail "$TRAVAIL/recale.sh") >"$TRAVAIL/sortie" 2>&1
  then echo succes; else echo echec; fi
}

# Distant nu, poste qui y pousse, clone du runner au commit fusionné.
distant="$TRAVAIL/distant.git"; poste="$TRAVAIL/poste"
git init -q --bare -b main "$distant"
git init -q -b main "$poste"
git -C "$poste" config user.name test; git -C "$poste" config user.email test@example.invalid
git -C "$poste" config core.hooksPath /dev/null
mkdir -p "$poste/src"; echo 'print(1)' > "$poste/src/app.py"
printf '# Changelog\n\n## [Non publié]\n\n- correctif\n' > "$poste/CHANGELOG.md"
export CHANGELOG=CHANGELOG.md NEXT_TAG=v1.2.3
git -C "$poste" add -A; git -C "$poste" commit -q -m 'Merge pull request #1'
git -C "$poste" remote add origin "$distant"; git -C "$poste" push -q origin main
fusion="$(git -C "$poste" rev-parse HEAD)"

nouveau_clone() {
  clone="$TRAVAIL/clone-$1"
  git clone -q "$distant" "$clone"
  git -C "$clone" checkout -q --detach "$fusion"
}
pousse() {  # pousse sur main un commit qui modifie le fichier $1
  mkdir -p "$poste/$(dirname "$1")"; echo "$RANDOM" > "$poste/$1"
  git -C "$poste" add -A; git -C "$poste" commit -q -m "maj $1"; git -C "$poste" push -q origin main
}

nouveau_clone a
verifie "main inchangé : rien à faire" succes "$(resultat)"
verifie "main inchangé : HEAD reste le commit fusionné" "$fusion" "$(git -C "$clone" rev-parse HEAD)"

pousse badges/php-coverage.svg
nouveau_clone b
verifie "badge poussé après la fusion : recalage" succes "$(resultat)"
verifie "badge poussé : HEAD = origin/main" "$(git -C "$poste" rev-parse HEAD)" "$(git -C "$clone" rev-parse HEAD)"

pousse src/app.py
nouveau_clone c
verifie "code poussé après la fusion => échec" echec "$(resultat)"
grep -q 'src/app.py' "$TRAVAIL/sortie" && r=present || r=absent
verifie "code poussé : fichier cité dans l'erreur" present "$r"
verifie "code poussé : HEAD reste le commit fusionné" "$fusion" "$(git -C "$clone" rev-parse HEAD)"

# La PR a écrit sa section : rien n'est poussé, donc pas de recalage, même
# si main a reçu du code entre-temps.
printf '\n## [v1.2.3] - 2026-12-14\n' >> "$clone/CHANGELOG.md"
verifie "section déjà écrite : pas de recalage" succes "$(resultat)"
verifie "section déjà écrite : HEAD reste le commit fusionné" "$fusion" "$(git -C "$clone" rev-parse HEAD)"

# Push forcé : main ne descend plus du commit fusionné.
git -C "$poste" checkout -q --orphan autre; echo x > "$poste/src/app.py"
git -C "$poste" add -A; git -C "$poste" commit -q -m autre; git -C "$poste" push -q -f origin autre:main
nouveau_clone d
verifie "main réécrit (push forcé) => échec" echec "$(resultat)"

echo
if [ "$echecs" -gt 0 ]; then
  echo "$echecs test(s) en échec."
  exit 1
fi
echo "Tous les tests passent."
