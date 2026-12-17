# Conception — linux-kernel-custom

*16 décembre 2026 — issu du grill-me et du brainstorming.*

## 1. Intention

Apprendre en faisant : compiler soi-même un noyau Linux à partir des sources de kernel.org, le démarrer dans une VM x86_64 et **documenter chaque étape** pour comprendre ce qui se passe et pourquoi. Le repo est public (`paipro/linux-kernel-custom`, GPL-2.0-only) et sert de journal comme de référence.

L'étude préalable (`docs/etude/compilateurs.md`) a fixé le cadre de sécurité : intégrité des sources, provenance des compilateurs, reproductibilité, protections apportées par le compilateur.

## 2. Objectifs, non-objectifs, anti-objectifs

**Objectifs**
- Un noyau 7.3.y compilé localement qui démarre dans QEMU, d'abord avec GCC puis avec Clang.
- Sources et outils vérifiés cryptographiquement avant usage.
- Builds reproductibles et vérifiables (`make verify-repro`).
- Durcissement mesuré, avec l'écart à KSPP chiffré à chaque étape.
- Documentation Diátaxis : un journal de bord (tutoriels) et une référence (scripts, options, drapeaux).

**Non-objectifs**
- Rust (exclu : aucun gain de sécurité pour cette VM).
- Matériel réel, modules chargeables, distribution du noyau.
- Compilation du noyau en CI.
- Construction d'une distribution (Debian est une image toute faite).

**Anti-objectifs** (échec même si « ça marche »)
- Un script magique qui compile sans qu'on comprenne pourquoi : chaque étape doit être lisible et documentée.
- Un build lancé sur des sources dont la signature n'a pas été vérifiée.
- Retirer les drapeaux de sûreté du noyau (`-fno-delete-null-pointer-checks`, `-fno-strict-aliasing`, `-fno-strict-overflow`).

## 3. Contraintes et environnement constaté

| Élément | Valeur |
|---|---|
| Hôte | Manjaro Linux, x86_64, AMD-V, machine physique |
| GCC hôte | 16.2.1 |
| Clang / LLD hôte | 23.1.5 |
| Make | 4.4.1 |
| QEMU | 11.1.3 |
| GnuPG | 2.4.9 |
| Rust | absent (non requis) |
| KVM | module `kvm_amd` non chargé ; `vboxdrv` (VirtualBox) chargé |

- Compilation **directement sur l'hôte**, sans conteneur.
- **Exécution** : Claude ne peut pas lancer de commandes sur l'hôte (il ne fait qu'écrire des fichiers dans le dossier du repo). L'utilisateur exécute les commandes et rapporte les sorties ; chaque étape du plan doit donc indiquer la commande à lancer et le résultat attendu.
- **Publication** : création du repo GitHub, push et tags publics sont faits par l'utilisateur (`init_github.sh`, `git push --tags`).
- L'hôte est en rolling release : les compilateurs Manjaro changent avec `pacman -Syu`.
- Repo : `~/Documents/git/linux-kernel-custom`. Sources : `~/Documents/git/linux-stable/`.

## 4. Approches envisagées

| Approche | Principe | Compromis |
|---|---|---|
| **A. Jalons de bout en bout** ✅ | Le jalon 1 traverse toute la chaîne en minimal ; chaque jalon ajoute une couche | Premier démarrage immédiat, l'effet de chaque couche est observable. Il faut un peu de refactoring entre jalons. |
| B. Couches horizontales | On termine sources, puis toolchains, puis config, puis VM | Code cohérent par sujet, mais premier démarrage tardif et apprentissage théorique. |
| C. Matrice paramétrée d'emblée | Un script piloté par compilateur × toolchain × profil | Élégant pour comparer, mais lourde conception initiale qui cache ce qu'on veut comprendre. |

**Choix : A**, en adoptant dès le jalon 1 l'arborescence par variante de C (`build/<variante>/`) pour éviter une réorganisation plus tard.

## 5. Décisions prises

