#!/usr/bin/env bash
## @file verify-repro.sh
## @brief Compile deux fois la même variante et compare les empreintes SHA-256 de bzImage et vmlinux.
## @desc Usage : `verify-repro.sh <variante>`. Premier build dans `build/<variante>-repro-a`, second dans
## `build/<variante>-repro-b` (deux chemins différents : `-ffile-prefix-map` de `repro_env` les neutralise).
## Chaque répertoire est **vidé avant** son build (un build incrémental ne prouverait rien).
## Les deux empreintes de chaque artefact sont affichées. Code 0 seulement si bzImage **et** vmlinux
## sont identiques. Sinon code 1 : un artefact différent déclenche l'affichage de la commande
## `diffoscope` à lancer ; un artefact manquant est signalé sans comparaison.
## @desc Pièges déjà traités par `repro_env` : horodatage (`KBUILD_BUILD_TIMESTAMP`), utilisateur et hôte,
## compteur de build (`KBUILD_BUILD_VERSION=1`), chemins absolus (`KCFLAGS` et `KAFLAGS`), graine
## `latent_entropy` (`-frandom-seed`). Une différence persistante : lancer `diffoscope`.
## @env BUILD_CMD Commande de build, appelée avec la variante en argument et `BUILD_DIR` exporté
## (défaut : `scripts/build.sh`). Sert aux tests, avec un faux build.
## @env REPRO_ROOT Racine des répertoires de build (défaut : `build/`) ; doit être un chemin absolu.
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

variant="${1:-}"
variant_parse "$variant"
root="${REPRO_ROOT-$BUILD_ROOT}"
[[ "$root" == /?* ]] || die "REPRO_ROOT doit être un chemin absolu non vide (lu : '$root')"
read -ra build_cmd <<<"${BUILD_CMD:-$(dirname "${BASH_SOURCE[0]}")/build.sh}"

# clean_dir <répertoire> : vide le répertoire, seulement s'il s'appelle <variante>-repro-a|b
# directement sous la racine (garde contre un rm -rf hors de propos).
clean_dir() {
  local dir="$1"
  [[ "$dir" == "$root/$variant-repro-a" || "$dir" == "$root/$variant-repro-b" ]] \
    || die "refus de supprimer '$dir' (hors de $root/$variant-repro-{a,b})"
  [[ ! -e "$dir" ]] || run rm -rf -- "$dir"
}

dir_a="$root/$variant-repro-a"
dir_b="$root/$variant-repro-b"
for d in "$dir_a" "$dir_b"; do
  clean_dir "$d"
  log "build $(basename "$d")"
  BUILD_DIR="$d" run "${build_cmd[@]}" "$variant"
done

ok=1
artefacts=(bzImage:arch/x86/boot/bzImage vmlinux:vmlinux)
for entry in "${artefacts[@]}"; do
  name="${entry%%:*}"
  rel="${entry#*:}"
  missing=0
  for d in "$dir_a" "$dir_b"; do
    if [[ ! -f "$d/$rel" ]]; then
      log "$name : artefact manquant : $d/$rel"
      missing=1
    fi
  done
  if ((missing)); then
    ok=0
    continue
  fi
  hash_a="$(sha256sum "$dir_a/$rel")"
  hash_b="$(sha256sum "$dir_b/$rel")"
  hash_a="${hash_a%% *}"
  hash_b="${hash_b%% *}"
  log "$name A : $hash_a"
  log "$name B : $hash_b"
  if [[ "$hash_a" == "$hash_b" ]]; then
    log "$name : identiques"
  else
    log "$name : DIFFÉRENTS"
    log "diffoscope à lancer : diffoscope $dir_a/$rel $dir_b/$rel"
    ok=0
  fi
done

if ((ok)); then
  log "build reproductible : bzImage et vmlinux identiques ($variant)"
  exit 0
fi
log "build NON reproductible pour $variant (voir les messages ci-dessus)"
exit 1
