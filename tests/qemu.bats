#!/usr/bin/env bats
# Tests de qemu_accel (common.sh) et de scripts/boot-test.sh avec un faux QEMU (script shell) :
# aucun vrai QEMU ni noyau n'est nécessaire.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export BUILD_ROOT_TEST="$BATS_TEST_TMPDIR/build"
  export INITRAMFS_OUT="$BUILD_ROOT_TEST/initramfs.cpio.gz"
  export BUILD_DIR="$BUILD_ROOT_TEST/gcc-host-base"
}

accel() {
  bash -c 'set -euo pipefail; source "$1/scripts/lib/common.sh"; qemu_accel' _ "$REPO" 2>&1
}

@test "qemu_accel : KVM_DEV lisible et inscriptible -> kvm" {
  : >"$BATS_TEST_TMPDIR/kvm"
  KVM_DEV="$BATS_TEST_TMPDIR/kvm" run accel
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = kvm ]
}

@test "qemu_accel : KVM_DEV inexistant -> tcg et conseil kvm_amd" {
  KVM_DEV="$BATS_TEST_TMPDIR/absent" run accel
  [ "$status" -eq 0 ]
  [[ "$output" == *kvm_amd* ]]
  [ "${lines[-1]}" = tcg ]
}

@test "qemu_accel : KVM_DEV sans droits (mode 000) -> tcg et conseil groupe kvm" {
  # Répertoire hors de $BATS_TEST_TMPDIR (parents en 700, illisibles pour l'utilisateur sans privilège).
  local d
  d="$(mktemp -d)"
  chmod 755 "$d"
  : >"$d/kvm"
  chmod 000 "$d/kvm"
  if [ "$EUID" -eq 0 ]; then
    # root ignore les bits de permission : on rejoue la fonction sous un utilisateur sans privilège.
    command -v setpriv >/dev/null || skip "root contourne les permissions et setpriv est absent"
    run setpriv --reuid=65534 --regid=65534 --clear-groups \
      env KVM_DEV="$d/kvm" bash -c \
      'set -euo pipefail; source "$1/scripts/lib/common.sh"; qemu_accel' _ "$REPO"
    rm -rf "$d"
    [ "$status" -eq 0 ] || skip "utilisateur sans privilège ne peut pas lire le dépôt : $output"
  else
    KVM_DEV="$d/kvm" run accel
    rm -rf "$d"
    [ "$status" -eq 0 ]
  fi
  [[ "$output" == *"groupe kvm"* ]]
  [[ "${lines[-1]}" == tcg ]]
}

# --- boot-test.sh avec un faux QEMU -------------------------------------------

mkfake() { # $1 = corps du faux qemu
  mkdir -p "$BUILD_ROOT_TEST/gcc-host-base/arch/x86/boot"
  : >"$BUILD_ROOT_TEST/gcc-host-base/arch/x86/boot/bzImage"
  : >"$BUILD_ROOT_TEST/initramfs.cpio.gz"
  FAKE="$BATS_TEST_TMPDIR/fake-qemu"
  printf '#!/bin/sh\n%s\n' "$1" >"$FAKE"
  chmod +x "$FAKE"
}

bt() {
  KVM_DEV="$BATS_TEST_TMPDIR/absent" QEMU_BIN="$FAKE" "$REPO/scripts/boot-test.sh" gcc-host-base 2>&1
}

@test "boot-test : marqueur attendu -> succès" {
  v="$(sed 's/^v//' "$REPO/KERNEL_VERSION")"
  mkfake "echo booting; echo PAIPRO-BOOT-OK $v-paipro-gcc"
  BOOT_TIMEOUT=10 run bt
  [ "$status" -eq 0 ]
  [[ "$output" == *"boot OK (accel=tcg)"* ]]
  [ -f "$BUILD_ROOT_TEST/gcc-host-base/boot-test.log" ]
}

@test "boot-test : mauvaise version -> échec et dernières lignes affichées" {
  mkfake "echo ligne-console; echo PAIPRO-BOOT-OK 1.2.3-paipro-gcc"
  BOOT_TIMEOUT=10 run bt
  [ "$status" -eq 1 ]
  [[ "$output" == *ligne-console* ]]
}

