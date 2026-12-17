# Clés de confiance

Les empreintes des clés qui signent les sources et les archives sont figées dans `keys/fingerprints.txt`. Aucune clé n'est acceptée sur la seule foi d'un serveur : l'empreinte doit figurer dans ce fichier.

## Format

Une empreinte par ligne :

```text
<EMPREINTE40> <rôle> # <nom> — source 2 : <url>
```

- `<EMPREINTE40>` : 40 hexadécimaux, sans espaces.
- `<rôle>` : `kernel`, `toolchain-gcc`, `toolchain-llvm`, `busybox` ou `debian`.
- Le commentaire nomme le propriétaire et donne la seconde source qui a servi à recouper l'empreinte.
- Une ligne dont le commentaire contient `À RECOUPER` est **active** (ses signatures sont acceptées) mais son empreinte n'a pas encore de seconde source indépendante. `verify_detached` affiche alors un avertissement à chaque vérification. Une fois l'empreinte confirmée, remplacez `À RECOUPER (…)` par l'URL de la seconde source.

## Confirmer les empreintes avant le premier usage

Ce fichier est la racine de confiance : une empreinte fausse ferait accepter une archive piégée. Avant le premier `make verify` et le premier `make busybox`, confirmez **toutes** les empreintes vous-même, par un canal différent de celui qui a servi à les écrire. Les commandes sont à l'[étape 0 du tutoriel du jalon 1](../tutoriels/01-premier-demarrage.md#0-confirmer-les-empreintes-de-confiance). En résumé :

| Rôle | Canaux à comparer |
|---|---|
| `kernel` | pgpkeys.git (`keys/<identifiant long>.asc`), WKD de kernel.org (`gpg --locate-external-keys`), keys.openpgp.org par adresse |
| `busybox` | `https://busybox.net/~vda/vda_pubkey.gpg` (`gpg --show-keys`) et un serveur de clés interrogé **par adresse** (keyserver.ubuntu.com) |
| `toolchain-gcc` | keys.openpgp.org (hors kernel.org), UID vérifié |

Toujours comparer l'empreinte complète (40 caractères). Interroger un serveur par l'empreinte elle-même ne prouve rien : il renvoie forcément une clé qui porte cette empreinte.

## Clés `kernel`

