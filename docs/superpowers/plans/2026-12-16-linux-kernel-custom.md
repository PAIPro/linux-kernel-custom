# linux-kernel-custom — Plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal :** compiler soi-même un noyau Linux stable 7.3.y vérifié, avec GCC puis Clang, le démarrer dans QEMU (BusyBox puis Debian) et documenter chaque étape.

**Architecture :** jalons de bout en bout. Le jalon 1 traverse toute la chaîne en minimal (sources signées → config → build → BusyBox → boot QEMU) ; chaque jalon suivant ajoute une couche. Un Makefile mince appelle des scripts Bash ; chaque build vit dans `build/<variante>/` (build hors arbre, `O=`). Une variante s'écrit `<compilateur>-<origine>-<profil>`.

**Tech Stack :** Bash, GNU Make 4.4, Kbuild, GCC 16 / Clang 23 (Manjaro) + toolchains kernel.org, QEMU 11, BusyBox, GnuPG, bats-core (tests), MkDocs Material + mkdocstrings-shell, GitHub Actions.

**Spec :** `docs/superpowers/specs/2026-12-16-linux-kernel-custom-design.md`

## Global Constraints

- Hôte : Manjaro x86_64, AMD-V ; compilation directement sur l'hôte, sans conteneur.
- Claude écrit les fichiers ; **l'utilisateur exécute toutes les commandes** et rapporte les sorties. Chaque étape « Run » donne la commande et la sortie attendue.
- Publication (push, tags, création du repo GitHub) : **faite par l'utilisateur**.
- Fichiers refusés par l'outil d'écriture de Claude (ex. `mkdocs.yml`) : déposés sous `<nom>.dist`, l'utilisateur fait `mv <nom>.dist <nom>`.
- Branche **stable 7.3.y**, tag figé dans `KERNEL_VERSION` (valeur initiale `v7.3.9`).
- Sources : clone **complet** de stable.git dans `~/Documents/git/linux-stable/`, chemin surchargeable par `KSRC=`.
- `git verify-tag` **obligatoire avant chaque build** ; échec ⇒ arrêt.
- Empreintes de toutes les clés de confiance figées dans `keys/fingerprints.txt`, chacune recoupée par une seconde source.
- Base de config : `x86_64_defconfig` + `kvm_guest.config` ; `CONFIG_MODULES=n`.
- `LOCALVERSION=-paipro-<compilateur>`.
- GCC : plugins stackleak + latent_entropy (graine fixe), **pas de randstruct**. Si le GCC kernel.org ne charge pas les plugins, la référence GCC kernel.org reste sans plugins.
- Clang : kCFI + LTO thin + `KSTACK_ERASE`.
- Rust exclu.
- Ne jamais retirer `-fno-delete-null-pointer-checks`, `-fno-strict-aliasing`, `-fno-strict-overflow`.
- Reproductibilité : `KBUILD_BUILD_TIMESTAMP` = date du commit du tag, `KBUILD_BUILD_USER=paipro`, `KBUILD_BUILD_HOST=linux-kernel-custom`, `-ffile-prefix-map`. `verify-repro` exigé pour les variantes `*-korg-hardened` et `gcc-host-hardened` (bzImage + vmlinux).
- Scripts : `set -euo pipefail`, chaque commande importante affichée, doc par commentaires `##` (format Shellman).
- Doc Diátaxis : `tutoriels/`, `guides/`, `reference/`, `explications/`. CI : `mkdocs build --strict` puis GitHub Pages. Pas de compilation du noyau en CI.
- Licence GPL-2.0-only.

## Review Focus

1. **Variante mal saisie** (`VARIANT=gcc-hots-base`) → erreur qui liste les valeurs valides, aucun build lancé. *(test : Task 1)*
2. **Tag absent, non signé ou signé par une clé hors liste** → `verify-sources` échoue avec un message clair, et `make build` ne compile rien. *(test : Task 2)*
3. **`/dev/kvm` présent mais non accessible** (utilisateur hors du groupe `kvm`) → repli TCG avec un message expliquant comment corriger, pas d'échec QEMU obscur. *(test : Task 5)*
4. **`.config` obsolète** d'un profil précédent dans `build/<variante>/` → la config est toujours régénérée depuis les fragments, jamais réutilisée telle quelle. *(test : Task 3)*
5. **Archive téléchargée sans signature valide** (BusyBox, toolchain, image Debian) → refus, archive supprimée, rien n'est extrait. *(test : Task 4, réutilisé Tasks 7 et 12)*

