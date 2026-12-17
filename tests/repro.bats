#!/usr/bin/env bats
# Tests de scripts/verify-repro.sh, scripts/compare-toolchains.sh et de la cible make compare,
# sans compilation : BUILD_CMD / BOOT_TEST_CMD sont remplacés par de faux scripts.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR"
  export REPRO_ROOT="$T/build"
  mkdir -p "$REPRO_ROOT"

  # Faux build : écrit bzImage et vmlinux dans $BUILD_DIR. FAKE_VMLINUX_B change vmlinux
  # au second build ; FAKE_SKIP supprime un artefact ; FAKE_FAIL fait échouer le build.
  cat >"$T/fake-build" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
[[ -z "${FAKE_FAIL:-}" ]] || exit 3
mkdir -p "$BUILD_DIR/arch/x86/boot"
echo "$BUILD_DIR" >>"$FAKE_LOG"
[[ -f "$BUILD_DIR/stale" ]] && echo "STALE" >>"$FAKE_LOG"
printf 'bz\n' >"$BUILD_DIR/arch/x86/boot/bzImage"
if [[ "$BUILD_DIR" == *-repro-b && -n "${FAKE_VMLINUX_B:-}" ]]; then
  printf 'vm-b\n' >"$BUILD_DIR/vmlinux"
else
  printf 'vm\n' >"$BUILD_DIR/vmlinux"
fi
[[ -z "${FAKE_SKIP:-}" ]] || rm -f "$BUILD_DIR/$FAKE_SKIP"
FAKE
  chmod +x "$T/fake-build"
  export FAKE_LOG="$T/fake.log"
  : >"$FAKE_LOG"
  export BUILD_CMD="$T/fake-build"
}

@test "verify-repro : variante invalide => erreur, aucun build" {
  run "$REPO/scripts/verify-repro.sh" gcc-hots-base
  [ "$status" -ne 0 ]
  [[ "$output" == *"valeurs valides"* ]]
  [ ! -s "$FAKE_LOG" ]
}

@test "verify-repro : artefacts identiques => code 0, deux hashs, 'identiques'" {
  run "$REPO/scripts/verify-repro.sh" gcc-host-hardened
  [ "$status" -eq 0 ]
  [[ "$output" == *"bzImage : identiques"* ]]
  [[ "$output" == *"vmlinux : identiques"* ]]
  [ "$(grep -cE '[0-9a-f]{64}' <<<"$output")" -ge 4 ]
  [ -d "$REPRO_ROOT/gcc-host-hardened-repro-a" ]
  [ -d "$REPRO_ROOT/gcc-host-hardened-repro-b" ]
}

@test "verify-repro : vmlinux différent => code 1 et commande diffoscope" {
  FAKE_VMLINUX_B=1 run "$REPO/scripts/verify-repro.sh" gcc-host-hardened
  [ "$status" -eq 1 ]
  [[ "$output" == *"bzImage : identiques"* ]]
  [[ "$output" == *"vmlinux : DIFFÉRENTS"* ]]
  [[ "$output" == *"diffoscope $REPRO_ROOT/gcc-host-hardened-repro-a/vmlinux $REPRO_ROOT/gcc-host-hardened-repro-b/vmlinux"* ]]
}

@test "verify-repro : artefact manquant => code 1, message clair" {
  FAKE_SKIP=vmlinux run "$REPO/scripts/verify-repro.sh" gcc-host-hardened
  [ "$status" -eq 1 ]
  [[ "$output" == *"artefact manquant"*"vmlinux"* ]]
}

@test "verify-repro : build en échec => code non nul" {
  FAKE_FAIL=1 run "$REPO/scripts/verify-repro.sh" gcc-host-hardened
  [ "$status" -ne 0 ]
}

@test "verify-repro : les répertoires -repro-a/b sont vidés avant chaque build" {
  mkdir -p "$REPRO_ROOT/gcc-host-hardened-repro-a" "$REPRO_ROOT/gcc-host-hardened-repro-b"
  touch "$REPRO_ROOT/gcc-host-hardened-repro-a/stale" "$REPRO_ROOT/gcc-host-hardened-repro-b/stale"
  run "$REPO/scripts/verify-repro.sh" gcc-host-hardened
  [ "$status" -eq 0 ]
  run grep -c STALE "$FAKE_LOG"
  [ "$status" -eq 1 ]
  [ "$output" = "0" ]
  [ ! -e "$REPRO_ROOT/gcc-host-hardened-repro-a/stale" ]
}

@test "verify-repro : les deux builds reçoivent BUILD_DIR -repro-a puis -repro-b" {
  run "$REPO/scripts/verify-repro.sh" clang-korg-hardened
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$FAKE_LOG")" = "$REPRO_ROOT/clang-korg-hardened-repro-a" ]
  [ "$(sed -n 2p "$FAKE_LOG")" = "$REPRO_ROOT/clang-korg-hardened-repro-b" ]
}

@test "verify-repro : REPRO_ROOT vide ou relatif refusé (rm gardé)" {
  REPRO_ROOT="" run "$REPO/scripts/verify-repro.sh" gcc-host-hardened
  [ "$status" -ne 0 ]
  REPRO_ROOT="relatif" run "$REPO/scripts/verify-repro.sh" gcc-host-hardened
  [ "$status" -ne 0 ]
}

# --- compare-toolchains -------------------------------------------------------

mk_variant() { # <variante> <ligne de .config en plus> <taille vmlinux>
  local d="$REPRO_ROOT/$1"
  mkdir -p "$d/arch/x86/boot"
  {
    echo "# Linux/x86 7.3.9 Kernel Configuration"
    echo "CONFIG_CC_VERSION_TEXT=\"gcc $3\""
    echo "CONFIG_GCC_VERSION=$3"
    echo "CONFIG_COMMON=y"
    echo "$2"
  } >"$d/.config"
  echo bz >"$d/arch/x86/boot/bzImage"
  echo vm >"$d/vmlinux"
}

