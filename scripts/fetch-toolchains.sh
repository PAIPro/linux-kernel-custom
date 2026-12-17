#!/usr/bin/env bash
## @file fetch-toolchains.sh
## @brief Télécharge, vérifie et installe les toolchains kernel.org (GCC crosstool, LLVM) dans `toolchains/`.
## @desc Usage : `fetch-toolchains.sh [gcc|llvm ...]` (défaut : `gcc` puis `llvm`). Versions figées
## dans `TOOLCHAINS` (lignes `gcc=` et `llvm=`). Pour chaque toolchain :
## @desc 0. au démarrage, les répertoires de travail `toolchains/.stage-*` laissés par une exécution
## interrompue sont supprimés (ne pas lancer deux `make toolchains` en parallèle) ;
## 1. déjà installée (`toolchains/<nom>-<v>/bin/<binaire>` exécutable) : rien n'est fait ;
## 2. aucune empreinte de rôle `toolchain-<nom>` dans `keys/fingerprints.txt` : arrêt avant téléchargement ;
## 3. téléchargement dans `downloads/` de l'archive `.tar.xz` et de sa signature `.tar.sign` :
## `crosstool/files/bin/x86_64/<v>/x86_64-gcc-<v>-nolibc-x86_64-linux.tar.xz` et
## `llvm/files/llvm-<v>-x86_64.tar.xz` sous `$TOOLCHAIN_MIRROR` ;
## 4. copie privée de l'archive (`install -m 0400`) dans un répertoire de travail `toolchains/.stage-*`
## (mode 0700) ; c'est **cette copie** qui est vérifiée puis extraite : les octets extraits sont ceux
## qui ont été vérifiés, même si `downloads/` change entre-temps ;
## 5. `verify_detached <copie> <signature> toolchain-<nom> xz` : la signature kernel.org porte sur le tar
## **décompressé** (`xz -dc archive | gpg --verify archive.tar.sign -`) et la clé primaire du signataire
## doit figurer sur une ligne `toolchain-gcc` (resp. `toolchain-llvm`) de `keys/fingerprints.txt` : la clé
## du GCC n'autorise pas une archive LLVM, ni l'inverse. Sinon l'archive (copie et téléchargement) est
## supprimée et **rien n'est extrait** (Review Focus 5) ;
## 6. extraction de la copie, recherche de l'unique `bin/x86_64-linux-gcc` (resp. `bin/clang`, fichier ou
## lien symbolique, qui doit se résoudre **dans** le répertoire de travail), contrôle que le binaire
## annonce la version de `TOOLCHAINS`, puis déplacement vers `toolchains/gcc-<v>/` (resp. `toolchains/llvm-<v>/`).
## @desc Les clés publiques des empreintes `toolchain-<nom>` absentes du trousseau dédié sont importées depuis
## pgpkeys.git (`keys/<id16>.asc`). L'importation n'est pas une preuve : seule compte l'empreinte figée.
## @env TOOLCHAIN_MIRROR Racine du miroir (défaut : `https://mirrors.edge.kernel.org/pub/tools`) ; `file://` accepté (tests).
## @env TOOLCHAIN_KEY_URL Répertoire des clés par identifiant long
## (défaut : `https://git.kernel.org/pub/scm/docs/kernel/pgpkeys.git/plain/keys`).
## @env TOOLCHAINS_DIR Destination (défaut : `toolchains/`, ignoré par git).
## @env TOOLCHAINS_FILE Versions figées (défaut : `TOOLCHAINS`).
## @env DOWNLOAD_DIR Archives téléchargées (défaut : `downloads/`).
## @env VERIFY_GNUPGHOME Trousseau dédié (défaut : `$REPO_ROOT/.gnupg`).
## @env FINGERPRINTS Empreintes de confiance (défaut : `keys/fingerprints.txt`).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

MIRROR="${TOOLCHAIN_MIRROR:-https://mirrors.edge.kernel.org/pub/tools}"
KEY_URL="${TOOLCHAIN_KEY_URL:-https://git.kernel.org/pub/scm/docs/kernel/pgpkeys.git/plain/keys}"
TC_ROOT="${TOOLCHAINS_DIR:-$REPO_ROOT/toolchains}"
DL="${DOWNLOAD_DIR:-$REPO_ROOT/downloads}"
FPRS_FILE="${FINGERPRINTS:-$REPO_ROOT/keys/fingerprints.txt}"
export GNUPGHOME="${VERIFY_GNUPGHOME:-$REPO_ROOT/.gnupg}"
export VERIFY_GNUPGHOME="$GNUPGHOME"

