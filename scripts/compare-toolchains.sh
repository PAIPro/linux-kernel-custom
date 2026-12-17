#!/usr/bin/env bash
## @file compare-toolchains.sh
## @brief Compare la variante kernel.org et la variante Manjaro d'un même compilateur.
## @desc Usage : `compare-toolchains.sh <gcc|clang>`. Compare `<cc>-korg-hardened` et `<cc>-host-hardened`
## (builds existants dans `build/`, rien n'est compilé) et écrit `docs/rapports/compare-<cc>.md` :
## 1. différences de `.config` (sans les lignes volatiles) ; 2. lignes volatiles à part
## (versions et identité du compilateur, de l'éditeur de liens, de l'assembleur : elles diffèrent par
## construction) ; 3. `size vmlinux` des deux ; 4. résultat de `boot-test.sh` des deux.
## Un artefact absent n'arrête pas le script : la section concernée indique `non disponible` ou `non testé`.
## @desc Pourquoi deux compilateurs ne donnent jamais le même binaire : voir le tutoriel du jalon 5.
## @env COMPARE_ROOT Racine des builds (défaut : `build/`).
## @env REPORT_DIR Répertoire des rapports (défaut : `docs/rapports`).
## @env SIZE_BIN Commande `size` (défaut : `size`).
## @env BOOT_TEST_CMD Commande de test de démarrage, appelée avec la variante (défaut : `scripts/boot-test.sh`).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

cc="${1:-}"
_in_list "$cc" "${VARIANT_CCS[@]}" \
  || die "compilateur '${cc}' invalide ; valeurs valides : ${VARIANT_CCS[*]}"
root="${COMPARE_ROOT:-$BUILD_ROOT}"
report_dir="${REPORT_DIR:-$REPO_ROOT/docs/rapports}"
size_bin="${SIZE_BIN:-size}"
read -ra boot_cmd <<<"${BOOT_TEST_CMD:-$(dirname "${BASH_SOURCE[0]}")/boot-test.sh}"
fence='```'
v_korg="$cc-korg-hardened"
v_host="$cc-host-hardened"
out="$report_dir/compare-$cc.md"
mkdir -p "$report_dir"

# Lignes dont la différence est attendue : identité et versions des outils, en-têtes du .config.
volatile_re='^(# )?CONFIG_(CC_VERSION_TEXT|GCC_VERSION|CLANG_VERSION|CC_IS_[A-Z]+|LD_VERSION|LD_IS_[A-Z]+|LLD_VERSION|AS_VERSION|AS_IS_[A-Z]+|PAHOLE_VERSION|RUSTC_VERSION)([ =]|$)|^# (Automatically generated|Linux/|Compiler:)'

# cfg_lines <fichier> <real|vol> : lignes triées du .config, volatiles ou non (commentaires vides exclus).
cfg_lines() {
  if [[ "$2" == vol ]]; then
    grep -E "$volatile_re" "$1" | sort || true
  else
    grep -vE "$volatile_re" "$1" | grep -vx '#' | sort || true
  fi
}

# diff_block <real|vol> : bloc de code avec le diff, ou une phrase si les .config manquent ou sont égaux.
diff_block() {
  local a="$root/$v_korg/.config" b="$root/$v_host/.config" d
  if [[ ! -f "$a" || ! -f "$b" ]]; then
    echo "non disponible : .config absent ($([[ -f "$a" ]] || echo "$a ")$([[ -f "$b" ]] || echo "$b"))."
    return 0
  fi
  d="$(diff <(cfg_lines "$a" "$1") <(cfg_lines "$b" "$1") | grep -E '^[<>]' || true)"
  if [[ -z "$d" ]]; then
    echo "Aucune différence."
  else
    printf '%s\n%s\n%s\n' "${fence}diff" "$d" "$fence"
  fi
}

# size_block <variante> : sortie de `size vmlinux`, ou « non disponible ».
size_block() {
  local f="$root/$1/vmlinux"
  if [[ -f "$f" ]]; then
    printf '%s\n%s\n%s\n' "$fence" "$("$size_bin" "$f")" "$fence"
  else
    echo "non disponible : $f absent."
  fi
}

# boot_result <variante> : OK, ÉCHEC ou non testé (bzImage absent).
boot_result() {
  local d="$root/$1"
  if [[ ! -f "$d/arch/x86/boot/bzImage" ]]; then
    echo "non testé (bzImage absent)"
  elif BUILD_DIR="$d" run "${boot_cmd[@]}" "$1" >&2; then
    echo "OK"
  else
    echo "ÉCHEC"
  fi
}

boot_korg="$(boot_result "$v_korg")"
boot_host="$(boot_result "$v_host")"

{
  echo "# Comparaison $cc : kernel.org et Manjaro"
  echo
  echo "Variantes comparées : \`$v_korg\` (toolchain kernel.org) et \`$v_host\` (compilateur de l'hôte), noyau \`$KERNEL_TAG\`."
  echo
  echo "## Différences de configuration"
  echo
  echo "\`<\` : $v_korg ; \`>\` : $v_host."
  echo
  diff_block real
  echo
  echo "## Lignes volatiles"
  echo
  echo "Versions et identité des outils : différentes par construction, listées à part."
  echo
  diff_block vol
  echo
  echo "## Taille (\`size vmlinux\`)"
  echo
  echo "### $v_korg"
  echo
  size_block "$v_korg"
  echo
  echo "### $v_host"
  echo
  size_block "$v_host"
  echo
  echo "## Démarrage"
  echo
  echo "| Variante | Résultat |"
  echo "|---|---|"
  echo "| $v_korg | $boot_korg |"
  echo "| $v_host | $boot_host |"
} >"$out"
log "rapport écrit : $out"
