#!/usr/bin/env bats
# Tests de fragments_for_profile, repro_env, kmake et scripts/configure.sh.
# shellcheck disable=SC2016  # le code passé à in_common est volontairement non expansé

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  COMMON="$REPO/scripts/lib/common.sh"
  export KSRC="$BATS_TEST_TMPDIR/ksrc"
  mkdir -p "$KSRC"
}

in_common() {
  bash -c 'source "$1"; shift; eval "$1"' _ "$COMMON" "$1"
}

@test "fragments_for_profile gcc host base : deux chemins dans l'ordre" {
  run in_common 'fragments_for_profile gcc host base'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == */kvm_guest.config ]]
  [[ "${lines[1]}" == */configs/common.config ]]
}

@test "fragments_for_profile clang host hardened : clang.config, pas hardening-gcc" {
  run in_common 'fragments_for_profile clang host hardened'
  [ "$status" -eq 0 ]
  [[ "$output" == *configs/clang.config* ]]
  [[ "$output" != *hardening-gcc.config* ]]
  [[ "$output" == *kernel/configs/hardening.config* ]]
}

@test "fragments_for_profile gcc host hardened : hardening-gcc.config" {
  run in_common 'fragments_for_profile gcc host hardened'
  [[ "$output" == *configs/hardening-gcc.config* ]]
  [[ "$output" != *configs/clang.config* ]]
}

@test "fragments_for_profile gcc korg hardened : sans plugins si korg_has_plugins échoue" {
  run in_common 'korg_has_plugins() { return 1; }; fragments_for_profile gcc korg hardened'
  [[ "$output" != *hardening-gcc.config* ]]
  [[ "$output" == *kernel/configs/hardening.config* ]]
}

@test "fragments_for_profile hardened/kspp/debian : hardening.config du noyau puis celui d'arch/x86, à la suite" {
  for spec in "gcc host hardened" "clang host hardened" "gcc korg kspp" "clang korg kspp" "gcc host debian"; do
    run in_common "korg_has_plugins() { return 0; }; fragments_for_profile $spec"
    [ "$status" -eq 0 ]
    [ "${lines[2]}" = "$KSRC/kernel/configs/hardening.config" ]
    [ "${lines[3]}" = "$KSRC/arch/x86/configs/hardening.config" ]
  done
}

@test "fragments_for_profile gcc host hardened : exactement 5 fragments dans l'ordre" {
  run in_common 'fragments_for_profile gcc host hardened'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 5 ]
  [[ "${lines[0]}" == */kvm_guest.config ]]
  [[ "${lines[1]}" == */configs/common.config ]]
  [[ "${lines[4]}" == */configs/hardening-gcc.config ]]
}

@test "fragments_for_profile gcc korg hardened sans plugins : les deux hardening.config restent" {
  # stdout seul : la raison de l'omission est journalisée sur stderr.
  run in_common 'korg_has_plugins() { return 1; }; fragments_for_profile gcc korg hardened 2>/dev/null'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[3]}" = "$KSRC/arch/x86/configs/hardening.config" ]
}

@test "fragments_for_profile base et debug : pas de hardening.config d'arch/x86" {
  for p in base debug; do
    run in_common "fragments_for_profile gcc host $p"
    [[ "$output" != *arch/x86/configs/hardening.config* ]]
  done
}

@test "fragments_for_profile gcc host debug : pas de hardening.config" {
  run in_common 'fragments_for_profile gcc host debug'
  [[ "$output" != *hardening.config* ]]
  [[ "$output" == *configs/debug.config* ]]
}

@test "fragments_for_profile : kspp et debian sont cumulatifs" {
  run in_common 'fragments_for_profile clang host kspp'
  [[ "${lines[-1]}" == */configs/kspp.config ]]
  run in_common 'fragments_for_profile clang host debian'
  [[ "${lines[-2]}" == */configs/kspp.config ]]
  [[ "${lines[-1]}" == */configs/debian.config ]]
}

@test "fragments_for_profile : profil inconnu refusé" {
  run in_common 'fragments_for_profile gcc host nope'
  [ "$status" -ne 0 ]
}

