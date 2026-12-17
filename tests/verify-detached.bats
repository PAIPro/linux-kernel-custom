#!/usr/bin/env bats
# Tests de verify_detached (scripts/lib/common.sh) : signature détachée + empreinte par rôle.
# Trousseau GnuPG et clés jetables dans $BATS_TEST_TMPDIR ; rien n'est téléchargé.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export VERIFY_GNUPGHOME="$BATS_TEST_TMPDIR/gh"
  mkdir -m 700 "$VERIFY_GNUPGHOME"
  export GNUPGHOME="$VERIFY_GNUPGHOME"
  export FINGERPRINTS="$BATS_TEST_TMPDIR/fingerprints.txt"
  : >"$FINGERPRINTS"
  ARCHIVE="$BATS_TEST_TMPDIR/busybox-1.0.tar.bz2"
  printf 'contenu authentique\n' >"$ARCHIVE"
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

# vd <fichier> <sig> <rôle> : appelle verify_detached dans un shell strict.
vd() {
  bash -c 'set -euo pipefail; source "$1/scripts/lib/common.sh"; verify_detached "$2" "$3" "$4"' _ "$REPO" "$@"
}

@test "signature valide et empreinte autorisée : succès, fichier conservé" {
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test — source 2 : https://example.invalid" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -eq 0 ]
  [ -f "$ARCHIVE" ]
}

@test "fichier modifié après signature : échec et fichier supprimé" {
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  echo piégé >>"$ARCHIVE"
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -ne 0 ]
  [ ! -e "$ARCHIVE" ]
}

@test "signature absente : échec et fichier supprimé" {
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test" >"$FINGERPRINTS"
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -ne 0 ]
  [ ! -e "$ARCHIVE" ]
}

@test "signature valide d'une clé absente de la liste : échec et fichier supprimé" {
  fpr="$(gen_key intrus)"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -ne 0 ]
  [[ "$output" == *"non autorisée"* ]]
  [ ! -e "$ARCHIVE" ]
}

@test "empreinte valide mais rôle différent (kernel au lieu de busybox) : échec" {
  fpr="$(gen_key vda)"
  echo "$fpr kernel # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -ne 0 ]
  [ ! -e "$ARCHIVE" ]
}

@test "empreinte en minuscules dans la liste : acceptée (insensible à la casse)" {
  fpr="$(gen_key vda)"
  echo "${fpr,,} busybox # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -eq 0 ]
}

@test "le GNUPGHOME de l'utilisateur est ignoré (trousseau dédié seul)" {
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  # clé connue seulement de l'ancien trousseau : VERIFY_GNUPGHOME pointe ailleurs, vide
  mkdir -m 700 "$BATS_TEST_TMPDIR/vide"
  VERIFY_GNUPGHOME="$BATS_TEST_TMPDIR/vide" run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -ne 0 ]
  [ ! -e "$ARCHIVE" ]
}

@test "clé expirée après signature : refusée, fichier supprimé" {
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  sleep 1
  gpg --batch --quick-set-expire "$fpr" seconds=1 2>/dev/null
  sleep 3
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -ne 0 ]
  [[ "$output" == *"expirée ou révoquée"* ]]
  [ ! -e "$ARCHIVE" ]
}

@test "clé révoquée après signature : refusée, fichier supprimé" {
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  printf 'revkey\ny\n0\n\ny\nsave\n' \
    | gpg --batch --pinentry-mode loopback --passphrase '' --command-fd 0 --edit-key "$fpr" >/dev/null 2>&1
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -ne 0 ]
  [[ "$output" == *"expirée ou révoquée"* ]]
  [ ! -e "$ARCHIVE" ]
}

@test "empreinte marquée « À RECOUPER » : acceptée avec un avertissement explicite" {
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test — source 1 : liste ; source 2 : À RECOUPER (…)" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -eq 0 ]
  [[ "$output" == *"[paipro] avertissement : l'empreinte $fpr (rôle busybox) est marquée « À RECOUPER » dans $FINGERPRINTS ; confirmez-la par une seconde source (tutoriel 01, étape 0)"* ]]
}

@test "empreinte recoupée (sans « À RECOUPER ») : aucun avertissement" {
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test — source 2 : https://example.invalid" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -eq 0 ]
  [[ "$output" != *"À RECOUPER"* ]]
}

# gen_key_subkeys <nom> : clé primaire de certification seule, une sous-clé de signature qui
# expire aussitôt (jamais utilisée ensuite), puis une sous-clé de signature valide.
# Affiche l'empreinte primaire ; SUB_OLD et SUB_NEW reçoivent celles des sous-clés.
gen_key_subkeys() {
  local fpr
  gpg --batch --quiet --passphrase '' --quick-gen-key "$1 <$1@example.invalid>" ed25519 cert never 2>/dev/null
  fpr="$(gpg --batch --with-colons --list-keys "$1@example.invalid" | awk -F: '$1 == "fpr" {print $10; exit}')"
  gpg --batch --quiet --passphrase '' --quick-add-key "$fpr" ed25519 sign seconds=1 2>/dev/null
  sleep 2
  gpg --batch --quiet --passphrase '' --quick-add-key "$fpr" ed25519 sign never 2>/dev/null
  echo "$fpr"
}

