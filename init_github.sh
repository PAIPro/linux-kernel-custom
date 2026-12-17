#!/usr/bin/env bash
# Initialise le dépôt git local et le publie sur GitHub (compte paipro, public).
# Prérequis : git, gh (authentifié : gh auth login).
set -euo pipefail
cd "$(dirname "$0")"

REPO="paipro/linux-kernel-custom"

[ -f mkdocs.yml ] || mv mkdocs.yml.dist mkdocs.yml

if [ ! -d .git ]; then
  git init -b main
fi
git add -A
git commit -m "Initialisation : structure, MkDocs/mkdocstrings, étude des compilateurs" || true
gh repo create "$REPO" --public --source . --remote origin --push \
  --description "Kernel Linux custom compilé soi-même (GCC & Clang, VM x86_64)"