### 5.1 Sources
- Branche **stable 7.3.y**. *(Choix Claude)* La version exacte est **figée** dans un fichier `KERNEL_VERSION` du repo et ne change que par une étape explicite et documentée, pour que les rapports de durcissement et de reproductibilité restent comparables entre jalons.
- **Clone complet** de stable.git dans `~/Documents/git/linux-stable/`, chemin réglable par `KSRC=`.
- **`git verify-tag v7.3.x` obligatoire avant chaque build** : clés de Greg Kroah-Hartman et Linus Torvalds obtenues via WKD, dans un trousseau GnuPG dédié au repo. Le build s'arrête si la signature est invalide.
- *(Choix Claude)* **Toutes les clés de confiance** ont leur empreinte figée dans `keys/fingerprints.txt` : noyau, toolchains kernel.org (leurs signataires respectifs), BusyBox et Debian (clé de signature des images). Chaque empreinte est récupérée via WKD ou le site officiel, puis recoupée avec une seconde source (dépôt `pgpkeys` de kernel.org, page Debian). Les outils non signés (`kernel-hardening-checker`) sont figés sur un commit précis.
- Les builds sont hors arbre (`make O=build/<variante>`), donc le clone n'est jamais modifié.

### 5.2 Compilateurs
- **Référence** : toolchains précompilées de kernel.org, LLVM et GCC « crosstool », à des versions figées notées dans le repo, avec archives vérifiées.
- **Comparaison croisée** : GCC et Clang de Manjaro.
- Variantes de build (dossiers `build/<variante>/`), à nommer par le builder sur le schéma `<compilateur>-<origine>-<profil>`, par exemple `gcc-korg-hardened`, `clang-host-debug`.

### 5.3 Configuration
- Base : `x86_64_defconfig` + `kvm_guest.config` (fragment fourni par le noyau).
- `CONFIG_MODULES=n` : tout est intégré.
- Nos propres fragments dans le repo (`configs/*.config`), fusionnés avec `scripts/kconfig/merge_config.sh`. Seuls les fragments sont versionnés, pas le `.config` complet.
- `LOCALVERSION=-paipro-<compilateur>`.

### 5.4 Durcissement
- Étape 1 : fragment `hardening.config` du noyau.
- Étape 2 : recommandations KSPP, contrôlées par `kernel-hardening-checker`, dont le rapport est produit à chaque étape et archivé dans la doc.
- **GCC** : plugins **stackleak** (`KSTACK_ERASE`) et **latent_entropy**. **Pas de randstruct**, incompatible avec la reproductibilité.
  - **latent_entropy en graine fixe** (mode déterministe du plugin, à vérifier dans le source 7.3) pour rester reproductible. Ses constantes de compilation deviennent publiques ; ce compromis est assumé et documenté.
  - **Si le GCC de kernel.org ne charge pas les plugins** (`gcc -print-file-name=plugin` renvoie seulement `plugin`), la référence GCC kernel.org reste **sans plugins**. `KSTACK_ERASE` est alors assuré par le build Clang, et les plugins ne sont utilisés que dans le build GCC de Manjaro, pour la comparaison.
- **Clang** : **kCFI**, **LTO thin**, `KSTACK_ERASE` natif.

### 5.5 Reproductibilité
- `KBUILD_BUILD_TIMESTAMP` tiré de la date du commit du tag, `KBUILD_BUILD_USER` et `KBUILD_BUILD_HOST` fixes, et `-ffile-prefix-map` via `KCFLAGS`.
- `make verify-repro` : deux builds dans des dossiers distincts, puis comparaison des SHA-256 de `bzImage` et `vmlinux`. *(Choix Claude)* La réussite est exigée pour les variantes de référence (toolchains kernel.org, profil durci, GCC et Clang). La variante debug en est dispensée.
- *(Choix Claude)* La comparaison croisée kernel.org / Manjaro (jalon 5) ne vise **pas** l'identité binaire, impossible entre deux compilateurs différents. Elle montre : même `.config` résultant, démarrage des deux noyaux, et un rapport de différences (tailles des sections, `diffoscope` résumé) commenté dans la doc.

