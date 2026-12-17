# Installer les pré-requis de l'hôte (Manjaro)

Tout se compile directement sur l'hôte, sans conteneur. Cette page liste les outils dont chaque jalon a besoin, avec les paquets Manjaro qui les fournissent. `make doctor` vérifie ensuite ce qui manque.

## 1. Vérifier ce qui manque

```bash
make doctor
```

Le script `scripts/doctor.sh` cherche chaque outil avec `command -v`. Il teste aussi les en-têtes libelf et OpenSSL en passant un `#include` à `gcc -E`. Il affiche une ligne par élément :

- `[ok]` : l'outil est présent ;
- `[MANQUANT]` : l'outil est requis et absent ;
- `[optionnel : <groupe>]` : l'outil est absent mais ne sert qu'à un jalon ultérieur.

Si un élément requis manque, le script sort avec le code 1 et donne la commande `sudo pacman -S --needed …` à lancer. Il n'installe rien lui-même.

Les groupes optionnels deviennent requis si on les nomme :

```bash
make doctor DOCTOR_GROUPS="clang debug"
```

<!-- SORTIE HÔTE : sortie de `make doctor` sur l'hôte Manjaro, avant et après installation -->

## 2. Socle : jalons 1 à 3 et 5 à 8 en GCC

```bash
sudo pacman -S --needed base-devel git bc cpio libelf openssl perl \
    gzip xz bzip2 tar curl gnupg file gawk coreutils diffutils qemu-system-x86
```

| Outil | Paquet | Pourquoi |
|---|---|---|
| `gcc`, `make`, `ld`, `flex`, `bison` | `base-devel` (gcc, make, binutils, flex, bison) | compilation du noyau et de BusyBox ; Kconfig a besoin de flex et bison |
| `bc` | `bc` | calcul de `kernel/timeconst.h` ; **absent** de `base-devel` |
| `gelf.h` | `libelf` | objtool, indispensable sur x86_64 |
| `openssl/opensslv.h` | `openssl` | outils de signature et de certificats compilés avec le noyau |
| `perl` | `perl` | plusieurs scripts de Kbuild |
| `git` | `git` | clone de stable.git, `git verify-tag` |
| `gpg` | `gnupg` | vérification du tag et des archives signées |
| `curl` | `curl` | téléchargement de BusyBox, des toolchains et de l'image Debian |
| `tar`, `bzip2`, `xz`, `gzip`, `cpio` | paquets du même nom | archives BusyBox (`.tar.bz2`) et toolchains (`.tar.xz`), initramfs (`cpio` + `gzip`) |
| `file`, `awk`, `sha256sum`, `timeout`, `diff` | `file`, `gawk`, `coreutils`, `diffutils` | contrôles des scripts, sommes, délai de `boot-test`, comparaison |
| `qemu-system-x86_64` | `qemu-system-x86` | démarrage de la VM (`make run`, `make boot-test`) ; voir aussi [Activer KVM](activer-kvm.md) |

BusyBox est lié statiquement : il a besoin de `libc.a`, fourni par le paquet `glibc` de Manjaro.

## 3. Groupes optionnels, par jalon

| Groupe | Commande | Jalon |
|---|---|---|
| `clang` | `sudo pacman -S --needed clang lld llvm` | jalon 4, variantes `clang-host-*`. `LLVM=1` appelle `ld.lld`, `llvm-ar`, `llvm-nm`, `llvm-objcopy` : le paquet `clang` seul ne les installe pas. |
| `debug` | `sudo pacman -S --needed gdb` | jalon 7, `make gdb` |
| `report` | `sudo pacman -S --needed python` | `make report` (kernel-hardening-checker) |
| `repro` | `sudo pacman -S --needed diffoscope` | jalon 5, pour analyser un écart signalé par `make verify-repro` |
| `btf` | `sudo pacman -S --needed pahole` | seulement si vous activez `CONFIG_DEBUG_INFO_BTF` (aucun fragment du projet ne le fait) |
| `dev` | `sudo pacman -S --needed bash-bats shellcheck python` | `make test` ; MkDocs s'installe avec pip, voir ci-dessous |

Les variantes `*-korg-*` (jalon 3) n'ont pas besoin du groupe `clang` : elles utilisent les toolchains kernel.org téléchargées par `make toolchains`.

## 4. Documentation (MkDocs)

Les versions sont bornées dans `docs/requirements.txt`. Installez-les dans un environnement virtuel ; `.venv/` est ignoré par git :

```bash
python -m venv .venv
.venv/bin/pip install -r docs/requirements.txt
.venv/bin/mkdocs build --strict
```
