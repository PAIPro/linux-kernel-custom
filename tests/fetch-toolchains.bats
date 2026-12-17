#!/usr/bin/env bats
# Tests de scripts/fetch-toolchains.sh sans réseau : faux miroir local (TOOLCHAIN_MIRROR=file://),
# archives factices à la disposition de kernel.org, signées par des clés jetables. Les `.tar.sign`
# portent, comme sur kernel.org, sur le tar **décompressé** (Review Focus 5).
# shellcheck disable=SC2016  # les faux binaires sont écrits volontairement sans expansion

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR"
  export VERIFY_GNUPGHOME="$T/gh"
  mkdir -m 700 "$VERIFY_GNUPGHOME"
  export GNUPGHOME="$VERIFY_GNUPGHOME"
  export FINGERPRINTS="$T/fingerprints.txt"
  : >"$FINGERPRINTS"
  export TOOLCHAINS_FILE="$T/TOOLCHAINS"
  printf 'khc=%s\nllvm=99.1.0\ngcc=98.2.0\n' "$(printf '%040d' 0)" >"$TOOLCHAINS_FILE"
  export TOOLCHAINS_DIR="$T/toolchains"
  export DOWNLOAD_DIR="$T/downloads"
  MIRROR="$T/mirror"
  export TOOLCHAIN_MIRROR="file://$MIRROR"
  # Toute importation de clé passe par un répertoire local (jamais le réseau).
  export TOOLCHAIN_KEY_URL="file://$T/keys"
  mkdir -p "$T/keys"
  GCC_DIR="$MIRROR/crosstool/files/bin/x86_64/98.2.0"
  GCC_TAR="x86_64-gcc-98.2.0-nolibc-x86_64-linux.tar"
  LLVM_DIR="$MIRROR/llvm/files"
  LLVM_TAR="llvm-99.1.0-x86_64.tar"
  mkdir -p "$GCC_DIR" "$LLVM_DIR"
}

teardown() {
  gpgconf --kill all 2>/dev/null || true
}

gen_key() {
  gpg --batch --quiet --passphrase '' \
    --quick-gen-key "$1 <$1@example.invalid>" ed25519 sign never 2>/dev/null
  gpg --batch --with-colons --list-keys "$1@example.invalid" \
    | awk -F: '$1 == "fpr" {print $10; exit}'
}

# trust <fpr> [rôle] : autorise l'empreinte pour le rôle (défaut : toolchain-gcc).
trust() {
  echo "$1 ${2:-toolchain-gcc} # test — source 2 : https://example.invalid" >>"$FINGERPRINTS"
}

# make_gcc_tar <version annoncée> : tar factice à la disposition du crosstool
# (gcc-<v>-nolibc/x86_64-linux/bin/x86_64-linux-gcc), non compressé, dans $T/gcc.tar.
make_gcc_tar() {
  local d="$T/src-gcc"
  rm -rf "$d"
  mkdir -p "$d/gcc-98.2.0-nolibc/x86_64-linux/bin" "$d/gcc-98.2.0-nolibc/x86_64-linux/libexec"
  printf '#!/bin/sh\n[ "$1" = -dumpfullversion ] && echo %s\nexit 0\n' "$1" \
    >"$d/gcc-98.2.0-nolibc/x86_64-linux/bin/x86_64-linux-gcc"
  chmod +x "$d/gcc-98.2.0-nolibc/x86_64-linux/bin/x86_64-linux-gcc"
  tar -cf "$T/gcc.tar" -C "$d" gcc-98.2.0-nolibc
}

