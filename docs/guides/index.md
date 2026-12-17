# Guides pratiques

Des recettes courtes pour une tâche précise, une fois le principe compris : changer de variante, relancer un build, déboguer avec gdb, etc.

- [Installer les pré-requis de l'hôte](prerequis.md) : paquets Manjaro par jalon, et `make doctor` pour vérifier.
- [Activer KVM](activer-kvm.md) : module `kvm_amd`, groupe `kvm`, repli TCG.

## Choisir une variante

Une variante s'écrit `<compilateur>-<origine>-<profil>` et se passe à `make` par `VARIANT=` :

| Champ | Valeurs |
|---|---|
| compilateur | `gcc`, `clang` |
| origine | `host` (compilateur de l'hôte), `korg` (toolchain kernel.org) |
| profil | `base`, `hardened`, `kspp`, `debug`, `debian` |

Une variante mal saisie est refusée avant tout build, avec la liste des valeurs valides. Exemple : `VARIANT=gcc-hots-base` échoue au lieu de compiler.
