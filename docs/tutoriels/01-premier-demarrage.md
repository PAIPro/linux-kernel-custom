# Jalon 1 : premier démarrage

Ce journal traverse toute la chaîne en minimal : sources signées, configuration, compilation d'un noyau GCC, BusyBox statique, initramfs, démarrage dans QEMU. Chaque commande se lance depuis la racine du dépôt ; `VARIANT` vaut `gcc-host-base` par défaut.

## Pré-requis

La liste complète des paquets Manjaro, jalon par jalon, est dans le guide [Installer les pré-requis](../guides/prerequis.md). Pour ce jalon, le socle suffit :

```bash
sudo pacman -S --needed base-devel git bc cpio libelf openssl perl \
    gzip xz bzip2 tar curl gnupg file gawk coreutils diffutils qemu-system-x86
make doctor
```

`make doctor` doit finir par `tous les outils requis sont présents`. Pour de bonnes performances, voir aussi [Activer KVM](../guides/activer-kvm.md).

Sortie relevée sur l'hôte (extrait) :

```text
[ok] llvm-nm
[ok] llvm-objcopy
[ok] gdb
[ok] python3
[optionnel : repro] diffoscope manquant (paquet Manjaro : diffoscope) — analyse d'un écart de make verify-repro
[ok] pahole
[optionnel : dev] bats manquant (paquet Manjaro : bash-bats) — make test et make docs
[optionnel : dev] shellcheck manquant (paquet Manjaro : shellcheck) — make test et make docs
[ok] mkdocs
[ok] en-têtes libelf (gelf.h)
[ok] en-têtes OpenSSL (openssl/opensslv.h)
[paipro] tous les outils requis sont présents
```

## 0. Confirmer les empreintes de confiance

Les scripts n'acceptent une signature que si l'empreinte du signataire figure dans `keys/fingerprints.txt`. Ce fichier est donc la racine de confiance du projet : **avant le premier `make verify` et le premier `make busybox`**, confirmez vous-même chaque empreinte par une seconde source, indépendante de celle qui a servi à l'écrire. Une empreinte se compare en entier (40 caractères), jamais sur l'identifiant court.

Dans un trousseau jetable, pour ne rien importer dans le vôtre :

```bash
export GNUPGHOME="$(mktemp -d)"
```