@test "repro_env : timestamp = date du commit du tag" {
  git -C "$KSRC" init -q
  GIT_COMMITTER_DATE="2026-01-02T03:04:05+00:00" GIT_AUTHOR_DATE="2026-01-02T03:04:05+00:00" \
    git -C "$KSRC" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
  git -C "$KSRC" tag vtest
  expected="$(git -C "$KSRC" log -1 --format=%cI "vtest^{commit}")"
  run in_common 'KERNEL_TAG=vtest; BUILD_DIR=/tmp/b; repro_env; echo "$KBUILD_BUILD_TIMESTAMP|$KBUILD_BUILD_USER|$KBUILD_BUILD_HOST|$KCFLAGS"'
  [ "$status" -eq 0 ]
  [ "$output" = "$expected|paipro|linux-kernel-custom|-ffile-prefix-map=$KSRC=. -ffile-prefix-map=/tmp/b=." ]
}

@test "repro_env : tag absent => échec" {
  git -C "$KSRC" init -q
  run in_common 'KERNEL_TAG=absent; BUILD_DIR=/tmp/b; repro_env'
  [ "$status" -ne 0 ]
}

@test "kmake : korg sans toolchains => message explicite" {
  export TOOLCHAINS_DIR="$BATS_TEST_TMPDIR/vide"
  run in_common 'variant_parse gcc-korg-base; BUILD_DIR=/tmp/b; kmake bzImage'
  [ "$status" -ne 0 ]
  [[ "$output" == *"toolchain kernel.org non installée"* ]]
  [[ "$output" == *"make toolchains"* ]]
}

# Faux KSRC : merge_config.sh minimal (concatène les fragments) et fragments requis.
make_fake_ksrc() {
  mkdir -p "$KSRC/scripts/kconfig" "$KSRC/arch/x86/configs" "$KSRC/kernel/configs"
  cat >"$KSRC/scripts/kconfig/merge_config.sh" <<'STUB'
#!/usr/bin/env bash
# Stub de test : merge_config.sh -m -O <dir> <base> <fragments...>
out="$3"; shift 4
cat "$@" >>"$out/.config"
[[ -z "${STUB_NORMALIZE:-}" ]] || sed -i 's/^\(CONFIG_[A-Z0-9_]*\)=n$/# \1 is not set/' "$out/.config"
[[ -z "${STUB_DROP:-}" ]] || sed -i "/${STUB_DROP}/d" "$out/.config"
STUB
  chmod +x "$KSRC/scripts/kconfig/merge_config.sh"
  echo "CONFIG_KVM_GUEST=y" >"$KSRC/arch/x86/configs/kvm_guest.config"
  echo "CONFIG_MODULES=n" >"$KSRC/kernel/configs/hardening.config"
  echo "CONFIG_LEGACY_VSYSCALL_NONE=y" >"$KSRC/arch/x86/configs/hardening.config"
  # configure.sh exige HEAD sur le tag figé et un arbre propre (ksrc_require_tag) : on versionne.
  git -C "$KSRC" init -q
  git -C "$KSRC" add -A
  git -C "$KSRC" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m ksrc
  git -C "$KSRC" tag "$(cat "$REPO/KERNEL_VERSION")"
}

@test "configure.sh : un .config obsolète n'est jamais réutilisé (Review Focus 4)" {
  make_fake_ksrc
  export BUILD_DIR="$BATS_TEST_TMPDIR/build"
  mkdir -p "$BUILD_DIR"
  echo "CONFIG_DEBUG_INFO_DWARF5=y" >"$BUILD_DIR/.config"
  STUB_NORMALIZE=1 KMAKE_STUB=1 run "$REPO/scripts/configure.sh" gcc-host-base
  [ "$status" -eq 0 ]
  [ -f "$BUILD_DIR/.config" ]
  run grep -c CONFIG_DEBUG_INFO_DWARF5 "$BUILD_DIR/.config"
  [ "$status" -eq 1 ]
  [ "$output" = "0" ]
  grep -q '^# CONFIG_MODULES is not set' "$BUILD_DIR/.config"
}