# make_llvm_tar <version> [lien] : sans <lien>, bin/clang est un fichier ; avec, bin/clang est un lien
# symbolique vers <lien> (clang-99 : disposition standard de LLVM).
make_llvm_tar() {
  local d="$T/src-llvm" b
  rm -rf "$d"
  b="$d/llvm-99.1.0-x86_64/bin"
  mkdir -p "$b"
  if [[ -n "${2:-}" ]]; then
    printf '#!/bin/sh\necho "ClangBuiltLinux clang version %s"\n' "$1" >"$b/clang-99"
    chmod +x "$b/clang-99"
    ln -s "$2" "$b/clang"
  else
    printf '#!/bin/sh\necho "ClangBuiltLinux clang version %s"\n' "$1" >"$b/clang"
    chmod +x "$b/clang"
  fi
  tar -cf "$T/llvm.tar" -C "$d" llvm-99.1.0-x86_64
}

# publish <tar> <dir> <nom.tar> <fpr> : .tar.xz + .tar.sign (signature du tar décompressé).
publish() {
  xz -c "$1" >"$2/$3.xz"
  gpg --batch --detach-sign -u "$4" -o "$2/$3.sign" "$1"
}

fetch() {
  run "$REPO/scripts/fetch-toolchains.sh" "$@"
}

# Rien d'extrait : ni répertoire installé, ni répertoire de travail résiduel.
nothing_extracted() {
  [ ! -e "$TOOLCHAINS_DIR/$1" ]
  [ -z "$(find "$TOOLCHAINS_DIR" -mindepth 1 -maxdepth 1 -name '.stage*' 2>/dev/null)" ]
}

@test "gcc : signature valide du tar décompressé => installé dans toolchains/gcc-<v>/bin/x86_64-linux-" {
  fpr="$(gen_key arnd)"
  trust "$fpr"
  make_gcc_tar 98.2.0
  publish "$T/gcc.tar" "$GCC_DIR" "$GCC_TAR" "$fpr"
  fetch gcc
  [ "$status" -eq 0 ]
  [ -x "$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc" ]
  [ -d "$TOOLCHAINS_DIR/gcc-98.2.0/libexec" ]
  nothing_extracted llvm-99.1.0
}

@test "llvm : signature valide => installé dans toolchains/llvm-<v>/bin/" {
  fpr="$(gen_key nathan)"
  trust "$fpr" toolchain-llvm
  make_llvm_tar 99.1.0
  publish "$T/llvm.tar" "$LLVM_DIR" "$LLVM_TAR" "$fpr"
  fetch llvm
  [ "$status" -eq 0 ]
  [ -x "$TOOLCHAINS_DIR/llvm-99.1.0/bin/clang" ]
}

@test "sans argument : gcc puis llvm" {
  fpr="$(gen_key k)"
  trust "$fpr"
  trust "$fpr" toolchain-llvm
  make_gcc_tar 98.2.0
  publish "$T/gcc.tar" "$GCC_DIR" "$GCC_TAR" "$fpr"
  make_llvm_tar 99.1.0
  publish "$T/llvm.tar" "$LLVM_DIR" "$LLVM_TAR" "$fpr"
  fetch
  [ "$status" -eq 0 ]
  [ -x "$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc" ]
  [ -x "$TOOLCHAINS_DIR/llvm-99.1.0/bin/clang" ]
}

@test "archive modifiée après signature : refus, archive supprimée, rien d'extrait" {
  fpr="$(gen_key arnd)"
  trust "$fpr"
  make_gcc_tar 98.2.0
  gpg --batch --detach-sign -u "$fpr" -o "$GCC_DIR/$GCC_TAR.sign" "$T/gcc.tar"
  make_gcc_tar 98.2.0-piégé
  xz -c "$T/gcc.tar" >"$GCC_DIR/$GCC_TAR.xz"
  fetch gcc
  [ "$status" -ne 0 ]
  [[ "$output" == *"signature refusée, archive supprimée, rien n'est extrait"* ]]
  [ ! -e "$DOWNLOAD_DIR/$GCC_TAR.xz" ]
  nothing_extracted gcc-98.2.0
}

