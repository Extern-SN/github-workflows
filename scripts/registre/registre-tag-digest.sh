#!/usr/bin/env bash
#
# registre-tag-digest.sh - pose un tag sur une image existante, sans la modifier.
#
#   registre-tag-digest.sh <namespace>/<depot> <sha256:...> <tag>
#
# Relit le manifeste du digest et le republie octet pour octet sous le tag : le
# tag designe alors exactement ce digest. Sert a donner une version a une image
# deployee qui n'en a pas (signalee SANS VERSION par registre-retention.sh).
#
# Ne pas utiliser "docker buildx imagetools create" pour cela : sur un manifeste
# simple, il cree un NOUVEL index qui l'enveloppe, donc un autre digest. Le tag
# ne designe plus le digest deploye, et avec les tags immuables il ne peut plus
# etre corrige.
#
# Verifie que le manifeste relu a bien le digest demande avant d'ecrire, et que
# le tag rend ce digest apres. Un tag immuable deja pris est refuse par Docker Hub.
set -euo pipefail

# Les secrets (mot de passe, jetons) passent a curl par -K, son fichier de
# configuration, jamais en argument : la ligne de commande d'un processus est
# lisible par tout utilisateur de la machine (ps, /proc).
curl_secret() { local entete="$1"; shift; curl -K <(printf 'header = "%s"\n' "$entete") "$@"; }

CIBLE="${1:-}"; DIGEST="${2:-}"; TAG="${3:-}"
if [[ "$CIBLE" != */* ]] || [[ "$DIGEST" != sha256:* ]] || [ -z "$TAG" ]; then
  sed -n '3,5p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
fi
for outil in jq curl sha256sum; do
  command -v "$outil" >/dev/null || { echo "$outil absent" >&2; exit 1; }
done

couple=$(jq -r '.auths["https://index.docker.io/v1/"].auth // empty' "$HOME/.docker/config.json" 2>/dev/null | base64 -d 2>/dev/null || true)
[ -n "$couple" ] || { echo "identifiants absents, lancez : docker login" >&2; exit 1; }
jeton=$(curl_secret "Authorization: Basic $(printf '%s' "$couple" | base64 | tr -d '\n')" -sS \
  "https://auth.docker.io/token?service=registry.docker.io&scope=repository:${CIBLE}:pull,push" | jq -r '.token // empty')
[ -n "$jeton" ] || { echo "jeton du registre refuse" >&2; exit 1; }

registre="https://registry-1.docker.io/v2/${CIBLE}/manifests"
accept='application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json'
travail=$(mktemp -d); trap 'rm -rf "$travail"' EXIT

curl_secret "Authorization: Bearer ${jeton}" -sS -f -D "$travail/entetes" -o "$travail/manifeste" \
  -H "Accept: ${accept}" "${registre}/${DIGEST}" \
  || { echo "manifeste ${DIGEST} introuvable" >&2; exit 1; }
type=$(tr -d '\r' < "$travail/entetes" | awk -F': ' 'tolower($1) == "content-type" {print $2}')
relu="sha256:$(sha256sum "$travail/manifeste" | cut -d' ' -f1)"
[ "$relu" = "$DIGEST" ] || { echo "ARRET : manifeste relu (${relu}) different de ${DIGEST}" >&2; exit 1; }

code=$(curl_secret "Authorization: Bearer ${jeton}" -sS -o "$travail/reponse" -w '%{http_code}' -X PUT \
  -H "Content-Type: ${type}" \
  --data-binary @"$travail/manifeste" "${registre}/${TAG}")
if [ "$code" != 201 ]; then
  echo "ECHEC ${code} : $(jq -r '.errors[0].detail // .errors[0].message // empty' "$travail/reponse" 2>/dev/null)" >&2
  exit 1
fi

obtenu=$(curl_secret "Authorization: Bearer ${jeton}" -sS -I -H "Accept: ${accept}" "${registre}/${TAG}" \
  | tr -d '\r' | awk -F': ' 'tolower($1) == "docker-content-digest" {print $2}')
[ "$obtenu" = "$DIGEST" ] || { echo "ARRET : ${CIBLE}:${TAG} rend ${obtenu}, attendu ${DIGEST}" >&2; exit 1; }
echo "${CIBLE}:${TAG} -> ${DIGEST}"
