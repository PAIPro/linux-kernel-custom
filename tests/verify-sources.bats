#!/usr/bin/env bats
# Tests de scripts/verify-sources.sh et scripts/fetch-sources.sh.
# Tout se passe dans $BATS_TEST_TMPDIR : trousseau GnuPG jetable, dépôt git jetable.
# Le vrai trousseau de l'utilisateur n'est jamais touché.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  VERIFY="$REPO/scripts/verify-sources.sh"
  FETCH="$REPO/scripts/fetch-sources.sh"

  export VERIFY_GNUPGHOME="$BATS_TEST_TMPDIR/gh"
  mkdir -m 700 "$VERIFY_GNUPGHOME"
  export GNUPGHOME="$VERIFY_GNUPGHOME"   # pour gen_key et la signature des tags du test
  export KSRC="$BATS_TEST_TMPDIR/ksrc"
  export FINGERPRINTS="$BATS_TEST_TMPDIR/fingerprints.txt"
  export KERNEL_WKD_EMAILS=""   # aucun accès réseau dans les tests
  : >"$FINGERPRINTS"

  git init -q "$KSRC"
  git -C "$KSRC" config user.name test
  git -C "$KSRC" config user.email test@example.invalid
  git -C "$KSRC" config commit.gpgsign false
  git -C "$KSRC" config tag.gpgsign false
  # Config git globale hostile : gpg.format=ssh et gpg.program inutilisable. Le script doit forcer openpgp et gpg lui-même.
  printf '[user]\n\tname = test\n\temail = test@example.invalid\n[gpg]\n\tformat = ssh\n\tprogram = /bin/false\n' >"$BATS_TEST_TMPDIR/gitconfig-global"
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig-global"
  git -C "$KSRC" commit -q --allow-empty -m initial
}

teardown() {
  gpgconf --kill all 2>/dev/null || true
}

# gen_key <nom> : crée une clé ed25519 jetable et affiche son empreinte (40 hex).
gen_key() {
  gpg --batch --quiet --passphrase '' \
    --quick-gen-key "$1 <$1@example.invalid>" ed25519 sign never 2>/dev/null
  gpg --batch --with-colons --list-keys "$1@example.invalid" \
    | awk -F: '$1 == "fpr" {print $10; exit}'
}

# sign_tag <empreinte> <tag> : tag annoté signé en OpenPGP (les -c n'affectent que cette commande).
sign_tag() {
  git -C "$KSRC" -c gpg.format=openpgp -c gpg.program=gpg -c user.signingkey="$1" tag -s -m "signé" "$2"
}

@test "tag inexistant : échec et le nom du tag figure dans la sortie" {
  run "$VERIFY" v9.9.9
  [ "$status" -ne 0 ]
  [[ "$output" == *v9.9.9* ]]
}

@test "tag annoté non signé : échec, message 'non signé'" {
  git -C "$KSRC" tag -a -m "pas signé" v1.0
  run "$VERIFY" v1.0
  [ "$status" -ne 0 ]
  [[ "$output" == *"non signé"* ]]
}

@test "tag léger : refusé comme non signé" {
  git -C "$KSRC" tag v1.0
  run "$VERIFY" v1.0
  [ "$status" -ne 0 ]
  [[ "$output" == *"non signé"* ]]
}

@test "tag signé par une clé absente de fingerprints.txt : 'empreinte non autorisée'" {
  fpr="$(gen_key intrus)"
  sign_tag "$fpr" v1.0
  run "$VERIFY" v1.0
  [ "$status" -ne 0 ]
  [[ "$output" == *"empreinte non autorisée"* ]]
}

@test "tag signé par une clé listée avec un autre rôle que kernel : refusé" {
  fpr="$(gen_key busy)"
  echo "$fpr busybox # test — source 2 : https://example.invalid" >"$FINGERPRINTS"
  sign_tag "$fpr" v1.0
  run "$VERIFY" v1.0
  [ "$status" -ne 0 ]
  [[ "$output" == *"empreinte non autorisée"* ]]
}

@test "tag signé par une clé kernel de fingerprints.txt : succès" {
  fpr="$(gen_key gregtest)"
  echo "$fpr kernel # Test — source 2 : https://example.invalid" >"$FINGERPRINTS"
  sign_tag "$fpr" v1.0
  run "$VERIFY" v1.0
  [ "$status" -eq 0 ]
  [[ "$output" == *"signature valide"* ]]
  [[ "$output" == *"$fpr"* ]]
}

@test "l'empreinte listée en minuscules est acceptée" {
  fpr="$(gen_key gregtest)"
  echo "${fpr,,} kernel # Test" >"$FINGERPRINTS"
  sign_tag "$fpr" v1.0
  run "$VERIFY" v1.0
  [ "$status" -eq 0 ]
}