@test "signature d'une clé hors liste : refus, archive supprimée, rien d'extrait" {
  trust "$(gen_key arnd)"
  fpr="$(gen_key intrus)"
  make_gcc_tar 98.2.0
  publish "$T/gcc.tar" "$GCC_DIR" "$GCC_TAR" "$fpr"
  fetch gcc
  [ "$status" -ne 0 ]
  [[ "$output" == *"non autorisée"* ]]
  [[ "$output" == *"signature refusée, archive supprimée, rien n'est extrait"* ]]
  [ ! -e "$DOWNLOAD_DIR/$GCC_TAR.xz" ]
  nothing_extracted gcc-98.2.0
}

@test "empreinte d'un autre rôle (busybox) : refus" {
  trust "$(gen_key arnd)"
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test" >>"$FINGERPRINTS"
  make_gcc_tar 98.2.0
  publish "$T/gcc.tar" "$GCC_DIR" "$GCC_TAR" "$fpr"
  fetch gcc
  [ "$status" -ne 0 ]
  [[ "$output" == *"signature refusée, archive supprimée, rien n'est extrait"* ]]
  [ ! -e "$DOWNLOAD_DIR/$GCC_TAR.xz" ]
  nothing_extracted gcc-98.2.0
}

@test "signature absente du miroir : refus, archive supprimée, rien d'extrait" {
  fpr="$(gen_key arnd)"
  trust "$fpr"
  make_gcc_tar 98.2.0
  xz -c "$T/gcc.tar" >"$GCC_DIR/$GCC_TAR.xz"
  fetch gcc
  [ "$status" -ne 0 ]
  [[ "$output" == *"signature refusée, archive supprimée, rien n'est extrait"* ]]
  [ ! -e "$DOWNLOAD_DIR/$GCC_TAR.xz" ]
  nothing_extracted gcc-98.2.0
}

@test "signature portant sur le .tar.xz et non sur le tar : refusée" {
  fpr="$(gen_key arnd)"
  trust "$fpr"
  make_gcc_tar 98.2.0
  xz -c "$T/gcc.tar" >"$GCC_DIR/$GCC_TAR.xz"
  gpg --batch --detach-sign -u "$fpr" -o "$GCC_DIR/$GCC_TAR.sign" "$GCC_DIR/$GCC_TAR.xz"
  fetch gcc
  [ "$status" -ne 0 ]
  [[ "$output" == *"signature refusée, archive supprimée, rien n'est extrait"* ]]
  [ ! -e "$DOWNLOAD_DIR/$GCC_TAR.xz" ]
  nothing_extracted gcc-98.2.0
}

@test "archive xz tronquée : refus, archive supprimée, rien d'extrait" {
  fpr="$(gen_key arnd)"
  trust "$fpr"
  make_gcc_tar 98.2.0
  publish "$T/gcc.tar" "$GCC_DIR" "$GCC_TAR" "$fpr"
  head -c 100 "$GCC_DIR/$GCC_TAR.xz" >"$T/trunc" && mv "$T/trunc" "$GCC_DIR/$GCC_TAR.xz"
  fetch gcc
  [ "$status" -ne 0 ]
  [[ "$output" == *"signature refusée, archive supprimée, rien n'est extrait"* ]]
  [ ! -e "$DOWNLOAD_DIR/$GCC_TAR.xz" ]
  nothing_extracted gcc-98.2.0
}

@test "version annoncée par le binaire différente de TOOLCHAINS : refus, rien d'installé" {
  fpr="$(gen_key arnd)"
  trust "$fpr"
  make_gcc_tar 97.0.0
  publish "$T/gcc.tar" "$GCC_DIR" "$GCC_TAR" "$fpr"
  fetch gcc
  [ "$status" -ne 0 ]
  [[ "$output" == *97.0.0* ]]
  nothing_extracted gcc-98.2.0
}

@test "clé absente du trousseau : importée depuis TOOLCHAIN_KEY_URL/<id16>.asc, puis vérifiée" {
  fpr="$(gen_key arnd)"
  trust "$fpr"
  make_gcc_tar 98.2.0
  publish "$T/gcc.tar" "$GCC_DIR" "$GCC_TAR" "$fpr"
  gpg --batch --armor --export "$fpr" >"$T/keys/${fpr: -16}.asc"
  gpg --batch --yes --delete-secret-and-public-key "$fpr" 2>/dev/null
  run gpg --batch --list-keys "$fpr"
  [ "$status" -ne 0 ]
  fetch gcc
  [ "$status" -eq 0 ]
  [ -x "$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc" ]
}

