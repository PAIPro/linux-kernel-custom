# Jalon 6 : profil KSPP

Ce jalon comble l'écart restant entre le profil `hardened` et les recommandations du [Kernel Self Protection Project](https://kspp.github.io/Recommended_Settings) (KSPP). Le profil `kspp` fusionne `configs/kspp.config` après `hardened`, pour GCC comme pour Clang. Les jalons 2 à 4 doivent être atteints (`gcc-korg-hardened` et `clang-korg-hardened` démarrent).

!!! warning "Premier jet"
    `configs/kspp.config` a été rédigé **avant** les rapports de l'hôte, à partir de deux sources : la page *Recommended Settings* du KSPP (section générique et section x86_64) et les contrôles de [kernel-hardening-checker](https://github.com/a13xp0p0v/kernel-hardening-checker) v0.6.17.1 (la version figée dans `TOOLCHAINS`). Chaque nom a été vérifié dans les `Kconfig` de v7.3.9, et l'effet du fragment a été simulé hors de l'hôte (`olddefconfig` puis kernel-hardening-checker, avec des compilateurs plus anciens que ceux de l'hôte). Le fragment est **à affiner** avec les vrais `make report` de l'étape 3 : un FAIL inattendu ajoute une ligne, une option non appliquée en retire une.

## Méthode

1. Partir des FAIL de `docs/rapports/gcc-korg-hardened.txt` et `docs/rapports/clang-korg-hardened.txt`.
2. Pour chaque FAIL recommandé par le KSPP (colonne *decision* `kspp` ou `defconfig` du rapport) : **retenu** s'il convient à une VM QEMU x86_64 sans modules qui démarre BusyBox puis Debian (systemd), et s'il s'applique aux deux compilateurs ; sinon **refusé**, avec sa raison dans le tableau ci-dessous.
3. Aucune option déjà posée par les deux `hardening.config` du noyau (`kernel/configs/` et `arch/x86/configs/`), `hardening-gcc.config` ou `clang.config` (un test bats le vérifie pour les fragments du dépôt ; les fragments du noyau ont été comparés à la main).
4. Une option propre à un compilateur ne va pas dans `kspp.config` : elle serait signalée « non appliquée » pour l'autre. Elle est notée ici, à porter dans `hardening-gcc.config` ou `clang.config`.

## Ce que `configs/kspp.config` ajoute

Chaque ligne du fragment est précédée d'un commentaire `# raison : …`. Le tableau suit l'ordre du fragment, puis les options refusées.

### Options retenues

