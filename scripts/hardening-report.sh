#!/usr/bin/env bash
## @file hardening-report.sh
## @brief Rapport kernel-hardening-checker d'une variante, sur une version figée de l'outil.
## @desc Usage : `hardening-report.sh <variante>`. Clone (ou réutilise) kernel-hardening-checker dans
## `downloads/kernel-hardening-checker`, se place sur le commit de la ligne `khc=<sha>` de `TOOLCHAINS`
## puis vérifie que `git rev-parse HEAD` vaut exactement ce SHA : sinon arrêt, l'outil n'est pas lancé.
## @desc L'outil est appelé avec `-c build/<variante>/.config -m show_fail` (seuls les échecs sont listés).
## La sortie est écrite dans `docs/rapports/<variante>.txt`, précédée d'une ligne d'en-tête (variante,
## tag, commit de l'outil), puis le bilan `OK=<n> FAIL=<m>` est affiché sur stdout. Le rapport n'est
## remplacé que si l'outil réussit et imprime sa ligne de bilan : un échec laisse l'ancien rapport intact.
## @env TOOLCHAINS_FILE Fichier des versions figées (défaut : `TOOLCHAINS` à la racine).
## @env KHC_URL Dépôt amont (défaut : `https://github.com/a13xp0p0v/kernel-hardening-checker`).
## @env KHC_DIR Clone local (défaut : `downloads/kernel-hardening-checker`).
## @env KHC_BIN Exécutable à lancer à la place de `python3 -I <clone>/bin/kernel-hardening-checker` (tests).
## @env PYTHON Interpréteur Python (défaut : `python3`) ; vérifié avant tout clone, sauf avec `KHC_BIN`.
## @env BUILD_DIR Répertoire de build (défaut : `build/<variante>`).
## @env REPORT_DIR Répertoire des rapports (défaut : `docs/rapports`).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

variant="${1:-}"
variant_parse "$variant"
BUILD_DIR="${BUILD_DIR:-$BUILD_ROOT/$variant}"
toolchains="${TOOLCHAINS_FILE:-$REPO_ROOT/TOOLCHAINS}"
khc_url="${KHC_URL:-https://github.com/a13xp0p0v/kernel-hardening-checker}"
khc_dir="${KHC_DIR:-$REPO_ROOT/downloads/kernel-hardening-checker}"
report_dir="${REPORT_DIR:-$REPO_ROOT/docs/rapports}"
cfg="$BUILD_DIR/.config"

python="${PYTHON:-python3}"
[[ -n "${KHC_BIN:-}" ]] || command -v "$python" >/dev/null 2>&1 \
  || die "python3 introuvable : $python (paquet Manjaro : python ; voir make doctor)"

# --- Version figée de l'outil ------------------------------------------------

[[ -f "$toolchains" ]] || die "fichier des versions figées introuvable : $toolchains"
sha="$(awk -F= '$1 == "khc" {print $2}' "$toolchains" | tail -n 1)"
[[ -n "$sha" ]] || die "ligne khc=<sha> absente de $toolchains"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] \
  || die "khc=$sha invalide dans $toolchains : SHA complet attendu (40 caractères hexadécimaux)"

[[ -f "$cfg" ]] || die ".config introuvable : $cfg (lancez : make config VARIANT=$variant)"
cfg="$(cd "$(dirname "$cfg")" && pwd)/.config"

if [[ ! -d "$khc_dir/.git" ]]; then
  mkdir -p "$(dirname "$khc_dir")"
  run git clone --quiet "$khc_url" "$khc_dir"
fi
if ! git -C "$khc_dir" cat-file -e "$sha^{commit}" 2>/dev/null; then
  run git -C "$khc_dir" fetch --quiet origin \
    || die "mise à jour de $khc_dir impossible"
fi
run git -C "$khc_dir" -c advice.detachedHead=false checkout --quiet --detach "$sha" \
  || die "commit figé $sha introuvable dans $khc_dir"
head="$(git -C "$khc_dir" rev-parse HEAD)"
[[ "$head" == "$sha" ]] \
  || die "kernel-hardening-checker : HEAD $head différent du commit figé $sha ; outil non lancé"
log "kernel-hardening-checker figé sur $sha"

# --- Rapport -----------------------------------------------------------------

if [[ -n "${KHC_BIN:-}" ]]; then
  khc=("$KHC_BIN")
else
  khc=("$python" -I "$khc_dir/bin/kernel-hardening-checker")
fi
# Chemin relatif au dépôt quand c'est possible : le rapport publié ne contient pas $HOME.
cfg_arg="${cfg#"$REPO_ROOT"/}"

mkdir -p "$report_dir"
report_out="$report_dir/$variant.txt"
tmp="$(mktemp "$report_dir/.$variant.XXXXXX")"
trap 'rm -f -- "$tmp"' EXIT

printf '# kernel-hardening-checker %s ; variante %s ; noyau %s\n' "$sha" "$variant" "$KERNEL_TAG" >"$tmp"
log "+ ${khc[*]} -c $cfg_arg -m show_fail"
(cd "$REPO_ROOT" && "${khc[@]}" -c "$cfg_arg" -m show_fail) >>"$tmp" \
  || die "kernel-hardening-checker a échoué ; rapport $report_out inchangé"

summary="$(grep -E "^\[\+\] Config check is finished: 'OK' - [0-9]+" "$tmp" | tail -n 1)" \
  || die "ligne de bilan absente de la sortie de kernel-hardening-checker ; rapport $report_out inchangé"
[[ "$summary" =~ \'OK\'\ -\ ([0-9]+).*\'FAIL\'\ -\ ([0-9]+) ]] \
  || die "ligne de bilan illisible : $summary"
ok="${BASH_REMATCH[1]}"
fail="${BASH_REMATCH[2]}"

chmod 644 "$tmp"
mv -f -- "$tmp" "$report_out"
trap - EXIT
log "rapport écrit : ${report_out#"$REPO_ROOT"/}"
printf 'OK=%s FAIL=%s\n' "$ok" "$fail"
