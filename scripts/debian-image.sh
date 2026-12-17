#!/usr/bin/env bash
## @file debian-image.sh
## @brief Télécharge l'image Debian nocloud, vérifie sa somme SHA-512 et prépare la copie de travail `build/debian.qcow2`.
## @desc Usage : `debian-image.sh [--refresh]`. Si `build/debian.qcow2` existe déjà, rien n'est fait
## (la VM y écrit : on ne l'écrase jamais sans `--refresh`). Sinon :
## @desc 1. **Liste des sommes.** `SHA512SUMS` et `SHA512SUMS.sign` sont téléchargés dans `downloads/`. Seul un HTTP 404
## sur `SHA512SUMS.sign` (ou un fichier absent d'un miroir `file://`) signifie « pas de signature » ; toute autre panne arrête le script.
## Si la signature est publiée, `verify_detached SHA512SUMS SHA512SUMS.sign debian` l'exige valide **et** émise
## par une empreinte de rôle `debian` de `keys/fingerprints.txt` ; sinon `SHA512SUMS` est supprimé et le script
## s'arrête **avant** de télécharger l'image. L'entrée du fichier image doit exister, une seule fois.
## @desc 2. **Image sans signature.** À la date de rédaction, Debian ne publie **pas** `SHA512SUMS.sign` pour les images
## cloud courantes (seules les anciennes images OpenStack en ont une) : le plan supposait le contraire. Sans
## signature, le script refuse par défaut et propose deux issues explicites : `DEBIAN_SHA512=<somme>` (somme
## épinglée, relevée ailleurs : elle remplace `SHA512SUMS`), ou `DEBIAN_TRUST_TLS=1` (somme lue dans
## `SHA512SUMS` reçu en HTTPS ; miroir `https://` exigé, redirections comprises : curl reçoit
## `--proto =https --proto-redir =https`. Le miroir par défaut est cloud.debian.org ; si `DEBIAN_MIRROR` désigne un
## autre hôte, le journal le dit : c'est alors **ce miroir** qu'on croit). C'est un choix de
## confiance **réseau** (TLS + DNSSEC), plus faible qu'une signature : le script le dit dans son journal.
## @desc 3. **Image.** Téléchargée dans `downloads/`, copiée en privé (`install -m 0400`) dans un répertoire de travail
## `downloads/.stage-debian.*`, et c'est **cette copie** qui est hachée (`sha512sum`) puis recopiée vers
## `build/debian.qcow2` : les octets utilisés sont ceux qui ont été vérifiés. Somme différente : l'image
## téléchargée est supprimée, aucune copie de travail n'est créée ni modifiée (Review Focus 5).
## L'original dans `downloads/` n'est jamais modifié ; la VM n'écrit que dans la copie.
## @desc **Somme épinglée et `latest/`.** `trixie/latest/` est remplacé à chaque nouvelle image : une somme épinglée
## sur `latest/` cesse de correspondre à la rotation suivante (refus, avec une note qui le rappelle). Pour épingler,
## choisir un répertoire daté avec `DEBIAN_RELEASE_DIR=AAAAMMJJ-N`, dont le contenu ne change pas.
## @env DEBIAN_RELEASE_DIR Répertoire de la publication sous `trixie/` (défaut : `latest`) ; daté `AAAAMMJJ-N` pour une somme épinglée durable. Ignoré si `DEBIAN_MIRROR` est donné.
## @env DEBIAN_MIRROR Répertoire du miroir (défaut : `https://cloud.debian.org/images/cloud/trixie/$DEBIAN_RELEASE_DIR`) ; `file://` accepté (tests).
## @env DEBIAN_IMAGE Nom de l'image (défaut : `debian-13-nocloud-amd64.qcow2`).
## @env DEBIAN_SHA512 Somme SHA-512 épinglée (128 hexadécimaux) ; remplace `SHA512SUMS`.
## @env DEBIAN_TRUST_TLS `1` : accepte `SHA512SUMS` non signé reçu par HTTPS (miroir `https://` exigé, sans repli http ; hôte autre que cloud.debian.org signalé dans le journal).
## @env DEBIAN_KEY_FILE Clé publique à importer dans le trousseau dédié (importer n'est pas faire confiance : seule l'empreinte du rôle `debian` compte).
## @env DEBIAN_IMAGE_OUT Copie de travail (défaut : `build/debian.qcow2`).
## @env DOWNLOAD_DIR Téléchargements (défaut : `downloads/`).
## @env VERIFY_GNUPGHOME Trousseau dédié (défaut : `$REPO_ROOT/.gnupg`).
## @env FINGERPRINTS Empreintes de confiance (défaut : `keys/fingerprints.txt`).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

