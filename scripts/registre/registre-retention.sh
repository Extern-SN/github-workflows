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
#   --sha-jours <n>              age maximal d'un tag de commit, en jours (0 :
#                                aucun tag de commit garde)
#   --pointeurs <liste>          pointeurs gardes par la politique (dev)
#   --garder <liste>             tags gardes en plus, separes par des virgules
#   --garder-digests <liste>     digests gardes en plus (sha256:..., par exemple
#                                le point de retour arriere d'un deploiement)
#   --execute                    agit reellement ; sans lui, simulation
#
# La politique
# ------------
# Gardes : les pointeurs de la politique (dev par defaut), les N dernieres
# versions X.Y.Z de la majeure en cours, les M dernieres de chaque majeure
# precedente, et les versions qui portent un digest deploye ou declare.
#
# Retires : tout le reste. Les versions hors politique, les tags de commit, et
# TOUS les autres pointeurs : latest, prod, recette, 16-latest, tags d'essai,
# noms de branche.
#
# Exception, jamais contournee : un tag que les clusters deploient n'est pas
# retire, quel que soit son nom. Un workload sur ":latest" ou sans tag tire
# l'image a chaque demarrage (imagePullPolicy Always par defaut) : sans le tag,
# son prochain redemarrage echoue, sur n'importe quel noeud. Le script liste
# ces tags BLOQUES et les workloads a repasser sur une version ou un digest.
# Le tag part a la purge suivante.
#
# De meme, un digest deploye qu'aucune version ne porte garde ses autres tags :
# sans nom, il deviendrait un manifeste "sans tag", et le nettoyage de ces
# manifestes effacerait l'image en service. Le script le signale SANS VERSION.
# Un digest deploye qu'aucun tag ne designe deja plus est signale SANS TAG.
#
# Un digest est reconnu comme index ou comme manifeste d'architecture contenu
# dans un index : les tags de cet index le portent.
#
# Ce script calcule seulement. La decision et la suppression passent par
# registre-purge.sh, simulation par defaut.
#
# Arret avant toute action si un cluster ne repond pas : un cluster muet
# ressemblerait a un cluster qui ne deploie rien, et la purge emporterait ses
# images.
set -uo pipefail

# Les secrets (mot de passe, jetons) passent a curl par -K, son fichier de
# configuration, jamais en argument : la ligne de commande d'un processus est
# lisible par tout utilisateur de la machine (ps, /proc).
curl_secret() { local entete="$1"; shift; curl -K <(printf 'header = "%s"\n' "$entete") "$@"; }

ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CIBLE=""; CONTEXTES=(); EXECUTE=0
N_VERSIONS=5; N_PRECEDENTES=1; SHA_JOURS=0
POINTEURS_GARDES=(dev); GARDER=(); GARDER_DIGESTS=()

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
    --execute)              EXECUTE=1; shift ;;
    -*)                     echo "option inconnue : $1" >&2; exit 2 ;;
    *)                      CIBLE="$1"; shift ;;
  esac
done