@test "configure.sh : avertit pour une option demandée absente du .config final" {
  make_fake_ksrc
  export BUILD_DIR="$BATS_TEST_TMPDIR/build"
  # le stub de merge_config simule une option perdue
  STUB_DROP=CONFIG_BLK_DEV_INITRD KMAKE_STUB=1 run "$REPO/scripts/configure.sh" gcc-host-base
  [ "$status" -eq 0 ]
  [[ "$output" == *"CONFIG_BLK_DEV_INITRD"* ]]
  [[ "$output" == *"absente"* ]]
}

@test "configure.sh : fragment manquant => die explicite" {
  make_fake_ksrc
  export BUILD_DIR="$BATS_TEST_TMPDIR/build"
  # Copie du dépôt (common.sh déduit REPO_ROOT de son emplacement) privée de configs/debian.config.
  local copy="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$copy"
  cp -R "$REPO/scripts" "$REPO/configs" "$REPO/KERNEL_VERSION" "$REPO/TOOLCHAINS" "$copy/"
  rm "$copy/configs/debian.config"
  KMAKE_STUB=1 run "$copy/scripts/configure.sh" gcc-host-debian
  [ "$status" -ne 0 ]
  [[ "$output" == *"debian.config"* ]]
  [[ "$output" == *"introuvable"* ]]
}

@test "configure.sh : le profil debian se configure (debian.config livré)" {
  make_fake_ksrc
  export BUILD_DIR="$BATS_TEST_TMPDIR/build"
  KMAKE_STUB=1 run "$REPO/scripts/configure.sh" gcc-host-debian
  [ "$status" -eq 0 ]
  [ -f "$BUILD_DIR/.config" ]
}

# raison_guard <fichier> : échoue si une option n'est pas précédée d'une ligne `# raison : …`.
raison_guard() {
  awk '
    /^# raison :/ { r = 1; next }
    /^CONFIG_[A-Za-z0-9_]+=/ || /^# CONFIG_[A-Za-z0-9_]+ is not set/ { if (!r) { print "sans raison: " $0; bad = 1 } ; r = 0; next }
    /^#/ { next }
    /^$/ { r = 0 }
    END { exit bad }
  ' "$1"
}

@test "debian.config : chaque option porte un commentaire « raison : »" {
  run raison_guard "$REPO/configs/debian.config"
  [ "$status" -eq 0 ]
}

@test "garde « raison : » : une option sans raison fait échouer" {
  printf '# raison : ok\nCONFIG_A=y\nCONFIG_B=y\n' >"$BATS_TEST_TMPDIR/mauvais.config"
  run raison_guard "$BATS_TEST_TMPDIR/mauvais.config"
  [ "$status" -ne 0 ]
  [[ "$output" == *"CONFIG_B=y"* ]]
}

@test "configure.sh : variante invalide => erreur, rien lancé" {
  run "$REPO/scripts/configure.sh" gcc-hots-base
  [ "$status" -ne 0 ]
  [[ "$output" == *"valeurs valides"* ]]
}

@test "build.sh : n'appelle ni configure ni kmake si la vérification échoue" {
  export BUILD_DIR="$BATS_TEST_TMPDIR/build"
  run "$REPO/scripts/build.sh" gcc-host-base
  [ "$status" -eq 1 ]
  [ "${lines[-1]}" = "[paipro] $KSRC n'est pas un dépôt git (lancez : make fetch)" ]
  [[ "$output" != *"+ "*configure.sh* ]]
  [ ! -e "$BUILD_DIR/.config" ]
}

@test "configure.sh : CONFIG_X=n réécrit en 'is not set' par Kconfig => aucun avertissement" {
  make_fake_ksrc
  export BUILD_DIR="$BATS_TEST_TMPDIR/build"
  STUB_NORMALIZE=1 KMAKE_STUB=1 run "$REPO/scripts/configure.sh" gcc-host-base
  [ "$status" -eq 0 ]
  grep -q '^# CONFIG_MODULES is not set' "$BUILD_DIR/.config"
  [[ "$output" != *avertissement* ]]
  [[ "$output" == *"0 option(s) non appliquée(s)"* ]]
}

