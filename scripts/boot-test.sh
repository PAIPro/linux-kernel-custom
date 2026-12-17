#!/usr/bin/env bash
## @file boot-test.sh
## @brief Démarre une variante dans QEMU sans interaction et vérifie le marqueur de boot.
## @desc Usage : `boot-test.sh <variante>`. QEMU tourne sous `timeout` (60 s sous KVM, 600 s sous TCG),
## la console série est enregistrée dans `build/<variante>/boot-test.log`. Succès (code 0) seulement si
## la ligne exacte `PAIPRO-BOOT-OK <KERNEL_TAG sans v>-paipro-<compilateur>` apparaît. Sinon code 1 et
## les 40 dernières lignes de la console sont affichées.
## @env BOOT_TIMEOUT Délai en secondes (remplace 60 / 600).
## @env QEMU_BIN Binaire QEMU (défaut : `qemu-system-x86_64`) ; un faux QEMU sert aux tests.
## @env BUILD_DIR Répertoire de build (défaut : `build/<variante>`).
## @env KVM_DEV Périphérique KVM testé par `qemu_accel`.
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

variant="${1:-}"
variant_parse "$variant"
BUILD_DIR="${BUILD_DIR:-$BUILD_ROOT/$variant}"
export BUILD_DIR

export QEMU_GDB=0 # jamais de -S ici : le test est non interactif
export QEMU_DEBIAN=0 # le boot-test vise l'initramfs BusyBox
accel="$(qemu_accel)"
qemu_build_cmd "$variant" "$accel"
timeout_s="${BOOT_TIMEOUT:-}"
if [[ -z "$timeout_s" ]]; then
  [[ "$accel" == kvm ]] && timeout_s=60 || timeout_s=600
fi
marker="PAIPRO-BOOT-OK ${KERNEL_TAG#v}-paipro-$VARIANT_CC"
logfile="$BUILD_DIR/boot-test.log"
mkdir -p "$BUILD_DIR"

log "accélérateur : $accel ; délai : ${timeout_s}s ; marqueur attendu : $marker"
log "+ ${QEMU_CMD[*]}"
rc=0
timeout "$timeout_s" "${QEMU_CMD[@]}" >"$logfile" 2>&1 </dev/null || rc=$?

# La console série met des \r en fin de ligne.
clean="$(tr -d '\r' <"$logfile")"
if grep -qxF -- "$marker" <<<"$clean"; then
  grep -xF -- "$marker" <<<"$clean"
  log "boot OK (accel=$accel)"
  exit 0
fi

if [[ "$rc" -eq 124 ]]; then
  log "échec : délai de ${timeout_s}s dépassé sans marqueur"
else
  log "échec : marqueur '$marker' absent (QEMU a rendu le code $rc)"
fi
log "40 dernières lignes de $logfile :"
tail -n 40 "$logfile" >&2
exit 1
