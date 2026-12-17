#!/usr/bin/env bash
## @file configure.sh
## @brief Génère le `.config` d'une variante à partir de `x86_64_defconfig` et des fragments.
## @desc Usage : `configure.sh [variante]` (défaut : `$VARIANT`, puis `gcc-host-base`).
## Le `.config` est **toujours régénéré** : l'ancien est supprimé d'abord, donc une config
## d'un profil précédent ne survit jamais. Étapes : `x86_64_defconfig`, fusion des fragments
## par `merge_config.sh -m`, puis `olddefconfig`. Toute option demandée par un fragment et
## absente du `.config` final est listée en avertissement (dépendance non satisfaite, par exemple).
## @desc Un fragment inexistant arrête le script. `KSRC` doit être sur le commit du tag figé, sans
## modification (`ksrc_require_tag`) : sinon refus avant toute écriture.
## @env BUILD_DIR Répertoire de build (défaut : `build/<variante>`).
## @env KSRC Sources du noyau.
## @env KMAKE_STUB Si défini (tests), Kbuild n'est pas appelé.
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

VARIANT="${1:-${VARIANT:-gcc-host-base}}"
variant_parse "$VARIANT"
BUILD_DIR="${BUILD_DIR:-$BUILD_ROOT/$VARIANT}"
export BUILD_DIR
ksrc_require_tag

frag_list="$(fragments_for_profile "$VARIANT_CC" "$VARIANT_ORIGIN" "$VARIANT_PROFILE")" \
  || die "impossible de déterminer les fragments de $VARIANT"
mapfile -t frags <<<"$frag_list"
for f in "${frags[@]}"; do
  [[ -f "$f" ]] || die "fragment de configuration introuvable : $f"
done

mkdir -p "$BUILD_DIR"
run rm -f "$BUILD_DIR/.config"
kmake x86_64_defconfig
run "$KSRC/scripts/kconfig/merge_config.sh" -m -O "$BUILD_DIR" "$BUILD_DIR/.config" "${frags[@]}"
kmake olddefconfig

# Options demandées par un fragment (dernière valeur gagnante) mais absentes du .config final.
missing=0
while IFS= read -r opt; do
  log "avertissement : $opt demandée par un fragment mais absente du .config final"
  missing=$((missing + 1))
done < <(config_unapplied "$BUILD_DIR/.config" "${frags[@]}")
log "config prête : $BUILD_DIR/.config ($missing option(s) non appliquée(s))"
