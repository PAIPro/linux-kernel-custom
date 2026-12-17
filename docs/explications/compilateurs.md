# Compilateurs pour le noyau Linux : état de l'art et étude de sécurité

*Rédigée le 16 décembre 2026.*

## 1. Périmètre

Deux compilateurs C construisent un noyau Linux actuel : **GCC** et **Clang/LLVM**. S'y ajoute **rustc** pour les parties Rust, qui restent optionnelles. Le support d'ICC (Intel) a été retiré du noyau, et tcc n'a qu'un intérêt historique ou de bootstrap.

Versions publiées sur kernel.org au 16/12/2026 :

| Branche | Version |
|---|---|
| mainline | 7.4-rc7 |
| stable | 7.3.9 |
| longterm | 6.18.68, 6.12.122, 6.6.165, 6.1.195 |
| EOL | 5.15.227, 5.10.276 |

## 2. État de l'art

| | GCC | Clang/LLVM | Rust (rustc) |
|---|---|---|---|
| Statut | Chaîne historique, référence | Alternative complète (`make LLVM=1`) | Optionnel |
| Version minimale (doc 7.1) | 8.1 | 15.0.0 | 1.85.0 (bindgen 0.71.1) |
| Architectures | Toutes | x86, arm64, riscv « Supported » ; mips, powerpc, s390, loongarch… « Maintained » | Sous-ensemble |
| Utilisateurs notables | La plupart des distributions | Android, ChromeOS, OpenMandriva, Chimera ; flottes Google et Meta | — |

- **Clang** : `LLVM=1` remplace d'un coup le compilateur et les binutils (`ld.lld`, `llvm-ar`, `llvm-nm`…). kernel.org distribue des LLVM précompilés, optimisés par profil pour construire le noyau.
- **Rust** : depuis 2026, la version minimale suit celle de Debian Stable. gccrs (frontal Rust de GCC) n'est pas encore utilisable pour le noyau : un noyau avec Rust impose donc rustc, et par conséquent LLVM.

## 3. Sécurité : protections apportées par le compilateur

| Protection | GCC | Clang |
|---|---|---|
| kCFI (intégrité du flot, arêtes avant) | Non : série de patchs en revue, visée GCC 17 | Oui (x86_64, arm64) |
| Shadow call stack arm64 | 12.1+ | Oui |
| LTO du noyau | Non (côté noyau) | Oui (full / thin) |
| Init auto des variables de pile | Natif 12+ (plugin structleak avant) | Oui |
| Effacement de pile (`KSTACK_ERASE`) | Plugin uniquement | Oui (callback de profondeur de pile, Clang 21+) |
| `counted_by` sur pointeurs | 16+ | 21+ |
| Spectre v1 (speculative load hardening) | Non | Oui |
| Entropie latente | Plugin | Aucun équivalent prévu |
| Emplacement du canari, zéro des registres | Parité | Parité |

**Constats**

- Clang est en avance sur le durcissement : kCFI et LTO noyau n'existent que chez lui.
- Les plugins GCC sont fragiles. En 2025, randstruct a provoqué des erreurs internes avec GCC 14, et leur maintien a été remis en cause. Alpine, Qubes et Talos activent pourtant stackleak et latent_entropy.
- Rust a atteint la parité avec le C pour kCFI et le shadow call stack arm64, mais pas pour le zéro des registres, randstruct ou `counted_by`.

## 4. Sécurité : risques venant du compilateur lui-même

### 4.1 Optimisations sur comportement indéfini

En supprimant un test NULL jugé inutile, un compilateur a transformé un bug bénin en élévation de privilèges (CVE-2009-1897, pilote tun/tap). Le noyau impose donc des drapeaux à **ne jamais retirer** dans une configuration custom :

- `-fno-delete-null-pointer-checks`
- `-fno-strict-aliasing`
- `-fno-strict-overflow`

### 4.2 Chaîne d'approvisionnement (« Trusting Trust », Thompson)

Un binaire de compilateur piégé reste invisible dans les sources. Trois défenses complémentaires :

| Technique | Principe | Coût pour ce projet |
|---|---|---|
| Builds reproductibles | Mêmes sources et mêmes outils donnent le même binaire. Il faut fixer `KBUILD_BUILD_TIMESTAMP`, `KBUILD_BUILD_USER`, `KBUILD_BUILD_HOST` et `-fdebug-prefix-map` | Faible |
| Diverse double-compiling (Wheeler) | Reconstruire un compilateur avec un second, indépendant, puis comparer | Moyen (GCC et Clang disponibles) |
| Builds bootstrappables | Partir d'une graine binaire minimale (357 octets chez Guix) | Élevé, hors périmètre |

### 4.3 Provenance des binaires

Il faut trancher explicitement en qui on place sa confiance :

1. compilateur de la distribution (paquet signé) ;
2. LLVM précompilé de kernel.org ;
3. compilateur reconstruit soi-même.

Les sources du noyau elles-mêmes doivent être vérifiées par signature PGP (`.tar.sign`).

### 4.4 Randstruct contre reproductibilité

Une graine secrète casse la reproductibilité, une graine publique annule la protection. Il faut choisir.

## 5. Recommandation

1. **GCC d'abord** : chaîne de référence, la plus documentée, adaptée à l'objectif « comprendre ».
2. **Clang ensuite** (`LLVM=1`) : comparaison, kCFI et LTO.
3. **Rust** : hors périmètre au départ.
4. Builds reproductibles dès le début. Les deux compilateurs rendent possible une comparaison croisée.

## Sources

- [kernel.org](https://www.kernel.org)
- [Minimal requirements to compile the Kernel (7.1)](https://docs.kernel.org/7.1/process/changes.html)
- [Building Linux with Clang/LLVM (7.3)](https://kernel.org/doc/html/v7.3/kbuild/llvm.html)
- [Reproducible builds (doc noyau)](https://kernel.org/doc/html/v5.10/kbuild/reproducible-builds.html)
- [Rust for Linux – version policy](https://rust-for-linux.com/rust-version-policy)
- [LWN – Compiling the kernel with gccrs](https://lwn.net/Articles/1095553/)
- [LWN – Adding kernel CFI checking to GCC](https://lwn.net/Articles/1098670/)
- [KSPP issue #369 – KCFI support in GCC](https://github.com/KSPP/linux/issues/369)
- [LPC 2025 – Security features status update (Kees Cook)](https://lpc.events/event/19/contributions/2242/attachments/1821/3905/LPC25%20-%20Security%20features%20status%20update.pdf)
- [KSPP Recommended Settings](https://kspp.github.io/Recommended_Settings.html)
- [LKML – Disable GCC plugins for compile test builds (2025)](https://lkml.iu.edu/hypermail/linux/kernel/2504.1/01859.html)
- [LKML – Linus Torvalds sur -fno-delete-null-pointer-checks](https://www.lkml.org/lkml/2018/4/4/601)
- [Red Hat – Security flaws caused by compiler optimizations](https://www.redhat.com/en/blog/security-flaws-caused-compiler-optimizations)
- [LWN – Bootstrappable builds](https://lwn.net/SubscriberLink/841797/a3778b257ba47cd4/)
- [arXiv 2607.24888 – Trusting-Trust attack via binary manipulation](https://arxiv.org/pdf/2607.24888)