RELEASE_DIR="${DEBIAN_RELEASE_DIR:-latest}"
[[ "$RELEASE_DIR" == latest || "$RELEASE_DIR" =~ ^[0-9]{8}-[0-9]+$ ]] \
  || die "DEBIAN_RELEASE_DIR '$RELEASE_DIR' invalide : « latest » ou un répertoire daté AAAAMMJJ-N attendu (ex. 20251117-2299)"
MIRROR="${DEBIAN_MIRROR:-https://cloud.debian.org/images/cloud/trixie/$RELEASE_DIR}"
IMAGE="${DEBIAN_IMAGE:-debian-13-nocloud-amd64.qcow2}"
OUT="${DEBIAN_IMAGE_OUT:-$BUILD_ROOT/debian.qcow2}"
DL="${DOWNLOAD_DIR:-$REPO_ROOT/downloads}"
export GNUPGHOME="${VERIFY_GNUPGHOME:-$REPO_ROOT/.gnupg}"
export VERIFY_GNUPGHOME="$GNUPGHOME"

refresh=0
for opt in "$@"; do
  case "$opt" in
    --refresh) refresh=1 ;;
    *) die "option '$opt' inconnue ; option valide : --refresh" ;;
  esac
done

pin="${DEBIAN_SHA512:-}"
[[ -z "$pin" || "$pin" =~ ^[0-9A-Fa-f]{128}$ ]] || die "DEBIAN_SHA512 mal formé : 128 chiffres hexadécimaux attendus"
pin="${pin,,}"

if [[ -f "$OUT" && "$refresh" -eq 0 ]]; then
  log "copie de travail déjà présente : $OUT (--refresh pour la recréer depuis l'original vérifié)"
  exit 0
fi

STAGE=""
cleanup() { [[ -z "$STAGE" ]] || rm -rf -- "${STAGE:?}"; }
trap cleanup EXIT