**Clés `kernel` (Greg Kroah-Hartman, Linus Torvalds).** Trois canaux distincts : pgpkeys.git (dépôt des clés des développeurs du noyau), WKD de kernel.org et keys.openpgp.org (n'affiche que des adresses vérifiées par leur titulaire).

```bash
for id in 38DBBDC86092693E 79BE3E4300411886; do
  curl -fsSL "https://git.kernel.org/pub/scm/docs/kernel/pgpkeys.git/plain/keys/$id.asc" | gpg --show-keys
done
gpg --auto-key-locate clear,wkd --locate-external-keys gregkh@kernel.org torvalds@kernel.org
for mail in gregkh@kernel.org torvalds@kernel.org; do
  curl -fsSL "https://keys.openpgp.org/vks/v1/by-email/${mail/@/%40}" | gpg --show-keys
done
```

Les empreintes affichées doivent être `647F28654894E3BD457199BE38DBBDC86092693E` (Greg) et `ABAF11C65A2970B130ABE3C479BE3E4300411886` (Linus), identiques à `keys/fingerprints.txt`. La [page signature de kernel.org](https://www.kernel.org/signature.html) les donne aussi.

**Clé `busybox` (Denys Vlasenko).** Le fichier ne la recoupe pour l'instant qu'avec un message de la liste busybox (commentaire `À RECOUPER`). Comparez la clé publiée sur busybox.net avec ce que donne un serveur de clés interrogé **par l'adresse** (et non par l'empreinte, ce qui serait circulaire) :

```bash
curl -fsSL https://busybox.net/~vda/vda_pubkey.gpg | gpg --show-keys
# Reprenez l'adresse de l'UID affiché ci-dessus :
curl -fsSL "https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=<adresse>" | gpg --show-keys
```

L'empreinte attendue est `C9E9416F76E610DBD09D040F47B70C55ACC9965B`. Si les deux sources concordent, remplacez dans `keys/fingerprints.txt` le texte `source 2 : À RECOUPER (…)` par l'URL de la source que vous avez utilisée : l'avertissement que `make busybox` affiche disparaît. Si elles divergent, **arrêtez-vous** et ne lancez pas `make busybox`.

**Clé `toolchain-gcc` (Arnd Bergmann, jalon 3).** Ses deux sources sont sur kernel.org ; ajoutez une source hors kernel.org :

```bash
curl -fsSL https://keys.openpgp.org/vks/v1/by-fingerprint/88AFCD206B1611957187F16B60AB47FFC9095227 | gpg --show-keys
```

Vérifiez que l'UID (adresse vérifiée) est bien celui d'Arnd Bergmann.

<!-- SORTIE HÔTE : empreintes obtenues par chaque canal, et décision (confirmée ou non) -->

Le détail des rôles et de la règle d'acceptation est dans la référence [Clés de confiance](../reference/cles.md).

## 1. Récupérer les sources

```bash
make fetch
```

Clone (ou met à jour) le dépôt complet `stable.git` dans `~/Documents/git/linux-stable` (surchargeable par `KSRC=`), puis place le clone **sur le tag figé**, en HEAD détaché : `git -C $KSRC checkout --detach v7.3.9` (le tag est dans `KERNEL_VERSION`). Un clone neuf suit sinon la branche principale, c'est-à-dire un autre code que celui dont on vérifie la signature.

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] sources à jour dans ~/Documents/git/linux-stable, HEAD détaché sur v7.3.9
```

## 2. Vérifier la signature du tag

```bash
make verify
```

Un trousseau GnuPG dédié au projet reçoit les clés dont les empreintes sont figées dans `keys/fingerprints.txt`, puis `git verify-tag` contrôle le tag. Un échec arrête tout : `make build` refuse de compiler sans cette vérification.

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] v7.3.9 : signature valide (647F28654894E3BD457199BE38DBBDC86092693E)
```

## 3. Compiler le noyau

```bash
make build VARIANT=gcc-host-base
```

Le script vérifie à nouveau la signature du tag, puis contrôle que l'arbre compilé **est** ce tag : `HEAD` de `KSRC` doit être le commit de `v7.3.9` et `git status --porcelain` doit être vide. Sinon il refuse et donne la commande de correction (`git -C $KSRC checkout --detach v7.3.9`). Il régénère ensuite toujours le `.config` depuis `x86_64_defconfig` et les fragments du profil `base` (`kvm_guest.config` + `configs/common.config`), puis compile hors arbre dans `build/gcc-host-base/`. La version est suffixée `-paipro-gcc`.

Sortie relevée sur l'hôte (extrait) :

```text
Kernel: arch/x86/boot/bzImage is ready  (#1)
[paipro] artefacts : ~/Documents/git/linux-kernel-custom/build/gcc-host-base/arch/x86/boot/bzImage et ~/Documents/git/linux-kernel-custom/build/gcc-host-base/vmlinux
```

## 4. BusyBox statique

```bash
make busybox
```

