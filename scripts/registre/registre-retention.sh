#!/usr/bin/env bash
#
# registre-retention.sh - applique une politique de retention a un depot Docker Hub.
#
#   registre-retention.sh <namespace>/<depot> --contexte <ctx> [--contexte <ctx>...] [options]
#
#   --contexte <ctx>             contexte kubectl d'un cluster qui peut tirer
#                                l'image. A repeter pour CHAQUE cluster (prod
#                                comme preprod) : un cluster oublie, ce sont ses
#                                tags deployes qui partent.
#   --versions <n>               versions gardees dans la majeure en cours (5)
#   --majeures-precedentes <n>   versions gardees par majeure precedente (1)
#   --sha-jours <n>              age maximal d'un tag de commit, en jours (30)
#   --pointeurs <liste>          pointeurs gardes par la politique (dev)
#   --garder <liste>             tags gardes en plus, separes par des virgules
#   --garder-digests <liste>     digests gardes en plus (sha256:..., par exemple
#                                le point de retour arriere d'un deploiement)
#   --retirer-pointeurs <liste>  autres pointeurs a retirer, nommes un par un
#   --execute                    agit reellement ; sans lui, simulation
#
# La politique
# ------------
# Gardes : les pointeurs de la politique (dev par defaut), les N dernieres
# versions X.Y.Z de la majeure en cours, les M dernieres de chaque majeure
# precedente, les tags de commit de moins de --sha-jours jours, et TOUT ce que
# les clusters deploient, par tag ou par digest, quels que soient son nom et
# son age. Un tag deploye ne part jamais, "latest" compris.
#
# Retires : les versions hors politique, les tags de commit trop vieux, et
# "latest" s'il n'est deploye nulle part.
#
# Les autres pointeurs (prod, recette, noms de branche...) restent proteges
# d'office par registre-purge.sh : ils ne partent qu'en etant nommes dans
# --retirer-pointeurs. Le script les liste pour qu'on decide.
#
# Ce script calcule seulement. La decision et la suppression passent par
# registre-purge.sh, simulation par defaut, qui recoit la liste de conservation
# et la liste des pointeurs a retirer.
#
# Arret avant toute action si un cluster ne repond pas : un cluster muet
# ressemblerait a un cluster qui ne deploie rien, et la purge emporterait ses
# images.
set -uo pipefail

ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CIBLE=""; CONTEXTES=(); EXECUTE=0
N_VERSIONS=5; N_PRECEDENTES=1; SHA_JOURS=30
POINTEURS_GARDES=(dev); GARDER=(); GARDER_DIGESTS=(); RETIRER=()

liste() { local IFS=','; read -ra _l <<< "${1:-}"; printf '%s\n' "${_l[@]}"; }
entier() { [[ "${2:-}" =~ ^[0-9]+$ ]] || { echo "$1 attend un entier, recu : ${2:-}" >&2; exit 2; }; }

while [ $# -gt 0 ]; do
  case "$1" in
    --contexte)             CONTEXTES+=("${2:-}"); shift 2 ;;
    --versions)             entier "$1" "${2:-}"; N_VERSIONS="$2"; shift 2 ;;
    --majeures-precedentes) entier "$1" "${2:-}"; N_PRECEDENTES="$2"; shift 2 ;;
    --sha-jours)            entier "$1" "${2:-}"; SHA_JOURS="$2"; shift 2 ;;
    --pointeurs)            mapfile -t POINTEURS_GARDES < <(liste "${2:-}"); shift 2 ;;
    --garder)               mapfile -t -O "${#GARDER[@]}" GARDER < <(liste "${2:-}"); shift 2 ;;
    --garder-digests)       mapfile -t -O "${#GARDER_DIGESTS[@]}" GARDER_DIGESTS < <(liste "${2:-}"); shift 2 ;;
    --retirer-pointeurs)    mapfile -t -O "${#RETIRER[@]}" RETIRER < <(liste "${2:-}"); shift 2 ;;
    --execute)              EXECUTE=1; shift ;;
    -*)                     echo "option inconnue : $1" >&2; exit 2 ;;
    *)                      CIBLE="$1"; shift ;;
  esac
done

