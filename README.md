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

## Premier passage

1. Pré-requis : `make doctor` (paquets Manjaro : [guide des pré-requis](docs/guides/prerequis.md)).
2. Confirmer les empreintes de `keys/fingerprints.txt` par une seconde source ([tutoriel 01, étape 0](docs/tutoriels/01-premier-demarrage.md)).
3. Puis, dans l'ordre :

```bash
make fetch       # clone stable.git, HEAD détaché sur le tag de KERNEL_VERSION
make verify      # signature du tag
make build       # refuse si l'arbre n'est pas exactement le tag vérifié
make busybox
make initramfs
make boot-test   # cherche PAIPRO-BOOT-OK dans la console
```

Le détail est dans le [tutoriel du jalon 1](docs/tutoriels/01-premier-demarrage.md).

## Commandes

```bash
make help   # liste des cibles
make test   # tests bats
make docs   # mkdocs build --strict
```

Une variante s'écrit `<compilateur>-<origine>-<profil>` (`VARIANT=gcc-host-base` par défaut).

## Licence

GPL-2.0-only (voir `LICENSE`).

## État

Jalons 1 à 8 écrits (scripts, tests, tutoriels). Les sorties réelles de l'hôte restent à relever : elles sont marquées `SORTIE HÔTE` dans les tutoriels.
