#!/usr/bin/env bash
## @file busybox.sh
## @brief Télécharge, vérifie et compile un BusyBox statique dans `build/busybox/`.
## @desc Usage : `busybox.sh`. Version figée dans `BUSYBOX_VERSION`. Étapes : téléchargement de
## `busybox-<version>.tar.bz2` et de sa signature détachée `.tar.bz2.sig` depuis busybox.net dans
## `downloads/` (ignoré par git) ; import de la clé publique de Denys Vlasenko dans le trousseau
## **dédié** ; `verify_detached ... busybox` (signature valide **et** empreinte du rôle `busybox`
## dans `keys/fingerprints.txt`) ; sans signature valide l'archive est supprimée et rien n'est extrait.
## Ensuite : extraction, `make defconfig`, `CONFIG_STATIC=y`, `CONFIG_TC` désactivé (cassé avec
## les en-têtes noyau récents), `make -j$(nproc)`. Le binaire final est `build/busybox/busybox`.
## @desc L'import de la clé n'est pas une preuve : seule compte l'empreinte figée dans
## `fingerprints.txt` ; une clé substituée sur le site est donc refusée.
## @env BUSYBOX_URL Base de téléchargement (défaut : `https://busybox.net/downloads`).
## @env BUSYBOX_KEY_URL Clé publique (défaut : `https://busybox.net/~vda/vda_pubkey.gpg`).
## @env VERIFY_GNUPGHOME Trousseau dédié (défaut : `$REPO_ROOT/.gnupg`).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

VERSION="$(tr -d '[:space:]' <"$REPO_ROOT/BUSYBOX_VERSION")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "BUSYBOX_VERSION invalide : '$VERSION'"
BASE="${BUSYBOX_URL:-https://busybox.net/downloads}"
KEY_URL="${BUSYBOX_KEY_URL:-https://busybox.net/~vda/vda_pubkey.gpg}"
DL="$REPO_ROOT/downloads"
ARCHIVE="$DL/busybox-$VERSION.tar.bz2"
OUT="$BUILD_ROOT/busybox"
export GNUPGHOME="${VERIFY_GNUPGHOME:-$REPO_ROOT/.gnupg}"
export VERIFY_GNUPGHOME="$GNUPGHOME"
mkdir -p "$DL" "$GNUPGHOME"
chmod 700 "$GNUPGHOME"

# Clé publique : importée dans le trousseau dédié seulement si une empreinte busybox manque.
mapfile -t fprs < <(awk '$1 ~ /^[0-9A-Fa-f]{40}$/ && $2 == "busybox" {print toupper($1)}' "$REPO_ROOT/keys/fingerprints.txt")
[[ ${#fprs[@]} -gt 0 ]] || die "aucune empreinte de rôle busybox dans keys/fingerprints.txt"
if ! gpg --batch --list-keys "${fprs[0]}" >/dev/null 2>&1; then
  run curl -fsSL -o "$DL/vda_pubkey.gpg" "$KEY_URL"
  run gpg --batch --import "$DL/vda_pubkey.gpg"
fi

if [[ ! -f "$ARCHIVE" ]]; then
  run curl -fsSL -o "$ARCHIVE" "$BASE/busybox-$VERSION.tar.bz2"
fi
run curl -fsSL -o "$ARCHIVE.sig" "$BASE/busybox-$VERSION.tar.bz2.sig"
verify_detached "$ARCHIVE" "$ARCHIVE.sig" busybox || die "BusyBox $VERSION : signature refusée, archive supprimée"

SRC="$OUT/src"
rm -rf -- "$SRC"
mkdir -p "$SRC"
run tar -xjf "$ARCHIVE" -C "$SRC" --strip-components=1

run make -C "$SRC" defconfig
# Statique ; `tc` ne compile plus avec les en-têtes noyau récents (CBQ retiré).
run sed -i \
  -e 's/^# CONFIG_STATIC is not set$/CONFIG_STATIC=y/' \
  -e 's/^CONFIG_TC=y$/# CONFIG_TC is not set/' \
  "$SRC/.config"
run make -C "$SRC" oldconfig </dev/null
# Contrôle après oldconfig : c'est le .config réellement utilisé par le build.
grep -qx 'CONFIG_STATIC=y' "$SRC/.config" || die "CONFIG_STATIC=y non appliqué"
grep -qx '# CONFIG_TC is not set' "$SRC/.config" || die "CONFIG_TC non désactivé"
run make -C "$SRC" -j"$(nproc)"
[[ "$(file "$SRC/busybox")" == *'statically linked'* ]] || die "$SRC/busybox n'est pas lié statiquement"
run install -m 0755 "$SRC/busybox" "$OUT/busybox"
log "BusyBox $VERSION : $OUT/busybox"
