# Jalon 4 : variante Clang

Ce jalon compile le même noyau avec Clang et active trois protections propres à ce compilateur : kCFI, LTO thin et l'effacement de pile. Les jalons 2 et 3 doivent être atteints (`gcc-korg-hardened` démarre, les toolchains kernel.org sont installées).

## Ce que `configs/clang.config` ajoute

Le profil `hardened` fusionne les deux `hardening.config` du noyau (`kernel/configs/` puis `arch/x86/configs/`) puis `configs/clang.config` :

| Option | Valeur | Effet |
|---|---|---|
| `CONFIG_CFI` | `y` | kCFI : chaque appel indirect vérifie que la cible a le bon type de fonction (`CONFIG_CFI_CLANG` n'est plus qu'un alias transitoire) |
| `CONFIG_LTO_CLANG_THIN` | `y` | optimisation à l'édition de liens (ThinLTO), choix du projet (spec) ; kCFI **n'en a pas besoin** : il compare un hachage du type de fonction à chaque site d'appel, unité par unité. C'est l'ancien CFI de LLVM, remplacé par kCFI, qui exigeait une LTO complète |
| `CONFIG_KSTACK_ERASE` | `y` | efface la pile noyau au retour des appels système, via le callback de profondeur de pile de Clang 21 ou plus |

Le mode permissif de kCFI (`CONFIG_CFI_PERMISSIVE`) reste désactivé : une violation tue le noyau au lieu de s'afficher dans le journal. Sur x86_64, FineIBT s'ajoute automatiquement quand IBT et les retpolines sont présents.

Le build passe `LLVM=1` : LTO exige Clang, LLD, l'assembleur intégré et les `nm` et `ar` de LLVM.

## 1. Démarrer les deux variantes

```bash
make boot-test VARIANT=clang-host-hardened
make boot-test VARIANT=clang-korg-hardened
```

Sortie attendue pour chacune : `PAIPRO-BOOT-OK 7.3.9-paipro-clang`.

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] avertissement : CONFIG_S390_GUEST demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_STRICT_MODULE_RWX demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_DIV_ZERO demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_UNREACHABLE demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_INTEGER_WRAP demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_ALIGNMENT demandée par un fragment mais absente du .config final
PAIPRO-BOOT-OK 7.3.9-paipro-clang
[paipro] boot OK (accel=kvm)
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] avertissement : CONFIG_S390_GUEST demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_STRICT_MODULE_RWX demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_DIV_ZERO demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_UNREACHABLE demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_INTEGER_WRAP demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_ALIGNMENT demandée par un fragment mais absente du .config final
PAIPRO-BOOT-OK 7.3.9-paipro-clang
[paipro] boot OK (accel=kvm)
```

## 2. Vérifier que les options sont actives

```bash
grep -E 'CONFIG_(CFI|LTO_CLANG_THIN|KSTACK_ERASE)=y' build/clang-korg-hardened/.config
```

Trois lignes sont attendues. Si une manque, `configure.sh` l'a déjà signalée (option demandée absente de la `.config` finale) : la cause est le plus souvent un Clang trop ancien (`KSTACK_ERASE` exige Clang 21) ou un outil non LLVM.

Sortie relevée sur l'hôte (extrait) :

```text
CONFIG_LTO_CLANG_THIN=y
CONFIG_CFI=y
CONFIG_KSTACK_ERASE=y
```

## 3. Rapport et comparaison avec GCC

```bash
make report VARIANT=clang-korg-hardened
```

Sortie relevée sur l'hôte (extrait) :

```text
OK=184 FAIL=66
```

| Mesure | `gcc-korg-hardened` | `clang-korg-hardened` |
|---|---|---|
| Contrôles en FAIL restants | 69 | 66 |
| Taille de `bzImage` | 15 373 824 octets | 15 549 440 octets |
| Temps de build | non mesuré | 370 s (520 s avec le Clang de l’hôte) |

Comparé à `gcc-host-hardened` (65 FAIL), le seul FAIL propre à Clang est `CONFIG_GCC_PLUGIN_LATENT_ENTROPY`, un plugin GCC. Les deux Clang (hôte et kernel.org) donnent le même rapport.

`CONFIG_CFI=y` est bien actif, mais le rapport affiche encore `CONFIG_CFI_CLANG ... FAIL: is not found` : la version figée de l'outil cherche l'ancien nom de l'option, que le noyau v7.3.9 a renommée `CONFIG_CFI`. C'est un faux négatif. `CONFIG_CFI_AUTO_DEFAULT=y` (FineIBT par défaut) reste en revanche un écart réel avec la recommandation KSPP.
