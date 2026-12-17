# Jalon 3 : toolchains de référence kernel.org

Jusqu'ici, le noyau est compilé avec les compilateurs de Manjaro (origine `host`). Ce jalon installe les toolchains publiées sur kernel.org (origine `korg`), qui servent de **référence** : mêmes versions pour tous, construites spécialement pour compiler le noyau. Le jalon 2 doit être atteint (`make boot-test VARIANT=gcc-host-hardened` affiche `boot OK`).

## Les deux toolchains

| Nom | Version figée | Origine | Construite par |
|---|---|---|---|
| `gcc` | ligne `gcc=` de `TOOLCHAINS` (16.2.0) | [crosstool](https://mirrors.edge.kernel.org/pub/tools/crosstool/), `files/bin/x86_64/<v>/x86_64-gcc-<v>-nolibc-x86_64-linux.tar.xz` | Arnd Bergmann |
| `llvm` | ligne `llvm=` de `TOOLCHAINS` (23.1.8) | [LLVM](https://mirrors.edge.kernel.org/pub/tools/llvm/), `files/llvm-<v>-x86_64.tar.xz` | ClangBuiltLinux (Nathan Chancellor) |

Le GCC crosstool est un compilateur **nolibc** : il compile le noyau, pas des programmes utilisateur. Le LLVM kernel.org est une version allégée et optimisée (PGO) de LLVM, construite depuis le tag `llvmorg-<v>`.

## Comment les archives sont vérifiées

kernel.org publie, à côté de chaque archive, une signature `.tar.sign` qui porte sur le tar **décompressé** : une seule signature couvre le `.tar.gz` et le `.tar.xz`. La vérification équivaut donc à :

```bash
xz -dc x86_64-gcc-16.2.0-nolibc-x86_64-linux.tar.xz | gpg --verify x86_64-gcc-16.2.0-nolibc-x86_64-linux.tar.sign -
```

`scripts/fetch-toolchains.sh` le fait avec `verify_detached … toolchain-<nom> xz` : trousseau dédié `.gnupg/`, signature valide **et** clé primaire du signataire inscrite sur une ligne `toolchain-gcc` (resp. `toolchain-llvm`) de `keys/fingerprints.txt` (voir [Clés de confiance](../reference/cles.md)). Si l'une des conditions manque (signature absente, archive modifiée ou tronquée, clé inconnue ou d'un autre rôle, clé expirée ou révoquée), l'archive est **supprimée** et rien n'est extrait.

Le fichier `sha256sums.asc` du miroir n'est pas utilisé : il est signé par une clé automatique de kernel.org, et kernel.org précise lui-même que ces sommes ne remplacent pas les signatures des développeurs.

Le script vérifie une copie privée de l'archive (`install -m 0400` dans un répertoire de travail en 0700) et extrait **cette copie** : les octets extraits sont ceux qui ont été vérifiés. Il cherche ensuite `bin/x86_64-linux-gcc` ou `bin/clang` (souvent un lien vers `clang-<N>`, qui doit rester dans l'archive), puis contrôle que le binaire annonce bien la version figée (`x86_64-linux-gcc -dumpfullversion`, `clang --version`) avant de l'installer :

```text
toolchains/gcc-16.2.0/bin/x86_64-linux-gcc
toolchains/llvm-23.1.8/bin/clang
```

`toolchains/` est ignoré par git.

## 1. Installer les toolchains

```bash
make toolchains TOOLCHAIN=gcc
```

`TOOLCHAIN=gcc` n'installe que GCC. Sans `TOOLCHAIN`, `make toolchains` installe aussi LLVM, dont les variantes `clang-korg-*` des jalons 4 à 8 dépendent. Sortie attendue pour GCC :

```text
[paipro] + xz -dc …/downloads/x86_64-gcc-16.2.0-nolibc-x86_64-linux.tar.xz | gpg --verify ….tar.sign -
[paipro] …tar.xz : signature valide (88AFCD206B1611957187F16B60AB47FFC9095227, rôle toolchain-gcc)
[paipro] gcc 16.2.0 installée : …/toolchains/gcc-16.2.0/bin/x86_64-linux-gcc
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] ~/Documents/git/linux-kernel-custom/toolchains/.stage-gcc.btM5Zf/x86_64-gcc-16.2.0-nolibc-x86_64-linux.tar.xz : signature valide (88AFCD206B1611957187F16B60AB47FFC9095227, rôle toolchain-gcc)
[paipro] gcc 16.2.0 installée : ~/Documents/git/linux-kernel-custom/toolchains/gcc-16.2.0/bin/x86_64-linux-gcc
```

