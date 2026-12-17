# Jalon 8 : Debian nocloud

Ce jalon démarre le noyau compilé par vous sur un vrai espace utilisateur : l'image Debian 13 « nocloud » (systemd, apt, `root` sans mot de passe). Jusqu'ici l'espace utilisateur tenait dans un initramfs BusyBox ; ici le noyau monte le disque virtuel de l'image et lance `systemd`. C'est le test grandeur nature du profil `kspp` : tout ce qui casse systemd est une option à relâcher dans `configs/debian.config`, une à la fois, avec sa raison.

!!! note "Sorties à compléter"
    Les blocs `SORTIE HÔTE` sont à remplacer par les vraies sorties de votre machine ; aucune n'est inventée ici. Aucun téléchargement ni démarrage n'a été fait lors de la rédaction.

## 1. Écart avec le plan : l'image n'est pas signée

Le plan prévoyait de vérifier `SHA512SUMS.sign` avec une clé Debian de rôle `debian`. La recherche faite pour ce jalon dit autre chose :

- le texte d'en-tête du [miroir des images cloud](https://ftp.gwdg.de/pub/debian/debian-cloud-image/cloud/HEADER.html) fonde la vérification des images courantes sur TLS (noms protégés par DNSSEC) et ne cite une signature que pour les anciennes images OpenStack ;
- un [fil du forum Debian](https://forums.debian.net/viewtopic.php?p=808510) constate l'absence de `SHA512SUMS.sign` dans le répertoire des images cloud et donne la même réponse.

Les clés « Debian CD signing key » de [debian.org/CD/verify](https://www.debian.org/CD/verify) signent les ISO, pas ces images : les inscrire sous le rôle `debian` autoriserait une signature qui ne prouve rien ici. `keys/fingerprints.txt` ne contient donc **aucune** empreinte `debian` (ligne `À RECOUPER`), et `scripts/debian-image.sh` se comporte ainsi :

| Situation | Comportement |
|---|---|
| `SHA512SUMS.sign` publié | `verify_detached … debian` : signature valide **et** empreinte de rôle `debian`, sinon `SHA512SUMS` supprimé et l'image n'est même pas téléchargée |
| pas de signature, `DEBIAN_SHA512=<128 hex>` | somme **épinglée** : elle remplace `SHA512SUMS`, que le script ne lit plus |
| pas de signature, `DEBIAN_TRUST_TLS=1` | somme lue dans `SHA512SUMS` reçu en **HTTPS** (miroir `https://` exigé ; curl refuse tout repli vers http, redirections comprises). Le miroir par défaut est `cloud.debian.org` ; si `DEBIAN_MIRROR` en désigne un autre, le journal nomme l'hôte auquel vous faites confiance. Confiance réseau, plus faible qu'une signature |
| `SHA512SUMS.sign` : autre réponse que 404 (panne, 5xx) | arrêt : une panne n'est pas une absence de signature |
| pas de signature, aucune des deux | refus explicite, rien n'est téléchargé |

Dans tous les cas la somme de l'image est calculée sur une copie privée (`install -m 0400`) puis la même copie est recopiée en `build/debian.qcow2` ; une somme différente supprime l'image téléchargée et ne crée aucune copie de travail. L'original de `downloads/` n'est jamais modifié : la VM n'écrit que dans la copie.

!!! warning "Meilleure pratique"
    Relevez la somme SHA-512 de l'image sur **deux** canaux indépendants (par exemple le `SHA512SUMS` du miroir depuis deux réseaux, et un second miroir officiel), puis épinglez-la avec `DEBIAN_SHA512`. C'est l'équivalent de la seconde source des empreintes de `keys/fingerprints.txt`.

!!! warning "Une somme épinglée va avec un répertoire daté"
    Le miroir par défaut est `trixie/latest/`. Ce répertoire est **remplacé** à chaque nouvelle image publiée : une somme épinglée sur `latest/` cesse alors de correspondre et le script refuse l'image (« somme SHA-512 refusée … image supprimée »). Le message ajoute une note sur cette rotation, mais il ne peut pas distinguer une rotation d'une altération.

    Pour un épinglage durable, choisissez un répertoire **daté** (`AAAAMMJJ-N`, listé dans [cloud.debian.org/images/cloud/trixie/](https://cloud.debian.org/images/cloud/trixie/)), dont le contenu ne change pas, et relevez la somme dans ce répertoire :

    ```bash
    DEBIAN_RELEASE_DIR=<AAAAMMJJ-N> DEBIAN_SHA512=<somme relevée> make debian-image
    ```

    `DEBIAN_RELEASE_DIR` remplace `latest` dans l'URL par défaut ; il est ignoré si `DEBIAN_MIRROR` est donné (mettez alors le chemin daté dans `DEBIAN_MIRROR`). Avec `DEBIAN_TRUST_TLS=1` et `latest/`, l'image change silencieusement au fil des publications : notez le répertoire daté réellement utilisé si vous voulez pouvoir la retrouver.

## 2. Récupérer l'image

```bash
DEBIAN_TRUST_TLS=1 make debian-image
# ou, somme épinglée sur un répertoire daté :
DEBIAN_RELEASE_DIR=<AAAAMMJJ-N> DEBIAN_SHA512=<somme relevée> make debian-image
```

Attendu : `debian-13-nocloud-amd64.qcow2 : somme SHA-512 OK`, puis `copie de travail : build/debian.qcow2`. Un second `make debian-image` ne refait rien (la VM écrit dans cette copie) ; `make debian-image REFRESH=--refresh` la recrée depuis l'original vérifié. Le nom du fichier vient du plan (`DEBIAN_IMAGE` le surcharge) : s'il a changé sur le miroir, le téléchargement échoue sans rien créer.

<!-- SORTIE HÔTE : sortie de `make debian-image` (ligne « somme SHA-512 OK ») et `ls -l downloads/ build/debian.qcow2` -->

Contrôle d'intégrité demandé par le plan : une image altérée doit être refusée.

```bash
cp downloads/debian-13-nocloud-amd64.qcow2 /tmp/orig.qcow2   # sauvegarde
chmod u+w downloads/debian-13-nocloud-amd64.qcow2
truncate -s -1 downloads/debian-13-nocloud-amd64.qcow2
rm build/debian.qcow2
DEBIAN_TRUST_TLS=1 make debian-image
```

Le script voit une somme différente, **retélécharge** l'image (elle n'est réutilisée que si sa somme correspond), puis passe. Pour observer le refus lui-même, c'est le miroir qui doit servir l'image altérée ; c'est ce que simule `tests/debian-image.bats` (voir plus bas).

<!-- SORTIE HÔTE : message de retéléchargement « présente dans downloads/ mais de somme différente » -->

## 3. Confirmer la partition racine

Le plan suppose `root=/dev/vda1`. **À confirmer**, sans lancer la VM, avec libguestfs ou `qemu-nbd` :

```bash
virt-filesystems -a build/debian.qcow2 --long --uuid -h
# ou, sans libguestfs :
sudo modprobe nbd max_part=16
sudo qemu-nbd --read-only --connect=/dev/nbd0 build/debian.qcow2
sudo fdisk -l /dev/nbd0 ; sudo blkid /dev/nbd0p*
sudo qemu-nbd --disconnect /dev/nbd0
```

<!-- SORTIE HÔTE : liste des partitions et systèmes de fichiers de l'image. Noter : numéro de la partition ext4 « racine » (attendu : la 1re), son type (attendu : ext4), et les partitions EFI/BIOS boot -->

Si la racine n'est pas la première partition, `DEBIAN_ROOT=/dev/vda<N>` suffit (pas besoin de modifier le script) :

```bash
make run-debian VARIANT=gcc-korg-debian DEBIAN_ROOT=/dev/vda<N>
```

Variable passée à `make` : `run-vm.sh` la lit dans l'environnement ; `make` exporte ses variables de ligne de commande.

## 4. Pilotes nécessaires avec `MODULES=n`

Sans modules, tout ce que l'image exige doit être **dans** le noyau. Contrôlez dans le `.config` généré (jamais de supposition) :

```bash
make config VARIANT=gcc-korg-debian
grep -E '^CONFIG_(VIRTIO_BLK|VIRTIO_PCI|EXT4_FS|DEVTMPFS|DEVTMPFS_MOUNT|TMPFS|CGROUPS|AUTOFS_FS|FHANDLE|SIGNALFD|TIMERFD|EPOLL|UNIX|INOTIFY_USER|NET)=' build/gcc-korg-debian/.config
```

Attendu, d'après le plan et sans preuve locale à la rédaction : `VIRTIO_BLK` et `VIRTIO_PCI` via `kvm_guest.config`, `EXT4_FS` via `x86_64_defconfig`. `configs/debian.config` reste donc **vide** tant qu'une option manquante n'est pas observée ; ajouter par précaution irait contre le principe du jalon.

<!-- SORTIE HÔTE : sortie du grep ci-dessus (options manquantes = candidates pour debian.config, avec leur symptôme) -->

## 5. Démarrer

```bash
make build VARIANT=gcc-korg-debian
make run-debian VARIANT=gcc-korg-debian
```

`run-vm.sh --debian` appelle la construction de commande QEMU commune avec `QEMU_DEBIAN=1` : `-drive file=build/debian.qcow2,if=virtio,format=qcow2`, **pas** d'`-initrd`, et `root=/dev/vda1 rw` ajouté à `console=ttyS0 panic=-1`. Il se combine avec `MODE=--gdb` (`make run-debian VARIANT=… MODE=--gdb`).

Attendu : messages de systemd, puis l'invite de connexion ; `root` sans mot de passe ; `uname -r` doit afficher `7.3.9-paipro-gcc`. Quitter : `poweroff` ou `Ctrl-a x`.

<!-- SORTIE HÔTE : fin de la console (invite de connexion), `uname -r`, `systemctl --failed`, `cat /proc/cmdline`, `dmesg | grep -i lockdown` -->

## 6. Relâcher une option à la fois

En cas d'échec (panique `VFS: Unable to mount root fs`, service en échec, outil de trace refusé), suivre la procédure en tête de `configs/debian.config` : relever le symptôme, relâcher **une** option, relancer, consigner la preuve. Candidats déjà identifiés au [jalon 6](06-kspp.md#a-evaluer-au-jalon-8-debian-systemd) :

| Symptôme possible | Option en cause | Relâchement possible (avec `# raison :`) |
|---|---|---|
| `Operation not permitted` sur `perf`, BPF, ftrace, kprobes ; debugfs/tracefs restreints | `LOCK_DOWN_KERNEL_FORCE_CONFIDENTIALITY` | passer à `LOCK_DOWN_KERNEL_FORCE_INTEGRITY` : fait perdre la confidentialité de la mémoire noyau, à ne faire que si ces outils servent |
| `gdb` dans l'invité ne pose pas de point d'arrêt | `PROC_MEM_NO_FORCE` | `PROC_MEM_FORCE_PTRACE` (compromis) |
| `systemd-binfmt.service` ignoré, `proc-sys-fs-binfmt_misc` absent | `BINFMT_MISC` non défini | `CONFIG_BINFMT_MISC=y` seulement si un `binfmt` est réellement utilisé |
| coredumps ou `request-key` sans effet | `STATIC_USERMODEHELPER` refusée | rester refusée : l'activer imposerait un binaire unique pour tous les appels noyau vers l'espace utilisateur |

Chaque relâchement affaiblit le profil `kspp` : il est donc consigné dans `debian.config` (`# raison : <symptôme> -> <option>, vérifié <date>`), mesuré avec `make report VARIANT=gcc-korg-debian`, et relu dans l'écart du jalon 6.

<!-- SORTIE HÔTE : pour chaque option relâchée : symptôme avant, ligne ajoutée à debian.config, résultat après -->

## 7. Clang

```bash
make build VARIANT=clang-korg-debian
make run-debian VARIANT=clang-korg-debian
```

`uname -r` doit afficher `7.3.9-paipro-clang`. Si une option relâchée pour GCC était nécessaire, elle l'est aussi ici (le fragment est commun) ; sinon un échec propre à Clang (kCFI, LTO) est à documenter à part.

<!-- SORTIE HÔTE : `uname -r` et `systemctl --failed` avec clang-korg-debian -->

## Les tests sans réseau

`tests/debian-image.bats` rejoue les cas du plan avec un faux miroir `file://` et des clés jetables : signature valide, somme altérée (`truncate -s -1`), signature invalide, clé hors liste, autre rôle, entrée absente ou en double dans `SHA512SUMS`, épinglage, confiance TLS (curl simulé), et `--refresh`. `tests/qemu.bats` vérifie la ligne QEMU de `--debian` (disque virtio, `root=`, pas d'`-initrd`) avec un faux QEMU, seul et combiné à `--gdb`.

## Si ça ne marche pas

- `aucune signature publiée` : voir le tableau de la section 1 ; choisissez `DEBIAN_SHA512` ou `DEBIAN_TRUST_TLS=1`.
- `téléchargement de … impossible` : le nom de l'image a changé sur le miroir ; listez-le et passez `DEBIAN_IMAGE=<nom>`.
- `VFS: Unable to mount root fs on unknown-block(…)` : `DEBIAN_ROOT` faux, ou pilote disque absent du noyau (section 4).
- Écran muet après `Booting the kernel` : la console série manque sur la ligne de commande (elle est fournie par `run-vm.sh`) ; sans KVM la VM est lente (TCG), patientez.
