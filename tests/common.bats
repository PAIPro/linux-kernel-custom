#!/usr/bin/env bats
# Tests de scripts/lib/common.sh et du Makefile.
# shellcheck disable=SC2016  # le code passé à in_common est volontairement non expansé

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  COMMON="$REPO/scripts/lib/common.sh"
}

# Source common.sh puis exécute le code passé en argument, dans un sous-shell.
in_common() {
  bash -c 'source "$1"; shift; eval "$1"' _ "$COMMON" "$1"
}

@test "variant_parse gcc-host-base" {
  run in_common 'variant_parse gcc-host-base; echo "$VARIANT_CC $VARIANT_ORIGIN $VARIANT_PROFILE"'
  [ "$status" -eq 0 ]
  [ "$output" = "gcc host base" ]
}

@test "variant_parse clang-korg-hardened" {
  run in_common 'variant_parse clang-korg-hardened; echo "$VARIANT_CC $VARIANT_ORIGIN $VARIANT_PROFILE"'
  [ "$status" -eq 0 ]
  [ "$output" = "clang korg hardened" ]
}

@test "variant_parse accepte les cinq profils" {
  for p in base hardened kspp debug debian; do
    run in_common "variant_parse gcc-host-$p; echo \$VARIANT_PROFILE"
    [ "$status" -eq 0 ]
    [ "$output" = "$p" ]
  done
}

@test "variant_parse refuse une origine mal saisie et liste les valeurs valides" {
  run in_common 'variant_parse gcc-hots-base'
  [ "$status" -ne 0 ]
  [[ "$output" == *host* ]]
  [[ "$output" == *korg* ]]
}

@test "variant_parse refuse une variante incomplète" {
  run in_common 'variant_parse gcc-host'
  [ "$status" -ne 0 ]
  [[ "$output" == *"<compilateur>-<origine>-<profil>"* ]]
}

@test "variant_parse refuse un champ en trop ou un compilateur inconnu" {
  run in_common 'variant_parse gcc-host-base-x'
  [ "$status" -ne 0 ]
  run in_common 'variant_parse tcc-host-base'
  [ "$status" -ne 0 ]
  [[ "$output" == *gcc* && "$output" == *clang* ]]
}

@test "variant_parse refuse un tiret final (champ vide)" {
  run in_common 'variant_parse gcc-host-base-'
  [ "$status" -ne 0 ]
  [[ "$output" == *"<compilateur>-<origine>-<profil>"* ]]
}

@test "variant_parse refuse une saisie sur plusieurs lignes" {
  run in_common 'variant_parse "gcc-host-base
clang-korg-base"'
  [ "$status" -ne 0 ]
}

@test "variant_parse refuse majuscules et chiffres" {
  run in_common 'variant_parse GCC-host-base'
  [ "$status" -ne 0 ]
}

@test "variant_parse refuse un profil inconnu et liste les profils" {
  run in_common 'variant_parse gcc-host-bse'
  [ "$status" -ne 0 ]
  [[ "$output" == *kspp* && "$output" == *debian* ]]
}

@test "die affiche le message préfixé sur stderr et sort en 1" {
  run in_common 'die boom'
  [ "$status" -eq 1 ]
  [ "$output" = "[paipro] boom" ]
}

@test "run affiche la commande puis l'exécute" {
  run in_common 'run echo salut'
  [ "$status" -eq 0 ]
  [[ "$output" == *"+ echo salut"* ]]
  [[ "$output" == *salut ]]
}

@test "variables par défaut : REPO_ROOT, KSRC, BUILD_ROOT, KERNEL_TAG" {
  run env -u KSRC bash -c 'source "$1"; echo "$REPO_ROOT|$KSRC|$BUILD_ROOT|$KERNEL_TAG"' _ "$COMMON"
  [ "$status" -eq 0 ]
  [ "$output" = "$REPO|$HOME/Documents/git/linux-stable|$REPO/build|$(cat "$REPO/KERNEL_VERSION")" ]
}

@test "KSRC est surchargeable" {
  KSRC=/tmp/autre run in_common 'echo "$KSRC"'
  [ "$output" = "/tmp/autre" ]
}

@test "make help liste aussi les cibles avec chiffres, majuscules et soulignés" {
  mk="$BATS_TEST_TMPDIR/Makefile"
  printf 'a_B2-c: ## cible exotique\n\t@true\n' >"$mk"
  run make -f "$REPO/Makefile" -f "$mk" help
  [ "$status" -eq 0 ]
  [[ "$output" == *a_B2-c* ]]
}

@test "make help liste help, test et docs" {
  run make -C "$REPO" help
  [ "$status" -eq 0 ]
  [[ "$output" == *help* ]]
  [[ "$output" == *test* ]]
  [[ "$output" == *docs* ]]
}
