#!/usr/bin/env bash
## @file doctor.sh
## @brief Vérifie les pré-requis de l'hôte et dit quoi installer (`make doctor`).
## @desc Usage : `doctor.sh [groupe...]`. Chaque outil est cherché avec `command -v` ; les en-têtes
## libelf (`gelf.h`, objtool) et OpenSSL (`openssl/opensslv.h`, signature et certificats du noyau)
## sont testés en préprocesseur avec `gcc -E`. Une ligne par élément : `[ok]`, `[MANQUANT]` (requis)
## ou `[optionnel : <groupe>]`, avec le paquet Manjaro qui le fournit.
## @desc Les outils du socle (jalon 1 : sources, vérification, compilation GCC, BusyBox, initramfs,
## QEMU) sont toujours requis. Les groupes optionnels ne sont que signalés, sauf s'ils sont nommés en
## argument : `clang` (variantes `clang-host-*` : clang, lld, llvm), `debug` (gdb), `report`
## (python3 pour kernel-hardening-checker), `repro` (diffoscope), `btf` (pahole, seulement si
## `CONFIG_DEBUG_INFO_BTF` est activé), `dev` (bats, shellcheck, mkdocs).
## @desc Code 1 si un élément requis manque, avec la commande `sudo pacman -S --needed …` à lancer.
## Le script n'installe rien.
## @env QEMU_BIN Binaire QEMU à vérifier (défaut : `qemu-system-x86_64`), comme `run-vm.sh`.
## @env HOSTCC Compilateur utilisé pour tester les en-têtes (défaut : `gcc`).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

GROUPS_ALL=(clang debug report repro btf dev)
declare -A GROUP_WHY=(
  [clang]="variantes clang-host-*"
  [debug]="make gdb (jalon 7)"
  [report]="make report (kernel-hardening-checker)"
  [repro]="analyse d'un écart de make verify-repro"
  [btf]="seulement si CONFIG_DEBUG_INFO_BTF est activé"
  [dev]="make test et make docs"
)

declare -A wanted=()
for g in "$@"; do
  _in_list "$g" "${GROUPS_ALL[@]}" || die "groupe '$g' inconnu ; groupes : ${GROUPS_ALL[*]}"
  wanted[$g]=1
done

# <groupe>|<commande>|<paquet Manjaro> ; groupe « base » = toujours requis.
TOOLS="
base|git|git
base|make|make
base|gcc|gcc
base|ld|binutils
base|bc|bc
base|flex|flex
base|bison|bison
base|perl|perl
base|cpio|cpio
base|gzip|gzip
base|xz|xz
base|bzip2|bzip2
base|tar|tar
base|curl|curl
base|gpg|gnupg
base|file|file
base|awk|gawk
base|sha256sum|coreutils
base|timeout|coreutils
base|diff|diffutils
base|${QEMU_BIN:-qemu-system-x86_64}|qemu-system-x86
clang|clang|clang
clang|ld.lld|lld
clang|llvm-ar|llvm
clang|llvm-nm|llvm
clang|llvm-objcopy|llvm
debug|gdb|gdb
report|python3|python
repro|diffoscope|diffoscope
btf|pahole|pahole
dev|bats|bash-bats
dev|shellcheck|shellcheck
dev|mkdocs|pip install -r docs/requirements.txt
"
# <libellé>|<en-tête>|<paquet Manjaro>
HEADERS="
en-têtes libelf (gelf.h)|gelf.h|libelf
en-têtes OpenSSL (openssl/opensslv.h)|openssl/opensslv.h|openssl
"

missing_pkgs=()
add_pkg() {
  _in_list "$1" "${missing_pkgs[@]}" || missing_pkgs+=("$1")
}

while IFS='|' read -r group cmd pkg; do
  [[ -n "$group" ]] || continue
  if command -v "$cmd" >/dev/null 2>&1; then
    printf '[ok] %s\n' "$cmd"
  elif [[ "$group" == base || -n "${wanted[$group]+x}" ]]; then
    printf '[MANQUANT] %s (paquet Manjaro : %s)\n' "$cmd" "$pkg"
    # mkdocs vient de pip, pas de pacman : signalé, pas ajouté à la commande pacman.
    [[ "$pkg" == pip* ]] || add_pkg "$pkg"
  else
    printf '[optionnel : %s] %s manquant (paquet Manjaro : %s) — %s\n' "$group" "$cmd" "$pkg" "${GROUP_WHY[$group]}"
  fi
done <<<"$TOOLS"

cc="${HOSTCC:-gcc}"
while IFS='|' read -r label header pkg; do
  [[ -n "$label" ]] || continue
  if command -v "$cc" >/dev/null 2>&1 \
    && printf '#include <%s>\n' "$header" | "$cc" -E -x c - >/dev/null 2>&1; then
    printf '[ok] %s\n' "$label"
  else
    printf '[MANQUANT] %s (paquet Manjaro : %s)\n' "$label" "$pkg"
    add_pkg "$pkg"
  fi
done <<<"$HEADERS"

if ((${#missing_pkgs[@]})); then
  die "outils requis manquants ; installez-les avec : sudo pacman -S --needed ${missing_pkgs[*]}"
fi
log "tous les outils requis sont présents"