@test "signature falsifiée (tag modifié après signature) : refusé" {
  fpr="$(gen_key gregtest)"
  echo "$fpr kernel # Test" >"$FINGERPRINTS"
  sign_tag "$fpr" v1.0
  # Réécrit le tag avec un autre message mais la même signature.
  git -C "$KSRC" cat-file tag v1.0 | sed 's/^signé$/falsifié/' >"$BATS_TEST_TMPDIR/forged"
  forged="$(git -C "$KSRC" hash-object -t tag -w "$BATS_TEST_TMPDIR/forged")"
  git -C "$KSRC" update-ref refs/tags/v1.0 "$forged"
  run "$VERIFY" v1.0
  [ "$status" -ne 0 ]
}

@test "sans argument, vérifie le tag de KERNEL_VERSION" {
  run "$VERIFY"
  [ "$status" -ne 0 ]
  [[ "$output" == *"$(cat "$REPO/KERNEL_VERSION")"* ]]
}

@test "KSRC absent : échec explicite" {
  KSRC="$BATS_TEST_TMPDIR/inexistant" run "$VERIFY" v1.0
  [ "$status" -ne 0 ]
  [[ "$output" == *inexistant* ]]
}

@test "fingerprints.txt réel : lignes kernel bien formées (Greg et Linus)" {
  run grep -cE '^[0-9A-F]{40} kernel # .+ — source 2 : https://' "$REPO/keys/fingerprints.txt"
  [ "$status" -eq 0 ]
  [ "$output" -ge 2 ]
  grep -q '^647F28654894E3BD457199BE38DBBDC86092693E kernel' "$REPO/keys/fingerprints.txt"
  grep -q '^ABAF11C65A2970B130ABE3C479BE3E4300411886 kernel' "$REPO/keys/fingerprints.txt"
}

@test "fetch-sources : KSRC existant mais pas un dépôt git → échec" {
  rm -rf "$KSRC"
  mkdir "$KSRC"
  echo x >"$KSRC/fichier"
  run "$FETCH"
  [ "$status" -ne 0 ]
  [[ "$output" == *"pas un dépôt git"* ]]
}

@test "fetch-sources : dépôt existant → git fetch --tags (sans réseau, via un amont local)" {
  upstream="$BATS_TEST_TMPDIR/upstream"
  git clone -q "$KSRC" "$upstream"
  git -C "$KSRC" remote add origin "$upstream"
  tag="$(cat "$REPO/KERNEL_VERSION")"
  git -C "$upstream" tag -a -m t "$tag"
  run "$FETCH"
  [ "$status" -eq 0 ]
  [[ "$output" == *"fetch --tags"* ]]
  git -C "$KSRC" rev-parse -q --verify "refs/tags/$tag"
}

@test "référence v9.9.9 pointant vers l'objet signé d'un autre tag : refusée" {
  fpr="$(gen_key gregtest)"
  echo "$fpr kernel # Test" >"$FINGERPRINTS"
  sign_tag "$fpr" v1.0
  git -C "$KSRC" update-ref refs/tags/v9.9.9 "$(git -C "$KSRC" rev-parse refs/tags/v1.0)"
  run "$VERIFY" v9.9.9
  [ "$status" -ne 0 ]
  [[ "$output" == *"référence détournée"* ]]
  [[ "$output" == *v9.9.9* && "$output" == *v1.0* ]]
}

@test "nom de tag commençant par un tiret : refusé" {
  run "$VERIFY" --help
  [ "$status" -ne 0 ]
  [[ "$output" == *"nom de tag"* ]]
}

@test "GNUPGHOME hérité de l'utilisateur ignoré : le trousseau dédié est utilisé" {
  fpr="$(gen_key gregtest)"
  echo "$fpr kernel # Test" >"$FINGERPRINTS"
  sign_tag "$fpr" v1.0
  other="$BATS_TEST_TMPDIR/autre"
  mkdir -m 700 "$other"
  GNUPGHOME="$other" run "$VERIFY" v1.0
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$other")" ]   # le trousseau de l'utilisateur n'est pas touché
  VERIFY_GNUPGHOME="$other" run "$VERIFY" v1.0   # trousseau dédié vide : clé absente
  [ "$status" -ne 0 ]
}

@test "tag signé par une clé kernel expirée depuis : refusé (git verify-tag échoue sur EXPKEYSIG)" {
  fpr="$(gen_key gregtest)"
  echo "$fpr kernel # Test" >"$FINGERPRINTS"
  sign_tag "$fpr" v1.0
  sleep 1
  gpg --batch --quick-set-expire "$fpr" seconds=1 2>/dev/null
  sleep 2
  run "$VERIFY" v1.0
  [ "$status" -eq 1 ]
  [[ "$output" == *"EXPKEYSIG"* ]]
  [ "${lines[-1]}" = "[paipro] v1.0 : signature invalide, clé du signataire expirée ou révoquée, ou absente du trousseau, aucun build" ]
}
