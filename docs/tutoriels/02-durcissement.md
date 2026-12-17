# Jalon 2 : durcissement GCC

Ce journal mesure l'effet du profil `hardened` sur un noyau compilé avec le GCC de l'hôte : un rapport [kernel-hardening-checker](https://github.com/a13xp0p0v/kernel-hardening-checker) avant, le build durci, un rapport après, puis l'écart. Le jalon 1 doit être atteint (`make boot-test VARIANT=gcc-host-base` affiche `boot OK`).

## Ce que le profil `hardened` ajoute pour GCC

Le profil `hardened` fusionne, après le profil `base` :

1. `hardening.config`, livré avec le noyau en deux parties, comme pour `make hardening.config` : `kernel/configs/hardening.config` (recommandations communes) puis `arch/x86/configs/hardening.config` (IOMMU, IBT, pile fantôme utilisateur, pas de vsyscall) ;
2. `configs/hardening-gcc.config`, propre au projet :

| Option | Valeur | Effet |
|---|---|---|
| `CONFIG_GCC_PLUGINS` | `y` | autorise les plugins GCC (exige les en-têtes de `gcc -print-file-name=plugin`) |
| `CONFIG_GCC_PLUGIN_LATENT_ENTROPY` | `y` | plugin `latent_entropy` : entropie supplémentaire au boot et à l'exécution |
| `CONFIG_KSTACK_ERASE` | `y` | efface la pile noyau au retour des appels système ; avec GCC, active le plugin `stackleak` |
| `CONFIG_RANDSTRUCT_FULL` | non défini | pas de randomisation de la disposition des structures |
| `CONFIG_RANDSTRUCT_NONE` | `y` | choix explicite « pas de randstruct » |

Pas de randstruct : la disposition des structures dépendrait d'une graine **secrète**, ce qui est incompatible avec un noyau reproductible dont les sources et la configuration sont publiques.

## Pré-requis : les plugins GCC

```bash
gcc -print-file-name=plugin
```

La commande doit afficher un **chemin** (par exemple `/usr/lib/gcc/x86_64-pc-linux-gnu/16.1.1/plugin`), pas le mot `plugin` seul. Sinon Kconfig ne propose pas `CONFIG_GCC_PLUGINS` et `make config` avertit que les options du fragment ne sont pas appliquées.

Sortie relevée sur l'hôte (extrait) :

```text
/usr/lib/gcc/x86_64-pc-linux-gnu/16/plugin
/usr/lib/gcc/x86_64-pc-linux-gnu/16/plugin/include/plugin-version.h
```

## 1. Rapport avant

```bash
make report VARIANT=gcc-host-base
```

`scripts/hardening-report.sh` clone kernel-hardening-checker dans `downloads/kernel-hardening-checker`, se place sur le commit figé dans `TOOLCHAINS` (ligne `khc=`, release v0.6.17.1) et **vérifie** que `git rev-parse HEAD` vaut exactement ce commit avant de lancer l'outil. L'outil lit `build/gcc-host-base/.config` en mode `show_fail` (seuls les contrôles en échec sont listés). Le rapport est écrit dans `docs/rapports/gcc-host-base.txt` et le bilan s'affiche :

```text
OK=<n> FAIL=<m>
```

Sortie relevée sur l'hôte (extrait) :

```text
OK=151 FAIL=99
```

## 2. Build durci et test de démarrage

```bash
make boot-test VARIANT=gcc-host-hardened
```

Si `build/gcc-host-hardened/arch/x86/boot/bzImage` n'existe pas encore, lancez d'abord `make build VARIANT=gcc-host-hardened`. Le build compile les plugins (`scripts/gcc-plugins/*.so`) avant le noyau. Sortie attendue :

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
[paipro] avertissement : CONFIG_CFI demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_CFI_PERMISSIVE demandée par un fragment mais absente du .config final
[paipro] config prête : ~/Documents/git/linux-kernel-custom/build/gcc-host-hardened/.config (7 option(s) non appliquée(s))
[paipro] artefacts : ~/Documents/git/linux-kernel-custom/build/gcc-host-hardened/arch/x86/boot/bzImage et ~/Documents/git/linux-kernel-custom/build/gcc-host-hardened/vmlinux
PAIPRO-BOOT-OK 7.3.9-paipro-gcc
[paipro] boot OK (accel=kvm)
```

Vérifier que les options sont bien dans la configuration finale :

```bash
grep -E 'CONFIG_GCC_PLUGIN_LATENT_ENTROPY|CONFIG_GCC_PLUGIN_STACKLEAK|CONFIG_KSTACK_ERASE|CONFIG_RANDSTRUCT' build/gcc-host-hardened/.config
```

Sortie relevée sur l'hôte (extrait) :

```text
CONFIG_GCC_PLUGIN_LATENT_ENTROPY=y
CONFIG_KSTACK_ERASE=y
CONFIG_GCC_PLUGIN_STACKLEAK=y
CONFIG_KSTACK_ERASE_TRACK_MIN_SIZE=100
# CONFIG_KSTACK_ERASE_METRICS is not set
# CONFIG_KSTACK_ERASE_RUNTIME_DISABLE is not set
CONFIG_RANDSTRUCT_NONE=y
# CONFIG_RANDSTRUCT_FULL is not set
# CONFIG_RANDSTRUCT_PERFORMANCE is not set
```

## 3. Rapport après

```bash
make report VARIANT=gcc-host-hardened
```

Le nombre de FAIL doit baisser par rapport à l'étape 1.

Sortie relevée sur l'hôte (extrait) :

```text
OK=185 FAIL=65
```

## 4. Écart avant / après

```bash
diff docs/rapports/gcc-host-base.txt docs/rapports/gcc-host-hardened.txt
```

34 contrôles passent de FAIL à OK, aucun nouveau FAIL. Parmi eux : `CONFIG_FORTIFY_SOURCE`, `CONFIG_HARDENED_USERCOPY`, `CONFIG_INIT_ON_ALLOC_DEFAULT_ON`, `CONFIG_INIT_ON_FREE_DEFAULT_ON`, `CONFIG_SLAB_FREELIST_HARDENED`, `CONFIG_KSTACK_ERASE`, `CONFIG_UBSAN_BOUNDS`, `CONFIG_X86_USER_SHADOW_STACK`.

FAIL restants notables : `CONFIG_CFI_CLANG`, `CONFIG_IO_URING`, `CONFIG_KEXEC`, `CONFIG_HIBERNATION`, `CONFIG_DEVMEM`, `CONFIG_SECURITY_LOCKDOWN_LSM`.

| Rapport | OK | FAIL |
|---|---|---|
| `gcc-host-base` | 151 | 99 |
| `gcc-host-hardened` | 185 | 65 |

## Le compromis de latent_entropy en graine fixe

Le plugin `latent_entropy` agit sur ce qui porte l'attribut `latent_entropy` (macro `__latent_entropy` du noyau). Une **fonction** marquée est instrumentée : à chaque appel, elle mélange l'état du programme à des **constantes choisies à la compilation** et accumule le résultat dans la variable globale `latent_entropy`, versée ensuite au générateur d'aléa. Une **variable** marquée est initialisée avec une valeur aléatoire choisie, elle aussi, à la compilation. Il aide surtout les machines pauvres en sources d'entropie au démarrage ; ce n'est pas une source cryptographiquement sûre en soi.

**D'où viennent les constantes ?** Dans `scripts/gcc-plugins/latent_entropy_plugin.c` (v7.3.9), `plugin_init()` appelle `get_random_seed(true)` de GCC et range le résultat dans `deterministic_seed`. Si cette graine est non nulle, `get_random_const()` dérive chaque constante par un xorshift (`w ^= w << 13; w ^= w >> 7; w ^= w << 17`) ; si elle est nulle, les constantes sont lues dans `/dev/urandom`, et deux builds identiques donnent deux noyaux différents.

**Comment fixer la graine ?** `get_random_seed(true)` renvoie la valeur de l'option `-frandom-seed=<val>` si elle est présente, 0 sinon (le paramètre `true` interdit à GCC d'en inventer une). GCC traite cette option (`handle_common_deferred_options()`) avant de charger les plugins, et la convertit par `strtoul(val, &fin, 0)` : une valeur hexadécimale `0x…` est prise telle quelle, toute autre chaîne est remplacée par son CRC32.

Le projet ajoute donc, pour les variantes GCC uniquement, `-frandom-seed=<graine>` à `KCFLAGS` dans `repro_env` :

```text
graine = 0x + 16 premiers chiffres hexadécimaux de sha256(KERNEL_TAG)
       = 0x$(printf '%s' v7.3.9 | sha256sum | cut -c1-16)
       = 0xd3b0d8be1bfc834e          (pour v7.3.9)
```

Seize chiffres hexadécimaux font 64 bits, la taille d'un `unsigned long` sur x86_64 (au-delà, `strtoul` saturerait). La graine change avec le tag, donc à chaque mise à jour du noyau.

**Le coût.** La graine est calculable par quiconque connaît le tag : les constantes injectées sont **publiques**. Un attaquant qui dispose du `vmlinux` les connaît de toute façon (elles sont dans le code), mais avec une graine aléatoire chaque build aurait des constantes différentes ; ici, tous les noyaux `v7.3.9` du projet ont les mêmes. De plus, la même graine sert à chaque fichier compilé : la suite de constantes recommence à l'identique dans chaque unité de compilation. Ce que l'on garde : la contribution du plugin vient surtout de l'**état d'exécution** (chemins pris, valeurs des variables, ordre des interruptions), qui reste imprévisible ; ce que l'on perd : la part de secret des constantes. En échange, `verify-repro` peut exiger deux builds bit à bit identiques.

!!! note "Vérification faite hors hôte"
    Le plugin de v7.3.9, compilé contre GCC 13 avec les en-têtes de plugin, donne deux objets identiques avec `-frandom-seed=0xd3b0d8be1bfc834e` et deux objets différents sans l'option. La vérification sur le vrai noyau est l'objet de `make verify-repro` (jalon 5).

## Bilan

Le jalon 2 est atteint quand `make boot-test VARIANT=gcc-host-hardened` affiche `boot OK` et que le rapport durci compte moins de FAIL que le rapport de base. Étape suivante : les toolchains kernel.org (jalon 3).
