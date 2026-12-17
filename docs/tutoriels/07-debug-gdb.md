# Jalon 7 : debug avec GDB

Ce jalon ajoute le profil `debug` (symboles DWARF5 complets, scripts gdb du noyau) et deux commandes : `make run MODE=--gdb` démarre la VM figée, `make gdb` s'y connecte. On suit ensuite le démarrage du noyau de `start_kernel` jusqu'à `run_init_process`. Le jalon 1 doit être atteint (BusyBox et initramfs construits).

!!! note "Sorties à compléter"
    Les blocs `SORTIE HÔTE` sont à remplacer par les vraies sorties de votre machine ; aucune n'est inventée ici.

## 1. Le profil debug

`configs/debug.config` s'ajoute à la base (pas de durcissement) :

```text
CONFIG_DEBUG_INFO_DWARF5=y
CONFIG_GDB_SCRIPTS=y
# CONFIG_DEBUG_INFO_REDUCED is not set
```

`DEBUG_INFO_DWARF5` est un membre du choix « Debug information » (`lib/Kconfig.debug`) qui sélectionne `DEBUG_INFO`. `GDB_SCRIPTS` crée, dans le répertoire de build, `vmlinux-gdb.py` et `scripts/gdb/` (les commandes `lx-*`) ; `DEBUG_INFO_REDUCED` doit rester désactivé, sinon `vmlinux-gdb.py` refuse de se charger.

```bash
make build VARIANT=gcc-host-debug
ls -l build/gcc-host-debug/vmlinux build/gcc-host-debug/vmlinux-gdb.py
```

<!-- SORTIE HÔTE : fin de `make build VARIANT=gcc-host-debug` et `ls -l` ci-dessus (vmlinux-gdb.py = lien symbolique vers $KSRC/scripts/gdb/) -->

## 2. Terminal 1 : la VM figée

```bash
make run VARIANT=gcc-host-debug MODE=--gdb
```

`run-vm.sh --gdb` ajoute `-s -S` à QEMU (serveur gdb sur le port 1234, processeur arrêté avant la première instruction) et `nokaslr` à la ligne de commande du noyau. Sans `nokaslr`, KASLR (activé par défaut sur x86_64) déplace le noyau et les adresses de `vmlinux` ne correspondent plus à la mémoire. La console reste muette : QEMU attend gdb.

<!-- SORTIE HÔTE : ligne `+ qemu-system-x86_64 … -s -S … nokaslr` affichée par `make run` -->

## 3. Terminal 2 : gdb

```bash
make gdb VARIANT=gcc-host-debug
```

La commande exécutée est :

```text
gdb -iex "add-auto-load-safe-path build/gcc-host-debug" build/gcc-host-debug/vmlinux \
    -ex "directory $KSRC" -ex "directory build/gcc-host-debug" \
    -ex 'target remote :1234' -ex 'hbreak start_kernel' -ex c
```

- **`-iex` avant le fichier** : `-iex` s'exécute avant le chargement de `vmlinux`, `-ex` après. L'autorisation d'auto-chargement doit être déjà donnée quand gdb cherche `vmlinux-gdb.py`, sinon il l'ignore avec un avertissement et les `lx-*` n'existent pas. Le chemin autorisé est le répertoire de **build** (`O=`), là où `GDB_SCRIPTS` crée le lien.
- **`directory $KSRC`** : le build est reproductible (`-ffile-prefix-map=$KSRC=.`), donc les chemins du DWARF sont relatifs (`init/main.c`). gdb les cherche dans `$KSRC`. `set substitute-path` ne servirait à rien : il réécrit un préfixe, et ce préfixe est `.`. Le second `directory` (le répertoire de build) couvre les fichiers générés, comme `include/generated/…`.
- **`hbreak`** : point d'arrêt matériel, parce que QEMU est figé avant le chargement du noyau en mémoire ; un point d'arrêt logiciel écrirait dans une RAM pas encore remplie.

<!-- SORTIE HÔTE : sortie de gdb jusqu'à « Breakpoint 1, start_kernel () at init/main.c:… » -->

## 4. Les commandes lx-*

Une fois arrêté sur `start_kernel` :

```gdb
(gdb) lx-version
```

Sortie attendue : une ligne `Linux version 7.3.9-paipro-gcc …`.

<!-- SORTIE HÔTE : `lx-version` -->

Si gdb répond `Undefined command: "lx-version"`, l'auto-chargement a été refusé : relire le message `auto-load` au lancement.

## 5. De start_kernel à run_init_process

On pose des points d'arrêt sur les jalons du démarrage, puis on avance de l'un à l'autre :

```gdb
(gdb) bt
(gdb) hbreak rest_init
(gdb) hbreak kernel_init
(gdb) hbreak run_init_process
(gdb) c
(gdb) bt
(gdb) c
(gdb) bt
(gdb) c
(gdb) info args
(gdb) bt
```

`start_kernel` initialise le cœur du noyau puis appelle `rest_init`, qui crée le thread `kernel_init` ; celui-ci termine l'initialisation, puis `run_init_process` lance `/init` (le script de l'initramfs BusyBox). L'argument de `run_init_process` est le chemin de l'exécutable.

<!-- SORTIE HÔTE : `bt` à start_kernel, puis à rest_init, kernel_init, et `info args` + `bt` à run_init_process (l'argument doit être "/init") -->

On peut aussi interroger l'état du noyau à n'importe quel arrêt :

```gdb
(gdb) lx-cmdline
(gdb) lx-dmesg
(gdb) p jiffies
```

<!-- SORTIE HÔTE : `lx-cmdline` (doit contenir `nokaslr`) et `lx-dmesg` à run_init_process -->

Pour finir : `c` laisse la VM démarrer (marqueur `PAIPRO-BOOT-OK 7.3.9-paipro-gcc` dans le terminal 1), `quit` dans gdb puis `Ctrl-c` dans le terminal 1 si QEMU reste ouvert.

<!-- SORTIE HÔTE : fin de la console du terminal 1 après `c` -->

## Si ça ne marche pas

- `make gdb` : « vmlinux introuvable » : `make build VARIANT=gcc-host-debug`.
- gdb ne s'arrête jamais sur `start_kernel` : la VM a démarré sans `nokaslr` (lancez bien `MODE=--gdb`), ou le point d'arrêt est logiciel (`break` au lieu de `hbreak`).
- « Connection refused » : le terminal 1 n'est pas lancé, ou un autre QEMU occupe le port 1234 (`GDB_PORT` ne change que le côté gdb ; QEMU reste sur 1234 avec `-s`).
- Les sources ne s'affichent pas (`init/main.c: No such file`) : `KSRC` ne pointe pas sur le clone utilisé pour le build.
