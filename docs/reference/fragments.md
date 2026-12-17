# Fragments de configuration

Le `.config` d'une variante n'est jamais édité à la main : `scripts/configure.sh` le **régénère toujours** (suppression de l'ancien, `x86_64_defconfig`, fusion des fragments par `merge_config.sh -m`, puis `olddefconfig`). Les options demandées par un fragment mais absentes du résultat sont signalées en avertissement.

!!! warning "menuconfig est éphémère"
    Les modifications faites par `make menuconfig` sont **écrasées** par le prochain `make build` ou `make config` : la config est toujours régénérée depuis les fragments. Pour les conserver, reportez-les dans un fragment de `configs/`.

## Profils

Les profils sont cumulatifs ; `fragments_for_profile <compilateur> <origine> <profil>` renvoie la liste dans l'ordre de fusion.

| Profil | Fragments (dans l'ordre) |
|---|---|
| `base` | `kvm_guest.config`, `configs/common.config` |
| `hardened` | base + `kernel/configs/hardening.config` + `arch/x86/configs/hardening.config` + `configs/hardening-gcc.config` (gcc, si plugins disponibles) ou `configs/clang.config` (clang) |
| `kspp` | hardened + `configs/kspp.config` |
| `debug` | base + `configs/debug.config` |
| `debian` | kspp + `configs/debian.config` |

`kvm_guest.config` et les deux `hardening.config` viennent des sources du noyau (`kernel/configs/` et `arch/x86/configs/`, comme le fait `make hardening.config` sur x86) ; les autres sont dans `configs/` du dépôt. Le fragment `debian` (`configs/debian.config`) est décrit en fin de page.

## `configs/common.config`

| Option | Valeur | Raison |
|---|---|---|
| `CONFIG_MODULES` | `n` | tout est dans l'image, pas de chargement de code |
| `CONFIG_BLK_DEV_INITRD` | `y` | démarrage sur initramfs |
| `CONFIG_SERIAL_8250_CONSOLE` | `y` | console série pour QEMU |
| `CONFIG_LOCALVERSION_AUTO` | non défini | version exactement `<tag>-paipro-<compilateur>` |

## `configs/hardening-gcc.config`

Fusionné après les deux `hardening.config` du noyau pour le profil `hardened` (et ses dérivés) avec GCC. Pour l'origine `korg`, seulement si le GCC kernel.org charge les plugins. Noms vérifiés dans `scripts/gcc-plugins/Kconfig` et `security/Kconfig.hardening` de v7.3.9.

| Option | Valeur | Raison |
|---|---|---|
| `CONFIG_GCC_PLUGINS` | `y` | plugins GCC (exige `gcc -print-file-name=plugin` avec ses en-têtes) |
| `CONFIG_GCC_PLUGIN_LATENT_ENTROPY` | `y` | entropie supplémentaire ; graine fixe `-frandom-seed` posée par `repro_env` |
| `CONFIG_KSTACK_ERASE` | `y` | effacement de la pile noyau au retour des appels système (plugin `stackleak` avec GCC) |
| `CONFIG_RANDSTRUCT_FULL` | non défini | pas de randstruct : graine secrète incompatible avec un build reproductible publié |
| `CONFIG_RANDSTRUCT_NONE` | `y` | choix explicite dans le `choice` randstruct |

## `configs/clang.config`

Fusionné après les deux `hardening.config` du noyau pour le profil `hardened` (et ses dérivés) avec Clang, origines `host` et `korg`. Le build passe `LLVM=1` (ou `LLVM=<toolchain>/bin/`), ce qu'exige `HAS_LTO_CLANG` (Clang, LLD, assembleur intégré, `nm` et `ar` de LLVM). Noms vérifiés dans `arch/Kconfig`, `arch/x86/Kconfig` et `security/Kconfig.hardening` de v7.3.9.

| Option | Valeur | Raison |
|---|---|---|
| `CONFIG_CFI` | `y` | kCFI (`-fsanitize=kcfi`) : contrôle des appels indirects. `CONFIG_CFI_CLANG` n'est plus qu'un symbole transitoire |
| `CONFIG_CFI_PERMISSIVE` | non défini | une violation CFI reste fatale (valeur par défaut) |
| `CONFIG_LTO_CLANG_THIN` | `y` | ThinLTO ; membre du choix LTO, sélectionne `LTO_CLANG` |
| `CONFIG_KSTACK_ERASE` | `y` | effacement de la pile ; avec Clang, exige `CC_HAS_SANCOV_STACK_DEPTH_CALLBACK` (Clang 21 ou plus) |

Sur x86_64, `CONFIG_FINEIBT` (kCFI renforcé par IBT) s'active tout seul quand `CFI`, `X86_KERNEL_IBT` et `MITIGATION_RETPOLINE` sont présents ; aucune option à ajouter.

## `configs/kspp.config`

Fusionné en dernier pour le profil `kspp` (et `debian`), avec GCC comme avec Clang : il ne contient que l'écart restant entre `hardened` et les recommandations du KSPP, sans option propre à un compilateur ni doublon des `hardening.config` du noyau, de `hardening-gcc.config` ou de `clang.config` (garde bats pour ces deux derniers). Chaque ligne est précédée d'un commentaire `# raison : …`. Noms vérifiés dans les `Kconfig` de v7.3.9.

Premier jet, à affiner avec les rapports `make report` de l'hôte. Le tableau des options retenues et refusées, avec leur justification, est dans le [tutoriel du jalon 6](../tutoriels/06-kspp.md). Trois avertissements « non appliquée » sont attendus : `STRICT_DEVMEM` et `IO_STRICT_DEVMEM` (sans `DEVMEM`), `COMPAT_VDSO` (sans `IA32_EMULATION`). `LEGACY_VSYSCALL_NONE` (de `arch/x86/configs/hardening.config`) reste appliquée : le choix vsyscall ne dépend pas de `X86_VSYSCALL_EMULATION`.

## `configs/debug.config`

Noms vérifiés dans `lib/Kconfig.debug` de v7.3.9. Le profil `debug` n'ajoute aucun durcissement : `kvm_guest.config` + `common.config` + ce fragment.

| Option | Valeur | Raison |
|---|---|---|
| `CONFIG_DEBUG_INFO_DWARF5` | `y` | membre du choix « Debug information » ; sélectionne `DEBUG_INFO` (bool sans invite). Dépend de `DEBUG_KERNEL`, déjà posé par `kvm_guest.config` |
| `CONFIG_GDB_SCRIPTS` | `y` | crée `vmlinux-gdb.py` et `scripts/gdb/` dans `build/<variante>/` (commandes `lx-*`) ; n'existe que si `DEBUG_INFO` |
| `CONFIG_DEBUG_INFO_REDUCED` | non défini | types complets ; `vmlinux-gdb.py` refuse de se charger sinon |

KASLR (`CONFIG_RANDOMIZE_BASE`, `default y` dans `arch/x86/Kconfig`, absent de `x86_64_defconfig`) reste activé dans la config : c'est `run-vm.sh --gdb` qui passe `nokaslr` sur la ligne de commande du noyau, la variante `debug` reste donc comparable aux autres. Les backtraces n'exigent pas `CONFIG_FRAME_POINTER` : gdb déroule la pile avec les informations CFI du DWARF (l'unwinder du noyau, ORC, ne sert qu'au noyau lui-même).

## `configs/debian.config`

Fusionné en dernier pour le profil `debian` (kspp + ce fragment). **Vide à la livraison** (en-tête de procédure seul) : une option n'y entre qu'avec une preuve observée sur l'hôte, et chaque ligne est précédée de `# raison : …` (garde bats). Les candidats connus et la procédure sont dans le [tutoriel du jalon 8](../tutoriels/08-debian.md).