| Option | Valeur | Justification |
|---|---|---|
| `CONFIG_SLAB_MERGE_DEFAULT` | non défini | pas de fusion des caches slab de même taille (équivaut à `slab_nomerge`) |
| `CONFIG_BUG_ON_DATA_CORRUPTION` | `y` | une corruption détectée déclenche un BUG |
| `CONFIG_DEBUG_LIST` | `y` | contrôles complets des listes chaînées, recommandés par le KSPP en plus de `LIST_HARDENED` |
| `CONFIG_DEBUG_SG` | `y` | contrôle des tables scatter-gather |
| `CONFIG_DEBUG_NOTIFIERS` | `y` | contrôle des chaînes de notifiers |
| `CONFIG_DEBUG_VIRTUAL` | `y` | contrôle des conversions d'adresses virtuelles ; coût faible dans une VM |
| `CONFIG_SCHED_STACK_END_CHECK` | `y` | panique si la fin de pile est écrasée lors d'un `schedule()` ; kernel-hardening-checker l'accepte dès que `VMAP_STACK` est actif (pas de FAIL), mais le KSPP la recommande |
| `CONFIG_PANIC_ON_OOPS` | `y` | un Oops arrête le noyau ; avec `panic=-1` et `-no-reboot`, QEMU s'arrête aussitôt et `boot-test` échoue (« marqueur … absent », QEMU ayant rendu le code 0) au lieu de passer sur un noyau abîmé |
| `CONFIG_ZERO_CALL_USED_REGS` | `y` | registres remis à zéro en sortie de fonction ; exige GCC 11 ou Clang 15 au moins (`CC_HAS_ZERO_CALL_USED_REGS`), sinon `make config` la signale non appliquée |
| `CONFIG_SCHED_CORE` | `y` | ordonnancement par cœur SMT, opt-in par `prctl(PR_SCHED_CORE)` |
| `CONFIG_DEFAULT_MMAP_MIN_ADDR` | `65536` | 64 Kio bas interdits à l'espace utilisateur |
| `CONFIG_MITIGATION_SLS` | `y` | straight-line speculation (`-mharden-sls=all`) ; exige un GCC ou un Clang qui accepte l'option (`CC_HAS_SLS`), sinon `make config` la signale non appliquée |
| `CONFIG_X86_INTEL_TSX_MODE_OFF` | `y` | TSX désactivé (contrôle `defconfig` de kernel-hardening-checker) |
| `CONFIG_SECURITY_YAMA` | `y` | restrictions ptrace (`kernel.yama.ptrace_scope`) |
| `CONFIG_SECURITY_LANDLOCK` | `y` | bac à sable Landlock |
| `CONFIG_SECURITY_LOCKDOWN_LSM` | `y` | lockdown : frontière entre root et la mémoire du noyau |
| `CONFIG_SECURITY_LOCKDOWN_LSM_EARLY` | `y` | lockdown actif avant l'analyse des paramètres de boot |
| `CONFIG_LOCK_DOWN_KERNEL_FORCE_CONFIDENTIALITY` | `y` | mode *confidentiality* imposé ; **à réévaluer au jalon 8** (voir plus bas) |
| `CONFIG_SECURITY_SELINUX_BOOTPARAM` | non défini | SELinux non désactivable par `selinux=0` |
| `CONFIG_SECURITY_SELINUX_DEVELOP` | non défini | pas de mode permissif de développement |
| `CONFIG_PROC_MEM_NO_FORCE` | `y` | `/proc/<pid>/mem` ne contourne jamais les protections en écriture |
| `CONFIG_SECURITY_DMESG_RESTRICT` | `y` | `dmesg` réservé à `CAP_SYSLOG` |
| `CONFIG_EXPERT` | `y` | rend visibles les invites de `MODIFY_LDT_SYSCALL` et `X86_VSYSCALL_EMULATION` (« `if EXPERT` ») ; la simulation ne montre aucune autre valeur changée |
| `CONFIG_BINFMT_MISC` | non défini | pas de formats binaires enregistrés depuis l'espace utilisateur |
| `CONFIG_KEXEC` | non défini | pas de remplacement du noyau en cours d'exécution |
| `CONFIG_HIBERNATION` | non défini | pas d'image du noyau sur disque |
| `CONFIG_IA32_EMULATION` | non défini | pas d'ABI 32 bits : BusyBox statique et Debian amd64 sont 64 bits |
| `CONFIG_MODIFY_LDT_SYSCALL` | non défini | pas de `modify_ldt` (Wine, DOSEMU) |
| `CONFIG_X86_MSR` | non défini | pas de `/dev/cpu/*/msr` |
| `CONFIG_LEGACY_TIOCSTI` | non défini | pas d'injection de caractères par `TIOCSTI` |
| `CONFIG_DEVMEM` | non défini | pas de `/dev/mem` |
| `CONFIG_X86_VSYSCALL_EMULATION` | non défini | pas de page vsyscall à adresse fixe |
| `CONFIG_MAGIC_SYSRQ_DEFAULT_ENABLE` | `0xb0` | SysRq limité à sync, remontage en lecture seule et reboot (176 dans la page KSPP ; le symbole est de type `hex`, d'où `0xb0`) |

### Options refusées ou sans objet

| Option (recommandation) | Décision | Justification |
|---|---|---|
| `MODULES` et toute la famille `MODULE_SIG*`, `MODULE_FORCE_LOAD`, `STRICT_MODULE_RWX` | sans objet | `CONFIG_MODULES=n` (`common.config`) : aucun module, donc rien à signer ni à protéger |
| `RANDSTRUCT_FULL=y` | refusée | contrainte du projet : la graine serait secrète, incompatible avec un build reproductible publié (`hardening-gcc.config` pose `RANDSTRUCT_NONE`) |
| `STATIC_USERMODEHELPER=y` | refusée, **à évaluer au jalon 8 / `debian.config`** | le KSPP prévient qu'elle casse les distributions classiques : tous les appels du noyau vers l'espace utilisateur (`core_pattern` en pipe pour systemd-coredump, `/sbin/request-key`…) passeraient par un seul binaire à fournir |
| `HW_RANDOM_TPM=y` | refusée | dépend de `TCG_TPM` ; la VM n'a pas de TPM virtuel |
| `PANIC_TIMEOUT=-1` | non mise, sans effet ici | redémarrage immédiat après panique : la ligne de commande de `qemu_build_cmd` impose déjà `panic=-1`, qui prime sur `CONFIG_PANIC_TIMEOUT`, et QEMU reçoit `-no-reboot` (la VM s'arrête au lieu de boucler). L'option ne changerait donc rien dans la VM ; à reprendre pour un noyau démarré hors de ce projet |
| `CFI_CLANG=y`, `CFI_PERMISSIVE` non défini | déjà couvertes | `hardening.config` et `clang.config` posent `CONFIG_CFI=y` ; kernel-hardening-checker v0.6.17.1 cherche encore l'ancien nom `CFI_CLANG` (symbole transitoire en v7.3.9) : FAIL résiduel attendu avec Clang, sans objet avec GCC |
| `CFI_AUTO_DEFAULT` non défini | propre à Clang, **non mise ici** | dépend de `FINEIBT`, donc absente avec GCC : elle serait signalée non appliquée. Le KSPP préfère kCFI pur à FineIBT : candidate pour `clang.config` (ou `cfi=kcfi` sur la ligne de commande) |
| `RANDOM_KMALLOC_CACHES=y` | déjà couverte | renommée `KMALLOC_PARTITION_CACHES` (posée par `hardening.config`) ; l'ancien nom n'est plus qu'un symbole transitoire, d'où un FAIL résiduel de l'outil |
| `GCC_PLUGIN_LATENT_ENTROPY`, `KSTACK_ERASE` et ses sous-options | déjà couvertes | `hardening-gcc.config` / `clang.config` ; `LATENT_ENTROPY` reste en FAIL avec Clang (plugin GCC seulement) |
| `LEGACY_VSYSCALL_NONE=y`, `INTEL_IOMMU=y`, `INTEL_IOMMU_DEFAULT_ON=y`, `INTEL_IOMMU_SVM=y`, `AMD_IOMMU=y`, `X86_USER_SHADOW_STACK=y`, `X86_KERNEL_IBT=y` | déjà couvertes | posées par `arch/x86/configs/hardening.config`, fusionné par le profil `hardened`. `LEGACY_VSYSCALL_NONE` reste appliquée même sans `X86_VSYSCALL_EMULATION` : le choix *vsyscall table* ne dépend que de `X86_64` (vérifié par simulation, pas d'avertissement) |
| `COMPAT` non défini | conséquence | `def_bool y` qui suit `IA32_EMULATION` ; pas d'invite, donc pas de ligne |
| `KFENCE_SAMPLE_INTERVAL=100`, `HARDENED_USERCOPY_DEFAULT_ON`, `DEBUG_WX`, `MITIGATION_PAGE_TABLE_ISOLATION`, `UBSAN_LOCAL_BOUNDS`, `SECURITY_SELINUX_DEBUG`, `IOMMU_DEFAULT_PASSTHROUGH`, `KSTACK_ERASE_METRICS`, `KSTACK_ERASE_RUNTIME_DISABLE` | déjà conformes | valeur par défaut ou posée par `x86_64_defconfig` ; aucune ligne nécessaire |
| `DEBUG_CREDENTIALS`, `UBSAN_SANITIZE_ALL`, `AMD_IOMMU_V2`, `RANDOM_TRUST_CPU`, `RANDOM_TRUST_BOOTLOADER`, `DEVKMEM`, `ACPI_CUSTOM_METHOD`, `SECURITY_WRITABLE_HOOKS`, `SECURITY_SELINUX_DISABLE`, `HARDENED_USERCOPY_FALLBACK`, `HARDENED_USERCOPY_PAGESPAN`, `GCC_PLUGIN_STRUCTLEAK*`, `REFCOUNT_FULL` | sans objet | symboles retirés du noyau avant v7.3.9 (absents des `Kconfig`) |

Le profil `hardened` fusionne, comme `make hardening.config` sur x86, `kernel/configs/hardening.config` **puis** `arch/x86/configs/hardening.config` : les options x86 recommandées par le KSPP (IOMMU Intel/AMD, IBT, pile fantôme utilisateur, `LEGACY_VSYSCALL_NONE`) sont donc déjà là et ne figurent pas dans `kspp.config`.

### Avertissements attendus de `make config`

Désactiver `DEVMEM` et `IA32_EMULATION` fait disparaître trois options que `kernel/configs/hardening.config` demande ; `configure.sh` les signale comme non appliquées. C'est voulu : l'interface qu'elles restreignent n'existe plus.

| Option signalée | Cause |
|---|---|
| `CONFIG_STRICT_DEVMEM`, `CONFIG_IO_STRICT_DEVMEM` | dépendent de `DEVMEM`, désactivé |
| `CONFIG_COMPAT_VDSO` | dépend de `IA32_EMULATION` (ou `X86_32`), désactivé |

`CONFIG_LEGACY_VSYSCALL_NONE` (de `arch/x86/configs/hardening.config`) n'en fait **pas** partie : malgré `X86_VSYSCALL_EMULATION` non défini, le choix reste visible et l'option est appliquée. S'y ajoutent les avertissements déjà présents au profil `hardened` (par exemple `CONFIG_CFI` avec GCC, `CONFIG_STRICT_MODULE_RWX` sans modules).

### À évaluer au jalon 8 (Debian, systemd)

Ces options passent avec BusyBox ; leur effet sur un espace utilisateur systemd est à vérifier avec l'image Debian, et à relâcher dans `configs/debian.config` si besoin, avec justification :

- `LOCK_DOWN_KERNEL_FORCE_CONFIDENTIALITY` : interdit notamment la lecture de la mémoire du noyau par BPF (`bpf_probe_read_kernel`), `perf` côté noyau, `/proc/kcore` et l'hibernation, et restreint debugfs, tracefs et kprobes. systemd démarre en lockdown, mais les outils de traçage (BPF, ftrace, kprobes) ne fonctionneront pas ;
- `PROC_MEM_NO_FORCE` : un `gdb` lancé **dans** l'invité ne peut plus poser de points d'arrêt par `/proc/<pid>/mem` ; `PROC_MEM_FORCE_PTRACE` est le compromis ;
- `BINFMT_MISC` non défini : `systemd-binfmt.service` et l'automount `proc-sys-fs-binfmt_misc` sont ignorés ;
- `SECURITY_SELINUX_DEVELOP` non défini : sans effet tant qu'aucune politique SELinux n'est chargée (l'image Debian n'en charge pas) ;
- `STATIC_USERMODEHELPER` (refusée ci-dessus).

### Hors `.config`

La page KSPP recommande aussi des paramètres de ligne de commande (`page_alloc.shuffle=1`, `slab_nomerge`, `pti=on`, `hash_pointers=always`, `iommu.strict=1`, `proc_mem.force_override=never`, `mitigations=auto,nosmt`, `vsyscall=none`, `vdso32=0`, `cfi=kcfi`…) et des sysctls (`kernel.kptr_restrict=2`, `kernel.dmesg_restrict=1`…). kernel-hardening-checker ne les contrôle qu'avec `-l` et `-s`, que `make report` n'utilise pas. Plusieurs sont déjà les valeurs par défaut grâce au `.config` ; les autres sont à évaluer avec la ligne de commande de `run-vm.sh` et la configuration de l'image Debian.

### FAIL hors KSPP

Les rapports listent aussi des contrôles venant d'autres référentiels (*decision* `grsec`, `clipos`, `maintainer`, `lockdown`, `a13xp0p0v`…) : `KALLSYMS`, `DEBUG_FS`, `FTRACE`, `KPROBES`, `IO_URING`, `AIO`, `VT`, `MAGIC_SYSRQ`, `COREDUMP`, `ARCH_MMAP_RND_BITS`… Ils sortent du périmètre de ce jalon : plusieurs servent au débogage (jalon 7) ou à systemd (jalon 8). Ils restent visibles dans l'écart final ci-dessous.

## 1. Configuration et avertissements

```bash
make config VARIANT=gcc-korg-kspp
make config VARIANT=clang-korg-kspp
```

Les avertissements attendus sont ceux du tableau ci-dessus. Tout autre avertissement venant de `kspp.config` signale une option à retirer ou à corriger.

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] avertissement : CONFIG_S390_GUEST demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_STRICT_MODULE_RWX demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_UNREACHABLE demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_INTEGER_WRAP demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_ALIGNMENT demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_KSTACK_ERASE demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_STRICT_DEVMEM demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_IO_STRICT_DEVMEM demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_CFI demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_CFI_PERMISSIVE demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_COMPAT_VDSO demandée par un fragment mais absente du .config final
[paipro] config prête : ~/Documents/git/linux-kernel-custom/build/gcc-korg-kspp/.config (11 option(s) non appliquée(s))
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] avertissement : CONFIG_S390_GUEST demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_STRICT_MODULE_RWX demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_DIV_ZERO demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_UNREACHABLE demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_INTEGER_WRAP demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_UBSAN_ALIGNMENT demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_STRICT_DEVMEM demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_IO_STRICT_DEVMEM demandée par un fragment mais absente du .config final
[paipro] avertissement : CONFIG_COMPAT_VDSO demandée par un fragment mais absente du .config final
[paipro] config prête : ~/Documents/git/linux-kernel-custom/build/clang-korg-kspp/.config (9 option(s) non appliquée(s))
```

## 2. Démarrer les deux variantes

```bash
make boot-test VARIANT=gcc-korg-kspp
make boot-test VARIANT=clang-korg-kspp
```

Sortie attendue : `PAIPRO-BOOT-OK 7.3.9-paipro-gcc` puis `PAIPRO-BOOT-OK 7.3.9-paipro-clang`.

Sortie relevée sur l'hôte (extrait) :

```text
PAIPRO-BOOT-OK 7.3.9-paipro-gcc
[paipro] boot OK (accel=kvm)
```

Sortie relevée sur l'hôte (extrait) :

```text
PAIPRO-BOOT-OK 7.3.9-paipro-clang
[paipro] boot OK (accel=kvm)
```

## 3. Rapports et écart final

```bash
make report VARIANT=gcc-korg-kspp
make report VARIANT=clang-korg-kspp
diff docs/rapports/gcc-korg-hardened.txt docs/rapports/gcc-korg-kspp.txt
diff docs/rapports/clang-korg-hardened.txt docs/rapports/clang-korg-kspp.txt
```

Sortie relevée sur l'hôte (extrait) :

```text
gcc-korg-kspp   : OK=213 FAIL=37
clang-korg-kspp : OK=216 FAIL=34
gcc-host-kspp   : OK=217 FAIL=33
```

!!! note "Marqueur coupé par un message du noyau"
    Au premier essai, `boot-test` échouait par intermittence avec ce profil : un message du noyau s'insérait au milieu de la ligne `PAIPRO-BOOT-OK` sur la console série. `/init` réduit désormais le niveau de la console avant d'écrire le marqueur. Après correction : 20 démarrages réussis sur 20 pour chacune des trois variantes `kspp`.

| Rapport | OK | FAIL |
|---|---|---|
| `gcc-korg-hardened` | 181 | 69 |
| `gcc-korg-kspp` | 213 | 37 |
| `clang-korg-hardened` | 184 | 66 |
| `clang-korg-kspp` | 216 | 34 |

FAIL de *decision* `kspp` qui doivent rester, d'après la simulation (chacun est justifié dans le tableau des refus) :

- avec les deux compilateurs : `RANDOM_KMALLOC_CACHES` (ancien nom), `STATIC_USERMODEHELPER`, `RANDSTRUCT_FULL`, `HW_RANDOM_TPM` ;
- avec GCC : `CFI_CLANG`, `CFI_PERMISSIVE`, `CFI_AUTO_DEFAULT` (contrôles propres à Clang) ;
- avec Clang : `CFI_CLANG` (ancien nom), `CFI_AUTO_DEFAULT`, `GCC_PLUGIN_LATENT_ENTROPY` (plugin GCC).

Sortie relevée sur l'hôte (extrait) :

```text
gcc-korg-kspp : CFI_AUTO_DEFAULT, CFI_CLANG, CFI_PERMISSIVE, GCC_PLUGIN_LATENT_ENTROPY, HW_RANDOM_TPM, KSTACK_ERASE, KSTACK_ERASE_METRICS, KSTACK_ERASE_RUNTIME_DISABLE, RANDOM_KMALLOC_CACHES, RANDSTRUCT_FULL, STATIC_USERMODEHELPER
clang-korg-kspp : CFI_AUTO_DEFAULT, CFI_CLANG, CFI_PERMISSIVE, GCC_PLUGIN_LATENT_ENTROPY, HW_RANDOM_TPM, RANDOM_KMALLOC_CACHES, RANDSTRUCT_FULL, STATIC_USERMODEHELPER
gcc-host-kspp : CFI_AUTO_DEFAULT, CFI_CLANG, CFI_PERMISSIVE, HW_RANDOM_TPM, RANDOM_KMALLOC_CACHES, RANDSTRUCT_FULL, STATIC_USERMODEHELPER
```

Écarts avec la liste simulée, sans modification de `configs/kspp.config` :

- `gcc-korg-kspp` ajoute `GCC_PLUGIN_LATENT_ENTROPY`, `KSTACK_ERASE` et ses sous-options : le GCC kernel.org est livré sans plugins.
- `clang-korg-kspp` ajoute `CFI_PERMISSIVE` : l'outil le déclare en échec parce qu'il ne trouve pas l'ancien nom `CFI_CLANG`.
