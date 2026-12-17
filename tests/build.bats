#!/usr/bin/env bats
# Tests du lien entre le tag vérifié et l'arbre compilé (C1) : ksrc_require_tag (common.sh),
# scripts/build.sh, scripts/configure.sh et scripts/fetch-sources.sh.
# Tout se passe dans $BATS_TEST_TMPDIR : trousseau GnuPG jetable, dépôts git jetables.
# shellcheck disable=SC2016  # le code passé à in_common est volontairement non expansé

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  COMMON="$REPO/scripts/lib/common.sh"
  TAG="$(cat "$REPO/KERNEL_VERSION")"

  export VERIFY_GNUPGHOME="$BATS_TEST_TMPDIR/gh"
  mkdir -m 700 "$VERIFY_GNUPGHOME"
  export GNUPGHOME="$VERIFY_GNUPGHOME"
  export KSRC="$BATS_TEST_TMPDIR/ksrc"
  export FINGERPRINTS="$BATS_TEST_TMPDIR/fingerprints.txt"
  export KERNEL_WKD_EMAILS=""
  export BUILD_DIR="$BATS_TEST_TMPDIR/build"
  : >"$FINGERPRINTS"
  # Config git globale neutre : aucune signature de commit imposée par l'environnement.
  printf '[user]\n\tname = test\n\temail = test@example.invalid\n[commit]\n\tgpgsign = false\n[tag]\n\tgpgsign = false\n[advice]\n\tdetachedHead = false\n' \
    >"$BATS_TEST_TMPDIR/gitconfig-global"
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig-global"
}

teardown() {
  gpgconf --kill all 2>/dev/null || true
}

in_common() {
  bash -c 'source "$1"; shift; eval "$1"' _ "$COMMON" "$1"
}

# Faux KSRC minimal mais suffisant pour configure.sh (merge_config.sh factice, fragments),
# versionné, avec le tag de KERNEL_VERSION sur son commit (signé si une empreinte est donnée).
make_tagged_ksrc() { # [empreinte]
  mkdir -p "$KSRC/scripts/kconfig" "$KSRC/arch/x86/configs" "$KSRC/kernel/configs"
  cat >"$KSRC/scripts/kconfig/merge_config.sh" <<'STUB'
#!/usr/bin/env bash
out="$3"; shift 4
cat "$@" >>"$out/.config"
STUB
  chmod +x "$KSRC/scripts/kconfig/merge_config.sh"
  echo "CONFIG_KVM_GUEST=y" >"$KSRC/arch/x86/configs/kvm_guest.config"
  git init -q "$KSRC"
  git -C "$KSRC" add -A
  git -C "$KSRC" commit -q -m "noyau factice"
  if [[ -n "${1:-}" ]]; then
    git -C "$KSRC" -c gpg.format=openpgp -c gpg.program=gpg -c user.signingkey="$1" tag -s -m signé "$TAG"
  else
    git -C "$KSRC" tag -a -m "non signé" "$TAG"
  fi
}

gen_key() {
  gpg --batch --quiet --passphrase '' \
    --quick-gen-key "$1 <$1@example.invalid>" ed25519 sign never 2>/dev/null
  gpg --batch --with-colons --list-keys "$1@example.invalid" \
    | awk -F: '$1 == "fpr" {print $10; exit}'
}

# Tag signé par une clé `kernel` autorisée : verify-sources.sh passe.
signed_ksrc() {
  local fpr
  fpr="$(gen_key gregtest)"
  echo "$fpr kernel # Test" >"$FINGERPRINTS"
  make_tagged_ksrc "$fpr"
}

off_tag() { # avance HEAD d'un commit (hors tag)
  git -C "$KSRC" commit -q --allow-empty -m "après le tag"
}