subkey_fprs() { # <primaire> : empreintes des sous-clés, dans l'ordre
  gpg --batch --with-colons --list-keys "$1" | awk -F: '$1 == "sub" {s = 1; next} s && $1 == "fpr" {print $10; s = 0}'
}

@test "sous-clé expirée jamais utilisée : signature valide par une autre sous-clé acceptée (KEYEXPIRED ignoré)" {
  fpr="$(gen_key_subkeys vda)"
  echo "$fpr busybox # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  # Précondition : gpg émet bien KEYEXPIRED pour la sous-clé inutilisée.
  GNUPGHOME="$VERIFY_GNUPGHOME" gpg --batch --status-fd 1 --verify "$ARCHIVE.sig" "$ARCHIVE" 2>/dev/null | grep -q '^\[GNUPG:\] KEYEXPIRED '
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -eq 0 ]
  [[ "$output" == *"signature valide ($fpr, rôle busybox)"* ]]
  [ -f "$ARCHIVE" ]
}

@test "sous-clé de signature expirée après signature : refusée, fichier supprimé" {
  fpr="$(gen_key_subkeys vda)"
  echo "$fpr busybox # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  signer="$(subkey_fprs "$fpr" | tail -1)"
  gpg --batch --quick-set-expire "$fpr" seconds=1 "$signer" 2>/dev/null
  sleep 2
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -ne 0 ]
  [[ "$output" == *"expirée ou révoquée"* ]]
  [ ! -e "$ARCHIVE" ]
}

@test "sous-clé de signature révoquée : refusée, fichier supprimé" {
  fpr="$(gen_key_subkeys vda)"
  echo "$fpr busybox # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  # key 2 = la sous-clé de signature valide (la 1 est l'expirée)
  printf 'key 2\nrevkey\ny\n0\n\ny\nsave\n' \
    | gpg --batch --pinentry-mode loopback --passphrase '' --command-fd 0 --edit-key "$fpr" >/dev/null 2>&1
  run vd "$ARCHIVE" "$ARCHIVE.sig" busybox
  [ "$status" -ne 0 ]
  [[ "$output" == *"expirée ou révoquée"* ]]
  [ ! -e "$ARCHIVE" ]
}

# --- Mode xz : signature portant sur le flux décompressé (.tar.sign de kernel.org) ---

vdx() {
  bash -c 'set -euo pipefail; source "$1/scripts/lib/common.sh"; verify_detached "$2" "$3" "$4" xz' _ "$REPO" "$@"
}

@test "mode xz : signature du tar décompressé valide => succès, archive conservée" {
  fpr="$(gen_key arnd)"
  echo "$fpr toolchain-gcc # test" >"$FINGERPRINTS"
  printf 'tar factice\n' >"$BATS_TEST_TMPDIR/t.tar"
  gpg --batch --detach-sign -u "$fpr" -o "$BATS_TEST_TMPDIR/t.tar.sign" "$BATS_TEST_TMPDIR/t.tar"
  xz -c "$BATS_TEST_TMPDIR/t.tar" >"$BATS_TEST_TMPDIR/t.tar.xz"
  run vdx "$BATS_TEST_TMPDIR/t.tar.xz" "$BATS_TEST_TMPDIR/t.tar.sign" toolchain-gcc
  [ "$status" -eq 0 ]
  [ -f "$BATS_TEST_TMPDIR/t.tar.xz" ]
}

@test "mode xz : contenu décompressé différent => échec, archive supprimée" {
  fpr="$(gen_key arnd)"
  echo "$fpr toolchain-gcc # test" >"$FINGERPRINTS"
  printf 'tar factice\n' >"$BATS_TEST_TMPDIR/t.tar"
  gpg --batch --detach-sign -u "$fpr" -o "$BATS_TEST_TMPDIR/t.tar.sign" "$BATS_TEST_TMPDIR/t.tar"
  printf 'autre\n' | xz -c >"$BATS_TEST_TMPDIR/t.tar.xz"
  run vdx "$BATS_TEST_TMPDIR/t.tar.xz" "$BATS_TEST_TMPDIR/t.tar.sign" toolchain-gcc
  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/t.tar.xz" ]
}

@test "mode inconnu : refus, archive supprimée" {
  fpr="$(gen_key arnd)"
  echo "$fpr toolchain-gcc # test" >"$FINGERPRINTS"
  gpg --batch --detach-sign -u "$fpr" -o "$ARCHIVE.sig" "$ARCHIVE"
  run bash -c 'set -euo pipefail; source "$1/scripts/lib/common.sh"; verify_detached "$2" "$3" toolchain-gcc gz' _ "$REPO" "$ARCHIVE" "$ARCHIVE.sig"
  [ "$status" -ne 0 ]
  [ ! -e "$ARCHIVE" ]
}
