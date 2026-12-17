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

<!-- SORTIE HÔTE : `make boot-test VARIANT=clang-host-hardened` (avertissements config_unapplied éventuels, ligne PAIPRO-BOOT-OK) -->

<!-- SORTIE HÔTE : `make boot-test VARIANT=clang-korg-hardened` -->

## 2. Vérifier que les options sont actives

```bash
grep -E 'CONFIG_(CFI|LTO_CLANG_THIN|KSTACK_ERASE)=y' build/clang-korg-hardened/.config
```

Trois lignes sont attendues. Si une manque, `configure.sh` l'a déjà signalée (option demandée absente de la `.config` finale) : la cause est le plus souvent un Clang trop ancien (`KSTACK_ERASE` exige Clang 21) ou un outil non LLVM.

<!-- SORTIE HÔTE : le grep ci-dessus (3 lignes) -->

## 3. Rapport et comparaison avec GCC

```bash
make report VARIANT=clang-korg-hardened
```

<!-- SORTIE HÔTE : résumé de `make report VARIANT=clang-korg-hardened` -->

| Mesure | `gcc-korg-hardened` | `clang-korg-hardened` |
|---|---|---|
| Contrôles en FAIL restants | <!-- SORTIE HÔTE : nombre --> | <!-- SORTIE HÔTE : nombre --> |
| Taille de `bzImage` | <!-- SORTIE HÔTE : `ls -l build/*/arch/x86/boot/bzImage` --> | <!-- SORTIE HÔTE --> |
| Temps de build | <!-- SORTIE HÔTE : `time make build` --> | <!-- SORTIE HÔTE --> |

<!-- SORTIE HÔTE : commentaire sur l'écart : quels FAIL disparaissent avec CFI, lesquels viennent de GCC seulement (plugins) -->