# curl_get <url> <destination> : télécharge vers <destination>.part ; positionne CURL_RC et HTTP_CODE.
# Un miroir https:// n'est joignable qu'en https, redirections comprises (pas de repli https -> http).
# Sans -f : le code HTTP est lu pour distinguer 404 (absent) d'une panne.
curl_get() {
  local -a flags=(-sSL)
  [[ "$1" != https://* ]] || flags+=(--proto '=https' --proto-redir '=https')
  CURL_RC=0
  HTTP_CODE="$(run curl "${flags[@]}" -o "$2.part" -w '%{http_code}' "$1")" || CURL_RC=$?
}

# fetch <url> <destination> : téléchargement atomique ; échoue sur toute erreur réseau ou HTTP 4xx/5xx.
fetch() {
  curl_get "$1" "$2"
  if [[ "$CURL_RC" -ne 0 || "$HTTP_CODE" =~ ^[45] ]]; then
    rm -f -- "$2.part"
    return 1
  fi
  mv -f -- "$2.part" "$2"
}

# fetch_optional <url> <destination> : 0 téléchargé, 1 absent (HTTP 404, ou fichier absent d'un miroir file://),
# arrêt du script pour toute autre panne (réseau, 5xx) : une panne n'est pas une absence de signature.
fetch_optional() {
  curl_get "$1" "$2"
  if [[ "$CURL_RC" -eq 0 && ! "$HTTP_CODE" =~ ^[45] ]]; then
    mv -f -- "$2.part" "$2"
    return 0
  fi
  rm -f -- "$2.part"
  if [[ "$HTTP_CODE" == 404 || ( "$1" == file://* && "$CURL_RC" -eq 37 ) ]]; then
    return 1
  fi
  die "$1 : échec du téléchargement (curl $CURL_RC, HTTP $HTTP_CODE) ; ce n'est pas une absence de signature, arrêt"
}

mkdir -p "$DL" "$GNUPGHOME" "$(dirname "$OUT")"
chmod 700 "$GNUPGHOME"

expected=""
if [[ -n "$pin" ]]; then
  expected="$pin"
  log "somme SHA-512 épinglée (DEBIAN_SHA512) : SHA512SUMS n'est pas consulté"
else
  rm -f -- "${DL:?}/SHA512SUMS" "${DL:?}/SHA512SUMS.sign"
  fetch "$MIRROR/SHA512SUMS" "$DL/SHA512SUMS" || die "téléchargement de $MIRROR/SHA512SUMS impossible"
  if [[ -n "${DEBIAN_KEY_FILE:-}" ]]; then
    [[ -f "$DEBIAN_KEY_FILE" ]] || die "DEBIAN_KEY_FILE introuvable : $DEBIAN_KEY_FILE"
    run gpg --batch --import "$DEBIAN_KEY_FILE" || log "importation de $DEBIAN_KEY_FILE impossible"
  fi
  if fetch_optional "$MIRROR/SHA512SUMS.sign" "$DL/SHA512SUMS.sign"; then
    verify_detached "$DL/SHA512SUMS" "$DL/SHA512SUMS.sign" debian \
      || die "SHA512SUMS : signature refusée, liste supprimée, l'image n'est pas téléchargée"
    trust="signature"
  elif [[ "${DEBIAN_TRUST_TLS:-0}" == 1 ]]; then
    [[ "$MIRROR" == https://* ]] || { rm -f -- "${DL:?}/SHA512SUMS"; die "DEBIAN_TRUST_TLS=1 exige un miroir https:// (reçu : $MIRROR)"; }
    host="${MIRROR#https://}"
    host="${host%%/*}"
    if [[ "$host" == cloud.debian.org ]]; then
      log "ATTENTION : SHA512SUMS non signé ; confiance TLS (HTTPS + DNSSEC de cloud.debian.org, sans repli http), plus faible qu'une signature"
    else
      log "ATTENTION : SHA512SUMS non signé ; confiance TLS accordée au miroir $host, que DEBIAN_MIRROR a choisi à la place de cloud.debian.org (sans repli http), plus faible qu'une signature"
    fi
    trust="TLS"
  else
    rm -f -- "${DL:?}/SHA512SUMS"
    die "aucune signature publiée ($MIRROR/SHA512SUMS.sign introuvable) : Debian ne signe pas ces images. Épinglez la somme (DEBIAN_SHA512=<128 hex>) ou acceptez la confiance TLS (DEBIAN_TRUST_TLS=1). Rien n'est téléchargé"
  fi
  mapfile -t sums < <(awk -v f="$IMAGE" '{n = $2; sub(/^\*/, "", n)} n == f && $1 ~ /^[0-9A-Fa-f]{128}$/ {print tolower($1)}' "$DL/SHA512SUMS")
  [[ ${#sums[@]} -ne 0 ]] || die "SHA512SUMS : aucune entrée pour $IMAGE ; rien n'est téléchargé"
  [[ ${#sums[@]} -eq 1 ]] || die "SHA512SUMS : ${#sums[@]} entrées pour $IMAGE (1 attendue) ; rien n'est téléchargé"
  expected="${sums[0]}"
  log "somme attendue lue dans SHA512SUMS (confiance : $trust)"
fi

# Image : réutilisée seulement si sa somme correspond, sinon retéléchargée.
if [[ -f "$DL/$IMAGE" ]] && [[ "$(sha512sum -- "$DL/$IMAGE" | cut -d' ' -f1)" != "$expected" ]]; then
  log "$IMAGE présente dans $DL mais de somme différente : retéléchargement"
  rm -f -- "${DL:?}/${IMAGE:?}"
fi
[[ -f "$DL/$IMAGE" ]] || fetch "$MIRROR/$IMAGE" "$DL/$IMAGE" || die "téléchargement de $IMAGE impossible"

# Copie privée : on hache puis on copie les mêmes octets (pas de relecture de downloads/).
STAGE="$(mktemp -d "$DL/.stage-debian.XXXXXX")"
run install -m 0400 -- "$DL/$IMAGE" "$STAGE/$IMAGE"
got="$(sha512sum -- "$STAGE/$IMAGE" | cut -d' ' -f1)"
if [[ "$got" != "$expected" ]]; then
  rm -f -- "${DL:?}/${IMAGE:?}"
  if [[ -n "$pin" && "${MIRROR%/}" == */latest ]]; then
    log "note : DEBIAN_SHA512 est épinglé mais le miroir est latest/, remplacé à chaque nouvelle image ; si la somme a été relevée avant ce remplacement, épinglez un répertoire daté (DEBIAN_RELEASE_DIR=AAAAMMJJ-N) avec sa somme. Sinon, l'image a pu être altérée."
  fi
  die "$IMAGE : somme SHA-512 refusée ($got, attendue $expected), image supprimée, aucune copie de travail"
fi
log "$IMAGE : somme SHA-512 OK"

run cp -- "$STAGE/$IMAGE" "$OUT.part"
chmod 0644 "$OUT.part"
mv -f -- "$OUT.part" "$OUT"
log "copie de travail : $OUT (l'original $DL/$IMAGE n'est pas modifié)"
