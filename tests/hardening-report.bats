#!/usr/bin/env bats
# Tests de scripts/hardening-report.sh sans réseau : le dépôt kernel-hardening-checker est
# remplacé par un dépôt git local (KHC_URL) et l'outil par un faux script (KHC_BIN) qui
# imprime une sortie réelle tronquée de la version figée (v0.6.17.1, mode show_fail).

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR"

  # Dépôt « amont » local avec deux commits : on fige le premier.
  export KHC_URL="$T/khc-origin"
  git init -q "$KHC_URL"
  echo v1 >"$KHC_URL/f"
  git -C "$KHC_URL" add f
  git -C "$KHC_URL" -c user.name=t -c user.email=t@t commit -q -m v1
  PINNED="$(git -C "$KHC_URL" rev-parse HEAD)"
  echo v2 >"$KHC_URL/f"
  git -C "$KHC_URL" -c user.name=t -c user.email=t@t commit -q -am v2

  export TOOLCHAINS_FILE="$T/TOOLCHAINS"
  printf '# kernel-hardening-checker v0.6.17.1\nkhc=%s\n' "$PINNED" >"$TOOLCHAINS_FILE"
  export KHC_DIR="$T/downloads/kernel-hardening-checker"
  export REPORT_DIR="$T/rapports"
  export BUILD_DIR="$T/build/gcc-host-base"
  mkdir -p "$BUILD_DIR"
  echo '# Linux/x86 7.3.9 Kernel Configuration' >"$BUILD_DIR/.config"

  # Faux outil : note ses arguments, imprime une sortie show_fail réaliste.
  export KHC_ARGS="$T/khc-args"
  export KHC_BIN="$T/fake-khc"
  cat >"$KHC_BIN" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$KHC_ARGS"
[[ -z "${FAKE_RC:-}" ]] || exit "$FAKE_RC"
cat <<'OUT'
[+] Special report mode: show_fail
[+] Kconfig file to check: build/gcc-host-base/.config
[+] Detected kernel version: (7, 3, 9)
[+] Detected architecture: X86_64
=========================================================================================================================
             option_name              | type  |      reason      | decision |desired_val | check_result
=========================================================================================================================
CONFIG_SLUB_DEBUG                     |kconfig| self_protection  |defconfig |     y      | FAIL: is not found
CONFIG_PROC_MEM_NO_FORCE              |kconfig| harden_userspace |a13xp0p0v |     y      | FAIL: is not found

OUT
[[ -n "${FAKE_NO_SUMMARY:-}" ]] || echo "[+] Config check is finished: 'OK' - 164 (suppressed in output) / 'FAIL' - 84"
FAKE
  chmod +x "$KHC_BIN"
}

report() {
  run "$REPO/scripts/hardening-report.sh" "$@"
}

@test "hardening-report : rapport écrit, compteurs OK/FAIL affichés" {
  report gcc-host-base
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK=164 FAIL=84"* ]]
  [ -f "$REPORT_DIR/gcc-host-base.txt" ]
  grep -q "CONFIG_SLUB_DEBUG" "$REPORT_DIR/gcc-host-base.txt"
  grep -q "'FAIL' - 84" "$REPORT_DIR/gcc-host-base.txt"
}

@test "hardening-report : en-tête du rapport = variante, tag et commit figé" {
  report gcc-host-base
  [ "$status" -eq 0 ]
  head -n 1 "$REPORT_DIR/gcc-host-base.txt" | grep -q "gcc-host-base"
  head -n 1 "$REPORT_DIR/gcc-host-base.txt" | grep -q "$PINNED"
}

@test "hardening-report : l'outil reçoit -c <.config> -m show_fail" {
  report gcc-host-base
  [ "$status" -eq 0 ]
  [ "$(cat "$KHC_ARGS")" = "$(printf -- '-c\n%s\n-m\nshow_fail' "$BUILD_DIR/.config")" ]
}

@test "hardening-report : le clone est figé sur le commit de TOOLCHAINS, pas sur la tête amont" {
  report gcc-host-base
  [ "$status" -eq 0 ]
  [ "$(git -C "$KHC_DIR" rev-parse HEAD)" = "$PINNED" ]
}