### 5.6 Variante debug
- Profil séparé et non durci : `DEBUG_INFO_DWARF5`, `GDB_SCRIPTS`, KASLR désactivé.
- Lancement QEMU avec `-s -S` et une cible `make gdb`.

### 5.7 VM
- QEMU x86_64 ; `-accel kvm` si `/dev/kvm` existe, sinon repli automatique sur TCG avec un message.
- **KVM au démarrage** (configuration de l'hôte, faite par l'utilisateur, documentée) : `kvm_amd` dans `modules-load.d`, avec `kvm.enable_virt_at_load=0` pour cohabiter avec VirtualBox. Le paramètre est à vérifier sur la version du noyau hôte avant d'être documenté.
- **Étape 1** : initramfs **BusyBox statique**, compilé depuis l'archive officielle dont la signature et la somme sont vérifiées, avec `/init` écrit dans le repo.
- **Étape 2** : image Debian **`nocloud`** qcow2 (cloud.debian.org), SHA512SUMS vérifiés par signature, démarrée avec `-kernel` et notre noyau. Les pilotes virtio nécessaires sont intégrés au noyau.
- *(Choix Claude)* La variante qui doit démarrer Debian est la **variante de référence durcie**. Les incompatibilités rencontrées (systemd, lockdown…) sont documentées et corrigées dans un fragment `debian.config` dédié, chaque option relâchée étant justifiée.

### 5.8 Code
- Scripts **Bash** dans `scripts/`, documentés par des commentaires `##` (format Shellman, lu par mkdocstrings-shell).
- **Makefile mince** : chaque cible appelle un script. Cibles commentées `## description`, et `make help` les liste.
- Les scripts échouent bruyamment (`set -euo pipefail`) et affichent chaque commande importante, pour qu'on voie ce qui se passe.

### 5.9 Documentation
- MkDocs Material + mkdocstrings, avec le handler **shell**. Les handlers Python et C actuels sont à retirer de `mkdocs.yml`.
- Structure Diátaxis : `tutoriels/` (journal, un par jalon), `guides/`, `reference/` (scripts, fragments, drapeaux), `explications/` (dont l'étude des compilateurs).
- GitHub Actions : `mkdocs build --strict` sur chaque PR et push, puis déploiement GitHub Pages depuis `main`. La source Pages « GitHub Actions » est à régler une fois par l'utilisateur.

## 6. Jalons (approche A)

| # | Jalon | Résultat observable |
|---|---|---|
| 0 | Socle | Repo publié, Makefile + `make help`, doc qui se construit, CI Pages |
| 1 | Premier démarrage | Clone + verify-tag → GCC hôte → defconfig + kvm_guest → BusyBox → shell BusyBox dans QEMU |
| 2 | Durcissement | `hardening.config` + plugins GCC, rapport kernel-hardening-checker avant/après |
| 3 | Toolchains de référence | Builds avec GCC et LLVM kernel.org vérifiés ; versions notées |
| 4 | Clang | Variante Clang (kCFI, LTO thin, KSTACK_ERASE) qui démarre ; comparaison avec GCC |
| 5 | Reproductibilité | `make verify-repro` vert ; comparaison croisée kernel.org / Manjaro documentée |
| 6 | KSPP | Fragment KSPP, écart mesuré et justifié option par option |
| 7 | Debug | Variante debug, session GDB documentée sur le démarrage |
| 8 | Debian | Image nocloud vérifiée démarrée avec notre noyau |

Chaque jalon se termine par sa page de journal dans la doc et un tag git du repo.

## 7. Laissé au builder

- Le nom exact des scripts, des cibles Make et des fragments.
- Les versions précises des toolchains kernel.org et de BusyBox, à choisir parmi les dernières stables et à noter.
- L'organisation interne des pages de référence.
- Le contenu exact du `/init` BusyBox et les options QEMU secondaires (mémoire, nombre de CPU, console série).
