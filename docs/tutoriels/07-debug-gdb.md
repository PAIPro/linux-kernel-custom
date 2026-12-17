# Jalon 7 : debug avec GDB

Ce jalon ajoute le profil `debug` (symboles DWARF5 complets, scripts gdb du noyau) et deux commandes : `make run MODE=--gdb` démarre la VM figée, `make gdb` s'y connecte. On suit ensuite le démarrage du noyau de `start_kernel` jusqu'à `run_init_process`. Le jalon 1 doit être atteint (BusyBox et initramfs construits).

## 1. Le profil debug

`configs/debug.config` s'ajoute à la base (pas de durcissement) :

```text
CONFIG_DEBUG_INFO_DWARF5=y
CONFIG_GDB_SCRIPTS=y
# CONFIG_DEBUG_INFO_REDUCED is not set
```

`DEBUG_INFO_DWARF5` est un membre du choix « Debug information » (`lib/Kconfig.debug`) qui sélectionne `DEBUG_INFO`. `GDB_SCRIPTS` crée, dans le répertoire de build, `vmlinux-gdb.py` et `scripts/gdb/` (les commandes `lx-*`) ; `DEBUG_INFO_REDUCED` doit rester désactivé, sinon `vmlinux-gdb.py` refuse de se charger. Pour ce profil, `scripts/build.sh` construit aussi la cible `scripts_gdb` : `make bzImage` seul ne crée pas ces scripts.

```bash
make build VARIANT=gcc-host-debug
ls -l build/gcc-host-debug/vmlinux build/gcc-host-debug/vmlinux-gdb.py
```

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] artefacts : build/gcc-host-debug/arch/x86/boot/bzImage et build/gcc-host-debug/vmlinux
-rwxr-xr-x 1 home home 435213904 17 déc.  17:06 build/gcc-host-debug/vmlinux
lrwxrwxrwx 1 home home        64 17 déc.  17:06 build/gcc-host-debug/vmlinux-gdb.py -> ~/Documents/git/linux-stable/scripts/gdb/vmlinux-gdb.py
```

## 2. Terminal 1 : la VM figée

```bash
make run VARIANT=gcc-host-debug MODE=--gdb
```

`run-vm.sh --gdb` ajoute `-gdb tcp:127.0.0.1:1234 -S` à QEMU (serveur gdb sur le port 1234, joignable depuis cette machine seulement, processeur arrêté avant la première instruction) et `nokaslr` à la ligne de commande du noyau. Sans `nokaslr`, KASLR (activé par défaut sur x86_64) déplace le noyau et les adresses de `vmlinux` ne correspondent plus à la mémoire. La console reste muette : QEMU attend gdb.

Sortie relevée sur l'hôte (extrait) :

```text
[paipro] + qemu-system-x86_64 -accel kvm -cpu host -m 1G -smp 2 -nographic -no-reboot -gdb tcp:127.0.0.1:1234 -S -kernel build/gcc-host-debug/arch/x86/boot/bzImage -initrd build/initramfs.cpio.gz -append console=ttyS0 panic=-1 nokaslr
```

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

Sortie relevée sur l'hôte (extrait) :

```text
Remote debugging using :1234
0x000000000000fff0 in ?? ()
Hardware assisted breakpoint 1 at 0xffffffff835cba90: file ./init/main.c, line 1001.
Continuing.

Thread 1 hit Breakpoint 1, start_kernel () at ./init/main.c:1001
1001	{
```

## 4. Les commandes lx-*

Une fois arrêté sur `start_kernel` :

```gdb
(gdb) lx-version
```

Sortie attendue : une ligne `Linux version 7.3.9-paipro-gcc …`.

Sortie relevée sur l'hôte (extrait) :

```text
(gdb) Linux version 7.3.9-paipro-gcc (paipro@linux-kernel-custom) (gcc (GCC) 16.2.1 20260810, GNU ld (GNU Binutils) 2.47) #1 SMP PREEMPT_DYNAMIC 2026-12-14T11:18:42+01:00
```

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

Sortie relevée sur l'hôte (extrait) :

```text
(gdb) #0  start_kernel () at ./init/main.c:1001
#1  0xffffffff835d7ea4 in x86_64_start_reservations (
    real_mode_data=real_mode_data@entry=0x14770 <error: Cannot access memory at address 0x14770>) at ./arch/x86/kernel/head64.c:310
