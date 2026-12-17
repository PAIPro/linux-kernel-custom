#!/usr/bin/env bash
## @file fetch-sources.sh
## @brief Clone (ou met à jour) le dépôt stable.git complet dans `KSRC`.
## @desc Si `KSRC` n'existe pas, fait un clone complet (plusieurs Go, long).
## S'il existe et que c'est un dépôt git, fait `git fetch --tags`.
## S'il existe sans être un dépôt git, s'arrête : rien n'est écrasé.
## Ensuite, `HEAD` est placé en mode détaché sur le tag figé (`git checkout --detach $KERNEL_TAG`) :
## c'est l'arbre que `build.sh` exige (un clone neuf est sur la branche principale, pas sur le tag).
## Un clone dont l'arbre est modifié n'est pas forcé : git refuse ou garde les modifications,
## et `build.sh` refusera ensuite avec la commande à lancer.
## La signature n'est **pas** vérifiée ici : voir `verify-sources.sh`.
## @env KSRC Destination du clone (défaut : `$HOME/Documents/git/linux-stable`).
## @env STABLE_URL Dépôt amont (défaut : stable.git sur git.kernel.org).
## @license GPL-2.0-only
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

STABLE_URL="${STABLE_URL:-https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git}"

if [[ ! -e "$KSRC" ]]; then
  run git clone "$STABLE_URL" "$KSRC"
elif [[ -d "$KSRC/.git" ]] || git -C "$KSRC" rev-parse --git-dir >/dev/null 2>&1; then
  run git -C "$KSRC" fetch --tags
else
  die "$KSRC existe mais n'est pas un dépôt git : déplacez-le ou changez KSRC="
fi
git -C "$KSRC" rev-parse -q --verify "refs/tags/$KERNEL_TAG^{commit}" >/dev/null \
  || die "tag $KERNEL_TAG introuvable dans $KSRC après la mise à jour : vérifiez KERNEL_VERSION et STABLE_URL"
run git -C "$KSRC" -c advice.detachedHead=false checkout --detach "$KERNEL_TAG"
log "sources à jour dans $KSRC, HEAD détaché sur $KERNEL_TAG ; vérifiez la signature avec : make verify"
