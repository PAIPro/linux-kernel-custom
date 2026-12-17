#!/usr/bin/env bash
## @file verify-sources.sh
## @brief Vérifie la signature du tag noyau avant tout build.
## @desc Usage : `verify-sources.sh [tag]` (défaut : le tag de `KERNEL_VERSION`).
## Le script utilise un trousseau GnuPG **dédié** au dépôt (`.gnupg/`, ignoré par git) :
## le trousseau personnel n'est jamais touché. Les clés des lignes de rôle `kernel` de
## `keys/fingerprints.txt` sont importées par WKD **seulement si elles manquent** au
## trousseau, donc le script fonctionne hors ligne après le premier passage.
## @desc Le tag est accepté uniquement si `git verify-tag --raw` rapporte `VALIDSIG` avec une
## empreinte (clé primaire) figurant parmi les lignes `kernel` : un code de retour 0 de gpg
## ne suffit pas, une signature valide d'une clé quelconque est refusée.
## @desc Un tag absent, non signé, à signature invalide ou signé hors liste donne le code 1
## et un message explicite ; `make build` ne compile alors rien.
## @env KSRC Clone de stable.git.
## @env VERIFY_GNUPGHOME Trousseau dédié (défaut : `$REPO_ROOT/.gnupg`). Le `GNUPGHOME` hérité de
## l'environnement de l'utilisateur est volontairement ignoré ; le script exporte le sien.
## @env FINGERPRINTS Fichier des empreintes (défaut : `keys/fingerprints.txt`).
## @env KERNEL_WKD_EMAILS Adresses à résoudre par WKD si une clé manque (vide : aucun accès réseau).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

TAG="${1:-$KERNEL_TAG}"
[[ "$TAG" != -* ]] || die "nom de tag '$TAG' invalide (ne doit pas commencer par un tiret)"
FINGERPRINTS="${FINGERPRINTS:-$REPO_ROOT/keys/fingerprints.txt}"
KERNEL_WKD_EMAILS="${KERNEL_WKD_EMAILS-torvalds@kernel.org gregkh@kernel.org}"
export GNUPGHOME="${VERIFY_GNUPGHOME:-$REPO_ROOT/.gnupg}"

mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"

[[ -f "$FINGERPRINTS" ]] || die "fichier d'empreintes introuvable : $FINGERPRINTS"
git -C "$KSRC" rev-parse --git-dir >/dev/null 2>&1 \
  || die "$KSRC n'est pas un dépôt git (lancez : make fetch)"

# Empreintes autorisées : première colonne des lignes dont le rôle est `kernel`, en majuscules.
mapfile -t allowed < <(awk '$1 ~ /^[0-9A-Fa-f]{40}$/ && $2 == "kernel" {print toupper($1)}' "$FINGERPRINTS")
# Liste vide : aucune signature ne sera acceptée (message « empreinte non autorisée » plus bas).

## @function missing_keys()
## @function-brief Indique si une empreinte `kernel` manque au trousseau dédié.
## @function-return 0 Au moins une clé manque.
## @function-return 1 Toutes les clés sont présentes.
missing_keys() {
  local fpr
  for fpr in "${allowed[@]}"; do
    gpg --batch --list-keys "$fpr" >/dev/null 2>&1 || return 0
  done
  return 1
}

# Import WKD seulement si nécessaire ; un échec réseau n'est pas fatal ici :
# la vérification de signature ci-dessous dira laquelle des clés manque.
if [[ -n "$KERNEL_WKD_EMAILS" ]] && missing_keys; then
  log "clé(s) kernel absente(s) du trousseau $GNUPGHOME : import WKD"
  # shellcheck disable=SC2086  # liste d'adresses séparées par des espaces
  run gpg --batch --auto-key-locate clear,wkd --locate-keys $KERNEL_WKD_EMAILS \
    || log "import WKD incomplet (réseau ?) ; la vérification dira si une clé manque"
fi

git -C "$KSRC" rev-parse -q --verify "refs/tags/$TAG" >/dev/null \
  || die "tag $TAG introuvable dans $KSRC (lancez : make fetch)"

# Un tag signé est un objet `tag` contenant un bloc de signature ; un tag léger
# (objet commit) ou annoté sans signature est refusé avant même d'appeler gpg.
tag_type="$(git -C "$KSRC" cat-file -t "refs/tags/$TAG")"
tag_body=""
[[ "$tag_type" == tag ]] && tag_body="$(git -C "$KSRC" cat-file tag "refs/tags/$TAG")"
if [[ "$tag_body" != *"-----BEGIN PGP SIGNATURE-----"* ]]; then
  die "$TAG non signé : un tag annoté et signé est exigé, aucun build"
fi

# Le nom du tag est dans la charge utile signée : une référence locale renommée
# vers l'objet signé d'une autre version (ex. un ancien tag authentique) est refusée.
signed_name="$(sed -n '1,/^$/{s/^tag //p}' <<<"$tag_body")"
[[ "$signed_name" == "$TAG" ]] \
  || die "$TAG : le nom signé dans l'objet tag est '$signed_name', pas '$TAG' (référence détournée), aucun build"

# Les tags du noyau sont signés en OpenPGP : on force le format pour qu'une
# configuration git globale (gpg.format=ssh, gpg.program) ne change pas le résultat.
log "+ git verify-tag --raw $TAG"
status_out=""
if ! status_out="$(git -C "$KSRC" -c gpg.format=openpgp -c gpg.program=gpg verify-tag --raw "refs/tags/$TAG" 2>&1)"; then
  printf '%s\n' "$status_out" >&2
  die "$TAG : signature invalide, clé du signataire expirée ou révoquée, ou absente du trousseau, aucun build"
fi

# Selon la version de git, verify-tag réussit malgré une clé ou une signature expirée ou révoquée
# (constaté avec git 2.56.1) : on lit nous-mêmes les lignes d'état de GnuPG.
if grep -qE '^\[GNUPG:\] (EXPKEYSIG|REVKEYSIG|EXPSIG) ' <<<"$status_out"; then
  printf '%s\n' "$status_out" >&2
  die "$TAG : signature invalide, clé du signataire expirée ou révoquée, ou absente du trousseau, aucun build"
fi

# VALIDSIG <empreinte-signataire> <date> <ts> <exp> <ver> <rés> <pk-algo> <hash-algo> <classe> <empreinte-clé-primaire>
# On compare la clé primaire (dernier champ) : la liste contient des clés primaires.
primary="$(awk '$1 == "[GNUPG:]" && $2 == "VALIDSIG" {print toupper($NF); exit}' <<<"$status_out")"
[[ -n "$primary" ]] || {
  printf '%s\n' "$status_out" >&2
  die "$TAG : aucune signature valide (VALIDSIG absent), aucun build"
}

for fpr in "${allowed[@]}"; do
  if [[ "$primary" == "$fpr" ]]; then
    log "$TAG : signature valide ($primary)"
    exit 0
  fi
done
die "$TAG : empreinte non autorisée $primary (absente des lignes kernel de $FINGERPRINTS), aucun build"