---

## Structure des fichiers

```
Makefile                      point d'entrée mince, `make help`
KERNEL_VERSION                tag figé (v7.3.9)
BUSYBOX_VERSION               version BusyBox figée
TOOLCHAINS                    versions figées des toolchains kernel.org
LICENSE                       GPL-2.0-only
keys/fingerprints.txt         empreintes de confiance (une par ligne, commentaire = rôle + 2e source)
configs/common.config         MODULES=n, initramfs, console série
configs/hardening-gcc.config  plugins stackleak + latent_entropy
configs/clang.config          CFI, LTO_CLANG_THIN, KSTACK_ERASE
configs/kspp.config           écart KSPP restant
configs/debug.config          DWARF5, GDB_SCRIPTS
configs/debian.config         options relâchées pour Debian, justifiées
initramfs/init                /init BusyBox
scripts/lib/common.sh         log, die, run, variant_parse, qemu_accel, repro_env, fragments_for_profile, verify_detached
scripts/fetch-sources.sh      clone / fetch de stable.git
scripts/verify-sources.sh     trousseau dédié + git verify-tag
scripts/configure.sh          defconfig + fragments
scripts/build.sh              compilation d'une variante
scripts/busybox.sh            BusyBox statique vérifiée
scripts/initramfs.sh          cpio de l'initramfs
scripts/run-vm.sh             lance QEMU (interactif, gdb, debian)
scripts/boot-test.sh          boot non interactif + recherche du marqueur
scripts/hardening-report.sh   kernel-hardening-checker figé
scripts/fetch-toolchains.sh   toolchains kernel.org vérifiées
scripts/verify-repro.sh       double build + comparaison SHA-256
scripts/compare-toolchains.sh rapport kernel.org vs Manjaro
scripts/debian-image.sh       image nocloud vérifiée
tests/*.bats                  tests bats
.github/workflows/docs.yml    build strict + Pages
docs/…                        Diátaxis
```

Profils (cumulatifs) renvoyés par `fragments_for_profile` :

