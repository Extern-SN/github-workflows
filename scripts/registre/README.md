# Entretien des registres d'images

Des scripts de parc pour tenir un dépôt Docker Hub. Les trois premiers s'utilisent **dans cet
ordre**, et l'ordre est le fond du sujet.

| Script | Rôle | Écrit ? |
|---|---|---|
| `registre-inventaire.sh` | volume stocké, tags, statut actif/inactif | non |
| `registre-references.sh` | tags réellement déployés, lus sur le cluster | non |
| `registre-purge.sh` | retrait de tags, simulation par défaut | oui, avec `--execute` |
| `registre-tag-digest.sh` | pose un tag (une version) sur une image existante, même digest | oui |
| `registre-retention.sh` | applique une politique de rétention : lit les clusters, calcule la liste de conservation, appelle `registre-purge.sh` | par `registre-purge.sh`, avec `--execute` |

## L'ordre

```bash
# 1. lire le registre
./registre-inventaire.sh monorg/monapp

# 2. lire le cluster, et en faire la liste de conservation
./registre-references.sh monorg/monapp > /tmp/deployes.txt

# 3. simuler
./registre-purge.sh monorg/monapp --garder-fichier /tmp/deployes.txt

# 4. agir, seulement après avoir relu la sortie de l'étape 3
./registre-purge.sh monorg/monapp --garder-fichier /tmp/deployes.txt --execute
```

L'étape 2 n'est pas une commodité. Elle existe parce qu'elle a manqué.

> Le 2026-09-15, une purge a été préparée sur la foi d'une seule réponse humaine,
> « la production est en 2.1.1 ». Elle était exacte, et incomplète : le cluster
> portait **quatre** références à cette image, dont un `:latest` en production.
> Rien de supprimé n'était référencé, par chance et non par méthode.
>
> Une question posée à quelqu'un rend **une** réponse. Un cluster en porte autant
> qu'il a d'objets.

## Politique de rétention : `registre-retention.sh`

Pour l'entretien courant, `registre-retention.sh` enchaîne les étapes 2 à 4 à
partir d'une politique, au lieu d'une liste écrite à la main.

```bash
# simulation, sur tous les clusters qui peuvent tirer l'image
./registre-retention.sh monorg/monapp --contexte <cluster-prod> --contexte <cluster-preprod>

# action, après relecture
./registre-retention.sh monorg/monapp --contexte <cluster-prod> --contexte <cluster-preprod> --execute
```

La politique ne garde que **`dev` et les versions**. Tout autre tag est retiré.

| Gardé | Réglage | Défaut |
|---|---|---|
| Pointeurs de la politique | `--pointeurs` | `dev` |
| Dernières versions `X.Y.Z` de la majeure en cours | `--versions` | 5 |
| Dernières versions de chaque majeure précédente | `--majeures-precedentes` | 1 |
| Versions portant un digest déployé ou déclaré | lu sur les clusters, `--garder-digests` | toujours |
| Tags de commit récents | `--sha-jours` | 0, aucun |
| Tags gardés à la main | `--garder` | aucun |

