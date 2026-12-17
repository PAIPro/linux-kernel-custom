#!/usr/bin/env bash
## @file initramfs.sh
## @brief Assemble l'initramfs (`build/initramfs.cpio.gz`) autour du BusyBox statique.
## @desc Usage : `initramfs.sh`. Arborescence minimale (`bin`, `sbin`, `usr/bin`, `usr/sbin`,
## `dev`, `proc`, `sys`), binaire `bin/busybox`, un lien symbolique par applet (liste donnée par
## `busybox --list-full`, liens vers `/bin/busybox` : aucun chemin de l'hôte), puis `initramfs/init`
## en `/init`. L'archive est `cpio -H newc` compressée par `gzip -n`.
## @desc Reproductibilité : mtimes de toute l'arborescence fixés à `SOURCE_DATE_EPOCH` (défaut :
## date du commit du tag `$KERNEL_TAG`), ordre des fichiers trié (`LC_ALL=C`), propriétaire 0:0,
## numéros d'inode normalisés (`--reproducible`), pas d'horodatage dans l'en-tête gzip (`-n`).
## Deux exécutions donnent donc la même archive, octet pour octet.
## @env BUSYBOX Binaire statique (défaut : `build/busybox/busybox`).
## @env INITRAMFS_OUT Archive produite (défaut : `build/initramfs.cpio.gz`).
## @env INITRAMFS_TREE Répertoire d'assemblage conservé (défaut : temporaire, supprimé en fin de script).
## @env SOURCE_DATE_EPOCH Date fixée pour tous les fichiers (secondes depuis l'epoch).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

BUSYBOX="${BUSYBOX:-$BUILD_ROOT/busybox/busybox}"
OUT="${INITRAMFS_OUT:-$BUILD_ROOT/initramfs.cpio.gz}"
[[ -x "$BUSYBOX" ]] || die "BusyBox introuvable : $BUSYBOX (lancez : make busybox)"
[[ -f "$REPO_ROOT/initramfs/init" ]] || die "initramfs/init introuvable"

if [[ -z "${SOURCE_DATE_EPOCH:-}" ]]; then
  SOURCE_DATE_EPOCH="$(git -C "$KSRC" log -1 --format=%ct "$KERNEL_TAG^{commit}" 2>/dev/null)" \
    || die "tag '$KERNEL_TAG' introuvable dans $KSRC ; fixez SOURCE_DATE_EPOCH ou lancez : make fetch"
fi

if [[ -n "${INITRAMFS_TREE:-}" ]]; then
  TREE="$INITRAMFS_TREE"
  rm -rf -- "$TREE"
  mkdir -p "$TREE"
else
  TREE="$(mktemp -d)"
  trap 'rm -rf -- "$TREE"' EXIT
fi

umask 022
chmod 755 "$TREE"
log "assemblage de l'arborescence dans $TREE"
mkdir -p "$TREE"/{bin,sbin,usr/bin,usr/sbin,dev,proc,sys}
run install -m 0755 "$BUSYBOX" "$TREE/bin/busybox"
run install -m 0755 "$REPO_ROOT/initramfs/init" "$TREE/init"

# Un lien par applet. `--list-full` donne des chemins relatifs (bin/ls, usr/bin/awk...).
while IFS= read -r applet; do
  [[ -n "$applet" && "$applet" != bin/busybox ]] || continue
  mkdir -p "$TREE/$(dirname "$applet")"
  ln -sf /bin/busybox "$TREE/$applet"
done < <("$BUSYBOX" --list-full)

# Les mtimes sont fixés après tout le reste (liens compris : -h).
find "$TREE" -print0 | xargs -0 touch -h -d "@$SOURCE_DATE_EPOCH"

if [[ -n "${INITRAMFS_TREE:-}" && -n "${INITRAMFS_TREE_ONLY:-}" ]]; then
  log "arborescence prête (INITRAMFS_TREE_ONLY) : $TREE"
  exit 0
fi

command -v cpio >/dev/null || die "cpio introuvable (installez-le : sudo pacman -S cpio)"
mkdir -p "$(dirname "$OUT")"
log "+ (cd tree && find . | sort | cpio -o -H newc | gzip -n) > $OUT"
(
  cd "$TREE"
  find . -print0 | LC_ALL=C sort -z | cpio --null -o -H newc --reproducible --owner=0:0 --quiet | gzip -n -9
) >"$OUT.tmp.$$" || { rm -f -- "$OUT.tmp.$$"; die "échec de la création de l'archive"; }
mv -f -- "$OUT.tmp.$$" "$OUT"
log "initramfs : $OUT ($(wc -c <"$OUT") octets)"
