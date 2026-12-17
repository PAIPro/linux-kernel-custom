# Jalon 5 : reproductibilité

Ce jalon prouve qu'un même noyau, compilé deux fois dans deux répertoires différents, donne **exactement les mêmes octets**, puis compare ce que donnent les compilateurs de kernel.org et ceux de Manjaro. Les jalons 2 à 4 doivent être atteints : `gcc-host-hardened`, `gcc-korg-hardened` et `clang-korg-hardened` se compilent et démarrent.

## Ce qui rend un build reproductible

Le noyau n'est pas reproductible « par défaut » : il incorpore l'heure, le nom de l'utilisateur, des chemins. `repro_env` (dans `scripts/lib/common.sh`) neutralise chaque source de variation, en suivant la page [Reproducible builds](https://docs.kernel.org/kbuild/reproducible-builds.html) de la documentation du noyau :

| Source de variation | Neutralisation | Pourquoi |
|---|---|---|
| Date dans `/proc/version` et `uname -v` | `KBUILD_BUILD_TIMESTAMP` = date du commit du tag | la date du jour changerait à chaque build |
| Utilisateur et hôte du build | `KBUILD_BUILD_USER=paipro`, `KBUILD_BUILD_HOST=linux-kernel-custom` | sinon `moi@ma-machine` serait gravé dans le binaire |
| Compteur de build `#N` de `/proc/version` | `KBUILD_BUILD_VERSION=1` | sans lui, le fichier `.version` du répertoire de build s'incrémente à chaque compilation |
| Chemins absolus dans les infos de débogage | `-ffile-prefix-map=$KSRC=.` et `-ffile-prefix-map=$BUILD_DIR=.` (chemins résolus par `realpath`, comme ceux de Kbuild) dans `KCFLAGS` **et** `KAFLAGS` | les répertoires `-repro-a` et `-repro-b` diffèrent ; `KAFLAGS` couvre les fichiers assembleur `.S`, que `KCFLAGS` ne touche pas |
| Constantes aléatoires du plugin GCC `latent_entropy` | `-frandom-seed=<graine dérivée du tag>` (GCC seulement) | à graine nulle, le plugin tire ses constantes dans `/dev/urandom` |

Points du document du noyau que ce projet n'a pas à traiter, et pourquoi :

- `CONFIG_RANDSTRUCT` (graine à pré-générer) : exclu, le projet n'active pas `randstruct`.
- Signature des modules : `CONFIG_MODULES=n`, il n'y a pas de module.
- `CONFIG_IKHEADERS` (dates des en-têtes embarqués) : absent de tous les fragments ; ne l'activez pas sans fixer les dates des fichiers.
- `__DATE__` et `__TIME__` : le noyau les évite et avertit s'ils apparaissent.
- Version locale : `CONFIG_LOCALVERSION_AUTO` est désactivé et `LOCALVERSION=-paipro-<cc>` est fixé, donc l'état git de `$KSRC` n'entre pas dans le nom de version. Les sources doivent néanmoins rester sur le tag figé : `build.sh` le contrôle (`HEAD` = commit du tag, arbre propre) et refuse sinon.

## 1. Vérifier une variante

```bash
make verify-repro VARIANT=gcc-host-hardened
```

Le script compile `build/gcc-host-hardened-repro-a`, puis `build/gcc-host-hardened-repro-b` (chaque répertoire est vidé avant son build), et compare les SHA-256 de `bzImage` et de `vmlinux`. Sortie attendue (extraits) :

```text
[paipro] bzImage : identiques
[paipro] vmlinux : identiques
[paipro] build reproductible : bzImage et vmlinux identiques (gcc-host-hardened)
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] bzImage A : a231024ef6df3bdb8ed0b40695dc02caead37e2bd34f9d4bd0fa171c62c58a42
[paipro] bzImage B : a231024ef6df3bdb8ed0b40695dc02caead37e2bd34f9d4bd0fa171c62c58a42
[paipro] bzImage : identiques
[paipro] vmlinux A : e2b812f0923fe1ddd15073d1ff4d22c7b9ed63f5be09931d3940584404ee93a8
[paipro] vmlinux B : e2b812f0923fe1ddd15073d1ff4d22c7b9ed63f5be09931d3940584404ee93a8
[paipro] vmlinux : identiques
[paipro] build reproductible : bzImage et vmlinux identiques (gcc-host-hardened)
```

Le code de retour est 0 seulement si **les deux** fichiers sont identiques. Sinon il vaut 1 et le script affiche la commande à lancer, par exemple :

```text
[paipro] vmlinux : DIFFÉRENTS
[paipro] diffoscope à lancer : diffoscope build/gcc-host-hardened-repro-a/vmlinux build/gcc-host-hardened-repro-b/vmlinux
```

Le temps de compilation double : comptez deux builds complets.

## 2. Les deux autres variantes exigées