@test "déjà installée : rien n'est retéléchargé" {
  trust "$(gen_key arnd)"
  mkdir -p "$TOOLCHAINS_DIR/gcc-98.2.0/bin"
  printf '#!/bin/sh\necho 98.2.0\n' >"$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc"
  chmod +x "$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc"
  fetch gcc
  [ "$status" -eq 0 ]
  [[ "$output" == *"déjà installée"* ]]
  [ ! -e "$DOWNLOAD_DIR/$GCC_TAR.xz" ]
}

@test "toolchain inconnue : erreur listant les valeurs valides" {
  fetch rustc
  [ "$status" -ne 0 ]
  [[ "$output" == *llvm* && "$output" == *gcc* ]]
}

@test "aucune empreinte toolchain : arrêt avant tout téléchargement" {
  make_gcc_tar 98.2.0
  xz -c "$T/gcc.tar" >"$GCC_DIR/$GCC_TAR.xz"
  fetch gcc
  [ "$status" -ne 0 ]
  [[ "$output" == *"toolchain-gcc"* ]]
  [ ! -e "$DOWNLOAD_DIR/$GCC_TAR.xz" ]
}

# --- Correctifs de revue (ronde 1) -------------------------------------------

@test "llvm : bin/clang lien symbolique vers clang-<N> (disposition standard) => installé" {
  fpr="$(gen_key nathan)"
  trust "$fpr" toolchain-llvm
  make_llvm_tar 99.1.0 clang-99
  publish "$T/llvm.tar" "$LLVM_DIR" "$LLVM_TAR" "$fpr"
  fetch llvm
  [ "$status" -eq 0 ]
  [ -L "$TOOLCHAINS_DIR/llvm-99.1.0/bin/clang" ]
  [ -x "$TOOLCHAINS_DIR/llvm-99.1.0/bin/clang-99" ]
  nothing_extracted gcc-98.2.0
}

@test "llvm : bin/clang lien symbolique hors de l'archive => refus, rien d'installé" {
  fpr="$(gen_key nathan)"
  trust "$fpr" toolchain-llvm
  printf '#!/bin/sh\necho "ClangBuiltLinux clang version 99.1.0"\n' >"$T/clang-dehors"
  chmod +x "$T/clang-dehors"
  make_llvm_tar 99.1.0 "$T/clang-dehors"
  publish "$T/llvm.tar" "$LLVM_DIR" "$LLVM_TAR" "$fpr"
  fetch llvm
  [ "$status" -ne 0 ]
  # GNU tar (hôte) extrait le lien tel quel : la garde realpath refuse. Certains tar durcis le remplacent
  # par un fichier ordinaire : le contrôle de version refuse alors. Dans les deux cas rien n'est installé.
  [[ "$output" == *"hors de l'archive"* || "$output" == *"annonce la version ''"* ]]
  nothing_extracted llvm-99.1.0
}

@test "llvm : bin/clang lien cassé => refus, rien d'installé" {
  fpr="$(gen_key nathan)"
  trust "$fpr" toolchain-llvm
  make_llvm_tar 99.1.0 clang-absent
  rm -f "$T/src-llvm/llvm-99.1.0-x86_64/bin/clang-99"
  tar -cf "$T/llvm.tar" -C "$T/src-llvm" llvm-99.1.0-x86_64
  publish "$T/llvm.tar" "$LLVM_DIR" "$LLVM_TAR" "$fpr"
  fetch llvm
  [ "$status" -ne 0 ]
  nothing_extracted llvm-99.1.0
}