| Profil | Fragments (dans l'ordre) |
|---|---|
| `base` | `kvm_guest.config`, `configs/common.config` |
| `hardened` | base + `hardening.config` (noyau) + `configs/hardening-gcc.config` (gcc, si plugins dispo) ou `configs/clang.config` (clang) |
| `kspp` | hardened + `configs/kspp.config` |
| `debug` | base + `configs/debug.config` |
| `debian` | kspp + `configs/debian.config` |

---

### Task 1 : Socle (jalon 0)

**Files :**
- Create : `Makefile`, `LICENSE`, `scripts/lib/common.sh`, `tests/common.bats`, `.github/workflows/docs.yml(.dist)`, `docs/tutoriels/index.md`, `docs/guides/index.md`, `docs/explications/index.md`, `docs/reference/scripts.md`
- Modify : `mkdocs.yml(.dist)` (handler shell, nav Diátaxis), `docs/requirements.txt` (remplacer python/c par `mkdocstrings-shell>=1.0.5`), `.gitignore` (+ `/toolchains/`, `/downloads/`), `README.md`
- Move : `docs/etude/compilateurs.md` → `docs/explications/compilateurs.md`

**Interfaces :**
- Produces (dans `scripts/lib/common.sh`, sourcé par tous les scripts) :
  - `log <msg…>` → stderr, préfixe `[paipro]`
  - `die <msg…>` → log puis `exit 1`
  - `run <cmd…>` → affiche `+ cmd` puis l'exécute
  - `variant_parse <variante>` → exporte `VARIANT_CC` ∈ {gcc, clang}, `VARIANT_ORIGIN` ∈ {host, korg}, `VARIANT_PROFILE` ∈ {base, hardened, kspp, debug, debian} ; sinon `die` avec la liste des valeurs valides
  - Variables : `REPO_ROOT`, `KSRC` (défaut `$HOME/Documents/git/linux-stable`), `BUILD_ROOT=$REPO_ROOT/build`, `KERNEL_TAG=$(cat KERNEL_VERSION)`
- Makefile : `VARIANT ?= gcc-host-base` ; cibles `help`, `test`, `docs` ; chaque cible commentée `## …`.

- [ ] **Step 1 : Écrire les tests qui échouent** dans `tests/common.bats`
  - `variant_parse gcc-host-base` → `VARIANT_CC=gcc`, `VARIANT_ORIGIN=host`, `VARIANT_PROFILE=base`
  - `variant_parse clang-korg-hardened` → `clang` / `korg` / `hardened`
  - `variant_parse gcc-hots-base` → statut ≠ 0 et la sortie contient `host` et `korg` *(Review Focus 1)*
  - `variant_parse gcc-host` → statut ≠ 0
  - `make help` → sortie contient `help`, `test`, `docs`

- [ ] **Step 2 : Lancer, vérifier l'échec** — Run : `sudo pacman -S --needed bats && bats tests/common.bats` — Expected : échecs (`common.sh` absent).

- [ ] **Step 3 : Implémenter** `scripts/lib/common.sh` et le `Makefile`. `make help` = `grep -E '^[a-z-]+:.*## '` mis en forme. `make test` = `bats tests/`. `make docs` = `mkdocs build --strict`.

- [ ] **Step 4 : Lancer, vérifier le succès** — Run : `bats tests/common.bats` — Expected : tous `ok`.

- [ ] **Step 5 : Doc + CI** — `mkdocs.yml` : handler `shell` par défaut, nav Diátaxis. `docs/reference/scripts.md` contient `::: scripts/lib/common.sh`. Workflow : sur `push` et `pull_request`, `pip install -r docs/requirements.txt && mkdocs build --strict` ; sur `push` vers `main`, déploiement via `actions/upload-pages-artifact` + `actions/deploy-pages`.
  Run : `mv mkdocs.yml.dist mkdocs.yml; mv .github/workflows/docs.yml.dist .github/workflows/docs.yml; pip install -r docs/requirements.txt && make docs` — Expected : `Documentation built`, aucun WARNING.

- [ ] **Step 6 : Commit + publication (utilisateur)**
```bash
git add -A && git commit -m "jalon 0 : socle, Makefile, lib commune, doc Diátaxis, CI Pages"
git push && git tag jalon-0 && git push --tags
```
  Puis, une fois : Settings → Pages → Source = « GitHub Actions ».

---

### Task 2 : Sources signées

**Files :**
- Create : `KERNEL_VERSION` (`v7.3.9`), `keys/fingerprints.txt`, `scripts/fetch-sources.sh`, `scripts/verify-sources.sh`, `tests/verify-sources.bats`, `docs/reference/cles.md`
- Modify : `Makefile` (cibles `fetch`, `verify`)

**Interfaces :**
- Consumes : `common.sh` (Task 1)
- Produces :
  - `GNUPGHOME=$REPO_ROOT/.gnupg` (dans `.gitignore`), trousseau dédié
  - `verify-sources.sh [tag]` → code 0 si le tag est signé par une empreinte de `keys/fingerprints.txt` étiquetée `kernel` ; sinon code 1
  - Format de `keys/fingerprints.txt` : `<EMPREINTE40> <rôle> # <nom> — source 2 : <url>` ; rôles : `kernel`, `toolchain`, `busybox`, `debian`
  - `make build` (Task 3) dépend de `verify`

- [ ] **Step 1 : Tests qui échouent** (`tests/verify-sources.bats`, sur un dépôt git jetable créé dans `$BATS_TMPDIR` avec un trousseau jetable) :
  - tag annoté non signé → statut ≠ 0, sortie contient `non signé` *(Review Focus 2)*
  - tag signé par une clé jetable absente de `fingerprints.txt` → statut ≠ 0, sortie contient `empreinte non autorisée`
  - tag signé par une clé jetable dont l'empreinte est dans un `fingerprints.txt` de test (`FINGERPRINTS=` surchargeable) → statut 0
  - tag inexistant → statut ≠ 0, sortie contient le nom du tag

- [ ] **Step 2 : Lancer, vérifier l'échec** — `bats tests/verify-sources.bats` → échecs.

- [ ] **Step 3 : Implémenter.** `fetch-sources.sh` : `git clone https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git "$KSRC"` s'il est absent, sinon `git -C "$KSRC" fetch --tags`. Si `KSRC` existe mais n'est pas un dépôt git → `die`. `verify-sources.sh` : import via WKD (`gpg --locate-keys torvalds@kernel.org gregkh@kernel.org`), puis `git verify-tag --raw` ; l'empreinte `VALIDSIG` doit figurer dans les lignes `kernel` de `FINGERPRINTS`.

- [ ] **Step 4 : Lancer, vérifier le succès** — `bats tests/verify-sources.bats` → tous `ok`.

- [ ] **Step 5 : Empreintes réelles.** Claude remplit les lignes `kernel` (Greg Kroah-Hartman, Linus Torvalds) et indique pour chacune sa seconde source (dépôt `pgpkeys` de kernel.org). L'utilisateur recoupe.
  Run : `make fetch && make verify` — Expected : clone (long, plusieurs Go), puis `[paipro] v7.3.9 : signature valide (…empreinte…)`.

- [ ] **Step 6 : Commit** — `git add -A && git commit -m "sources : clone stable.git et vérification de signature"`

---

### Task 3 : Configuration et build d'une variante

**Files :**
- Create : `configs/common.config`, `scripts/configure.sh`, `scripts/build.sh`, `tests/configure.bats`, `docs/reference/fragments.md`
- Modify : `scripts/lib/common.sh` (+ `fragments_for_profile`, `repro_env`), `Makefile` (`config`, `build`, `menuconfig`)

**Interfaces :**
- Consumes : `variant_parse`, `KSRC`, `KERNEL_TAG`, `verify-sources.sh`
- Produces :
  - `fragments_for_profile <cc> <origine> <profil>` → liste ordonnée de chemins (tableau du haut). `hardening.config` et `kvm_guest.config` sont résolus dans `$KSRC/kernel/configs/` ou `$KSRC/arch/x86/configs/` ; nos fragments dans `$REPO_ROOT/configs/`.
  - `repro_env` → exporte `KBUILD_BUILD_TIMESTAMP` (date ISO du commit de `$KERNEL_TAG`), `KBUILD_BUILD_USER=paipro`, `KBUILD_BUILD_HOST=linux-kernel-custom`, `KCFLAGS="-ffile-prefix-map=$KSRC=. -ffile-prefix-map=$BUILD_DIR=."`
  - `kmake <args…>` → `make -C "$KSRC" O="$BUILD_DIR" LOCALVERSION=-paipro-$VARIANT_CC <toolchain> <args>` ; toolchain : `LLVM=1` pour clang ; `CROSS_COMPILE`/`LLVM=<dir>/` pour korg (Task 7)
  - Artefacts : `build/<variante>/arch/x86/boot/bzImage`, `build/<variante>/vmlinux`
- `configs/common.config` : `CONFIG_MODULES=n`, `CONFIG_BLK_DEV_INITRD=y`, `CONFIG_SERIAL_8250_CONSOLE=y`, `# CONFIG_LOCALVERSION_AUTO is not set`

- [ ] **Step 1 : Tests qui échouent** (`tests/configure.bats`) :
  - `fragments_for_profile gcc host base` → 2 chemins, se terminant par `kvm_guest.config` et `configs/common.config`
  - `fragments_for_profile clang host hardened` contient `configs/clang.config` et pas `hardening-gcc.config`
  - `fragments_for_profile gcc host debug` ne contient pas `hardening.config`
  - `repro_env` avec un `KSRC` de test → `KBUILD_BUILD_TIMESTAMP` égal à la date du commit du tag de test
  - **config obsolète** *(Review Focus 4)* : `configure.sh` sur un `BUILD_DIR` contenant un `.config` avec `CONFIG_DEBUG_INFO_DWARF5=y`, profil `base` → le `.config` résultant ne contient plus cette ligne (test avec un `kmake` simulé via `KMAKE_STUB=1`, qui n'appelle pas Kbuild)

- [ ] **Step 2 : Lancer, vérifier l'échec.**

- [ ] **Step 3 : Implémenter.** `configure.sh` : `rm -f "$BUILD_DIR/.config"` ; `kmake x86_64_defconfig` ; puis `$KSRC/scripts/kconfig/merge_config.sh -m -O "$BUILD_DIR" "$BUILD_DIR/.config" <fragments>` ; puis `kmake olddefconfig`. Enfin, chaque option demandée par un fragment et absente du `.config` final est listée en avertissement. `build.sh` : `verify-sources.sh`, `repro_env`, `configure.sh`, `kmake -j"$(nproc)" bzImage`.

- [ ] **Step 4 : Lancer, vérifier le succès** — `bats tests/` → tous `ok`.

- [ ] **Step 5 : Vrai build** — Run : `make build VARIANT=gcc-host-base` — Expected : `Kernel: arch/x86/boot/bzImage is ready` et `strings build/gcc-host-base/arch/x86/boot/bzImage | grep 7.3.9-paipro-gcc`.

- [ ] **Step 6 : Commit** — `git commit -am "build : configuration par fragments et build hors arbre"` (après `git add` des nouveaux fichiers).

---

### Task 4 : BusyBox et initramfs

**Files :**
- Create : `BUSYBOX_VERSION`, `scripts/busybox.sh`, `initramfs/init`, `scripts/initramfs.sh`, `tests/verify-detached.bats`
- Modify : `common.sh` (+ `verify_detached`), `keys/fingerprints.txt` (ligne `busybox`), `Makefile` (`busybox`, `initramfs`)

**Interfaces :**
- Produces :
  - `verify_detached <fichier> <signature> <rôle>` → 0 si la signature est valide et que l'empreinte figure dans `fingerprints.txt` pour `<rôle>` ; sinon supprime `<fichier>` et renvoie 1. Réutilisé par les Tasks 7 et 12.
  - `downloads/` (ignoré par git) : archives et signatures
  - `build/busybox/busybox` (statique) ; `build/initramfs.cpio.gz`
  - `/init` affiche exactement `PAIPRO-BOOT-OK $(uname -r)` sur la console, puis lance un shell si `paipro.interactive=1` figure dans `/proc/cmdline`, sinon `poweroff -f`.

- [ ] **Step 1 : Tests qui échouent** (`tests/verify-detached.bats`, clés jetables) :
  - signature valide + empreinte autorisée → 0, fichier conservé
  - signature invalide (fichier modifié) → ≠ 0, **fichier supprimé** *(Review Focus 5)*
  - signature absente → ≠ 0, fichier supprimé
  - empreinte valide mais rôle différent (`kernel` au lieu de `busybox`) → ≠ 0

- [ ] **Step 2 : Lancer, vérifier l'échec.**

- [ ] **Step 3 : Implémenter.** `busybox.sh` : télécharge `busybox-$V.tar.bz2` et sa signature `.sig` depuis busybox.net, vérifie avec `verify_detached … busybox`, extrait, `make defconfig`, puis active `CONFIG_STATIC=y` et désactive `CONFIG_TC` (cassé avec les en-têtes récents), puis `make -j"$(nproc)"`. `initramfs.sh` : arborescence minimale (`bin`, `dev`, `proc`, `sys`), liens BusyBox via `--install -s`, `/init`, puis `find . | cpio -o -H newc | gzip -n` (le `-n` sert la reproductibilité).

- [ ] **Step 4 : Lancer** — `bats tests/` → `ok` ; puis `make busybox initramfs` → `file build/busybox/busybox` contient `statically linked`.

- [ ] **Step 5 : Commit.**

---

### Task 5 : Lancement QEMU et test de démarrage (fin du jalon 1)

**Files :**
- Create : `scripts/run-vm.sh`, `scripts/boot-test.sh`, `tests/qemu.bats`, `docs/guides/activer-kvm.md`, `docs/tutoriels/01-premier-demarrage.md`
- Modify : `common.sh` (+ `qemu_accel`), `Makefile` (`run`, `boot-test`)

**Interfaces :**
- Produces :
  - `qemu_accel` → affiche `kvm` si `${KVM_DEV:-/dev/kvm}` existe **et** est lisible/écrivable ; sinon affiche `tcg` et loggue la raison (absent → « charger kvm_amd », pas de droits → « ajouter l'utilisateur au groupe kvm »)
  - `run-vm.sh <variante> [--interactive|--gdb|--debian]` : `qemu-system-x86_64 -accel $(qemu_accel) -m 1G -smp 2 -nographic -no-reboot -kernel … -initrd build/initramfs.cpio.gz -append "console=ttyS0 panic=-1 …"`
  - `boot-test.sh <variante>` → 0 si `PAIPRO-BOOT-OK <version>-paipro-<cc>` apparaît avant le délai (60 s sous KVM, 600 s sous TCG) ; sinon 1, en affichant les 40 dernières lignes de la console

- [ ] **Step 1 : Tests qui échouent** (`tests/qemu.bats`) :
  - `KVM_DEV` = fichier lisible/écrivable → `kvm`
  - `KVM_DEV` inexistant → `tcg`, sortie contient `kvm_amd`
  - `KVM_DEV` = fichier en mode `000` → `tcg`, sortie contient `groupe kvm` *(Review Focus 3)*

- [ ] **Step 2 : Lancer, vérifier l'échec.** **Step 3 : Implémenter.** **Step 4 : bats → `ok`.**

- [ ] **Step 5 : Démarrage réel** — Run : `make boot-test VARIANT=gcc-host-base` — Expected : `PAIPRO-BOOT-OK 7.3.9-paipro-gcc` puis `[paipro] boot OK (accel=…)`.

- [ ] **Step 6 : Doc.** `guides/activer-kvm.md` : `/etc/modules-load.d/kvm.conf` → `kvm_amd` ; `/etc/modprobe.d/kvm.conf` → `options kvm enable_virt_at_load=0`. Le paramètre est à vérifier d'abord avec `modinfo kvm | grep enable_virt_at_load` sur l'hôte ; sinon le guide le signale. `tutoriels/01-premier-demarrage.md` : journal du jalon (commandes, sorties réelles, ce que fait chaque étape). Run : `make docs`.

- [ ] **Step 7 : Commit + tag (utilisateur)** — `git tag jalon-1 && git push --tags`.

---

### Task 6 : Durcissement GCC (jalon 2)

**Files :**
- Create : `configs/hardening-gcc.config`, `scripts/hardening-report.sh`, `docs/tutoriels/02-durcissement.md`, `docs/rapports/` (rapports archivés)
- Modify : `Makefile` (`report`)

**Interfaces :**
- Produces :
  - `configs/hardening-gcc.config` : `CONFIG_GCC_PLUGINS=y`, `CONFIG_GCC_PLUGIN_LATENT_ENTROPY=y`, `CONFIG_KSTACK_ERASE=y`, `# CONFIG_RANDSTRUCT_FULL is not set`, `CONFIG_RANDSTRUCT_NONE=y`
  - **graine fixe latent_entropy** : Claude lit `$KSRC/scripts/gcc-plugins/latent_entropy_plugin.c` à la version figée, identifie le déclencheur du mode déterministe (`deterministic_seed`) et le fixe via `KCFLAGS` dans `repro_env` pour les variantes gcc. La valeur est dérivée du tag (`sha256(KERNEL_TAG)` tronqué) et documentée.
  - `hardening-report.sh <variante>` → clone `kernel-hardening-checker` dans `downloads/`, figé sur le commit noté dans `TOOLCHAINS` (ligne `khc=<sha>`) ; `-c build/<variante>/.config -m show_fail` ; écrit `docs/rapports/<variante>.txt` et affiche le compteur OK/FAIL

- [ ] **Step 1 : Rapport avant** — Run : `make report VARIANT=gcc-host-base` — Expected : `docs/rapports/gcc-host-base.txt` créé, compteur affiché.
- [ ] **Step 2 : Build durci** — Run : `gcc -print-file-name=plugin` (Expected : un chemin, pas `plugin` seul) ; puis `make boot-test VARIANT=gcc-host-hardened` — Expected : `PAIPRO-BOOT-OK`.
- [ ] **Step 3 : Rapport après** — `make report VARIANT=gcc-host-hardened` — Expected : moins de FAIL qu'à l'étape 1 ; `grep CONFIG_GCC_PLUGIN_LATENT_ENTROPY=y build/gcc-host-hardened/.config`.
- [ ] **Step 4 : Doc** — tutoriel 02 : écart avant/après, compromis latent_entropy en graine fixe. `make docs`.
- [ ] **Step 5 : Commit + `jalon-2`.**

---

### Task 7 : Toolchains kernel.org (jalon 3)

**Files :**
- Create : `TOOLCHAINS`, `scripts/fetch-toolchains.sh`, `docs/tutoriels/03-toolchains-reference.md`
- Modify : `common.sh` (`kmake` : branche korg), `keys/fingerprints.txt` (lignes `toolchain`), `fragments_for_profile` (gcc korg sans plugins le cas échéant), `.gitignore` (`/toolchains/`)

**Interfaces :**
- Produces :
  - `TOOLCHAINS` : lignes `llvm=<version>`, `gcc=<version>`, `khc=<sha>`. Versions = dernières stables publiées sur mirrors.edge.kernel.org au moment de la tâche.
  - `toolchains/llvm-<v>/bin/`, `toolchains/gcc-<v>/bin/x86_64-linux-` ; vérifiés par `verify_detached … toolchain`. Pour une signature `.tar.sign` portant sur l'archive décompressée : `xz -dc | gpg --verify sig -`.
  - `korg_has_plugins` → 0 si `toolchains/gcc-<v>/bin/x86_64-linux-gcc -print-file-name=plugin` renvoie un chemin existant ; sinon `fragments_for_profile gcc korg hardened` omet `hardening-gcc.config` et le loggue.

- [ ] **Step 1 : Test** (ajouté à `tests/configure.bats`) : avec `KORG_HAS_PLUGINS=0`, `fragments_for_profile gcc korg hardened` ne contient pas `hardening-gcc.config` ; avec `=1`, il le contient.
- [ ] **Step 2 : Échec → implémentation → `ok`.**
- [ ] **Step 3 : Réel** — `make toolchains && make boot-test VARIANT=gcc-korg-hardened` — Expected : `PAIPRO-BOOT-OK`, puis `grep LINUX_COMPILER build/gcc-korg-hardened/include/generated/compile.h` affiche la version de GCC notée dans `TOOLCHAINS`.
- [ ] **Step 4 : Doc + commit + `jalon-3`.**

---

### Task 8 : Variante Clang (jalon 4)

**Files :**
- Create : `configs/clang.config`, `docs/tutoriels/04-clang.md`

**Interfaces :**
- `configs/clang.config` : `CONFIG_CFI=y` (`CONFIG_CFI_CLANG` selon le nom présent dans la version figée ; vérifier dans `$KSRC/arch/Kconfig`), `CONFIG_LTO_CLANG_THIN=y`, `CONFIG_KSTACK_ERASE=y`

- [ ] **Step 1 :** `make boot-test VARIANT=clang-host-hardened` puis `VARIANT=clang-korg-hardened` — Expected : `PAIPRO-BOOT-OK 7.3.9-paipro-clang` pour les deux.
- [ ] **Step 2 :** `grep -E 'CONFIG_(CFI|LTO_CLANG_THIN|KSTACK_ERASE)=y' build/clang-korg-hardened/.config` → 3 lignes. Si une option manque, `configure.sh` l'a déjà signalé : on corrige avant de continuer.
- [ ] **Step 3 :** `make report VARIANT=clang-korg-hardened` ; le tutoriel 04 compare avec `gcc-korg-hardened` (FAIL restants, taille de bzImage, temps de build).
- [ ] **Step 4 :** Commit + `jalon-4`.

---

### Task 9 : Reproductibilité (jalon 5)

**Files :**
- Create : `scripts/verify-repro.sh`, `scripts/compare-toolchains.sh`, `docs/tutoriels/05-reproductibilite.md`
- Modify : `Makefile` (`verify-repro`, `compare`)

**Interfaces :**
- `verify-repro.sh <variante>` : build dans `build/<variante>-repro-a` puis `-repro-b` (mêmes `repro_env` ; les deux chemins sont neutralisés par `-ffile-prefix-map`), puis compare `sha256sum` de `bzImage` et `vmlinux`. Code 0 si les deux sont identiques ; sinon 1, et la commande `diffoscope` à lancer est affichée.
- `compare-toolchains.sh <cc>` : compare `<cc>-korg-hardened` et `<cc>-host-hardened` — `diff` des `.config`, `size vmlinux`, résultat de démarrage des deux. Écrit `docs/rapports/compare-<cc>.md`.

- [ ] **Step 1 :** `make verify-repro VARIANT=gcc-host-hardened` — Expected : `identiques` pour bzImage et vmlinux. Un échec signifie que la graine latent_entropy n'est pas fixe : retour à la Task 6.
- [ ] **Step 2 :** Idem pour `gcc-korg-hardened` et `clang-korg-hardened`.
- [ ] **Step 3 :** `make compare CC=gcc` et `CC=clang` → rapports écrits.
- [ ] **Step 4 :** Tutoriel 05 (dont : pourquoi deux compilateurs ne donnent jamais le même binaire). Commit + `jalon-5`.

---

### Task 10 : KSPP (jalon 6)

**Files :** Create `configs/kspp.config`, `docs/tutoriels/06-kspp.md`

- [ ] **Step 1 :** Partir de `docs/rapports/<cc>-korg-hardened.txt` : chaque FAIL retenu devient une ligne de `kspp.config` ; chaque FAIL refusé est justifié dans le tutoriel (ex. options liées aux modules, sans objet avec `MODULES=n`).
- [ ] **Step 2 :** `make boot-test VARIANT=gcc-korg-kspp` et `VARIANT=clang-korg-kspp` → `PAIPRO-BOOT-OK`.
- [ ] **Step 3 :** `make report` sur les deux ; le tutoriel affiche l'écart final.
- [ ] **Step 4 :** Commit + `jalon-6`.

---

### Task 11 : Variante debug + GDB (jalon 7)

**Files :** Create `configs/debug.config`, `docs/tutoriels/07-debug-gdb.md` ; Modify `run-vm.sh` (`--gdb`), `Makefile` (`gdb`)

**Interfaces :**
- `configs/debug.config` : `CONFIG_DEBUG_INFO_DWARF5=y`, `CONFIG_GDB_SCRIPTS=y`, `# CONFIG_DEBUG_INFO_REDUCED is not set`
- `run-vm.sh --gdb` ajoute `-s -S` et `nokaslr` à `-append`
- `make gdb VARIANT=gcc-host-debug` : `gdb build/<v>/vmlinux -ex "directory $KSRC" -ex 'target remote :1234' -ex 'hbreak start_kernel' -ex c` ; `add-auto-load-safe-path` pointe vers `build/<v>`

- [ ] **Step 1 :** Terminal 1 : `make run VARIANT=gcc-host-debug MODE=--gdb` ; terminal 2 : `make gdb VARIANT=gcc-host-debug` — Expected : arrêt sur `start_kernel`, et `lx-version` affiche `7.3.9-paipro-gcc`.
- [ ] **Step 2 :** Tutoriel 07 : session pas à pas de `start_kernel` jusqu'à `run_init_process`, sorties réelles. Commit + `jalon-7`.

---

### Task 12 : Debian nocloud (jalon 8)

**Files :** Create `scripts/debian-image.sh`, `configs/debian.config`, `docs/tutoriels/08-debian.md` ; Modify `keys/fingerprints.txt` (ligne `debian`), `run-vm.sh` (`--debian`), `Makefile` (`debian-image`, `run-debian`)

**Interfaces :**
- `debian-image.sh` : télécharge `debian-13-nocloud-amd64.qcow2`, `SHA512SUMS` et `SHA512SUMS.sign` depuis `cloud.debian.org/images/cloud/trixie/latest/`. Vérifie `SHA512SUMS` avec `verify_detached … debian`, puis la somme de l'image. Copie de travail : `build/debian.qcow2`, l'original n'étant jamais modifié.
- `run-vm.sh --debian` : `-drive file=build/debian.qcow2,if=virtio` et `-append "console=ttyS0 root=/dev/vda1 rw"`, sans `-initrd`. La partition racine est à confirmer avec `virt-filesystems` ou `fdisk -l` ; le tutoriel note la valeur réelle.
- `configs/debian.config` : vide au départ ; chaque option relâchée y est ajoutée avec un commentaire `# raison : …`.

- [ ] **Step 1 :** `make debian-image` → `OK` sur la somme de contrôle. Une image altérée (`truncate -s -1`) doit faire échouer la commande et supprimer le fichier.
- [ ] **Step 2 :** `make run-debian VARIANT=gcc-korg-debian` → invite de connexion, `root` sans mot de passe, `uname -r` = `7.3.9-paipro-gcc`.
- [ ] **Step 3 :** En cas d'échec au démarrage (systemd, lockdown…), relâcher une option à la fois dans `debian.config` avec sa raison, puis relancer.
- [ ] **Step 4 :** Idem avec `clang-korg-debian`. Tutoriel 08. Commit + `jalon-8`.