Exemple, dernière version `2.3.1` : gardés `2.3.1`, `2.3.0`, `2.2.2`, `2.2.1`,
`2.2.0`, la dernière `1.x.y` et `dev`. Retirés : les autres versions, les tags
de commit et tous les autres pointeurs (`latest`, `prod`, `recette`,
`16-latest`, tags d'essai, noms de branche).

**Exception, jamais contournée : un tag déployé n'est pas retiré.** Un workload
sur `:latest` ou sans tag a `imagePullPolicy: Always` par défaut : il tire
l'image à chaque démarrage. Sans le tag, son prochain redémarrage échoue
(`ImagePullBackOff`), sur n'importe quel nœud. Le script affiche ces tags
**BLOQUÉS** avec les workloads concernés.

Pour les libérer, repasser chaque workload sur une version, ou sur le digest
qu'il tourne déjà s'il ne doit pas évoluer :

```bash
# digest réellement tourné par le pod
kubectl get pod -n <ns> -l <selecteur> -o jsonpath='{.items[0].status.containerStatuses[0].imageID}'
```

Épingler ce digest se fait dans le manifeste du workload, par le dépôt d'infrastructure
GitOps (commit puis déploiement), jamais par une écriture directe sur le cluster : un
objet suivi par l'outil GitOps revient à son état Git.

Le tag part à la purge suivante **si une version porte ce digest**. Sinon, le
digest est signalé SANS VERSION (ci-dessous) et ses tags restent : il faut
d'abord lui donner une version.

**Second cas, signalé SANS VERSION : un digest déployé qu'aucune version ne
porte garde ses autres tags.** Sans nom, l'image deviendrait un manifeste
« sans tag », et le nettoyage de ces manifestes (plus bas) effacerait l'image
en service. Pour libérer le tag, donner une version au digest, sans le
reconstruire :

```bash
./registre-tag-digest.sh monorg/monapp sha256:... 1.0.0
```

Le script republie le manifeste octet pour octet et vérifie que le tag rend bien
le digest. **Pas de `docker buildx imagetools create`** : sur un manifeste
simple, il crée un nouvel index qui l'enveloppe, donc un autre digest, et le tag
ne désigne plus l'image déployée. Avec les tags immuables, l'erreur ne se corrige
plus.

**Troisième cas, signalé SANS TAG : un digest déployé qu'aucun tag ne désigne
plus.** Rien n'est à retirer, mais l'image n'existe plus que comme manifeste
« sans tag » et partirait avec un nettoyage de ces manifestes. Cause habituelle :
un tag mobile (`dev`, `latest`) republié depuis l'épinglage, ou un digest
déclaré dans `--garder-digests` qui n'existe plus. Le script liste les workloads
concernés et la commande `registre-tag-digest.sh` qui lui redonne une version.

Un digest est reconnu qu'il désigne l'index d'images ou l'un des manifestes
d'architecture qu'il contient (ce que rend parfois l'`imageID` d'un pod) : les
tags de l'index le portent.

Pour les images anciennes, l'API de Docker Hub ne rend pas le digest des tags.
Le script le lit alors dans le registre, et s'arrête s'il n'y parvient pas.

> [!warning] Lire tous les clusters
> Le script s'arrête si un contexte ne peut pas lister les objets de tous les
> namespaces, ou si la lecture elle-même échoue (`registre-references.sh` en
> mode strict, `REGISTRE_STRICT=1`). Il ne peut pas savoir qu'un cluster
> **manque** à la liste : un cluster oublié dans `--contexte`, ce sont ses
> images déployées qui partent.

Objets lus : Deployment, StatefulSet, DaemonSet et CronJob, conteneurs et
conteneurs d'init. **Objets non lus** : les ReplicaSets d'historique (une
version retirée ne permet plus `kubectl rollout undo` vers elle), les Jobs et
les Pods créés sans contrôleur. Un tag qu'ils utilisent se protège avec
`--garder`, un digest avec `--garder-digests`.

Le script calcule seulement. La décision et la suppression restent celles de
`registre-purge.sh`, simulation par défaut, dont il affiche le tableau. Il lui
nomme explicitement chaque pointeur à retirer : la règle 2 ci-dessous reste
vraie pour une purge écrite à la main.

Il lui passe aussi la liste des tags qu'il a vus (`--connus-fichier`) : une
version publiée entre son calcul et la purge n'y figure pas, et elle est gardée.

Seuls les tags que Docker Hub déclare actifs sont considérés : un tag inactif
n'est ni gardé ni retiré.

## Les deux règles de la purge

**On déclare ce qu'on garde, jamais ce qu'on retire.** Une liste de retrait ignore
les tags apparus depuis sa rédaction ; une liste de conservation, non. Le tag
inconnu survit par défaut.

**Un tag qui n'est pas un numéro SemVer est un pointeur.** Il désigne un
environnement ou une branche, pas un artefact. Protégé d'office, il ne part qu'en
étant nommé dans `--retirer-pointeurs`.

Cette seconde règle remplace un garde-fou en pourcentage qui refusait d'agir
au-delà de 80% des tags visés. Il n'a rien vu : `prod` et `recette` figuraient
dans les visés, et 12 sur 17 fait 70%.

> Un compte ne dit rien d'un rôle. Un garde-fou volumétrique protège de la
> maladresse, pas de l'erreur de raisonnement, et c'est la seconde qui coûte cher.

## Ce que ces scripts ne font pas

**Ils ne touchent pas aux manifestes sans tag.** Retirer un tag retire le nom, pas
le manifeste : l'image reste, orpheline, et c'est elle qui remplit la page
*Image Management* de Docker Hub. L'API d'inventaire des manifestes répond `404`
sur une offre non éligible, ce volet reste donc manuel.

> [!warning] Ne jamais vider la page « sans tag » sans regarder
> `docker-build.yml` pousse avec `provenance: true` et `sbom: true`. Ces
> attestations **sont** des manifestes sans tag, rattachés à l'index d'images qui,
> elles, sont bien taguées. Les retirer détruit la provenance et le SBOM de tags
> en service, sans que ces tags disparaissent. Le dégât reste invisible jusqu'au
> jour où il faut prouver d'où vient une image en production.

**Ils ne remplacent pas une déclaration du tag déployé.** Si rien dans git ne dit
quelle version tourne, `registre-references.sh` est le seul recours, et il suppose
un accès au cluster. Déclarer le tag dans les manifestes reste la vraie réponse.

## Ce qu'une purge de tags ne règle pas

Mesuré sur un dépôt Docker Hub du parc, en deux temps.

| Opération | Tags | `storage_size` |
|---|---|---|
| état initial | 17 | 62,41 Go |
| après purge des tags par ces scripts | 7 | **62,41 Go**, inchangé |
| après suppression des manifestes sans tag, à la main | 5 | **8,05 Go** |

La purge de tags n'a rien rendu. Le nettoyage des manifestes orphelins a rendu
**54 Go, soit 87% du dépôt**.

Une purge de tags est donc un travail d'hygiène et de lisibilité, pas une opération
de stockage. Confondre les deux fait passer des heures sur 3% du problème :
`registre-inventaire.sh` affiche `storage_size` en premier pour cette raison.

> [!tip] Lire la mesure globale avant d'optimiser
> `storage_size` est rendu par la route des métadonnées du dépôt, disponible dès la
> première requête. Sommer la taille des tags ne mesure que ce qu'on sait nommer.

L'origine est structurelle. Un pointeur mutable comme `dev` désigne une nouvelle
image à chaque build et abandonne la précédente, qui perd son seul nom. Soixante
builds font soixante orphelins.

## Tags immuables

`registre-inventaire.sh` rend aussi `immutable_tags_settings`. Activés, les tags
immuables interdisent d'écraser un tag existant, ce qui est la garantie qui manque
quand un déploiement affirme tourner sur `2.1.1` sans que rien ne prouve que le
`2.1.1` d'aujourd'hui soit celui d'hier.

> [!warning] Ne jamais activer la règle par défaut `.*`
> Elle couvrirait `dev` et `latest`, mutables par conception, et casserait le
> pipeline au premier build. La règle utile ne vise que les versions, versions
> candidates comprises : `^[0-9]+\.[0-9]+\.[0-9]+(-.+)?$`.

Conséquence voulue : republier une version existante échoue, y compris en
relançant un job de publication déjà passé. On corrige une version en publiant
la suivante.

L'activation par l'API passe par une route dédiée. La route générique du dépôt
répond `200` sans rien changer :

```bash
curl -X PATCH -H "Authorization: JWT $jwt" -H 'Content-Type: application/json' \
  -d '{"immutable_tags":true,"immutable_tags_rules":["^[0-9]+\\.[0-9]+\\.[0-9]+(-.+)?$"]}' \
  https://hub.docker.com/v2/namespaces/monorg/repositories/monapp/immutabletags
```

Relire ensuite `immutable_tags_settings` sur `/v2/repositories/monorg/monapp/`.

## Authentification

Les trois scripts reprennent l'identifiant déposé par `docker login`
(`~/.docker/config.json`). Aucun secret n'est affiché ni écrit. En cas de refus,
`docker logout` puis `docker login` avec un jeton personnel.
