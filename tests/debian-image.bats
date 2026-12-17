#!/usr/bin/env bats
# Tests de scripts/debian-image.sh sans réseau : faux miroir (DEBIAN_MIRROR=file://), clés jetables.
# Le vrai miroir ne publie PAS de SHA512SUMS.sign pour les images cloud (voir docs/tutoriels/08-debian.md) :
# le chemin signé est testé avec des clés jetables, le chemin sans signature par épinglage ou par TLS.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR"
  export VERIFY_GNUPGHOME="$T/gh"
  mkdir -m 700 "$VERIFY_GNUPGHOME"
  export GNUPGHOME="$VERIFY_GNUPGHOME"
  export FINGERPRINTS="$T/fingerprints.txt"
  : >"$FINGERPRINTS"
  export DOWNLOAD_DIR="$T/downloads"
  export DEBIAN_IMAGE_OUT="$T/build/debian.qcow2"
  MIRROR="$T/mirror"
  mkdir -p "$MIRROR"
  export DEBIAN_MIRROR="file://$MIRROR"
  IMG=debian-13-nocloud-amd64.qcow2
  head -c 200000 /dev/urandom >"$MIRROR/$IMG"
  unset DEBIAN_SHA512 DEBIAN_TRUST_TLS DEBIAN_KEY_FILE DEBIAN_IMAGE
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

trust() { echo "$1 debian # test — source 2 : https://example.invalid" >>"$FINGERPRINTS"; }

# publish_sums [fpr] : SHA512SUMS de l'image du miroir, signé si <fpr> est donné.
publish_sums() {
  (cd "$MIRROR" && sha512sum "$IMG" >SHA512SUMS)
  if [[ -n "${1:-}" ]]; then
    gpg --batch --detach-sign -u "$1" -o "$MIRROR/SHA512SUMS.sign" "$MIRROR/SHA512SUMS"
  fi
}

img() { run "$REPO/scripts/debian-image.sh" "$@"; }

@test "signé : SHA512SUMS valide + somme OK => copie de travail créée, original intact" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  publish_sums "$fpr"
  img
  [ "$status" -eq 0 ]
  [[ "$output" == *"somme SHA-512 OK"* ]]
  cmp "$MIRROR/$IMG" "$DEBIAN_IMAGE_OUT"
  cmp "$MIRROR/$IMG" "$DOWNLOAD_DIR/$IMG"
}

@test "signé : la copie de travail existante n'est pas touchée sans --refresh (ni téléchargement)" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  publish_sums "$fpr"
  img
  [ "$status" -eq 0 ]
  echo modif >>"$DEBIAN_IMAGE_OUT"
  rm -rf "$DOWNLOAD_DIR"
  img
  [ "$status" -eq 0 ]
  [[ "$output" == *"déjà présente"* ]]
  [ ! -e "$DOWNLOAD_DIR" ]
  tail -c 6 "$DEBIAN_IMAGE_OUT" | grep -q modif
}

@test "signé : --refresh recrée la copie de travail depuis l'original vérifié" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  publish_sums "$fpr"
  img
  echo modif >>"$DEBIAN_IMAGE_OUT"
  img --refresh
  [ "$status" -eq 0 ]
  cmp "$MIRROR/$IMG" "$DEBIAN_IMAGE_OUT"
}

@test "image altérée (truncate -s -1) : échec, image téléchargée supprimée, pas de copie de travail" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  publish_sums "$fpr"
  truncate -s -1 "$MIRROR/$IMG"
  img
  [ "$status" -ne 0 ]
  [[ "$output" == *"somme SHA-512 refusée"* ]]
  [ ! -e "$DOWNLOAD_DIR/$IMG" ]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "image altérée avec une copie de travail existante : --refresh échoue, l'ancienne copie reste" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  publish_sums "$fpr"
  img
  truncate -s -1 "$MIRROR/$IMG"
  rm -f "$DOWNLOAD_DIR/$IMG"
  img --refresh
  [ "$status" -ne 0 ]
  [ -f "$DEBIAN_IMAGE_OUT" ]
  [ "$(stat -c %s "$DEBIAN_IMAGE_OUT")" -eq 200000 ]
}

