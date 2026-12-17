#!/usr/bin/env bats
# Tests de scripts/doctor.sh (make doctor) : PATH réduit à un répertoire de faux outils,
# on retire un outil et on regarde ce que le diagnostic en dit.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$BIN"
  # Faux outils : tous ceux que doctor.sh connaît, groupes optionnels compris.
  for t in git make ld bc flex bison perl cpio gzip xz bzip2 tar curl gpg file awk \
    sha256sum timeout diff qemu-system-x86_64 \
    clang ld.lld llvm-ar llvm-nm llvm-objcopy gdb python3 diffoscope pahole bats shellcheck mkdocs; do
    printf '#!/bin/sh\nexit 0\n' >"$BIN/$t"
  done
  # Faux gcc : `gcc -E` réussit sauf pour l'en-tête nommé dans FAKE_MISSING_HEADER.
  cat >"$BIN/gcc" <<'STUB'
#!/bin/sh
src="$(/bin/cat)"
case "$src" in *"${FAKE_MISSING_HEADER:-@@aucun@@}"*) exit 1 ;; esac
exit 0
STUB
  chmod +x "$BIN"/*
  # Outils dont common.sh a besoin pour se charger (vrais binaires). Liés après le chmod :
  # il suivrait le lien et échouerait sur un binaire système hors root.
  for t in dirname cat; do ln -s "$(command -v "$t")" "$BIN/$t"; done
  unset QEMU_BIN
}

doctor() {
  PATH="$BIN" /bin/bash "$REPO/scripts/doctor.sh" "$@"
}

@test "doctor : tout est présent => code 0, message de succès" {
  run doctor
  [ "$status" -eq 0 ]
  [[ "$output" == *"[ok] bc"* ]]
  [[ "$output" == *"[ok] en-têtes libelf (gelf.h)"* ]]
  [ "${lines[-1]}" = "[paipro] tous les outils requis sont présents" ]
}

@test "doctor : bc manquant => code 1, ligne MANQUANT et commande pacman" {
  rm "$BIN/bc"
  run doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"[MANQUANT] bc (paquet Manjaro : bc)"* ]]
  [ "${lines[-1]}" = "[paipro] outils requis manquants ; installez-les avec : sudo pacman -S --needed bc" ]
}

@test "doctor : plusieurs manquants => paquets sans doublon, dans l'ordre" {
  rm "$BIN/flex" "$BIN/bison" "$BIN/qemu-system-x86_64" "$BIN/timeout" "$BIN/sha256sum"
  run doctor
  [ "$status" -eq 1 ]
  [ "${lines[-1]}" = "[paipro] outils requis manquants ; installez-les avec : sudo pacman -S --needed flex bison coreutils qemu-system-x86" ]
}

@test "doctor : en-têtes libelf absents (gcc -E échoue) => code 1, paquet libelf" {
  FAKE_MISSING_HEADER=gelf.h run doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"[MANQUANT] en-têtes libelf (gelf.h) (paquet Manjaro : libelf)"* ]]
  [ "${lines[-1]}" = "[paipro] outils requis manquants ; installez-les avec : sudo pacman -S --needed libelf" ]
}

@test "doctor : en-têtes openssl absents => code 1, paquet openssl" {
  FAKE_MISSING_HEADER=openssl/opensslv.h run doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"[MANQUANT] en-têtes OpenSSL (openssl/opensslv.h) (paquet Manjaro : openssl)"* ]]
}

@test "doctor : gcc absent => gcc et les deux en-têtes signalés" {
  rm "$BIN/gcc"
  run doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"[MANQUANT] gcc (paquet Manjaro : gcc)"* ]]
  [[ "$output" == *"[MANQUANT] en-têtes libelf (gelf.h)"* ]]
  [ "${lines[-1]}" = "[paipro] outils requis manquants ; installez-les avec : sudo pacman -S --needed gcc libelf openssl" ]
}

@test "doctor : outil optionnel manquant (groupe non demandé) => code 0, signalé avec son groupe" {
  rm "$BIN/ld.lld" "$BIN/gdb"
  run doctor
  [ "$status" -eq 0 ]
  [[ "$output" == *"[optionnel : clang] ld.lld manquant (paquet Manjaro : lld) — variantes clang-host-*"* ]]
  [[ "$output" == *"[optionnel : debug] gdb manquant (paquet Manjaro : gdb) — make gdb (jalon 7)"* ]]
}

@test "doctor clang : le groupe demandé devient requis => code 1" {
  rm "$BIN/ld.lld"
  run doctor clang
  [ "$status" -eq 1 ]
  [[ "$output" == *"[MANQUANT] ld.lld (paquet Manjaro : lld)"* ]]
  [ "${lines[-1]}" = "[paipro] outils requis manquants ; installez-les avec : sudo pacman -S --needed lld" ]
}

@test "doctor : QEMU_BIN est l'outil QEMU vérifié" {
  rm "$BIN/qemu-system-x86_64"
  QEMU_BIN="$BIN/gzip" run doctor
  [ "$status" -eq 0 ]
}

@test "doctor : groupe inconnu => code 1 et liste des groupes" {
  run doctor nimporte
  [ "$status" -eq 1 ]
  [ "${lines[-1]}" = "[paipro] groupe 'nimporte' inconnu ; groupes : clang debug report repro btf dev" ]
}

@test "make doctor : cible documentée dans make help" {
  run make -C "$REPO" --no-print-directory help
  [[ "$output" == *"make doctor"* ]]
}