@test "boot-test : QEMU qui ne rend pas la main -> échec par délai" {
  mkfake "sleep 30"
  BOOT_TIMEOUT=1 run bt
  [ "$status" -eq 1 ]
  [[ "$output" == *"délai"* ]]
}

@test "boot-test : bzImage absent -> erreur avec la commande make" {
  mkfake "true"
  rm "$BUILD_ROOT_TEST/gcc-host-base/arch/x86/boot/bzImage"
  run bt
  [ "$status" -eq 1 ]
  [[ "$output" == *"make build"* ]]
}

@test "boot-test : initramfs absent -> erreur avec la commande make" {
  mkfake "true"
  rm "$BUILD_ROOT_TEST/initramfs.cpio.gz"
  run bt
  [ "$status" -eq 1 ]
  [[ "$output" == *"make initramfs"* ]]
}

# --- run-vm.sh ------------------------------------------------------------------

rv() {
  KVM_DEV="$BATS_TEST_TMPDIR/absent" QEMU_BIN="$FAKE" "$REPO/scripts/run-vm.sh" gcc-host-base "$@" 2>&1
}

@test "run-vm : --interactive ajoute paipro.interactive=1 et la ligne QEMU attendue" {
  mkfake 'echo "ARGS: $*"'
  run rv --interactive
  [ "$status" -eq 0 ]
  [[ "$output" == *"-accel tcg"* ]]
  [[ "$output" == *"-m 1G -smp 2 -nographic -no-reboot"* ]]
  [[ "$output" == *"console=ttyS0 panic=-1 paipro.interactive=1"* ]]
}

@test "run-vm : sans option, pas de paipro.interactive" {
  mkfake 'echo "ARGS: $*"'
  run rv
  [ "$status" -eq 0 ]
  [[ "$output" != *paipro.interactive* ]]
}

@test "run-vm : option inconnue refusée" {
  mkfake 'echo "ARGS: $*"'
  run rv --bogus
  [ "$status" -eq 1 ]
  [[ "$output" == *"--bogus"* ]]
  [[ "$output" != *"ARGS:"* ]]
}

# --- run-vm.sh --gdb ------------------------------------------------------------

@test "run-vm : --gdb ajoute -gdb tcp:127.0.0.1:1234 -S et nokaslr" {
  mkfake 'echo "ARGS: $*"'
  run rv --gdb
  [ "$status" -eq 0 ]
  [[ "$output" == *"ARGS: -accel tcg -cpu max -m 1G -smp 2 -nographic -no-reboot -gdb tcp:127.0.0.1:1234 -S "* ]]
  [[ "$output" == *"console=ttyS0 panic=-1 nokaslr"* ]]
}

@test "run-vm : --gdb et --interactive se combinent" {
  mkfake 'echo "ARGS: $*"'
  run rv --gdb --interactive
  [ "$status" -eq 0 ]
  [[ "$output" == *" -gdb tcp:127.0.0.1:1234 -S "* ]]
  [[ "$output" == *"nokaslr"* ]]
  [[ "$output" == *"paipro.interactive=1"* ]]
}

@test "run-vm : sans --gdb, ni serveur gdb ni nokaslr" {
  mkfake 'echo "ARGS: $*"'
  run rv
  [[ "$output" != *" -s "* ]]
  [[ "$output" != *" -S "* ]]
  [[ "$output" != *nokaslr* ]]
}

@test "boot-test : insensible à QEMU_GDB hérité de l'environnement" {
  v="$(sed 's/^v//' "$REPO/KERNEL_VERSION")"
  mkfake "echo \"\$*\" >\"$BATS_TEST_TMPDIR/args\"; echo PAIPRO-BOOT-OK $v-paipro-gcc"
  QEMU_GDB=1 BOOT_TIMEOUT=10 run bt
  [ "$status" -eq 0 ]
  run grep -q -e ' -S ' -e nokaslr "$BATS_TEST_TMPDIR/args"
  [ "$status" -eq 1 ]
}

# --- run-vm.sh --debian ---------------------------------------------------------