Les archives LLVM sont signées par la sous-clé `7BE325C731319CCD01D8CA921D6B269171C01A96` de Nathan Chancellor, dont la clé primaire figure dans `keys/fingerprints.txt`. Pour la contrôler vous-même :

```bash
curl -fsSLO https://mirrors.edge.kernel.org/pub/tools/llvm/files/llvm-23.1.8-x86_64.tar.sign
gpg --list-packets llvm-23.1.8-x86_64.tar.sign | grep -i 'issuer fpr'
GNUPGHOME=.gnupg gpg --list-keys --with-subkey-fingerprint nathan@kernel.org
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] ~/Documents/git/linux-kernel-custom/toolchains/.stage-llvm.FTP9eK/llvm-23.1.8-x86_64.tar.xz : signature valide (2437CB76E544CB6AB3D9DFD399739260CB6CB716, rôle toolchain-llvm)
[paipro] llvm 23.1.8 installée : ~/Documents/git/linux-kernel-custom/toolchains/llvm-23.1.8/bin/clang
```

## 2. Les plugins GCC avec le GCC kernel.org

Le profil `hardened` de GCC repose sur des plugins (jalon 2). Le GCC kernel.org n'est utilisable avec eux que s'il fournit leurs en-têtes ; c'est le même critère que Kconfig :

```bash
toolchains/gcc-16.2.0/bin/x86_64-linux-gcc -print-file-name=plugin
ls "$(toolchains/gcc-16.2.0/bin/x86_64-linux-gcc -print-file-name=plugin)/include/plugin-version.h"
```

Si la commande affiche le mot `plugin` seul, ou si l'en-tête manque, `fragments_for_profile gcc korg hardened` omet `configs/hardening-gcc.config` et l'annonce :

```text
[paipro] gcc kernel.org sans plugins : fragment hardening-gcc omis (la référence GCC kernel.org reste sans plugins)
```

La référence GCC kernel.org reste alors **sans plugins**, comme le prévoit la spécification.

Sortie relevée sur l'hôte (extrait) :

```text
plugin
[paipro] gcc kernel.org sans plugins : fragment hardening-gcc omis (la référence GCC kernel.org reste sans plugins)
```

## 3. Build de référence et test de démarrage

```bash
make build VARIANT=gcc-korg-hardened
make boot-test VARIANT=gcc-korg-hardened
```

Pour l'origine `korg`, `kmake` passe à Kbuild `CROSS_COMPILE=<dépôt>/toolchains/gcc-16.2.0/bin/x86_64-linux-` (et, pour clang, `LLVM=<dépôt>/toolchains/llvm-23.1.8/bin/`, avec la barre finale). Sortie attendue :

```text
PAIPRO-BOOT-OK 7.3.9-paipro-gcc
[paipro] boot OK (accel=kvm)
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] avertissement : CONFIG_S390_GUEST demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_STRICT_MODULE_RWX demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_UNREACHABLE demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_INTEGER_WRAP demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_ALIGNMENT demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_KSTACK_ERASE demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_CFI demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_CFI_PERMISSIVE demandée par un fragment mais absente du .config final
PAIPRO-BOOT-OK 7.3.9-paipro-gcc
[paipro] boot OK (accel=kvm)
```

Sans plugins, `KSTACK_ERASE` n'est pas appliqué. Le rapport donne `OK=181 FAIL=69`, contre `OK=185 FAIL=65` avec le GCC de l'hôte.

Le compilateur réellement utilisé est inscrit dans le noyau :

```bash
grep LINUX_COMPILER build/gcc-korg-hardened/include/generated/compile.h
```

La ligne doit citer `x86_64-linux-gcc (GCC) 16.2.0`, la version notée dans `TOOLCHAINS`, et non le GCC de Manjaro.

Sortie relevée sur l'hôte (extrait) :

```text
#define LINUX_COMPILER		"x86_64-linux-gcc (GCC) 16.2.0, GNU ld (GNU Binutils) 2.47.20260726"
```

## Bilan

- Deux toolchains de référence vérifiées par signature, versions figées dans `TOOLCHAINS`.
- Les variantes `*-korg-*` se compilent avec elles ; les variantes `*-host-*` ne changent pas.
- La variante `gcc-korg-hardened` démarre ; ses plugins dépendent de ce que fournit le GCC kernel.org.
