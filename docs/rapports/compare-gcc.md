# Comparaison gcc : kernel.org et Manjaro

Variantes comparées : `gcc-korg-hardened` (toolchain kernel.org) et `gcc-host-hardened` (compilateur de l'hôte), noyau `v7.3.9`.

## Différences de configuration

`<` : gcc-korg-hardened ; `>` : gcc-host-hardened.

```diff
> CONFIG_GCC_PLUGIN_LATENT_ENTROPY=y
> CONFIG_GCC_PLUGIN_STACKLEAK=y
> CONFIG_GCC_PLUGINS=y
> # CONFIG_KSTACK_ERASE_METRICS is not set
> # CONFIG_KSTACK_ERASE_RUNTIME_DISABLE is not set
> CONFIG_KSTACK_ERASE_TRACK_MIN_SIZE=100
> CONFIG_KSTACK_ERASE=y
> # CONFIG_RANDSTRUCT_FULL is not set
> # CONFIG_RANDSTRUCT_PERFORMANCE is not set
```

## Lignes volatiles

Versions et identité des outils : différentes par construction, listées à part.

```diff
< CONFIG_AS_VERSION=20285426
> CONFIG_AS_VERSION=24700
< CONFIG_CC_VERSION_TEXT="x86_64-linux-gcc (GCC) 16.2.0"
> CONFIG_CC_VERSION_TEXT="gcc (GCC) 16.2.1 20260810"
< CONFIG_GCC_VERSION=160200
> CONFIG_GCC_VERSION=160201
< CONFIG_LD_VERSION=20285426
> CONFIG_LD_VERSION=24700
```

## Taille (`size vmlinux`)

### gcc-korg-hardened

```
   text	   data	    bss	    dec	    hex	filename
31786059	8450294	1156796	41393149	2779bfd	build/gcc-korg-hardened/vmlinux
```

### gcc-host-hardened

```
   text	   data	    bss	    dec	    hex	filename
32252985	8454486	1157900	41865371	27ed09b	build/gcc-host-hardened/vmlinux
```

## Démarrage

| Variante | Résultat |
|---|---|
| gcc-korg-hardened | OK |
| gcc-host-hardened | OK |
