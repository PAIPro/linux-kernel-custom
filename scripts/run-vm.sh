#!/usr/bin/env bash
## @file run-vm.sh
## @brief Lance une variante dans QEMU (noyau + initramfs BusyBox).
## @desc Usage : `run-vm.sh <variante> [--interactive]`. Sans option, la VM démarre, affiche
## `PAIPRO-BOOT-OK <version>` puis s'éteint. Avec `--interactive`, la ligne de commande reçoit
## `paipro.interactive=1` et `/init` ouvre un shell sur la console série (quitter : `poweroff -f`,
## ou `Ctrl-a x` pour tuer QEMU). Avec `--gdb`, QEMU reçoit `-gdb tcp:127.0.0.1:1234 -S` (serveur gdb sur `127.0.0.1:1234`, CPU figé tant que gdb n'a pas dit
## `continue`) et le noyau `nokaslr` ; on se connecte alors avec `make gdb`. Avec `--debian`, la VM démarre l'image de travail `build/debian.qcow2`
## (`make debian-image`) à la place de l'initramfs : disque virtio, pas d'`-initrd`, `root=$DEBIAN_ROOT rw`
## (défaut `/dev/vda1`, à confirmer sur l'image : voir le tutoriel 08) ; `--debian` se combine avec `--gdb`,
## et la console série donne l'invite de connexion de systemd (`--interactive` est sans objet : pas de `/init` BusyBox).
## Toute autre option est refusée. L'accélérateur vient de `qemu_accel` (KVM sinon TCG).
## @env QEMU_BIN Binaire QEMU (défaut : `qemu-system-x86_64`).
## @env DEBIAN_ROOT Partition racine passée à `root=` avec `--debian` (défaut : `/dev/vda1`).
## @env DEBIAN_IMAGE_OUT Image de travail Debian (défaut : `build/debian.qcow2`).
## @env BUILD_DIR Répertoire de build (défaut : `build/<variante>`).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

variant="${1:-}"
variant_parse "$variant"
shift

append=()
export QEMU_GDB=0 QEMU_DEBIAN=0
for opt in "$@"; do
  case "$opt" in
    --interactive) append+=(paipro.interactive=1) ;;
    --gdb) QEMU_GDB=1 ;;
    --debian) QEMU_DEBIAN=1 ;;
    *) die "option '$opt' inconnue ; options valides : --interactive, --gdb, --debian" ;;
  esac
done

accel="$(qemu_accel)"
qemu_build_cmd "$variant" "$accel" "${append[@]}"
log "accélérateur : $accel"
run "${QEMU_CMD[@]}"