@test "hardening-report : un clone existant sur un autre commit est ramené au commit figé" {
  git clone -q "$KHC_URL" "$KHC_DIR"
  [ "$(git -C "$KHC_DIR" rev-parse HEAD)" != "$PINNED" ]
  report gcc-host-base
  [ "$status" -eq 0 ]
  [ "$(git -C "$KHC_DIR" rev-parse HEAD)" = "$PINNED" ]
}

@test "hardening-report : commit figé introuvable => échec, outil non lancé, pas de rapport" {
  printf 'khc=%s\n' 0123456789abcdef0123456789abcdef01234567 >"$TOOLCHAINS_FILE"
  report gcc-host-base
  [ "$status" -ne 0 ]
  [ ! -e "$KHC_ARGS" ]
  [ ! -e "$REPORT_DIR/gcc-host-base.txt" ]
}

@test "hardening-report : HEAD différent du commit figé après checkout => échec (fail closed)" {
  # Faux git : tout passe au vrai git, sauf « rev-parse HEAD » qui ment.
  mkdir -p "$BATS_TEST_TMPDIR/shim"
  real_git="$(command -v git)"
  cat >"$BATS_TEST_TMPDIR/shim/git" <<SHIM
#!/usr/bin/env bash
if [[ "\${*: -2}" == "rev-parse HEAD" ]]; then echo ffffffffffffffffffffffffffffffffffffffff; exit 0; fi
exec "$real_git" "\$@"
SHIM
  chmod +x "$BATS_TEST_TMPDIR/shim/git"
  PATH="$BATS_TEST_TMPDIR/shim:$PATH" report gcc-host-base
  [ "$status" -ne 0 ]
  [[ "$output" == *"$PINNED"* ]]
  [ ! -e "$KHC_ARGS" ]
  [ ! -e "$REPORT_DIR/gcc-host-base.txt" ]
}

@test "hardening-report : ligne khc= absente de TOOLCHAINS => échec explicite" {
  echo '# vide' >"$TOOLCHAINS_FILE"
  report gcc-host-base
  [ "$status" -ne 0 ]
  [[ "$output" == *"khc="* ]]
}

@test "hardening-report : SHA mal formé (abrégé) => échec" {
  echo 'khc=afc376f' >"$TOOLCHAINS_FILE"
  report gcc-host-base
  [ "$status" -ne 0 ]
  [[ "$output" == *"40"* ]]
  [ ! -e "$KHC_ARGS" ]
}

@test "hardening-report : .config absent => échec avec la commande à lancer" {
  rm "$BUILD_DIR/.config"
  report gcc-host-base
  [ "$status" -ne 0 ]
  [[ "$output" == *"make config VARIANT=gcc-host-base"* ]]
}

@test "hardening-report : sortie sans ligne de bilan => échec, aucun rapport (même partiel)" {
  FAKE_NO_SUMMARY=1 report gcc-host-base
  [ "$status" -ne 0 ]
  [ ! -e "$REPORT_DIR/gcc-host-base.txt" ]
  [ -z "$(ls -A "$REPORT_DIR" 2>/dev/null)" ]
}

@test "hardening-report : l'outil échoue => échec, ancien rapport conservé intact" {
  mkdir -p "$REPORT_DIR"
  echo ancien >"$REPORT_DIR/gcc-host-base.txt"
  FAKE_RC=3 report gcc-host-base
  [ "$status" -ne 0 ]
  [ "$(cat "$REPORT_DIR/gcc-host-base.txt")" = ancien ]
}

@test "hardening-report : variante invalide => erreur, rien lancé" {
  report gcc-hots-base
  [ "$status" -ne 0 ]
  [[ "$output" == *"valeurs valides"* ]]
  [ ! -e "$KHC_DIR" ]
}

@test "hardening-report : python3 absent (sans KHC_BIN) => message exact, rien n'est cloné" {
  unset KHC_BIN
  PYTHON="$T/absent-python" run "$REPO/scripts/hardening-report.sh" gcc-host-base
  [ "$status" -eq 1 ]
  [ "${lines[-1]}" = "[paipro] python3 introuvable : $T/absent-python (paquet Manjaro : python ; voir make doctor)" ]
  [ ! -e "$KHC_DIR" ]
}
