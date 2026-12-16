# linux-kernel-custom

Kernel Linux custom compilé soi-même à partir des sources de [kernel.org](https://www.kernel.org).

**Objectif principal : comprendre et compiler soi-même.**

- Cible : VM x86_64
- Compilateurs : GCC et Clang/LLVM
- Documentation : `docs/` (MkDocs + mkdocstrings)

## Documentation

```bash
pip install -r docs/requirements.txt
mkdocs serve
```

## État

1. [x] État de l'art et étude de sécurité des compilateurs (`docs/etude/compilateurs.md`)
2. [ ] Grill-me
3. [ ] Brainstorming / plan
4. [ ] Compilation locale
