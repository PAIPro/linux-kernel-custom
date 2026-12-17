#!/usr/bin/env bats
# Tests de scripts/gdb.sh avec un faux gdb (script shell qui écrit un argument par ligne).

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export BUILD_DIR="$BATS_TEST_TMPDIR/build/gcc-host-debug"
  export KSRC="$BATS_TEST_TMPDIR/ksrc"
  mkdir -p "$BUILD_DIR" "$KSRC"
  FAKE="$BATS_TEST_TMPDIR/fake-gdb"
  printf '#!/bin/sh\nfor a in "$@"; do printf "%%s\\n" "$a"; done\n' >"$FAKE"
  chmod +x "$FAKE"
  export GDB_BIN="$FAKE"
}

@test "gdb.sh : vmlinux absent -> échec avec la commande de build" {
  run "$REPO/scripts/gdb.sh" gcc-host-debug
  [ "$status" -ne 0 ]
  [[ "$output" == *"$BUILD_DIR/vmlinux"* ]]
  [[ "$output" == *"make build VARIANT=gcc-host-debug"* ]]
}

@test "gdb.sh : variante invalide -> valeurs valides, gdb non lancé" {
  run "$REPO/scripts/gdb.sh" gcc-hots-debug
  [ "$status" -ne 0 ]
  [[ "$output" == *"valeurs valides"* ]]
}

@test "gdb.sh : arguments exacts de gdb, safe-path avant le fichier" {
  : >"$BUILD_DIR/vmlinux"
  run "$REPO/scripts/gdb.sh" gcc-host-debug
  [ "$status" -eq 0 ]
  # sortie = journal éventuel (stderr) + un argument par ligne ; on isole les arguments de gdb.
  args=("${lines[@]: -13}")
  [ "${args[0]}" = "-iex" ]
  [ "${args[1]}" = "add-auto-load-safe-path $BUILD_DIR" ]
  [ "${args[2]}" = "$BUILD_DIR/vmlinux" ]
  [ "${args[3]}" = "-ex" ]
  [ "${args[4]}" = "directory $KSRC" ]
  [ "${args[5]}" = "-ex" ]
  [ "${args[6]}" = "directory $BUILD_DIR" ]
  [ "${args[7]}" = "-ex" ]
  [ "${args[8]}" = "target remote :1234" ]
  [ "${args[9]}" = "-ex" ]
  [ "${args[10]}" = "hbreak start_kernel" ]
  [ "${args[11]}" = "-ex" ]
  [ "${args[12]}" = "c" ]
}

@test "gdb.sh : le -iex précède le fichier vmlinux" {
  : >"$BUILD_DIR/vmlinux"
  run "$REPO/scripts/gdb.sh" gcc-host-debug
  [ "$status" -eq 0 ]
  iex=0 file=0 n=0
  for l in "${lines[@]}"; do
    n=$((n + 1))
    [[ "$l" == add-auto-load-safe-path* ]] && iex=$n
    [[ "$l" == */vmlinux ]] && file=$n
  done
  [ "$iex" -gt 0 ]
  [ "$iex" -lt "$file" ]
}

@test "gdb.sh : GDB_PORT surcharge le port" {
  : >"$BUILD_DIR/vmlinux"
  GDB_PORT=4321 run "$REPO/scripts/gdb.sh" gcc-host-debug
  [[ "$output" == *"target remote :4321"* ]]
}

@test "gdb.sh : gdb absent => message exact avec le paquet" {
  : >"$BUILD_DIR/vmlinux"
  GDB_BIN="$BATS_TEST_TMPDIR/absent-gdb" run "$REPO/scripts/gdb.sh" gcc-host-debug
  [ "$status" -eq 1 ]
  [ "${lines[-1]}" = "[paipro] gdb introuvable : $BATS_TEST_TMPDIR/absent-gdb (paquet Manjaro : gdb ; voir make doctor)" ]
}

@test "gdb.sh : les sources générées sous BUILD_DIR sont aussi cherchées (directory BUILD_DIR)" {
  : >"$BUILD_DIR/vmlinux"
  run "$REPO/scripts/gdb.sh" gcc-host-debug
  [ "$status" -eq 0 ]
  [[ "$output" == *"directory $BUILD_DIR"* ]]
}