| Propriétaire | Empreinte | Recoupement |
|---|---|---|
| Greg Kroah-Hartman | `647F 2865 4894 E3BD 4571 99BE 38DB BDC8 6092 693E` | [kernel.org/doc/wot/gregkh](https://www.kernel.org/doc/wot/gregkh.html), [kernel.org/signature](https://kernel.org/signature.html) |
| Linus Torvalds | `ABAF 11C6 5A29 70B1 30AB E3C4 79BE 3E43 0041 1886` | [korg.docs.kernel.org/pgpkeys](https://korg.docs.kernel.org/pgpkeys.html), [kernel.org/doc/wot/torvalds](https://kernel.org/doc/wot/torvalds.html), [kernel.org/signature](https://kernel.org/signature.html) |

## Clé `busybox`

| Propriétaire | Empreinte | Recoupement |
|---|---|---|
| Denys Vlasenko | `C9E9 416F 76E6 10DB D09D 040F 47B7 0C55 ACC9 965B` | [liste busybox, fév. 2023](https://lists.busybox.net/pipermail/busybox/2023-February/090157.html), [PKGBUILD Arch Linux](https://gitlab.archlinux.org/archlinux/packaging/packages/busybox/-/blob/main/PKGBUILD) |

Les archives BusyBox sont vérifiées par `verify_detached` : signature détachée `.tar.bz2.sig` valide **et** empreinte de rôle `busybox`. Sinon l'archive est supprimée.

## Clés `toolchain-gcc` et `toolchain-llvm`

| Propriétaire | Empreinte | Recoupement |
|---|---|---|
| `toolchain-gcc` : Arnd Bergmann (GCC crosstool) | `88AF CD20 6B16 1195 7187 F16B 60AB 47FF C909 5227` | [kernel.org/pub/tools/crosstool](https://www.kernel.org/pub/tools/crosstool/) (identifiant long `0x60AB47FFC9095227`), [kernel.org/doc/wot/arnd](https://kernel.org/doc/wot/arnd.html) (empreinte complète) ; deux sources du même domaine, contrôle hôte conseillé sur [keys.openpgp.org](https://keys.openpgp.org/) |
| `toolchain-llvm` : Nathan Chancellor (LLVM kernel.org) | `2437 CB76 E544 CB6A B3D9 DFD3 9973 9260 CB6C B716` | WKD et pgpkeys.git de kernel.org ; [keys.openpgp.org](https://keys.openpgp.org/) et keyserver.ubuntu.com, hors kernel.org |

Un rôle par toolchain : la clé du GCC n'autorise pas une archive LLVM, ni l'inverse. Les archives sont vérifiées par `verify_detached … toolchain-<nom> xz` : la signature `.tar.sign` porte sur le tar **décompressé** (`xz -dc archive | gpg --verify archive.tar.sign -`). Les clés `toolchain-*` absentes du trousseau dédié sont importées depuis [pgpkeys.git](https://git.kernel.org/pub/scm/docs/kernel/pgpkeys.git) (`keys/<identifiant long>.asc`) ; seule l'empreinte figée fait foi.

## Rôle `debian` : aucune empreinte

| Propriétaire | Empreinte | Recoupement |
|---|---|---|
| signataire de `SHA512SUMS` des images cloud | **aucune : Debian ne signe pas ces images** | [en-tête du miroir cloud](https://ftp.gwdg.de/pub/debian/debian-cloud-image/cloud/HEADER.html), [fil du forum Debian](https://forums.debian.net/viewtopic.php?p=808510) ; détail dans le [tutoriel du jalon 8](../tutoriels/08-debian.md) |

Les clés « Debian CD signing key » de [debian.org/CD/verify](https://www.debian.org/CD/verify) signent les ISO, pas les images cloud : elles ne sont **pas** inscrites sous ce rôle. `scripts/debian-image.sh` accepte une signature de rôle `debian` si Debian en publie un jour une ; en attendant il exige `DEBIAN_SHA512` ou `DEBIAN_TRUST_TLS=1`.

## Trousseau dédié

Le trousseau GnuPG vit dans `.gnupg/` à la racine du dépôt (ignoré par git), surchargeable par `VERIFY_GNUPGHOME`. Le trousseau personnel n'est jamais utilisé : un `GNUPGHOME` exporté par l'utilisateur est ignoré. Les clés `kernel` sont importées par WKD (`torvalds@kernel.org`, `gregkh@kernel.org`) uniquement si elles manquent ; ensuite la vérification fonctionne hors ligne.

## Règle de vérification

`scripts/verify-sources.sh` accepte un tag seulement si `git verify-tag --raw` rapporte `VALIDSIG` avec la clé primaire figurant dans une ligne de rôle `kernel`. Une signature valide d'une autre clé est refusée (`empreinte non autorisée`). Le nom du tag doit aussi correspondre au nom signé dans l'objet tag : une référence locale pointant vers le tag signé d'une autre version est refusée.

Pour les signatures détachées (`verify_detached` : BusyBox, toolchains, Debian), une clé expirée ou révoquée est refusée si c'est **la clé qui a signé** ou sa clé primaire : lignes d'état `EXPKEYSIG`, `REVKEYSIG`, `EXPSIG`, puis contrôle par empreinte de l'état `e`/`r` dans le trousseau dédié. Une sous-clé expirée ou révoquée qui n'a pas servi (GnuPG émet alors `KEYEXPIRED` ou `KEYREVOKED` sans dire laquelle) n'entraîne pas de refus. Pour le tag du noyau, `git verify-tag` ne suffit pas : selon sa version (constaté avec 2.56.1), il réussit malgré une clé expirée. `verify-sources.sh` refuse donc lui-même les états `EXPKEYSIG`, `REVKEYSIG` et `EXPSIG`.