msg_off_tag() {
  printf '[paipro] %s : HEAD (%s) n'"'"'est pas le commit du tag %s (%s) ; aucun build. Corrigez avec : git -C %s checkout --detach %s' \
    "$KSRC" "$(git -C "$KSRC" rev-parse HEAD)" "$TAG" "$(git -C "$KSRC" rev-parse "refs/tags/$TAG^{commit}")" "$KSRC" "$TAG"
}

msg_dirty() {
  printf '[paipro] %s : arbre de travail modifié (git status --porcelain non vide) ; aucun build. Inspectez avec : git -C %s status ; mettez de côté avec : git -C %s stash --include-untracked ; puis : git -C %s checkout --detach %s' \
    "$KSRC" "$KSRC" "$KSRC" "$KSRC" "$TAG"
}

# --- ksrc_require_tag ---------------------------------------------------------

@test "ksrc_require_tag : HEAD sur le tag, arbre propre => succès" {
  make_tagged_ksrc
  git -C "$KSRC" checkout -q --detach "$TAG"
  run in_common 'ksrc_require_tag'
  [ "$status" -eq 0 ]
}

@test "ksrc_require_tag : branche dont la pointe est le commit du tag => succès (seul le commit compte)" {
  make_tagged_ksrc
  run in_common 'ksrc_require_tag'
  [ "$status" -eq 0 ]
}

@test "ksrc_require_tag : HEAD sur un autre commit => refus, message exact" {
  make_tagged_ksrc
  off_tag
  run in_common 'ksrc_require_tag'
  [ "$status" -eq 1 ]
  [ "$output" = "$(msg_off_tag)" ]
}

@test "ksrc_require_tag : fichier suivi modifié => refus, message exact" {
  make_tagged_ksrc
  echo "CONFIG_X=y" >>"$KSRC/arch/x86/configs/kvm_guest.config"
  run in_common 'ksrc_require_tag'
  [ "$status" -eq 1 ]
  [ "$output" = "$(msg_dirty)" ]
}

@test "ksrc_require_tag : fichier non suivi => refus, message exact" {
  make_tagged_ksrc
  : >"$KSRC/.config"
  run in_common 'ksrc_require_tag'
  [ "$status" -eq 1 ]
  [ "$output" = "$(msg_dirty)" ]
}

@test "ksrc_require_tag : tag absent => refus, message exact" {
  make_tagged_ksrc
  git -C "$KSRC" tag -d "$TAG" >/dev/null
  run in_common 'ksrc_require_tag'
  [ "$status" -eq 1 ]
  [ "$output" = "[paipro] tag $TAG introuvable dans $KSRC (lancez : make fetch)" ]
}

# --- build.sh -----------------------------------------------------------------

@test "build.sh : KSRC qui n'est pas un dépôt git => message exact, rien n'est configuré" {
  mkdir -p "$KSRC"
  run "$REPO/scripts/build.sh" gcc-host-base
  [ "$status" -eq 1 ]
  [ "${lines[-1]}" = "[paipro] $KSRC n'est pas un dépôt git (lancez : make fetch)" ]
  [ ! -e "$BUILD_DIR/.config" ]
}

@test "build.sh : tag signé valide mais HEAD ailleurs => refus exact, rien n'est configuré" {
  signed_ksrc
  off_tag
  KMAKE_STUB=1 run "$REPO/scripts/build.sh" gcc-host-base
  [ "$status" -eq 1 ]
  [[ "$output" == *"signature valide"* ]]
  [ "${lines[-1]}" = "$(msg_off_tag)" ]
  [ ! -e "$BUILD_DIR/.config" ]
}

@test "build.sh : tag signé valide mais arbre modifié => refus exact, rien n'est configuré" {
  signed_ksrc
  echo "CONFIG_X=y" >>"$KSRC/arch/x86/configs/kvm_guest.config"
  KMAKE_STUB=1 run "$REPO/scripts/build.sh" gcc-host-base
  [ "$status" -eq 1 ]
  [ "${lines[-1]}" = "$(msg_dirty)" ]
  [ ! -e "$BUILD_DIR/.config" ]
}