@test "config_unapplied : une option surchargée par un fragment ultérieur n'est pas signalée" {
  printf 'CONFIG_A=y\nCONFIG_B=y\n' >"$BATS_TEST_TMPDIR/f1"
  printf 'CONFIG_A=n\n' >"$BATS_TEST_TMPDIR/f2"
  printf '# CONFIG_A is not set\nCONFIG_B=y\n' >"$BATS_TEST_TMPDIR/cfg"
  run in_common "config_unapplied $BATS_TEST_TMPDIR/cfg $BATS_TEST_TMPDIR/f1 $BATS_TEST_TMPDIR/f2"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "config_unapplied : une option demandée qui disparaît est signalée" {
  printf 'CONFIG_A=y\nCONFIG_B=y\n' >"$BATS_TEST_TMPDIR/f1"
  printf 'CONFIG_B=y\n' >"$BATS_TEST_TMPDIR/cfg"
  run in_common "config_unapplied $BATS_TEST_TMPDIR/cfg $BATS_TEST_TMPDIR/f1"
  [ "$output" = "CONFIG_A" ]
}

# --- Jalon 2 : durcissement GCC ----------------------------------------------

@test "latent_entropy_seed : 0x + 16 premiers hex de sha256(tag), valeur figée pour v7.3.9" {
  run in_common 'latent_entropy_seed v7.3.9'
  [ "$status" -eq 0 ]
  [ "$output" = "0xd3b0d8be1bfc834e" ]
}

@test "latent_entropy_seed : défaut = KERNEL_TAG, même calcul que sha256sum" {
  expected="0x$(printf '%s' vtest | sha256sum | cut -c1-16)"
  run in_common 'KERNEL_TAG=vtest; latent_entropy_seed'
  [ "$output" = "$expected" ]
}

repro_git_tag() {
  git -C "$KSRC" init -q
  git -C "$KSRC" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
  git -C "$KSRC" tag vtest
}

@test "repro_env gcc : KCFLAGS porte -frandom-seed dérivé du tag (graine latent_entropy)" {
  repro_git_tag
  seed="0x$(printf '%s' vtest | sha256sum | cut -c1-16)"
  run in_common 'KERNEL_TAG=vtest; BUILD_DIR=/tmp/b; variant_parse gcc-host-hardened; repro_env; echo "$KCFLAGS"'
  [ "$status" -eq 0 ]
  [ "$output" = "-ffile-prefix-map=$KSRC=. -ffile-prefix-map=/tmp/b=. -frandom-seed=$seed" ]
}

@test "repro_env clang : pas de -frandom-seed" {
  repro_git_tag
  run in_common 'KERNEL_TAG=vtest; BUILD_DIR=/tmp/b; variant_parse clang-host-hardened; repro_env; echo "$KCFLAGS"'
  [ "$status" -eq 0 ]
  [[ "$output" != *random-seed* ]]
}

@test "configs/hardening-gcc.config : plugins, latent_entropy, KSTACK_ERASE, pas de randstruct" {
  f="$REPO/configs/hardening-gcc.config"
  [ -f "$f" ]
  grep -qx 'CONFIG_GCC_PLUGINS=y' "$f"
  grep -qx 'CONFIG_GCC_PLUGIN_LATENT_ENTROPY=y' "$f"
  grep -qx 'CONFIG_KSTACK_ERASE=y' "$f"
  grep -qx '# CONFIG_RANDSTRUCT_FULL is not set' "$f"
  grep -qx 'CONFIG_RANDSTRUCT_NONE=y' "$f"
}

@test "configure.sh gcc-host-hardened : les fragments existent, la config est générée" {
  make_fake_ksrc
  export BUILD_DIR="$BATS_TEST_TMPDIR/build"
  STUB_NORMALIZE=1 KMAKE_STUB=1 run "$REPO/scripts/configure.sh" gcc-host-hardened
  [ "$status" -eq 0 ]
  grep -qx 'CONFIG_GCC_PLUGIN_LATENT_ENTROPY=y' "$BUILD_DIR/.config"
  grep -qx 'CONFIG_LEGACY_VSYSCALL_NONE=y' "$BUILD_DIR/.config"
}

# --- Jalon 3 : toolchains kernel.org -------------------------------------------

# Faux répertoire toolchains/ et faux TOOLCHAINS : versions de test, binaires factices.
fake_toolchains() {
  export TOOLCHAINS_FILE="$BATS_TEST_TMPDIR/TOOLCHAINS"
  printf 'khc=%s\nllvm=99.1.0\ngcc=98.2.0\n' "$(printf '%040d' 0)" >"$TOOLCHAINS_FILE"
  export TOOLCHAINS_DIR="$BATS_TEST_TMPDIR/toolchains"
  mkdir -p "$TOOLCHAINS_DIR/llvm-99.1.0/bin" "$TOOLCHAINS_DIR/gcc-98.2.0/bin"
  printf '#!/bin/sh\necho clang\n' >"$TOOLCHAINS_DIR/llvm-99.1.0/bin/clang"
  # Faux gcc : -print-file-name=plugin renvoie $FAKE_PLUGIN_DIR (ou « plugin » s'il est vide).
  cat >"$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc" <<'STUB'
#!/bin/sh
[ "$1" = -print-file-name=plugin ] && { echo "${FAKE_PLUGIN_DIR:-plugin}"; exit 0; }
exit 1
STUB
  chmod +x "$TOOLCHAINS_DIR"/*/bin/*
}

@test "fragments_for_profile gcc korg hardened : KORG_HAS_PLUGINS=0 => sans hardening-gcc.config, raison journalisée" {
  KORG_HAS_PLUGINS=0 run in_common 'fragments_for_profile gcc korg hardened'
  [ "$status" -eq 0 ]
  [[ "$output" != *hardening-gcc.config* ]]
  [[ "$output" == *kernel/configs/hardening.config* ]]
  [[ "$output" == *"sans plugins"* ]]
}

@test "fragments_for_profile gcc korg hardened : KORG_HAS_PLUGINS=1 => hardening-gcc.config" {
  KORG_HAS_PLUGINS=1 run in_common 'fragments_for_profile gcc korg hardened'
  [ "$status" -eq 0 ]
  [[ "$output" == *configs/hardening-gcc.config* ]]
}

@test "fragments_for_profile clang korg hardened : clang.config, korg_has_plugins sans effet" {
  KORG_HAS_PLUGINS=0 run in_common 'fragments_for_profile clang korg hardened'
  [[ "$output" == *configs/clang.config* ]]
  [[ "$output" != *hardening-gcc.config* ]]
}

@test "korg_has_plugins : KORG_HAS_PLUGINS invalide => refus" {
  KORG_HAS_PLUGINS=oui run in_common 'korg_has_plugins'
  [ "$status" -ne 0 ]
  [[ "$output" == *KORG_HAS_PLUGINS* ]]
}

@test "korg_has_plugins : le gcc kernel.org renvoie un répertoire de plugins complet => 0" {
  fake_toolchains
  export FAKE_PLUGIN_DIR="$BATS_TEST_TMPDIR/plugin"
  mkdir -p "$FAKE_PLUGIN_DIR/include"
  : >"$FAKE_PLUGIN_DIR/include/plugin-version.h"
  run in_common 'korg_has_plugins'
  [ "$status" -eq 0 ]
}

@test "korg_has_plugins : -print-file-name=plugin renvoie « plugin » (non trouvé) => 1" {
  fake_toolchains
  run in_common 'korg_has_plugins'
  [ "$status" -eq 1 ]
}

@test "korg_has_plugins : répertoire sans en-têtes de plugins => 1" {
  fake_toolchains
  export FAKE_PLUGIN_DIR="$BATS_TEST_TMPDIR/plugin"
  mkdir -p "$FAKE_PLUGIN_DIR"
  run in_common 'korg_has_plugins'
  [ "$status" -eq 1 ]
}

@test "korg_has_plugins : gcc kernel.org absent => 1" {
  export TOOLCHAINS_DIR="$BATS_TEST_TMPDIR/vide"
  run in_common 'korg_has_plugins'
  [ "$status" -eq 1 ]
}

@test "toolchain_version : lit TOOLCHAINS, refuse une version absente ou mal formée" {
  fake_toolchains
  run in_common 'toolchain_version llvm; toolchain_version gcc'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 99.1.0 ]
  [ "${lines[1]}" = 98.2.0 ]
  printf 'gcc=16.2.0;rm\n' >"$TOOLCHAINS_FILE"
  run in_common 'toolchain_version gcc'
  [ "$status" -ne 0 ]
  run in_common 'toolchain_version llvm'
  [ "$status" -ne 0 ]
}

@test "kmake clang korg : LLVM=<toolchains>/llvm-<v>/bin/ (barre finale)" {
  fake_toolchains
  run in_common 'variant_parse clang-korg-base; BUILD_DIR=/tmp/b; KMAKE_STUB=1 kmake bzImage'
  [ "$status" -eq 0 ]
  [[ "$output" == *" LLVM=$TOOLCHAINS_DIR/llvm-99.1.0/bin/ bzImage"* ]]
  [[ "$output" != *CROSS_COMPILE* ]]
}

@test "kmake gcc korg : CROSS_COMPILE=<toolchains>/gcc-<v>/bin/x86_64-linux-" {
  fake_toolchains
  run in_common 'variant_parse gcc-korg-hardened; BUILD_DIR=/tmp/b; KMAKE_STUB=1 kmake bzImage'
  [ "$status" -eq 0 ]
  [[ "$output" == *" CROSS_COMPILE=$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux- bzImage"* ]]
  [[ "$output" == *"LOCALVERSION=-paipro-gcc"* ]]
  [[ "$output" != *LLVM=* ]]
}

@test "kmake clang host : LLVM=1, inchangé" {
  run in_common 'variant_parse clang-host-base; BUILD_DIR=/tmp/b; KMAKE_STUB=1 kmake bzImage'
  [ "$status" -eq 0 ]
  [[ "$output" == *" LLVM=1 bzImage"* ]]
}

@test "kmake korg : un seul des deux toolchains installé => l'autre refusé" {
  fake_toolchains
  rm -rf "$TOOLCHAINS_DIR/llvm-99.1.0"
  run in_common 'variant_parse clang-korg-base; BUILD_DIR=/tmp/b; KMAKE_STUB=1 kmake bzImage'
  [ "$status" -ne 0 ]
  [[ "$output" == *"llvm-99.1.0"* ]]
  [[ "$output" == *"make toolchains"* ]]
}

@test "TOOLCHAINS : lignes llvm= et gcc= au format version, khc= intact" {
  f="$REPO/TOOLCHAINS"
  grep -qE '^llvm=[0-9]+\.[0-9]+\.[0-9]+$' "$f"
  grep -qE '^gcc=[0-9]+\.[0-9]+\.[0-9]+$' "$f"
  grep -qE '^khc=[0-9a-f]{40}$' "$f"
}

@test "configs/clang.config : exactement CFI, LTO_CLANG_THIN et KSTACK_ERASE activés" {
  run grep -E '^CONFIG_[A-Z0-9_]+=' "$REPO/configs/clang.config"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = "CONFIG_CFI=y" ]
  [ "${lines[1]}" = "CONFIG_LTO_CLANG_THIN=y" ]
  [ "${lines[2]}" = "CONFIG_KSTACK_ERASE=y" ]
  run grep -E '^CONFIG_(CFI_CLANG|CFI_PERMISSIVE)=' "$REPO/configs/clang.config"
  [ "$status" -ne 0 ]
}

@test "fragments_for_profile clang host hardened : le clang.config renvoyé existe" {
  run in_common 'fragments_for_profile clang host hardened'
  [ "$status" -eq 0 ]
  [ -f "$REPO/configs/clang.config" ]
  grep -qx "$REPO/configs/clang.config" <<<"$output"
}

# --- configs/kspp.config (jalon 6) ---------------------------------------------

# _kspp_opts <fragment> : noms des options posées par un fragment (CONFIG_X=… ou « is not set »).
_kspp_opts() {
  sed -nE 's/^(CONFIG_[A-Z0-9_]+)=.*/\1/p; s/^# (CONFIG_[A-Z0-9_]+) is not set$/\1/p' "$1" | sort -u
}

@test "configs/kspp.config : chaque ligne non commentaire est une affectation Kconfig valide" {
  [ -f "$REPO/configs/kspp.config" ]
  local bad
  # Commentaires = lignes vides ou commençant par « # », sauf la forme « # CONFIG_X is not set ».
  # Valeurs : y, entier, hexadécimal 0x… (symboles de type hex) ou chaîne entre guillemets.
  bad="$(grep -vE '^$|^#( |$)' "$REPO/configs/kspp.config" \
    | grep -vE '^CONFIG_[A-Z0-9_]+=(y|[0-9]+|0x[0-9a-fA-F]+|"[^"]*")$' || true)"
  bad+="$(grep -E '^# CONFIG_' "$REPO/configs/kspp.config" \
    | grep -vE '^# CONFIG_[A-Z0-9_]+ is not set$' || true)"
  [ -z "$bad" ] || { echo "lignes invalides : $bad"; false; }
  [ -n "$(_kspp_opts "$REPO/configs/kspp.config")" ]
}

@test "configs/kspp.config : aucune option déjà posée par hardening-gcc.config ou clang.config" {
  # Ne couvre que les fragments du dépôt : les hardening.config du noyau (dans $KSRC) sont vérifiés à la main.
  [ -f "$REPO/configs/kspp.config" ]
  local dup
  dup="$(comm -12 <(_kspp_opts "$REPO/configs/kspp.config") \
    <(cat <(_kspp_opts "$REPO/configs/hardening-gcc.config") <(_kspp_opts "$REPO/configs/clang.config") | sort -u))"
  [ -z "$dup" ] || { echo "doublons : $dup"; false; }
}

@test "configs/kspp.config : chaque option est précédée d'un commentaire « # raison »" {
  run awk '
    /^CONFIG_|^# CONFIG_[A-Z0-9_]+ is not set$/ { if (prev !~ /^# raison : /) { print "sans raison : " $0; bad = 1 } }
    { prev = $0 }
    END { exit bad }' "$REPO/configs/kspp.config"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "configs/kspp.config : une option n'apparaît qu'une fois" {
  run bash -c "sed -nE 's/^(CONFIG_[A-Z0-9_]+)=.*/\1/p; s/^# (CONFIG_[A-Z0-9_]+) is not set\$/\1/p' '$REPO/configs/kspp.config' | sort | uniq -d"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "fragments_for_profile gcc et clang kspp : le kspp.config renvoyé existe" {
  for cc in gcc clang; do
    run in_common "fragments_for_profile $cc host kspp"
    [ "$status" -eq 0 ]
    [ "${lines[-1]}" = "$REPO/configs/kspp.config" ]
    [ -f "${lines[-1]}" ]
  done
}

@test "repro_env : chemins résolus (realpath) pour -ffile-prefix-map, comme srctree/objtree de Kbuild" {
  repro_git_tag
  ln -s "$KSRC" "$BATS_TEST_TMPDIR/lien-ksrc"
  mkdir -p "$BATS_TEST_TMPDIR/vrai-build"
  ln -s "$BATS_TEST_TMPDIR/vrai-build" "$BATS_TEST_TMPDIR/lien-build"
  real_ksrc="$(realpath "$KSRC")"
  real_build="$(realpath "$BATS_TEST_TMPDIR/vrai-build")"
  KSRC="$BATS_TEST_TMPDIR/lien-ksrc" run in_common "KERNEL_TAG=vtest; BUILD_DIR=$BATS_TEST_TMPDIR/lien-build; variant_parse clang-host-base; repro_env; echo \"\$KCFLAGS\""
  [ "$status" -eq 0 ]
  [ "$output" = "-ffile-prefix-map=$real_ksrc=. -ffile-prefix-map=$real_build=." ]
}
