#!/usr/bin/env bash
## @file build.sh
## @brief Compile une variante hors arbre : bzImage et vmlinux dans `build/<variante>/`.
## @desc Usage : `build.sh [variante]` (défaut : `$VARIANT`, puis `gcc-host-base`).
## Ordre : `verify-sources.sh` (échec = rien n'est compilé), `ksrc_require_tag` (`HEAD` de `KSRC`
## doit être le commit du tag vérifié et l'arbre propre, sinon refus avec la commande de correction),
## `repro_env`, `configure.sh`, puis `make bzImage` (et `scripts_gdb` pour le profil `debug`). Artefacts : `arch/x86/boot/bzImage` et `vmlinux` sous le répertoire de build.
## @env BUILD_DIR Répertoire de build (défaut : `build/<variante>`).
## @env KSRC Sources du noyau.
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

VARIANT="${1:-${VARIANT:-gcc-host-base}}"
variant_parse "$VARIANT"
BUILD_DIR="${BUILD_DIR:-$BUILD_ROOT/$VARIANT}"
export BUILD_DIR

SCRIPTS="$(dirname "${BASH_SOURCE[0]}")"
run "$SCRIPTS/verify-sources.sh"
ksrc_require_tag
repro_env
run "$SCRIPTS/configure.sh" "$VARIANT"
targets=(bzImage)
# vmlinux-gdb.py (commandes lx-*) vient de la cible scripts_gdb, que Kbuild ne rattache qu'à « all ».
[[ "$VARIANT_PROFILE" != debug ]] || targets+=(scripts_gdb)
kmake -j"$(nproc)" "${targets[@]}"
log "artefacts : $BUILD_DIR/arch/x86/boot/bzImage et $BUILD_DIR/vmlinux"