#2  0xffffffff835d7fe1 in x86_64_start_kernel (
    real_mode_data=0x14770 <error: Cannot access memory at address 0x14770>)
    at ./arch/x86/kernel/head64.c:291
#3  0xffffffff812ab506 in secondary_startup_64 ()
    at ./arch/x86/kernel/head_64.S:418
(More stack frames follow...)
…
Thread 1 hit Breakpoint 2, rest_init () at ./init/main.c:695
695	{
(gdb) #0  rest_init () at ./init/main.c:695
#1  0xffffffff835cc2b5 in start_kernel () at ./init/main.c:1203
#2  0xffffffff835d7ea4 in x86_64_start_reservations (
    real_mode_data=real_mode_data@entry=0x14770 <error: Cannot access memory at address 0x14770>) at ./arch/x86/kernel/head64.c:310
(More stack frames follow...)
(gdb) Continuing.

Thread 1 hit Breakpoint 3, kernel_init (unused=0x0) at ./init/main.c:1568
1568	{
(gdb) #0  kernel_init (unused=0x0) at ./init/main.c:1568
#1  0xffffffff812bbde7 in ret_from_fork (prev=<optimized out>, 
    regs=0xffffc90000013f58, fn=0xffffffff8245d450 <kernel_init>, fn_arg=0x0)
    at ./arch/x86/kernel/process.c:158
#2  0xffffffff812781fa in ret_from_fork_asm ()
    at ./arch/x86/entry/entry_64.S:245
(More stack frames follow...)
(gdb) Continuing.

Thread 1 hit Breakpoint 4, run_init_process (
    init_filename=0xffffffff82c1bad0 "/init") at ./init/main.c:1489
1489		argv_init[0] = init_filename;
(gdb) init_filename = 0xffffffff82c1bad0 "/init"
(gdb) #0  run_init_process (init_filename=0xffffffff82c1bad0 "/init")
    at ./init/main.c:1489
#1  0xffffffff8245d4d8 in kernel_init (unused=<optimized out>)
    at ./init/main.c:1604
#2  0xffffffff812bbde7 in ret_from_fork (prev=<optimized out>, 
    regs=0xffffc90000013f58, fn=0xffffffff8245d450 <kernel_init>, fn_arg=0x0)
    at ./arch/x86/kernel/process.c:158
(More stack frames follow...)
```

On peut aussi interroger l'état du noyau à n'importe quel arrêt :

```gdb
(gdb) lx-cmdline
(gdb) lx-dmesg
(gdb) p jiffies
```

Sortie relevée sur l'hôte (extrait) :

```text
(gdb) console=ttyS0 panic=-1 nokaslr
(gdb) $1 = 4294667939
(gdb) [    0.000000] Linux version 7.3.9-paipro-gcc (paipro@linux-kernel-custom) (gcc (GCC) 16.2.1 20260810, GNU ld (GNU Binutils) 2.47) #1 SMP PREEMPT_DYNAMIC 2026-12-14T11:18:42+01:00
[    0.000000] Command line: console=ttyS0 panic=-1 nokaslr
```

Pour finir : `c` laisse la VM démarrer (marqueur `PAIPRO-BOOT-OK 7.3.9-paipro-gcc` dans le terminal 1), `quit` dans gdb puis `Ctrl-c` dans le terminal 1 si QEMU reste ouvert.

Sortie relevée sur l'hôte (extrait) :

```text
[    0.857059] Run /init as init process
PAIPRO-BOOT-OK 7.3.9-paipro-gcc
[    0.864900] reboot: Power down
```

## Si ça ne marche pas

- `make gdb` : « vmlinux introuvable » : `make build VARIANT=gcc-host-debug`.
- gdb ne s'arrête jamais sur `start_kernel` : la VM a démarré sans `nokaslr` (lancez bien `MODE=--gdb`), ou le point d'arrêt est logiciel (`break` au lieu de `hbreak`).
- « Connection refused » : le terminal 1 n'est pas lancé, ou un autre QEMU occupe le port 1234 (`GDB_PORT` ne change que le côté gdb ; QEMU reste sur 1234).
- Les sources ne s'affichent pas (`init/main.c: No such file`) : `KSRC` ne pointe pas sur le clone utilisé pour le build.