if [ -z "$CIBLE" ] || [[ "$CIBLE" != */* ]] || [ ${#CONTEXTES[@]} -eq 0 ]; then
  sed -n '3,20p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
fi
NS="${CIBLE%%/*}"; REPO="${CIBLE#*/}"
for outil in jq curl kubectl; do
  command -v "$outil" >/dev/null || { echo "$outil absent" >&2; exit 1; }
done

travail=$(mktemp -d)
trap 'rm -rf "$travail"' EXIT
garder="$travail/garder"; retirer="$travail/retirer"; refs="$travail/refs"
: > "$garder"; : > "$retirer"; : > "$refs"

# 1. Ce que les clusters deploient. Acces verifie d'abord : registre-references.sh
#    tolere un kubectl en echec, ce script non.
for ctx in "${CONTEXTES[@]}"; do
  for objet in deployments statefulsets daemonsets cronjobs; do
    if [ "$(kubectl --context "$ctx" auth can-i list "$objet" --all-namespaces 2>/dev/null)" != "yes" ]; then
      echo "ARRET : le contexte ${ctx} ne peut pas lister les ${objet} de tous les namespaces." >&2
      echo "        Sans lecture complete du cluster, aucune purge n'est sure." >&2
      exit 1
    fi
  done
  echo "# cluster ${ctx}" >&2
  "$ICI/registre-references.sh" "$CIBLE" "$ctx" >> "$refs" || { echo "ARRET : lecture de ${ctx} en echec" >&2; exit 1; }
done
sort -u -o "$refs" "$refs"
grep -v '^sha256:' "$refs" >> "$garder" || true
digests_gardes=$( { grep '^sha256:' "$refs" || true; printf '%s\n' "${GARDER_DIGESTS[@]+"${GARDER_DIGESTS[@]}"}"; } | sed '/^$/d' | sort -u)

# 2. Inventaire du depot : nom, digest, date du dernier push.
cfg="$HOME/.docker/config.json"
couple=$(jq -r '.auths["https://index.docker.io/v1/"].auth // empty' "$cfg" 2>/dev/null | base64 -d 2>/dev/null || true)
[ -n "$couple" ] || { echo "identifiants absents, lancez : docker login" >&2; exit 1; }
corps=$(printf '%s' "$couple" | jq -Rc 'split(":") | {username: .[0], password: (.[1:] | join(":"))}')
jwt=$(curl -sS -H 'Content-Type: application/json' -d "$corps" \
        https://hub.docker.com/v2/users/login/ | jq -r '.token // empty')
[ -n "$jwt" ] || { echo "connexion Docker Hub refusee" >&2; exit 1; }

inv="$travail/inventaire"
url="https://hub.docker.com/v2/repositories/${NS}/${REPO}/tags?page_size=100"
while [ -n "$url" ] && [ "$url" != "null" ]; do
  page=$(curl -sS -H "Authorization: JWT ${jwt}" "$url")
  echo "$page" | jq -e '.results' >/dev/null 2>&1 || { echo "reponse inattendue de l'API tags" >&2; exit 1; }
  echo "$page" | jq -r '.results[] | select((.tag_status // .status // "active") == "active")
    | [.name, (.digest // "-"),
       ((.tag_last_pushed // .last_updated // "") | sub("\\.[0-9]+Z$"; "Z") | (try fromdate catch 0))]
    | @tsv' >> "$inv"
  url=$(echo "$page" | jq -r '.next')
done
[ -s "$inv" ] || { echo "aucun tag actif dans ${NS}/${REPO}" >&2; exit 0; }

# 3. Politique.
printf '%s\n' "${POINTEURS_GARDES[@]}" "${GARDER[@]+"${GARDER[@]}"}" | sed '/^$/d' >> "$garder"

# Tags portant un digest deploye ou declare.
if [ -n "$digests_gardes" ]; then
  awk -F'\t' 'NR==FNR {d[$1]=1; next} ($2 in d) {print $1}' \
    <(printf '%s\n' "$digests_gardes") "$inv" >> "$garder"
fi

# Versions X.Y.Z : N dernieres de la majeure en cours, M de chaque precedente.
versions=$(awk -F'\t' '$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ {print $1}' "$inv" | sort -V)
if [ -n "$versions" ]; then
  courante=$(printf '%s\n' "$versions" | tail -n 1 | cut -d. -f1)
  for majeure in $(printf '%s\n' "$versions" | cut -d. -f1 | sort -un); do
    n=$N_PRECEDENTES
    [ "$majeure" -eq "$courante" ] && n=$N_VERSIONS
    [ "$n" -gt 0 ] && printf '%s\n' "$versions" | awk -F. -v m="$majeure" '$1 == m' | tail -n "$n" >> "$garder"
  done
fi

# Tags de commit (sha court ou long) : gardes s'ils sont recents.
limite=$(( $(date +%s) - SHA_JOURS * 86400 ))
awk -F'\t' -v l="$limite" '$1 ~ /^[0-9a-f]{7,40}$/ && $3 >= l {print $1}' "$inv" >> "$garder"

sort -u -o "$garder" "$garder"

# Pointeurs a retirer : tags de commit trop vieux, latest s'il n'est pas garde,
# et ceux que l'operateur a nommes.
awk -F'\t' '$1 ~ /^[0-9a-f]{7,40}$/ {print $1}' "$inv" | grep -vxF -f "$garder" >> "$retirer" || true
cut -f1 "$inv" | grep -qx latest && ! grep -qx latest "$garder" && echo latest >> "$retirer"
printf '%s\n' "${RETIRER[@]+"${RETIRER[@]}"}" | sed '/^$/d' >> "$retirer"
sort -u -o "$retirer" "$retirer"

# Pointeurs hors politique : restent proteges, mais on les montre.
autres=$(cut -f1 "$inv" \
  | grep -vE '^[0-9]+\.[0-9]+\.[0-9]+$|^[0-9a-f]{7,40}$' \
  | grep -vxF -f "$garder" | grep -vxF -f "$retirer" || true)

echo "Politique     : ${N_VERSIONS} version(s) de la majeure ${courante:-?}, ${N_PRECEDENTES} par majeure precedente, commits de moins de ${SHA_JOURS} j, pointeurs $(IFS=,; echo "${POINTEURS_GARDES[*]}")"
echo "Clusters lus  : $(IFS=,; echo "${CONTEXTES[*]}")"
echo "Deploye       : $(grep -vc '^sha256:' "$refs" || true) tag(s), $(printf '%s\n' "$digests_gardes" | sed '/^$/d' | wc -l) digest(s)"
if [ -n "$autres" ]; then
  echo "Pointeurs hors politique, gardes (a nommer dans --retirer-pointeurs pour les retirer) :"
  printf '%s\n' "$autres" | sed 's/^/  /'
fi
echo

# 4. Decision et action : registre-purge.sh fait foi.
args=("$CIBLE" --garder-fichier "$garder")
[ -s "$retirer" ] && args+=(--retirer-pointeurs "$(paste -sd, "$retirer")")
[ "$EXECUTE" -eq 1 ] && args+=(--execute)
"$ICI/registre-purge.sh" "${args[@]}"