@test "signature invalide : SHA512SUMS supprimé, image jamais téléchargée ni copiée" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  publish_sums "$fpr"
  echo "$(printf '%0128d' 0)  $IMG" >"$MIRROR/SHA512SUMS"   # liste altérée après signature
  img
  [ "$status" -ne 0 ]
  [[ "$output" == *"signature"* ]]
  [ ! -e "$DOWNLOAD_DIR/SHA512SUMS" ]
  [ ! -e "$DOWNLOAD_DIR/$IMG" ]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "signature d'une clé hors liste (rôle debian) : refus" {
  trust "$(gen_key cloud)"
  fpr="$(gen_key intrus)"
  publish_sums "$fpr"
  img
  [ "$status" -ne 0 ]
  [[ "$output" == *"non autorisée"* ]]
  [ ! -e "$DOWNLOAD_DIR/SHA512SUMS" ]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "clé d'un autre rôle (busybox) : refus" {
  fpr="$(gen_key vda)"
  echo "$fpr busybox # test" >>"$FINGERPRINTS"
  publish_sums "$fpr"
  img
  [ "$status" -ne 0 ]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "image absente de SHA512SUMS : échec avant tout téléchargement de l'image" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  echo "$(printf '%0128d' 0)  autre-image.qcow2" >"$MIRROR/SHA512SUMS"
  gpg --batch --detach-sign -u "$fpr" -o "$MIRROR/SHA512SUMS.sign" "$MIRROR/SHA512SUMS"
  img
  [ "$status" -ne 0 ]
  [[ "$output" == *"aucune entrée"* ]]
  [ ! -e "$DOWNLOAD_DIR/$IMG" ]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "entrée en double dans SHA512SUMS : refus" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  (cd "$MIRROR" && { sha512sum "$IMG"; sha512sum "$IMG"; } >SHA512SUMS)
  gpg --batch --detach-sign -u "$fpr" -o "$MIRROR/SHA512SUMS.sign" "$MIRROR/SHA512SUMS"
  img
  [ "$status" -ne 0 ]
  [[ "$output" == *"entrées"* ]]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "sans signature publiée ni épinglage ni DEBIAN_TRUST_TLS : refus explicite, rien téléchargé" {
  publish_sums
  img
  [ "$status" -ne 0 ]
  [[ "$output" == *"aucune signature"* ]]
  [[ "$output" == *DEBIAN_SHA512* ]]
  [[ "$output" == *DEBIAN_TRUST_TLS* ]]
  [ ! -e "$DOWNLOAD_DIR/$IMG" ]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "sans signature, DEBIAN_SHA512 correct (épinglage) : copie créée" {
  publish_sums
  DEBIAN_SHA512="$(sha512sum "$MIRROR/$IMG" | cut -d' ' -f1)" img
  [ "$status" -eq 0 ]
  [[ "$output" == *"épinglée"* ]]
  cmp "$MIRROR/$IMG" "$DEBIAN_IMAGE_OUT"
}

@test "sans signature, DEBIAN_SHA512 faux : image supprimée, pas de copie" {
  publish_sums
  DEBIAN_SHA512="$(printf '%0128d' 1)" img
  [ "$status" -ne 0 ]
  [ ! -e "$DOWNLOAD_DIR/$IMG" ]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "DEBIAN_SHA512 mal formé : refus" {
  DEBIAN_SHA512=abc img
  [ "$status" -ne 0 ]
  [[ "$output" == *"128"* ]]
}

@test "DEBIAN_TRUST_TLS=1 refusé sur un miroir non https" {
  publish_sums
  DEBIAN_TRUST_TLS=1 img
  [ "$status" -ne 0 ]
  [[ "$output" == *https* ]]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

# fake_curl : faux curl qui journalise ses arguments ($T/curl.log), retire --proto/--proto-redir puis
# traduit https://miroir.test vers le miroir local. FAKE_503=<suffixe> : répond HTTP 503 pour cette URL.
fake_curl() {
  mkdir -p "$T/bin"
  cat >"$T/bin/curl" <<STUB
#!/bin/bash
echo "\$*" >>"$T/curl.log"
args=()
skip=0
for a in "\$@"; do
  if [[ \$skip -eq 1 ]]; then skip=0; continue; fi
  case "\$a" in
    --proto|--proto-redir) skip=1; continue ;;
  esac
  args+=("\${a/https:\/\/miroir.test/file://$MIRROR}")
  if [[ -n "\${FAKE_FAIL:-}" && "\$a" == *"\$FAKE_FAIL" ]]; then exit 7; fi
  if [[ -n "\${FAKE_503:-}" && "\$a" == *"\$FAKE_503" ]]; then
    out=""; for i in "\${!args[@]}"; do [[ "\${args[\$i]}" == -o ]] && out="\${args[\$((i+1))]}"; done
    : >"\$out"; printf 503; exit 0
  fi
done
last="\${args[-1]}"
if [[ "\$last" == file://* && ! -e "\${last#file://}" ]]; then printf 404; exit 0; fi   # miroir https : absent = HTTP 404
exec "$(command -v curl)" "\${args[@]}"
STUB
  chmod +x "$T/bin/curl"
}

@test "DEBIAN_TRUST_TLS=1 sur miroir https : somme prise dans SHA512SUMS, curl limité à https (redirections comprises)" {
  publish_sums
  fake_curl
  PATH="$T/bin:$PATH" DEBIAN_MIRROR=https://miroir.test DEBIAN_TRUST_TLS=1 img
  [ "$status" -eq 0 ] || { echo "$output" >&3; false; }
  [[ "$output" == *"confiance TLS"* ]]
  [[ "$output" == *"miroir.test"* ]]   # hôte autre que cloud.debian.org nommé dans le journal
  cmp "$MIRROR/$IMG" "$DEBIAN_IMAGE_OUT"
  # chaque appel curl vers l'https porte les deux drapeaux
  [ "$(wc -l <"$T/curl.log")" -ge 3 ]
  run grep -vc -e "--proto =https --proto-redir =https" "$T/curl.log"
  [ "$output" = 0 ]
}

@test "miroir file:// : curl sans --proto (chemin des tests)" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  publish_sums "$fpr"
  fake_curl
  PATH="$T/bin:$PATH" img
  [ "$status" -eq 0 ]
  run grep -c -e "--proto" "$T/curl.log"
  [ "$output" = 0 ]
}

@test "miroir par défaut cloud.debian.org : message sans avertissement d'hôte surchargé" {
  # On ne va pas sur le réseau : on vérifie le texte du script.
  run grep -c 'DNSSEC de cloud.debian.org' "$REPO/scripts/debian-image.sh"
  [ "$output" -ge 1 ]
}

@test "SHA512SUMS.sign : HTTP 503 => arrêt, pas de repli sur DEBIAN_TRUST_TLS" {
  publish_sums
  fake_curl
  FAKE_503=SHA512SUMS.sign PATH="$T/bin:$PATH" DEBIAN_MIRROR=https://miroir.test DEBIAN_TRUST_TLS=1 img
  [ "$status" -ne 0 ]
  [[ "$output" == *"pas une absence de signature"* ]]
  [ ! -e "$DOWNLOAD_DIR/$IMG" ]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "SHA512SUMS.sign : erreur réseau (curl 7) => arrêt, pas de repli sur DEBIAN_TRUST_TLS" {
  publish_sums
  fake_curl
  FAKE_FAIL=SHA512SUMS.sign PATH="$T/bin:$PATH" DEBIAN_MIRROR=https://miroir.test DEBIAN_TRUST_TLS=1 img
  [ "$status" -ne 0 ]
  [[ "$output" == *"pas une absence de signature"* ]]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "entrées sosies ./nom et nom-daily dans SHA512SUMS : refusées" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  h="$(sha512sum "$MIRROR/$IMG" | cut -d' ' -f1)"
  printf '%s  ./%s\n%s  %s-daily\n' "$h" "$IMG" "$h" "$IMG" >"$MIRROR/SHA512SUMS"
  gpg --batch --detach-sign -u "$fpr" -o "$MIRROR/SHA512SUMS.sign" "$MIRROR/SHA512SUMS"
  img
  [ "$status" -ne 0 ]
  [[ "$output" == *"aucune entrée"* ]]
  [ ! -e "$DEBIAN_IMAGE_OUT" ]
}

@test "image en cache de somme fausse : supprimée et retéléchargée" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  publish_sums "$fpr"
  mkdir -p "$DOWNLOAD_DIR"
  echo faux >"$DOWNLOAD_DIR/$IMG"
  img
  [ "$status" -eq 0 ]
  [[ "$output" == *"retéléchargement"* ]]
  cmp "$MIRROR/$IMG" "$DOWNLOAD_DIR/$IMG"
  cmp "$MIRROR/$IMG" "$DEBIAN_IMAGE_OUT"
}

@test "DEBIAN_IMAGE surcharge le nom de fichier" {
  fpr="$(gen_key cloud)"; trust "$fpr"
  cp "$MIRROR/$IMG" "$MIRROR/autre.qcow2"
  (cd "$MIRROR" && sha512sum autre.qcow2 >SHA512SUMS)
  gpg --batch --detach-sign -u "$fpr" -o "$MIRROR/SHA512SUMS.sign" "$MIRROR/SHA512SUMS"
  DEBIAN_IMAGE=autre.qcow2 img
  [ "$status" -eq 0 ]
  cmp "$MIRROR/autre.qcow2" "$DEBIAN_IMAGE_OUT"
}

@test "option inconnue refusée" {
  img --bogus
  [ "$status" -ne 0 ]
  [[ "$output" == *"--bogus"* ]]
}

@test "keys/fingerprints.txt : aucune empreinte de rôle debian sans seconde source (rôle documenté)" {
  # Le rôle `debian` est déclaré ; toute ligne de ce rôle doit citer une seconde source.
  run awk '$2 == "debian" && $0 !~ /source 2/ {print "sans source 2: " $0}' "$REPO/keys/fingerprints.txt"
  [ -z "$output" ]
}

# --- Répertoire daté (DEBIAN_RELEASE_DIR) et rotation de latest/ ----------------

# curl factice qui journalise et échoue : aucun accès réseau même si le script en tentait un.
failing_curl() {
  mkdir -p "$T/bin"
  printf '#!/bin/sh\necho "$@" >>"%s"\nexit 7\n' "$T/curl.log" >"$T/bin/curl"
  chmod +x "$T/bin/curl"
}

@test "DEBIAN_RELEASE_DIR mal formé : refus exact avant tout téléchargement" {
  unset DEBIAN_MIRROR
  failing_curl
  PATH="$T/bin:$PATH" DEBIAN_RELEASE_DIR=../latest DEBIAN_TRUST_TLS=1 img
  [ "$status" -eq 1 ]
  [ ! -e "$T/curl.log" ]
  [ "${lines[-1]}" = "[paipro] DEBIAN_RELEASE_DIR '../latest' invalide : « latest » ou un répertoire daté AAAAMMJJ-N attendu (ex. 20251117-2299)" ]
  [ ! -e "$DOWNLOAD_DIR" ]
}

@test "DEBIAN_RELEASE_DIR daté : le miroir par défaut pointe sur trixie/<daté>/" {
  unset DEBIAN_MIRROR
  failing_curl
  PATH="$T/bin:$PATH" DEBIAN_RELEASE_DIR=20251117-2299 DEBIAN_TRUST_TLS=1 img
  [ "$status" -eq 1 ]
  grep -q 'https://cloud.debian.org/images/cloud/trixie/20251117-2299/SHA512SUMS' "$T/curl.log"
}

@test "somme épinglée refusée sur un miroir latest/ : le message évoque la rotation de latest/" {
  mkdir -p "$T/latest"
  cp "$MIRROR/$IMG" "$T/latest/"
  DEBIAN_MIRROR="file://$T/latest" DEBIAN_SHA512="$(printf '%0128d' 0)" img
  [ "$status" -eq 1 ]
  [[ "$output" == *"[paipro] note : DEBIAN_SHA512 est épinglé mais le miroir est latest/, remplacé à chaque nouvelle image ; si la somme a été relevée avant ce remplacement, épinglez un répertoire daté (DEBIAN_RELEASE_DIR=AAAAMMJJ-N) avec sa somme. Sinon, l'image a pu être altérée."* ]]
  [[ "${lines[-1]}" == *"somme SHA-512 refusée"* ]]
}

@test "somme épinglée refusée sur un répertoire daté : pas de note sur latest/" {
  DEBIAN_SHA512="$(printf '%0128d' 0)" img
  [ "$status" -eq 1 ]
  [[ "$output" != *"latest/"* ]]
}