if [ -z "$CIBLE" ] || [[ "$CIBLE" != */* ]] || [ ${#CONTEXTES[@]} -eq 0 ]; then
  sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
fi
NS="${CIBLE%%/*}"; REPO="${CIBLE#*/}"
for outil in jq curl kubectl; do
  command -v "$outil" >/dev/null || { echo "$outil absent" >&2; exit 1; }
done

travail=$(mktemp -d)
trap 'rm -rf "$travail"' EXIT
garder="$travail/garder"; retirer="$travail/retirer"; refs="$travail/refs"; objets="$travail/objets"
: > "$garder"; : > "$retirer"; : > "$refs"; : > "$objets"

# 1. Ce que les clusters deploient. Droits verifies d'abord, puis lecture en mode
#    strict : registre-references.sh tolere par defaut un kubectl en echec, ce
#    script non, meme si le cluster tombe entre le controle et la lecture.
for ctx in "${CONTEXTES[@]}"; do
  for objet in deployments statefulsets daemonsets cronjobs; do
    if [ "$(kubectl --context "$ctx" auth can-i list "$objet" --all-namespaces 2>/dev/null)" != "yes" ]; then
      echo "ARRET : le contexte ${ctx} ne peut pas lister les ${objet} de tous les namespaces." >&2
      echo "        Sans lecture complete du cluster, aucune purge n'est sure." >&2
      exit 1
    fi
  done
  echo "# cluster ${ctx}" >&2
  REGISTRE_STRICT=1 "$ICI/registre-references.sh" "$CIBLE" "$ctx" >> "$refs" 2> >(tee -a "$objets" >&2) \
    || { echo "ARRET : lecture de ${ctx} en echec" >&2; exit 1; }
done
sort -u -o "$refs" "$refs"
deployes=$(grep -v '^sha256:' "$refs" || true)
digests_gardes=$( { grep '^sha256:' "$refs" || true; printf '%s\n' "${GARDER_DIGESTS[@]+"${GARDER_DIGESTS[@]}"}"; } | sed '/^$/d' | sort -u)

# 2. Inventaire du depot : nom, digest, date du dernier push, et digests des
#    manifestes d'architecture qu'il contient. Un cluster peut designer l'un
#    de ceux-ci plutot que l'index (imageID d'un pod, epinglage a la main).
cfg="$HOME/.docker/config.json"
couple=$(jq -r '.auths["https://index.docker.io/v1/"].auth // empty' "$cfg" 2>/dev/null | base64 -d 2>/dev/null || true)
[ -n "$couple" ] || { echo "identifiants absents, lancez : docker login" >&2; exit 1; }
corps=$(printf '%s' "$couple" | jq -Rc 'split(":") | {username: .[0], password: (.[1:] | join(":"))}')
jwt=$(printf '%s' "$corps" | curl -sS -H 'Content-Type: application/json' -d @- \
        https://hub.docker.com/v2/users/login/ | jq -r '.token // empty')
[ -n "$jwt" ] || { echo "connexion Docker Hub refusee" >&2; exit 1; }

inv="$travail/inventaire"
url="https://hub.docker.com/v2/repositories/${NS}/${REPO}/tags?page_size=100"
while [ -n "$url" ] && [ "$url" != "null" ]; do
  page=$(curl_secret "Authorization: JWT ${jwt}" -sS "$url")
  echo "$page" | jq -e '.results' >/dev/null 2>&1 || { echo "reponse inattendue de l'API tags" >&2; exit 1; }
  echo "$page" | jq -r '.results[] | select((.tag_status // .status // "active") == "active")
    | [.name, (.digest // "-"),
       ((.tag_last_pushed // .last_updated // "") | sub("\\.[0-9]+Z$"; "Z") | (try fromdate catch 0)),
       ([.images[]?.digest // empty] | if length > 0 then join(",") else "-" end)]
    | @tsv' >> "$inv"
  url=$(echo "$page" | jq -r '.next')
done
[ -s "$inv" ] || { echo "aucun tag actif dans ${NS}/${REPO}" >&2; exit 0; }

# Images anciennes : l'API ne rend pas leur digest. On le lit dans le registre,
# faute de quoi un digest deploye ne serait pas reconnu sous son tag.
if awk -F'\t' '$2 == "-"' "$inv" | grep -q .; then
  jeton=$(curl_secret "Authorization: Basic $(printf '%s' "$couple" | base64 | tr -d '\n')" -sS \
    "https://auth.docker.io/token?service=registry.docker.io&scope=repository:${NS}/${REPO}:pull" | jq -r '.token // empty')
  [ -n "$jeton" ] || { echo "ARRET : jeton du registre refuse, digests inconnus" >&2; exit 1; }
  accept='application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json'
  while IFS=$'\t' read -r nom dg date enfants; do
    if [ "$dg" = "-" ]; then
      dg=$(curl_secret "Authorization: Bearer ${jeton}" -sSI -H "Accept: ${accept}" \
             "https://registry-1.docker.io/v2/${NS}/${REPO}/manifests/${nom}" \
           | tr -d '\r' | awk -F': ' 'tolower($1) == "docker-content-digest" {print $2}')
      [ -n "$dg" ] || { echo "ARRET : digest de ${nom} illisible" >&2; exit 1; }
    fi
    printf '%s\t%s\t%s\t%s\n' "$nom" "$dg" "$date" "${enfants:--}"
  done < "$inv" > "$inv.n" || exit 1
  mv "$inv.n" "$inv"
fi

# 3. Politique.
semver='^[0-9]+\.[0-9]+\.[0-9]+$'
printf '%s\n' "${POINTEURS_GARDES[@]}" "${GARDER[@]+"${GARDER[@]}"}" | sed '/^$/d' >> "$garder"

# Tags qui portent un digest : comme index (colonne 2) ou comme manifeste
# d'architecture contenu dans l'index (colonne 4).
tags_du_digest() {
  awk -F'\t' -v d="$1" '$2 == d {print $1; next}
    {n = split($4, e, ","); for (i = 1; i <= n; i++) if (e[i] == d) {print $1; next}}' "$inv"
}

# Versions portant un digest deploye ou declare : gardees meme anciennes.
if [ -n "$digests_gardes" ]; then
  while read -r dg; do tags_du_digest "$dg"; done <<< "$digests_gardes" \
    | grep -E "$semver" >> "$garder" || true
fi

# Versions X.Y.Z : N dernieres de la majeure en cours, M de chaque precedente.
versions=$(cut -f1 "$inv" | grep -E "$semver" | sort -V || true)
if [ -n "$versions" ]; then
  courante=$(printf '%s\n' "$versions" | tail -n 1 | cut -d. -f1)
  for majeure in $(printf '%s\n' "$versions" | cut -d. -f1 | sort -un); do
    n=$N_PRECEDENTES
    [ "$majeure" -eq "$courante" ] && n=$N_VERSIONS
    [ "$n" -gt 0 ] && printf '%s\n' "$versions" | awk -F. -v m="$majeure" '$1 == m' | tail -n "$n" >> "$garder"
  done
fi

# Tags de commit recents, seulement si --sha-jours le demande.
if [ "$SHA_JOURS" -gt 0 ]; then
  limite=$(( $(date +%s) - SHA_JOURS * 86400 ))
  awk -F'\t' -v l="$limite" '$1 ~ /^[0-9a-f]{7,40}$/ && $3 >= l {print $1}' "$inv" >> "$garder"
fi
sort -u -o "$garder" "$garder"

# Tout ce qui n'est ni une version ni garde est un pointeur a retirer.
cut -f1 "$inv" | grep -vE "$semver" | grep -vxF -f "$garder" > "$retirer" || true

# Exception : un digest deploye sans version garde ses autres tags. Sans nom, il
# deviendrait un manifeste "sans tag", et le nettoyage de ces manifestes
# effacerait l'image en service.
cp "$retirer" "$retirer.politique"
sans_version=""; sans_tag=""
if [ -n "$digests_gardes" ]; then
  while read -r dg; do
    tags_dg=$(tags_du_digest "$dg")
    # Aucun tag ne le designe : rien a retirer, mais l'image en service n'est
    # plus protegee que par l'absence de nettoyage des manifestes sans tag.
    [ -n "$tags_dg" ] || { sans_tag+="${dg}"$'\n'; continue; }
    printf '%s\n' "$tags_dg" | grep -qxF -f "$garder" && continue
    printf '%s\n' "$tags_dg" >> "$garder"
    sans_version+="${dg}"$'\t'"$(printf '%s\n' "$tags_dg" | paste -sd, -)"$'\n'
  done <<< "$digests_gardes"
  sort -u -o "$garder" "$garder"
  grep -vxF -f "$garder" "$retirer" > "$retirer.n" || true
  mv "$retirer.n" "$retirer"
fi

# Exception : un tag deploye n'est jamais retire.
bloques=""
if [ -n "$deployes" ]; then
  bloques=$(grep -xF -f <(printf '%s\n' "$deployes") "$retirer.politique" || true)
  printf '%s\n' "$deployes" >> "$garder"
  sort -u -o "$garder" "$garder"
  grep -vxF -f "$garder" "$retirer" > "$retirer.n" || true
  mv "$retirer.n" "$retirer"
fi

echo "Politique     : ${N_VERSIONS} version(s) de la majeure ${courante:-?}, ${N_PRECEDENTES} par majeure precedente, commits de moins de ${SHA_JOURS} j, pointeurs $(IFS=,; echo "${POINTEURS_GARDES[*]}")"
echo "Clusters lus  : $(IFS=,; echo "${CONTEXTES[*]}")"
echo "Deploye       : $(printf '%s\n' "$deployes" | sed '/^$/d' | wc -l) tag(s), $(printf '%s\n' "$digests_gardes" | sed '/^$/d' | wc -l) digest(s)"
if [ -n "$bloques" ]; then
  echo
  echo "BLOQUES : hors politique mais deployes, donc gardes. A repasser sur une version"
  echo "ou un digest, puis le tag partira a la purge suivante :"
  while read -r tag; do
    if [ "$tag" = latest ]; then
      motif="${CIBLE}(:latest)?( |$)|${CIBLE}:latest@"
    else
      motif="${CIBLE}:${tag}([@ ]|$)"
    fi
    echo "  ${tag}"
    grep '^#   ' "$objets" | sed 's/^#   //' | grep -E "$motif" | cut -f1 | sort -u | sed 's/^/    /'
  done <<< "$bloques"
fi
if [ -n "$sans_version" ]; then
  echo
  echo "SANS VERSION : digest deploye qu'aucune version ne porte, ses tags sont gardes."
  echo "Lui donner un numero de version, puis ces tags partiront a la purge suivante :"
  printf '%s' "$sans_version" | while IFS=$'\t' read -r dg tags; do
    echo "  ${tags}  (${dg:0:19}...)"
    echo "    ${ICI}/registre-tag-digest.sh ${CIBLE} ${dg} X.Y.Z"
  done
fi
if [ -n "$sans_tag" ]; then
  echo
  echo "SANS TAG : digest deploye ou declare qu'aucun tag ne designe plus."
  echo "Rien a retirer, mais l'image n'existe plus que comme manifeste \"sans tag\" :"
  echo "ne pas vider cette page de Docker Hub. Cause habituelle : un tag mobile"
  echo "(dev, latest) republie depuis l'epinglage, ou un digest declare perime."
  echo "Lui donner une version, ou repasser le workload sur une version :"
  printf '%s' "$sans_tag" | while read -r dg; do
    echo "  ${dg:0:19}..."
    grep '^#   ' "$objets" | sed 's/^#   //' | grep -F "@${dg}" | cut -f1 | sort -u | sed 's/^/    /'
    echo "    ${ICI}/registre-tag-digest.sh ${CIBLE} ${dg} X.Y.Z"
  done
fi
echo

# 4. Decision et action : registre-purge.sh fait foi.
# --connus-fichier : un tag publie entre cet inventaire et celui de la purge
# (une release pendant le calcul) est garde au lieu d'etre retire.
cut -f1 "$inv" > "$travail/connus"
args=("$CIBLE" --garder-fichier "$garder" --connus-fichier "$travail/connus")
[ -s "$retirer" ] && args+=(--retirer-pointeurs "$(paste -sd, "$retirer")")
[ "$EXECUTE" -eq 1 ] && args+=(--execute)
"$ICI/registre-purge.sh" "${args[@]}"
