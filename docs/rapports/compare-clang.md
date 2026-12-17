# Comparaison clang : kernel.org et Manjaro

Variantes comparées : `clang-korg-hardened` (toolchain kernel.org) et `clang-host-hardened` (compilateur de l'hôte), noyau `v7.3.9`.

## Différences de configuration

`<` : clang-korg-hardened ; `>` : clang-host-hardened.

Aucune différence.

## Lignes volatiles

Versions et identité des outils : différentes par construction, listées à part.

```diff
< CONFIG_AS_VERSION=230108
> CONFIG_AS_VERSION=230105
< CONFIG_CC_VERSION_TEXT="ClangBuiltLinux clang version 23.1.8 (https://github.com/llvm/llvm-project.git 8bd1f7f0e77138b8a5a310dd1d74e74510aa32a3)"
< CONFIG_CLANG_VERSION=230108
> CONFIG_CC_VERSION_TEXT="clang version 23.1.5"
> CONFIG_CLANG_VERSION=230105
< CONFIG_LLD_VERSION=230108
> CONFIG_LLD_VERSION=230105
```

## Taille (`size vmlinux`)

### clang-korg-hardened

```
   text	   data	    bss	    dec	    hex	filename
33378589	8131565	 802816	42312970	285a50a	build/clang-korg-hardened/vmlinux
```

### clang-host-hardened

```
   text	   data	    bss	    dec	    hex	filename
33378589	8131565	 802816	42312970	285a50a	build/clang-host-hardened/vmlinux
```

## Démarrage

| Variante | Résultat |
|---|---|
| clang-korg-hardened | OK |
| clang-host-hardened | OK |
