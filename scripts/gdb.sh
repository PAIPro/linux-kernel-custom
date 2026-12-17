#!/usr/bin/env bash
## @file gdb.sh
## @brief Lance gdb sur le `vmlinux` d'une variante et se connecte à la VM lancée par `run-vm.sh --gdb`.
## @desc Usage : `gdb.sh <variante>` (terminal 2 ; terminal 1 : `make run VARIANT=<v> MODE=--gdb`). Exécute
## `gdb -iex 'add-auto-load-safe-path build/<v>' build/<v>/vmlinux -ex 'directory $KSRC'
## -ex 'directory build/<v>' -ex 'target remote :1234' -ex 'hbreak start_kernel' -ex c`.
## Trois points d'ordre et de chemin :
## - `-iex` s'exécute AVANT le chargement du fichier ; `-ex` après. L'autorisation d'auto-chargement doit
##   donc être en `-iex`, sinon gdb refuse `build/<v>/vmlinux-gdb.py` (les commandes `lx-*`) avant de l'avoir lu.
## - `CONFIG_GDB_SCRIPTS` crée `vmlinux-gdb.py` et `scripts/gdb/` dans le répertoire de build (`O=`) : c'est
##   ce répertoire, pas `$KSRC`, qu'il faut autoriser.
## - `repro_env` compile avec `-ffile-prefix-map=$KSRC=.` : les chemins DWARF sont relatifs (`init/main.c`),
##   gdb les cherche dans `directory $KSRC`. `set substitute-path` n'apporte rien ici (il réécrit un préfixe
##   absolu, or le préfixe est `.`). Les fichiers générés (`include/generated/…`) sont dans le répertoire de build,
##   d'où le second `directory`.
## `hbreak` (point d'arrêt matériel) car le noyau n'est pas encore en mémoire quand gdb se connecte à QEMU
## figé par `-S` : un point d'arrêt logiciel écrirait dans une RAM pas encore chargée.
## @env GDB_BIN Binaire gdb (défaut : `gdb`) ; surchargeable pour les tests. Absent : arrêt avec le paquet à installer.
## @env GDB_PORT Port du serveur gdb de QEMU (défaut : `1234`, celui fixé par `qemu_build_cmd`).
## @env KSRC Clone de stable.git, source des fichiers C affichés par gdb.
## @env BUILD_DIR Répertoire de build (défaut : `build/<variante>`).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

variant="${1:-}"
variant_parse "$variant"
BUILD_DIR="${BUILD_DIR:-$BUILD_ROOT/$variant}"
vmlinux="$BUILD_DIR/vmlinux"
[[ -f "$vmlinux" ]] || die "vmlinux introuvable : $vmlinux (lancez : make build VARIANT=$variant)"

command -v "${GDB_BIN:-gdb}" >/dev/null 2>&1 \
  || die "gdb introuvable : ${GDB_BIN:-gdb} (paquet Manjaro : gdb ; voir make doctor)"

# Deux répertoires de sources : le clone (fichiers C) et le build (fichiers générés).
cmd=("${GDB_BIN:-gdb}"
  -iex "add-auto-load-safe-path $BUILD_DIR"
  "$vmlinux"
  -ex "directory $KSRC"
  -ex "directory $BUILD_DIR"
  -ex "target remote :${GDB_PORT:-1234}"
  -ex 'hbreak start_kernel'
  -ex c)
log "gdb sur $vmlinux (VM attendue : make run VARIANT=$variant MODE=--gdb)"
run "${cmd[@]}"