@test "rôles séparés : la clé toolchain-gcc n'autorise pas une archive LLVM" {
  fpr="$(gen_key arnd)"
  trust "$fpr" toolchain-gcc
  trust "$(gen_key nathan)" toolchain-llvm
  make_llvm_tar 99.1.0
  publish "$T/llvm.tar" "$LLVM_DIR" "$LLVM_TAR" "$fpr"
  fetch llvm
  [ "$status" -ne 0 ]
  [[ "$output" == *"non autorisée"* ]]
  [[ "$output" == *"signature refusée, archive supprimée, rien n'est extrait"* ]]
  [ ! -e "$DOWNLOAD_DIR/$LLVM_TAR.xz" ]
  nothing_extracted llvm-99.1.0
}

@test "rôles séparés : aucune empreinte toolchain-llvm => arrêt avant téléchargement, gcc non bloqué" {
  fpr="$(gen_key arnd)"
  trust "$fpr" toolchain-gcc
  make_gcc_tar 98.2.0
  publish "$T/gcc.tar" "$GCC_DIR" "$GCC_TAR" "$fpr"
  make_llvm_tar 99.1.0
  publish "$T/llvm.tar" "$LLVM_DIR" "$LLVM_TAR" "$fpr"
  fetch
  [ "$status" -ne 0 ]
  [[ "$output" == *"toolchain-llvm"* ]]
  [ -x "$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc" ]
  [ ! -e "$DOWNLOAD_DIR/$LLVM_TAR.xz" ]
}

@test "répertoires .stage-* d'une exécution interrompue : supprimés au démarrage" {
  trust "$(gen_key arnd)"
  mkdir -p "$TOOLCHAINS_DIR/.stage-gcc.ancien/x/bin" "$TOOLCHAINS_DIR/gcc-98.2.0/bin"
  printf '#!/bin/sh\n' >"$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc"
  chmod +x "$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc"
  fetch gcc
  [ "$status" -eq 0 ]
  [ ! -e "$TOOLCHAINS_DIR/.stage-gcc.ancien" ]
  [ -x "$TOOLCHAINS_DIR/gcc-98.2.0/bin/x86_64-linux-gcc" ]
}

@test "copie privée : l'archive vérifiée et extraite n'est pas celle de downloads/ (succès sans résidu)" {
  fpr="$(gen_key arnd)"
  trust "$fpr"
  make_gcc_tar 98.2.0
  publish "$T/gcc.tar" "$GCC_DIR" "$GCC_TAR" "$fpr"
  fetch gcc
  [ "$status" -eq 0 ]
  [[ "$output" == *"install -m 0400"* ]]
  [[ "$output" == *"xz -dc $TOOLCHAINS_DIR/.stage-gcc."* ]]
  nothing_extracted llvm-99.1.0
}

@test "garde realpath : bin/clang extrait comme lien vers l'extérieur => refus explicite" {
  fpr="$(gen_key nathan)"
  trust "$fpr" toolchain-llvm
  printf '#!/bin/sh\necho "ClangBuiltLinux clang version 99.1.0"\n' >"$T/clang-dehors"
  chmod +x "$T/clang-dehors"
  make_llvm_tar 99.1.0 clang-99
  publish "$T/llvm.tar" "$LLVM_DIR" "$LLVM_TAR" "$fpr"
  # tar enveloppé : extraction réelle, puis bin/clang remplacé par un lien absolu sortant (ce que
  # GNU tar produirait pour un tel membre ; certains tar durcis le neutralisent).
  mkdir -p "$T/bin"
  real_tar="$(command -v tar)"
  cat >"$T/bin/tar" <<STUB
#!/bin/sh
"$real_tar" "\$@" || exit \$?
for l in \$(find "\$4" -path '*/bin/clang'); do ln -sfn "$T/clang-dehors" "\$l"; done
STUB
  chmod +x "$T/bin/tar"
  PATH="$T/bin:$PATH" fetch llvm
  [ "$status" -ne 0 ]
  [[ "$output" == *"hors de l'archive"* ]]
  nothing_extracted llvm-99.1.0
}