mkdebian() { # image de travail factice + faux QEMU qui affiche ses arguments
  mkfake 'echo "ARGS: $*"'
  export DEBIAN_IMAGE_OUT="$BUILD_ROOT_TEST/debian.qcow2"
  : >"$DEBIAN_IMAGE_OUT"
}

@test "run-vm : --debian ajoute le disque virtio, root=/dev/vda1, sans -initrd" {
  mkdebian
  rm "$BUILD_ROOT_TEST/initramfs.cpio.gz"   # --debian n'a pas besoin de l'initramfs
  run rv --debian
  [ "$status" -eq 0 ]
  [[ "$output" == *"-drive file=$DEBIAN_IMAGE_OUT,if=virtio,format=qcow2"* ]]
  [[ "$output" == *"console=ttyS0 panic=-1 root=/dev/vda1 rw"* ]]
  [[ "$output" != *"-initrd"* ]]
  [[ "$output" != *paipro.interactive* ]]
}

@test "run-vm : sans --debian, ni -drive ni root=" {
  mkfake 'echo "ARGS: $*"'
  run rv
  [[ "$output" != *"-drive"* ]]
  [[ "$output" != *"root="* ]]
  [[ "$output" == *"-initrd"* ]]
}

@test "run-vm : --debian, DEBIAN_ROOT surcharge la partition racine" {
  mkdebian
  DEBIAN_ROOT=/dev/vda2 run rv --debian
  [ "$status" -eq 0 ]
  [[ "$output" == *"root=/dev/vda2 rw"* ]]
  [[ "$output" != *"root=/dev/vda1"* ]]
}

@test "run-vm : --debian et --gdb se combinent" {
  mkdebian
  run rv --debian --gdb
  [ "$status" -eq 0 ]
  [[ "$output" == *" -gdb tcp:127.0.0.1:1234 -S "* ]]
  [[ "$output" == *"nokaslr"* ]]
  [[ "$output" == *"-drive file="* ]]
  [[ "$output" != *"-initrd"* ]]
  [[ "$output" == *"root=/dev/vda1 rw"* ]]
}

@test "run-vm : --debian sans image de travail -> erreur avec make debian-image" {
  mkfake 'echo "ARGS: $*"'
  export DEBIAN_IMAGE_OUT="$BUILD_ROOT_TEST/absente.qcow2"
  run rv --debian
  [ "$status" -eq 1 ]
  [[ "$output" == *"make debian-image"* ]]
  [[ "$output" != *"ARGS:"* ]]
}

@test "run-vm : --debian ne s'étend pas à boot-test (QEMU_DEBIAN hérité ignoré)" {
  v="$(sed 's/^v//' "$REPO/KERNEL_VERSION")"
  mkfake "echo \"\$*\" >\"$BATS_TEST_TMPDIR/args\"; echo PAIPRO-BOOT-OK $v-paipro-gcc"
  QEMU_DEBIAN=1 BOOT_TIMEOUT=10 run bt
  [ "$status" -eq 0 ]
  run grep -q -e '-drive' -e 'root=' "$BATS_TEST_TMPDIR/args"
  [ "$status" -eq 1 ]
}

@test "run-vm : --debian, virgule dans le chemin du disque doublée (-drive file=)" {
  mkfake 'echo "ARGS: $*"'
  export DEBIAN_IMAGE_OUT="$BUILD_ROOT_TEST/a,b.qcow2"
  : >"$DEBIAN_IMAGE_OUT"
  run rv --debian
  [ "$status" -eq 0 ]
  [[ "$output" == *"file=$BUILD_ROOT_TEST/a,,b.qcow2,if=virtio"* ]]
}

@test "boot-test : QEMU absent => message exact avec le paquet, pas de « code 127 »" {
  mkfake "exit 0"
  FAKE="$BATS_TEST_TMPDIR/absent-qemu" run bt
  [ "$status" -eq 1 ]
  [ "${lines[-1]}" = "[paipro] QEMU introuvable : $BATS_TEST_TMPDIR/absent-qemu (paquet Manjaro : qemu-system-x86 ; voir make doctor)" ]
}