@test "build.sh : tag signé valide, HEAD sur le tag, arbre propre => config et compilation (stub)" {
  signed_ksrc
  git -C "$KSRC" checkout -q --detach "$TAG"
  KMAKE_STUB=1 run "$REPO/scripts/build.sh" gcc-host-base
  [ "$status" -eq 0 ]
  [ -f "$BUILD_DIR/.config" ]
  [[ "$output" == *"(stub) make -C $KSRC O=$BUILD_DIR LOCALVERSION=-paipro-gcc -j"*" bzImage"* ]]
  # Le build est hors arbre : le clone reste propre.
  [ -z "$(git -C "$KSRC" status --porcelain)" ]
}

@test "build.sh : le profil debug construit aussi scripts_gdb (commandes lx-*)" {
  signed_ksrc
  git -C "$KSRC" checkout -q --detach "$TAG"
  KMAKE_STUB=1 run "$REPO/scripts/build.sh" gcc-host-debug
  [ "$status" -eq 0 ]
  [[ "$output" == *" bzImage scripts_gdb"* ]]
}

# --- configure.sh -------------------------------------------------------------

@test "configure.sh : HEAD hors du tag => refus exact, aucun .config" {
  make_tagged_ksrc
  off_tag
  KMAKE_STUB=1 run "$REPO/scripts/configure.sh" gcc-host-base
  [ "$status" -eq 1 ]
  [ "$output" = "$(msg_off_tag)" ]
  [ ! -e "$BUILD_DIR/.config" ]
}

# --- fetch-sources.sh ---------------------------------------------------------

# Amont local : un dépôt avec le tag de KERNEL_VERSION puis un commit de plus sur la branche
# (comme stable.git, dont HEAD suit la branche principale et non le tag figé).
make_upstream() {
  UP="$BATS_TEST_TMPDIR/upstream"
  git init -q "$UP"
  git -C "$UP" commit -q --allow-empty -m "noyau"
  git -C "$UP" tag -a -m t "$TAG"
  git -C "$UP" commit -q --allow-empty -m "plus récent que le tag"
  export STABLE_URL="$UP"
}

@test "fetch-sources : clone => HEAD détaché sur le commit du tag, arbre propre" {
  make_upstream
  run "$REPO/scripts/fetch-sources.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"checkout --detach $TAG"* ]]
  [ "$(git -C "$KSRC" rev-parse HEAD)" = "$(git -C "$UP" rev-parse "$TAG^{commit}")" ]
  run git -C "$KSRC" symbolic-ref -q HEAD
  [ "$status" -ne 0 ]   # détaché
  run in_common 'ksrc_require_tag'
  [ "$status" -eq 0 ]
}

@test "fetch-sources : dépôt existant sur la branche => fetch puis HEAD détaché sur le tag" {
  make_upstream
  git clone -q "$UP" "$KSRC"
  [ "$(git -C "$KSRC" rev-parse HEAD)" != "$(git -C "$UP" rev-parse "$TAG^{commit}")" ]
  run "$REPO/scripts/fetch-sources.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"fetch --tags"* ]]
  [ "$(git -C "$KSRC" rev-parse HEAD)" = "$(git -C "$UP" rev-parse "$TAG^{commit}")" ]
}

@test "fetch-sources : tag absent de l'amont => échec, message exact" {
  UP="$BATS_TEST_TMPDIR/upstream"
  git init -q "$UP"
  git -C "$UP" commit -q --allow-empty -m "noyau"
  STABLE_URL="$UP" run "$REPO/scripts/fetch-sources.sh"
  [ "$status" -eq 1 ]
  [ "${lines[-1]}" = "[paipro] tag $TAG introuvable dans $KSRC après la mise à jour : vérifiez KERNEL_VERSION et STABLE_URL" ]
}
