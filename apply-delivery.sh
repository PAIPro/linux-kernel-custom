#!/usr/bin/env bash
# Applique une livraison de Claude : renomme les fichiers .dist protégés,
# rétablit les droits d'exécution et retire les fichiers déplacés.
# Usage, depuis la racine du dépôt : bash apply-delivery.sh
# (« bash » explicite : une copie livrée peut avoir perdu son bit d'exécution).
set -euo pipefail
cd "$(dirname "$0")"
[ -f Makefile.dist ] && mv -f Makefile.dist Makefile
[ -f mkdocs.yml.dist ] && mv -f mkdocs.yml.dist mkdocs.yml
if [ -f ci/docs.yml.dist ]; then
  mkdir -p .github/workflows
  mv -f ci/docs.yml.dist .github/workflows/docs.yml
  rmdir ci 2>/dev/null || true
fi
chmod +x scripts/*.sh initramfs/init init_github.sh apply-delivery.sh
# Ancien emplacement : retiré seulement s'il est identique au nouveau (aucune modification locale perdue).
if [ -e docs/etude/compilateurs.md ]; then
  if cmp -s docs/etude/compilateurs.md docs/explications/compilateurs.md; then
    git rm -q -r docs/etude 2>/dev/null || rm -rf docs/etude
  else
    echo "docs/etude/compilateurs.md diffère de docs/explications/compilateurs.md : conservé, à fusionner à la main" >&2
  fi
elif [ -d docs/etude ]; then
  rmdir docs/etude 2>/dev/null || true
fi
echo "Livraison appliquée. Vérifier : git status"
