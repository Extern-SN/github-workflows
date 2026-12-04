#!/usr/bin/env bash
#
# registre-references.sh - quels tags d'une image sont reellement deployes.
#
#   registre-references.sh <namespace>/<depot> [contexte-kubectl]
#
# Interroge le cluster en LECTURE SEULE et rend la liste des tags references,
# un par ligne, directement reutilisable en liste de conservation.
#
# Pourquoi ce script existe
# -------------------------
# Le 2026-09-15, une purge a ete preparee sur la foi d'une seule reponse
# humaine ("la prod est en 2.1.1"). Elle etait exacte, et incomplete : le
# cluster portait QUATRE references a cette image, dont un ":latest" en
# production. Rien de supprime n'etait reference, par chance et non par methode.
#
# Une question posee a quelqu'un rend UNE reponse. Un cluster en porte autant
# qu'il a d'objets. On lit le cluster, PUIS on construit la liste.
#
# Une image sans tag explicite est signalee : Docker resout alors ":latest",
# ce qui est pire qu'un mauvais tag puisque rien dans le manifeste ne le montre.
#
# Objets lus : Deployment, StatefulSet, DaemonSet, CronJob (conteneurs et
# conteneurs d'init). Objets NON lus : les ReplicaSets d'historique (une image
# retiree ne permet plus "kubectl rollout undo" vers elle), les Jobs et les Pods
# crees sans controleur. Un tag qu'ils utilisent se protege avec --garder.
set -uo pipefail

CIBLE="${1:-}"
CONTEXTE="${2:-}"
if [ -z "$CIBLE" ] || [[ "$CIBLE" != */* ]]; then
  echo "usage : $(basename "$0") <namespace>/<depot> [contexte-kubectl]" >&2
  exit 2
fi

command -v kubectl >/dev/null || { echo "kubectl absent" >&2; exit 1; }
ctx=()
[ -n "$CONTEXTE" ] && ctx=(--context "$CONTEXTE")

gabarit='{range .items[*]}{.metadata.namespace}{"/"}{.kind}{"/"}{.metadata.name}{"\t"}{range .spec.template.spec.containers[*]}{.image}{" "}{end}{range .spec.template.spec.initContainers[*]}{.image}{" "}{end}{"\n"}{end}'
gabarit_cron='{range .items[*]}{.metadata.namespace}{"/CronJob/"}{.metadata.name}{"\t"}{range .spec.jobTemplate.spec.template.spec.containers[*]}{.image}{" "}{end}{range .spec.jobTemplate.spec.template.spec.initContainers[*]}{.image}{" "}{end}{"\n"}{end}'

brut=$(mktemp)
# Par defaut, une lecture en echec est toleree : usage manuel, sortie relue.
# REGISTRE_STRICT=1 (pose par registre-retention.sh) la rend fatale : un
# cluster qui ne repond pas ressemblerait sinon a un cluster qui ne deploie
# rien, et ses tags partiraient a la purge.
lire() {
  if kubectl "${ctx[@]}" get "$1" -A -o jsonpath="$2" >> "$brut" 2> "$brut.err"; then
    return 0
  fi
  if [ "${REGISTRE_STRICT:-0}" = 1 ]; then
    echo "ARRET : lecture des ${1} en echec : $(head -c 300 "$brut.err")" >&2
    rm -f "$brut" "$brut.err"; exit 1
  fi
}
lire deploy,sts,ds "$gabarit"
lire cronjob       "$gabarit_cron"
rm -f "$brut.err"

lignes=$(grep -F "$CIBLE" "$brut" || true)
if [ -z "$lignes" ]; then
  echo "# aucun objet ne reference ${CIBLE}" >&2
  rm -f "$brut"; exit 0
fi

echo "# references trouvees" >&2
echo "$lignes" | sed 's/^/#   /' >&2
echo "#" >&2

# Trois formes de reference :
#   depot:tag              -> tag
#   depot@sha256:...       -> digest seul (ligne "sha256:...")
#   depot:tag@sha256:...   -> le tag ET le digest
# Une ligne "sha256:..." ne correspond a aucun nom de tag : registre-purge.sh
# l'ignore, registre-retention.sh s'en sert pour garder les tags de ce digest.
echo "$lignes" | tr '\t ' '\n\n' | grep -F "$CIBLE" | sort -u | while read -r image; do
  nom="$image"
  if [[ "$image" == *@sha256:* ]]; then
    echo "sha256:${image##*@sha256:}"
    nom="${image%@sha256:*}"
  fi
  chemin="${nom##*/}"
  if [[ "$chemin" == *:* ]]; then
    echo "${chemin##*:}"
  elif [[ "$image" != *@sha256:* ]]; then
    echo "# ATTENTION : ${image} sans tag explicite, Docker resout \":latest\"" >&2
    echo "latest"
  fi
done | sort -u

rm -f "$brut"