```bash
make verify-repro VARIANT=gcc-korg-hardened
make verify-repro VARIANT=clang-korg-hardened
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] bzImage A : daf2e89be49b5ff8de1091f2e34ba127f690cf1e0d57794aa19c9cfdb9037d53
[paipro] bzImage B : daf2e89be49b5ff8de1091f2e34ba127f690cf1e0d57794aa19c9cfdb9037d53
[paipro] bzImage : identiques
[paipro] vmlinux A : 870eabe3e6d954d587280292b438cde44fbe53c4ff08d61cfb352566b110d2c1
[paipro] vmlinux B : 870eabe3e6d954d587280292b438cde44fbe53c4ff08d61cfb352566b110d2c1
[paipro] vmlinux : identiques
[paipro] build reproductible : bzImage et vmlinux identiques (gcc-korg-hardened)
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] bzImage A : aad3e137f3f29ae2d1d3588df7ffc9f1b996932af1b5d64510df3f7a42710411
[paipro] bzImage B : aad3e137f3f29ae2d1d3588df7ffc9f1b996932af1b5d64510df3f7a42710411
[paipro] bzImage : identiques
[paipro] vmlinux A : be8b453de5e0400f401cc4e6b096070acd6803ce52d294edf0d69b1e59cd1c7d
[paipro] vmlinux B : be8b453de5e0400f401cc4e6b096070acd6803ce52d294edf0d69b1e59cd1c7d
[paipro] vmlinux : identiques
[paipro] build reproductible : bzImage et vmlinux identiques (clang-korg-hardened)
```

Si un échec apparaît pour une variante GCC avec plugins, suspectez d'abord la graine `latent_entropy` (jalon 2) ; pour Clang, lancez `diffoscope` sur `vmlinux` : une différence de chemins pointe vers un préfixe oublié.

## 3. Comparer kernel.org et Manjaro

```bash
make compare COMPILER=gcc
make compare COMPILER=clang
```

`make compare CC=gcc` fonctionne aussi. `CC` est une variable prédéfinie de make (valeur par défaut `cc`) : le Makefile ne la reprend que si vous la passez sur la ligne de commande, et la variable `COMPILER` (défaut `gcc`) est la forme non ambiguë.

Le script lit les builds existants (il ne compile rien) et écrit `docs/rapports/compare-gcc.md` et `docs/rapports/compare-clang.md` : différences de `.config` hors lignes volatiles, lignes volatiles (versions des outils) à part, `size vmlinux` des deux variantes, résultat du test de démarrage des deux. Une variante sans build apparaît comme `non testé`.

!!! note "Périmètre réduit par rapport à la spec"
    La spec (section 5.5) demande aussi les tailles par section et un résumé diffoscope. Le rapport ne donne que `size vmlinux` (text, data, bss). Pour aller plus loin, à la main :

    ```bash
    size -A build/gcc-korg-hardened/vmlinux build/gcc-host-hardened/vmlinux
    diffoscope --text - build/gcc-korg-hardened/vmlinux build/gcc-host-hardened/vmlinux | head -100
    ```

Rapport complet : [compare-gcc.md](../rapports/compare-gcc.md). Mêmes résultats de démarrage ; le GCC kernel.org, sans plugins, donne un `.text` plus petit (31 786 059 octets contre 32 252 985).

Rapport complet : [compare-clang.md](../rapports/compare-clang.md). Les deux Clang (23.1.8 et 23.1.5) donnent la même configuration et les mêmes tailles de sections, et les deux noyaux démarrent.

## Pourquoi deux compilateurs ne donnent jamais le même binaire

La reproductibilité est une propriété d'**un** compilateur, de **une** version, avec **une** configuration : mêmes entrées, mêmes octets. Elle ne dit rien d'un autre compilateur, y compris du même GCC compilé ailleurs :

- **Choix de code.** GCC et Clang ont chacun leurs passes d'optimisation, leur ordre d'allocation de registres, leurs heuristiques d'inlining : le même C donne des instructions différentes, donc un `.text` de taille différente. Deux versions d'un même compilateur divergent aussi.
- **Fonctions propres au compilateur.** kCFI et ThinLTO n'existent que sous Clang ; les plugins `stackleak` et `latent_entropy` que sous GCC. Les profils `hardened` ne demandent donc pas la même chose.
- **Identité gravée dans le binaire.** Le texte de version du compilateur, de l'éditeur de liens et de l'assembleur figure dans `/proc/version` et dans la `.config` (`CONFIG_CC_VERSION_TEXT`). C'est ce que le rapport isole dans « lignes volatiles ».
- **Options Kconfig détectées.** Kconfig teste ce que le compilateur sait faire (`CONFIG_CC_HAS_*`) : deux compilateurs donnent deux `.config` légèrement différentes avant même la compilation.
- **Bibliothèques et en-têtes.** Le GCC de Manjaro (distribution, toutes options de la distribution) et le GCC crosstool de kernel.org (autre binutils, autres versions des plugins) n'ont pas la même chaîne.

Le but de `make compare` n'est donc pas d'obtenir des hachages égaux, mais de **mesurer l'écart** (configuration, taille) et de vérifier que les deux noyaux démarrent.

## Sources

- Documentation du noyau, [Reproducible builds](https://docs.kernel.org/kbuild/reproducible-builds.html) (`Documentation/kbuild/reproducible-builds.rst`).
- `scripts/verify-repro.sh`, `scripts/compare-toolchains.sh` et `repro_env` : voir la [référence des scripts](../reference/scripts.md).

## Jalon atteint

Quand les trois `verify-repro` affichent « identiques » et que les deux rapports sont écrits :

```bash
git tag jalon-5
```
