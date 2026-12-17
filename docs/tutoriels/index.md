# Tutoriels

Le journal du projet, un tutoriel par jalon : on suit le pas à pas, on exécute, on observe.

- [Jalon 1 : premier démarrage](01-premier-demarrage.md) : sources signées, configuration, compilation, BusyBox, démarrage dans QEMU.
- [Jalon 2 : durcissement GCC](02-durcissement.md) : profil `hardened`, plugins GCC, rapports kernel-hardening-checker avant/après, graine fixe de latent_entropy.
- [Jalon 3 : toolchains de référence kernel.org](03-toolchains-reference.md) : GCC crosstool et LLVM kernel.org vérifiés par signature, variante `gcc-korg-hardened`.
- [Jalon 4 : variante Clang](04-clang.md) : kCFI, LTO thin et KSTACK_ERASE, variantes `clang-host-hardened` et `clang-korg-hardened`, comparaison avec GCC.
- [Jalon 5 : reproductibilité](05-reproductibilite.md) : double build, `verify-repro` (SHA-256 de `bzImage` et `vmlinux`), comparaison kernel.org / Manjaro, pourquoi deux compilateurs divergent.
- [Jalon 6 : profil KSPP](06-kspp.md) : `configs/kspp.config`, options KSPP retenues ou refusées et pourquoi, variantes `gcc-korg-kspp` et `clang-korg-kspp`, écart final des rapports.
- [Jalon 7 : debug avec GDB](07-debug-gdb.md) : variante `gcc-host-debug`, `make run MODE=--gdb`, `make gdb`, session de `start_kernel` à `run_init_process`.
- [Jalon 8 : Debian nocloud](08-debian.md) : image Debian vérifiée, `make run-debian`, options relâchées dans `debian.config` avec leur raison.