Télécharge l'archive BusyBox figée, **vérifie sa signature avant toute extraction** (archive supprimée sinon), puis compile un binaire statique : `build/busybox/busybox`.

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] ~/Documents/git/linux-kernel-custom/downloads/busybox-1.38.0.tar.bz2 : signature valide (C9E9416F76E610DBD09D040F47B70C55ACC9965B, rôle busybox)
[paipro] BusyBox 1.38.0 : ~/Documents/git/linux-kernel-custom/build/busybox/busybox
build/busybox/busybox: ELF 64-bit LSB executable, x86-64, version 1 (GNU/Linux), statically linked, BuildID[sha1]=3ce2a2a6f9048d063758f4e8a93cdada9d18e9b1, for GNU/Linux 4.4.0, stripped
```

## 5. L'initramfs

```bash
make initramfs
```

Assemble une arborescence minimale, installe BusyBox, un lien par applet et `initramfs/init`, puis produit `build/initramfs.cpio.gz`. L'archive est reproductible **pour un binaire BusyBox donné** : deux exécutions de `make initramfs` sur le même `build/busybox/busybox` donnent le même fichier. Le binaire BusyBox lui-même peut différer d'une compilation à l'autre (date de build dans la bannière) ; c'est à vérifier sur l'hôte. Le `/init` monte `/proc`, `/sys` et `/dev`, affiche `PAIPRO-BOOT-OK <version>` sur la console, puis éteint la VM (ou ouvre un shell si `paipro.interactive=1` est sur la ligne de commande).

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] initramfs : ~/Documents/git/linux-kernel-custom/build/initramfs.cpio.gz (1330030 octets)
bd3ec15c7395194d96e29a9aa8e05f47a3f160ab89041a72b1947a15c0c00e8b  build/initramfs.cpio.gz
```

## 6. Démarrer et tester

```bash
make boot-test VARIANT=gcc-host-base
```

`scripts/boot-test.sh` lance `qemu-system-x86_64` sans interaction (`-nographic -no-reboot`, `console=ttyS0 panic=-1`), enregistre la console dans `build/gcc-host-base/boot-test.log` et cherche la ligne exacte `PAIPRO-BOOT-OK 7.3.9-paipro-gcc`. Le délai est de 60 s sous KVM et de 600 s sous TCG (`BOOT_TIMEOUT=` pour le changer). En cas d'échec, les 40 dernières lignes de la console sont affichées.

Sortie attendue (exemple, pas une sortie relevée sur l'hôte) :

```text
PAIPRO-BOOT-OK 7.3.9-paipro-gcc
[paipro] boot OK (accel=kvm)
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] accélérateur : kvm ; délai : 60s ; marqueur attendu : PAIPRO-BOOT-OK 7.3.9-paipro-gcc
PAIPRO-BOOT-OK 7.3.9-paipro-gcc
[paipro] boot OK (accel=kvm)
```

Journal complet : [01-boot-test.log](captures/01-boot-test.log).

![Console à la fin du démarrage](captures/01-boot.png)

Pour entrer dans la VM :

```bash
make run VARIANT=gcc-host-base MODE=--interactive
```

Un shell BusyBox s'ouvre sur la console série ; `poweroff -f` éteint la VM, `Ctrl-a x` tue QEMU.

Sortie relevée sur l'hôte (extrait) :

```text
PAIPRO-BOOT-OK 7.3.9-paipro-gcc
~ # [    2.230476] clocksource: Watchdog remote CPU 1 read timed out
uname -a
Linux (none) 7.3.9-paipro-gcc #1 SMP PREEMPT_DYN[    5.590378] uname (68) used greatest stack depth: 13848 bytes left
AMIC 2026-12-14T11:18:42+01:00 x86_64 GNU/Linux
~ # cat /proc/cmdline
console=ttyS0 panic=-1 paipro.interactive=1
~ # head -3 /proc/meminfo
MemTotal:         992356 kB
MemFree:          972024 kB
MemAvailable:     962748 kB
~ # ls /
bin      init     proc     sbin     usr
dev      linuxrc  root     sys
~ # poweroff -f
```

Journal complet : [01-session.log](captures/01-session.log).

![Commandes dans la VM](captures/01-shell.png)

Les captures viennent d'un démarrage sur console graphique (`-vga std`, `console=tty0`).

## Bilan

Le jalon 1 est atteint quand `make boot-test` affiche `boot OK`. Étape suivante : durcir le noyau (jalon 2).