setup_compare() {
  export REPORT_DIR="$T/rapports" COMPARE_ROOT="$REPRO_ROOT"
  export SIZE_BIN="$T/fake-size"
  printf '#!/usr/bin/env bash\necho "   text    data     bss     dec     hex filename"\necho "  1000     200      30    1230     4ce $1"\n' >"$SIZE_BIN"
  chmod +x "$SIZE_BIN"
  export BOOT_TEST_CMD="$T/fake-boot"
  printf '#!/usr/bin/env bash\n[[ "$1" != *-host-* || -z "${FAKE_HOST_BOOT_FAIL:-}" ]]\n' >"$BOOT_TEST_CMD"
  chmod +x "$BOOT_TEST_CMD"
}

@test "compare-toolchains : cc invalide refusé" {
  run "$REPO/scripts/compare-toolchains.sh" tcc
  [ "$status" -ne 0 ]
  [[ "$output" == *"gcc"*"clang"* ]]
}

@test "compare-toolchains : diff .config, lignes volatiles à part, size, boot" {
  setup_compare
  mk_variant gcc-korg-hardened "CONFIG_GCC_PLUGINS=n" 160200
  mk_variant gcc-host-hardened "CONFIG_GCC_PLUGINS=y" 160100
  run "$REPO/scripts/compare-toolchains.sh" gcc
  [ "$status" -eq 0 ]
  f="$T/rapports/compare-gcc.md"
  [ -f "$f" ]
  # différence réelle dans la section principale, volatile dans sa section
  sec_real="$(sed -n '/^## Différences de configuration/,/^## Lignes volatiles/p' "$f")"
  sec_vol="$(sed -n '/^## Lignes volatiles/,/^## Taille/p' "$f")"
  [[ "$sec_real" == *"CONFIG_GCC_PLUGINS=n"* ]]
  [[ "$sec_real" == *"CONFIG_GCC_PLUGINS=y"* ]]
  [[ "$sec_real" != *"CC_VERSION_TEXT"* ]]
  [[ "$sec_real" != *"CONFIG_COMMON"* ]]
  [[ "$sec_vol" == *"CC_VERSION_TEXT"* ]]
  [[ "$sec_vol" == *"CONFIG_GCC_VERSION"* ]]
  grep -q '1230' "$f"
  grep -qE 'gcc-korg-hardened.*OK' "$f"
  grep -qE 'gcc-host-hardened.*OK' "$f"
}

@test "compare-toolchains : boot en échec signalé" {
  setup_compare
  mk_variant clang-korg-hardened "CONFIG_X=y" 23
  mk_variant clang-host-hardened "CONFIG_X=y" 23
  FAKE_HOST_BOOT_FAIL=1 run "$REPO/scripts/compare-toolchains.sh" clang
  [ "$status" -eq 0 ]
  grep -qE 'clang-host-hardened.*ÉCHEC' "$T/rapports/compare-clang.md"
  grep -qE 'clang-korg-hardened.*OK' "$T/rapports/compare-clang.md"
}

@test "compare-toolchains : artefacts absents => 'non testé', rapport écrit quand même" {
  setup_compare
  mk_variant gcc-korg-hardened "CONFIG_X=y" 1
  run "$REPO/scripts/compare-toolchains.sh" gcc
  [ "$status" -eq 0 ]
  f="$T/rapports/compare-gcc.md"
  grep -q 'non testé' "$f"
  grep -q 'non disponible' "$f"
}

# --- Makefile -------------------------------------------------------------------

@test "make compare CC=clang : passe clang au script" {
  run make -C "$REPO" -n compare CC=clang
  [ "$status" -eq 0 ]
  [[ "$output" == *"scripts/compare-toolchains.sh clang"* ]]
}

@test "make compare COMPILER=clang et défaut gcc ; CC d'environnement ignoré" {
  run make -C "$REPO" -n compare COMPILER=clang
  [[ "$output" == *"scripts/compare-toolchains.sh clang"* ]]
  run env CC=clang make -C "$REPO" -n compare
  [[ "$output" == *"scripts/compare-toolchains.sh gcc"* ]]
}

@test "make verify-repro VARIANT=… appelle verify-repro.sh" {
  run make -C "$REPO" -n verify-repro VARIANT=gcc-korg-hardened
  [ "$status" -eq 0 ]
  [[ "$output" == *"scripts/verify-repro.sh gcc-korg-hardened"* ]]
}

@test "make help liste verify-repro et compare" {
  run make -C "$REPO" help
  [[ "$output" == *"verify-repro"* ]]
  [[ "$output" == *"compare"* ]]
}

# --- repro_env -------------------------------------------------------------------

@test "repro_env : KBUILD_BUILD_VERSION=1 et KAFLAGS avec les mêmes préfixes (pièges du doc noyau)" {
  export KSRC="$T/ksrc"
  git init -q "$KSRC"
  git -C "$KSRC" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
  git -C "$KSRC" tag vtest
  run bash -c "set -euo pipefail; source '$REPO/scripts/lib/common.sh'; KERNEL_TAG=vtest; BUILD_DIR=/tmp/b; variant_parse gcc-host-hardened; repro_env; echo \"\$KBUILD_BUILD_VERSION|\$KAFLAGS\""
  [ "$status" -eq 0 ]
  [ "$output" = "1|-ffile-prefix-map=$KSRC=. -ffile-prefix-map=/tmp/b=." ]
}