names=("$@")
[[ ${#names[@]} -gt 0 ]] || names=(gcc llvm)
for n in "${names[@]}"; do
  _in_list "$n" "${TOOLCHAIN_NAMES[@]}" || die "toolchain '$n' inconnue ; valeurs valides : ${TOOLCHAIN_NAMES[*]}"
done

[[ -f "$FPRS_FILE" ]] || die "fichier d'empreintes introuvable : $FPRS_FILE"

# role_fprs <nom> : empreintes autorisées pour le rôle toolchain-<nom>, en majuscules.
role_fprs() {
  awk -v r="toolchain-$1" '$1 ~ /^[0-9A-Fa-f]{40}$/ && $2 == r {print toupper($1)}' "$FPRS_FILE"
}

mkdir -p "$DL" "$TC_ROOT" "$GNUPGHOME"
chmod 700 "$GNUPGHOME"

# Répertoires de travail d'une exécution interrompue (kill -9, coupure) : jamais réutilisés.
find "${TC_ROOT:?}" -mindepth 1 -maxdepth 1 -name '.stage-*' -exec rm -rf -- {} +

STAGE=""
cleanup() { [[ -z "$STAGE" ]] || rm -rf -- "${STAGE:?}"; }
trap cleanup EXIT

# import_keys <empreinte...> : importe les clés absentes du trousseau dédié (identifiant long = 16 derniers hex).
import_keys() {
  local fpr id
  for fpr in "$@"; do
    gpg --batch --list-keys "$fpr" >/dev/null 2>&1 && continue
    id="${fpr: -16}"
    if run curl -fsSL -o "$DL/$id.asc" "$KEY_URL/$id.asc"; then
      run gpg --batch --import "$DL/$id.asc" || log "importation de $id.asc impossible"
    else
      log "clé $fpr introuvable sous $KEY_URL : la vérification des archives qu'elle signe échouera"
    fi
  done
}

# fetch <url> <destination> : téléchargement atomique (fichier .part puis renommage).
fetch() {
  run curl -fsSL -o "$2.part" "$1" || { rm -f -- "$2.part"; return 1; }
  mv -f -- "$2.part" "$2"
}

# reported_version <nom> <binaire> : version annoncée par le binaire extrait.
reported_version() {
  case "$1" in
    gcc) "$2" -dumpfullversion 2>/dev/null ;;
    llvm) "$2" --version 2>/dev/null | sed -n '1s/.*clang version \([0-9][0-9.]*\).*/\1/p' ;;
  esac
}

install_toolchain() {
  local name="$1" v url file probe dest root got real stage_real copy
  local -a hits=() fprs=()
  v="$(toolchain_version "$name")"
  case "$name" in
    gcc)
      url="$MIRROR/crosstool/files/bin/x86_64/$v"
      file="x86_64-gcc-$v-nolibc-x86_64-linux.tar"
      probe=x86_64-linux-gcc
      ;;
    llvm)
      url="$MIRROR/llvm/files"
      file="llvm-$v-x86_64.tar"
      probe=clang
      ;;
  esac
  dest="$TC_ROOT/$name-$v"
  if [[ -x "$dest/bin/$probe" ]]; then
    log "$name $v déjà installée : $dest"
    return 0
  fi

  mapfile -t fprs < <(role_fprs "$name")
  [[ ${#fprs[@]} -gt 0 ]] || die "$name $v : aucune empreinte de rôle toolchain-$name dans $FPRS_FILE ; rien n'est téléchargé"
  import_keys "${fprs[@]}"

  [[ -f "$DL/$file.xz" ]] || fetch "$url/$file.xz" "$DL/$file.xz" || die "$name $v : téléchargement de $file.xz impossible"
  rm -f -- "${DL:?}/${file:?}.sign"
  fetch "$url/$file.sign" "$DL/$file.sign" || log "$name $v : signature $file.sign introuvable"
  # Copie privée : on vérifie puis on extrait les mêmes octets (pas de relecture de downloads/).
  STAGE="$(mktemp -d "$TC_ROOT/.stage-$name.XXXXXX")"
  copy="$STAGE/$file.xz"
  run install -m 0400 -- "$DL/$file.xz" "$copy"
  if ! verify_detached "$copy" "$DL/$file.sign" "toolchain-$name" xz; then
    rm -f -- "${DL:?}/${file:?}.xz"
    die "$name $v : signature refusée, archive supprimée, rien n'est extrait"
  fi

  mkdir "$STAGE/x"
  run tar -xJf "$copy" -C "$STAGE/x" --no-same-owner
  mapfile -t hits < <(find "$STAGE/x" -path "*/bin/$probe" \( -type f -o -type l \))
  [[ ${#hits[@]} -eq 1 ]] || die "$name $v : ${#hits[@]} bin/$probe dans l'archive (1 attendu)"
  # bin/clang est d'ordinaire un lien vers clang-<N> : il doit se résoudre en fichier du répertoire de travail.
  stage_real="$(realpath -e -- "$STAGE/x")"
  real="$(realpath -e -- "${hits[0]}" 2>/dev/null)" || real=""
  [[ -n "$real" && -f "$real" && "$real" == "$stage_real"/* ]] \
    || die "$name $v : bin/$probe se résout hors de l'archive ('${real:-lien cassé}') ; rien n'est installé"
  root="$(dirname "$(dirname "${hits[0]}")")"
  got="$(reported_version "$name" "${hits[0]}")" || got=""
  [[ "$got" == "$v" ]] || die "$name $v : le binaire annonce la version '$got', TOOLCHAINS en fige '$v' ; rien n'est installé"

  rm -rf -- "${dest:?}"
  run mv -- "$root" "$dest"
  rm -rf -- "${STAGE:?}"
  STAGE=""
  log "$name $v installée : $dest/bin/$probe"
}

for n in "${names[@]}"; do
  install_toolchain "$n"
done
