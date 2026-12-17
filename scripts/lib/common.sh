#!/usr/bin/env bash
# shellcheck disable=SC2034  # variables consommées par les scripts qui sourcent ce fichier
## @file common.sh
## @brief Bibliothèque commune des scripts de linux-kernel-custom.
## @desc Ce fichier est **sourcé** (`source scripts/lib/common.sh`), jamais exécuté.
## Il ne positionne pas `set -euo pipefail` : c'est au script appelant de le faire
## avant de le sourcer, pour ne pas modifier les options d'un shell qui n'est pas le sien.
## @desc Une variante s'écrit `<compilateur>-<origine>-<profil>`, par exemple `gcc-host-base`.
## @env KSRC Clone complet de stable.git (défaut : `$HOME/Documents/git/linux-stable`).
## @env REPO_ROOT Racine du dépôt, déduite de l'emplacement de ce fichier (lecture seule en pratique).
## @env BUILD_ROOT Racine des builds, `$REPO_ROOT/build` ; chaque variante y a son répertoire.
## @env KERNEL_TAG Tag stable figé, lu dans le fichier `KERNEL_VERSION`.
## @env TOOLCHAINS_FILE Versions figées des outils externes (défaut : `$REPO_ROOT/TOOLCHAINS`).
## @env TOOLCHAINS_DIR Toolchains kernel.org installées (défaut : `$REPO_ROOT/toolchains`, ignoré par git).
## @license GPL-2.0-only

# Garde : sourcer deux fois ne doit rien casser, mais inutile de tout refaire.
[[ -n "${_PAIPRO_COMMON_LOADED:-}" ]] && return 0
_PAIPRO_COMMON_LOADED=1

# --- Variables communes -------------------------------------------------------

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
KSRC="${KSRC:-$HOME/Documents/git/linux-stable}"
BUILD_ROOT="$REPO_ROOT/build"
KERNEL_TAG="$(cat "$REPO_ROOT/KERNEL_VERSION")"

# Valeurs autorisées pour chaque champ d'une variante.
VARIANT_CCS=(gcc clang)
VARIANT_ORIGINS=(host korg)
VARIANT_PROFILES=(base hardened kspp debug debian)

# --- Journalisation et exécution ---------------------------------------------

## @function log(msg...)
## @function-brief Écrit un message sur stderr, préfixé par `[paipro]`.
## @function-argument msg Texte du message (les arguments sont joints par des espaces).
## @function-stderr Le message préfixé.
log() {
  printf '[paipro] %s\n' "$*" >&2
}

## @function die(msg...)
## @function-brief Affiche un message d'erreur puis termine le script avec le code 1.
## @function-argument msg Texte du message.
## @function-return 1 Toujours.
## @function-seealso log
die() {
  log "$@"
  exit 1
}

## @function run(cmd...)
## @function-brief Affiche la commande précédée de `+ `, puis l'exécute.
## @function-argument cmd Commande et ses arguments.
## @function-return N Le code de retour de la commande exécutée.
## @function-seealso log
run() {
  log "+ $*"
  "$@"
}

# --- Variantes ----------------------------------------------------------------

# _in_list <valeur> <élément...> : succès si la valeur figure dans la liste.
_in_list() {
  local needle="$1" item
  shift
  for item in "$@"; do
    [[ "$item" == "$needle" ]] && return 0
  done
  return 1
}

## @function variant_parse(variante)
## @function-brief Décompose une variante `<compilateur>-<origine>-<profil>` et exporte ses trois champs.
## @function-description Exporte `VARIANT_CC` (`gcc` ou `clang`), `VARIANT_ORIGIN` (`host` ou `korg`)
## et `VARIANT_PROFILE` (`base`, `hardened`, `kspp`, `debug` ou `debian`).
## Une variante mal saisie arrête le script par `die`, avec la liste des valeurs valides :
## aucun build n'est lancé.
## @function-argument variante Nom de la variante, par exemple `clang-korg-hardened`.
## @function-return 0 La variante est valide.
## @function-return 1 La variante est invalide (via `die`).
## @function-seealso die
variant_parse() {
  local variant="${1:-}" cc origin profile
  local valid="valeurs valides : compilateur = ${VARIANT_CCS[*]} ; origine = ${VARIANT_ORIGINS[*]} ; profil = ${VARIANT_PROFILES[*]}"

  # Trois champs non vides en minuscules, séparés par des tirets : refuse le
  # tiret final, les champs en trop et toute saisie sur plusieurs lignes.
  [[ "$variant" =~ ^[a-z]+-[a-z]+-[a-z]+$ ]] \
    || die "variante '$variant' invalide : format attendu <compilateur>-<origine>-<profil> ; $valid"
  IFS=- read -r cc origin profile <<<"$variant"
  _in_list "$cc" "${VARIANT_CCS[@]}" \
    || die "compilateur '$cc' inconnu dans '$variant' ; $valid"
  _in_list "$origin" "${VARIANT_ORIGINS[@]}" \
    || die "origine '$origin' inconnue dans '$variant' ; $valid"
  _in_list "$profile" "${VARIANT_PROFILES[@]}" \
    || die "profil '$profile' inconnu dans '$variant' ; $valid"

  export VARIANT_CC="$cc" VARIANT_ORIGIN="$origin" VARIANT_PROFILE="$profile"
}

# --- Fragments de configuration ----------------------------------------------

# _ksrc_fragment <nom> : chemin d'un fragment livré avec le noyau (kernel/configs ou
# arch/x86/configs). Si aucun n'existe, renvoie le premier candidat (configure.sh le signale).
_ksrc_fragment() {
  local name="$1" dir
  for dir in kernel/configs arch/x86/configs; do
    if [[ -f "$KSRC/$dir/$name" ]]; then
      printf '%s\n' "$KSRC/$dir/$name"
      return 0
    fi
  done
  printf '%s\n' "$KSRC/kernel/configs/$name"
}

## @function fragments_for_profile(compilateur, origine, profil)
## @function-brief Affiche, un par ligne et dans l'ordre de fusion, les fragments de config d'un profil.
## @function-description Les profils sont cumulatifs : `base` = `kvm_guest.config` + `configs/common.config` ;
## `hardened` = base + `kernel/configs/hardening.config` + `arch/x86/configs/hardening.config`
## (comme `make hardening.config` sur x86) + `configs/hardening-gcc.config` (gcc) ou
## `configs/clang.config` (clang) ; `kspp` = hardened + `configs/kspp.config` ; `debug` = base +
## `configs/debug.config` ; `debian` = kspp + `configs/debian.config`.
## Pour `gcc` + `korg`, `configs/hardening-gcc.config` n'est inclus que si `korg_has_plugins` réussit ;
## sinon il est omis et la raison est journalisée (la référence GCC kernel.org reste sans plugins).
## Les chemins sont renvoyés même si le fichier n'existe pas encore :
## c'est `configure.sh` qui refuse un fragment manquant.
## @function-argument compilateur `gcc` ou `clang`.
## @function-argument origine `host` ou `korg`.
## @function-argument profil `base`, `hardened`, `kspp`, `debug` ou `debian`.
## @function-stdout Les chemins des fragments.
## @function-return 1 Profil inconnu.
fragments_for_profile() {
  local cc="${1:?compilateur}" origin="${2:?origine}" profile="${3:?profil}"
  local -a frags=()
  _in_list "$profile" "${VARIANT_PROFILES[@]}" || die "profil '$profile' inconnu"
  frags+=("$(_ksrc_fragment kvm_guest.config)" "$REPO_ROOT/configs/common.config")
  case "$profile" in
    debug) frags+=("$REPO_ROOT/configs/debug.config") ;;
    hardened | kspp | debian)
      # Comme `make hardening.config` sur x86 : la partie commune puis la partie propre à x86.
      frags+=("$KSRC/kernel/configs/hardening.config" "$KSRC/arch/x86/configs/hardening.config")
      if [[ "$cc" == clang ]]; then
        frags+=("$REPO_ROOT/configs/clang.config")
      elif [[ "$origin" != korg ]] || ! declare -F korg_has_plugins >/dev/null || korg_has_plugins; then
        frags+=("$REPO_ROOT/configs/hardening-gcc.config")
      else
        log "gcc kernel.org sans plugins : fragment hardening-gcc omis (la référence GCC kernel.org reste sans plugins)"
      fi
      [[ "$profile" == hardened ]] || frags+=("$REPO_ROOT/configs/kspp.config")
      [[ "$profile" != debian ]] || frags+=("$REPO_ROOT/configs/debian.config")
      ;;
  esac
  printf '%s\n' "${frags[@]}"
}

## @function config_unapplied(config, fragment...)
## @function-brief Liste les options demandées par les fragments et absentes du `.config` final.
## @function-description Les fragments sont lus dans l'ordre ; la dernière valeur d'une option l'emporte
## (un fragment ultérieur peut en surcharger un autre sans avertissement). `CONFIG_X=n` est
## normalisé en `# CONFIG_X is not set`, forme que Kconfig écrit après `olddefconfig`.
## @function-argument config Le `.config` final.
## @function-argument fragment Fragments, dans l'ordre de fusion.
## @function-stdout Une option par ligne (nom de l'option).
config_unapplied() {
  local cfg="$1" line opt
  shift
  local -A want=()
  local -a order=()
  while IFS= read -r line; do
    if [[ "$line" =~ ^(CONFIG_[A-Za-z0-9_]+)=n$ ]]; then
      opt="${BASH_REMATCH[1]}"
      line="# $opt is not set"
    elif [[ "$line" =~ ^(CONFIG_[A-Za-z0-9_]+)= || "$line" =~ ^#\ (CONFIG_[A-Za-z0-9_]+)\ is\ not\ set$ ]]; then
      opt="${BASH_REMATCH[1]}"
    else
      continue
    fi
    [[ -n "${want[$opt]+x}" ]] || order+=("$opt")
    want[$opt]="$line"
  done < <(cat "$@")
  for opt in "${order[@]}"; do
    grep -qxF -- "${want[$opt]}" "$cfg" || printf '%s\n' "$opt"
  done
}

# --- Toolchains kernel.org ---------------------------------------------------

# Noms acceptés dans TOOLCHAINS et sous toolchains/.
TOOLCHAIN_NAMES=(gcc llvm)

## @function toolchain_version(nom)
## @function-brief Affiche la version figée d'une toolchain kernel.org, lue dans `TOOLCHAINS`.
## @function-description Lit la ligne `<nom>=<version>` de `$TOOLCHAINS_FILE` (défaut : `TOOLCHAINS`).
## La version doit être de la forme `X.Y.Z` (chiffres et points) : elle entre dans des chemins et des URL.
## @function-argument nom `llvm` ou `gcc`.
## @env TOOLCHAINS_FILE Fichier des versions figées.
## @function-stdout La version, par exemple `16.2.0`.
## @function-return 1 Nom inconnu, ligne absente ou version mal formée (via `die`).
toolchain_version() {
  local name="${1:?nom}" file="${TOOLCHAINS_FILE:-$REPO_ROOT/TOOLCHAINS}" v
  _in_list "$name" "${TOOLCHAIN_NAMES[@]}" \
    || die "toolchain '$name' inconnue ; valeurs valides : ${TOOLCHAIN_NAMES[*]}"
  [[ -f "$file" ]] || die "fichier des versions introuvable : $file"
  v="$(awk -F= -v n="$name" '$1 == n {v = $2} END {print v}' "$file")"
  [[ "$v" =~ ^[0-9]+(\.[0-9]+)+$ ]] \
    || die "ligne $name=<version> absente ou invalide dans $file (lu : '$v')"
  printf '%s\n' "$v"
}

## @function korg_toolchain_dir(nom)
## @function-brief Affiche le répertoire d'installation d'une toolchain kernel.org : `toolchains/<nom>-<version>`.
## @function-argument nom `llvm` ou `gcc`.
## @env TOOLCHAINS_DIR Racine des toolchains (défaut : `$REPO_ROOT/toolchains`).
## @function-stdout Le chemin absolu, par exemple `…/toolchains/gcc-16.2.0`.
## @function-seealso toolchain_version
korg_toolchain_dir() {
  local name="${1:?nom}" v
  v="$(toolchain_version "$name")" || return 1
  printf '%s\n' "${TOOLCHAINS_DIR:-$REPO_ROOT/toolchains}/$name-$v"
}

## @function korg_has_plugins()
## @function-brief Réussit si le GCC kernel.org peut construire les plugins GCC du noyau.
## @function-description Si `KORG_HAS_PLUGINS` vaut `0` ou `1` (tests), cette valeur fait foi.
## Sinon : `toolchains/gcc-<v>/bin/x86_64-linux-gcc -print-file-name=plugin` doit renvoyer un
## répertoire existant contenant `include/plugin-version.h`, le critère même de Kconfig pour
## `CONFIG_GCC_PLUGINS` (GCC renvoie le mot `plugin` tel quel quand il n'a pas de répertoire de plugins).
## En cas d'échec, `fragments_for_profile` omet `configs/hardening-gcc.config` : la référence
## GCC kernel.org reste alors sans plugins (spec).
## @env KORG_HAS_PLUGINS `0` ou `1` pour forcer le résultat ; toute autre valeur non vide est refusée.
## @function-stderr La raison d'un échec.
## @function-return 0 Plugins utilisables.
## @function-return 1 GCC kernel.org absent ou sans en-têtes de plugins.
## @function-seealso fragments_for_profile
korg_has_plugins() {
  local gcc dir
  case "${KORG_HAS_PLUGINS:-}" in
    1) return 0 ;;
    0) log "KORG_HAS_PLUGINS=0 : plugins GCC kernel.org considérés absents"; return 1 ;;
    '') ;;
    *) die "KORG_HAS_PLUGINS='$KORG_HAS_PLUGINS' invalide : 0 ou 1 attendu" ;;
  esac
  gcc="$(korg_toolchain_dir gcc)/bin/x86_64-linux-gcc" || return 1
  if [[ ! -x "$gcc" ]]; then
    log "$gcc absent : plugins GCC kernel.org indisponibles (lancez : make toolchains)"
    return 1
  fi
  dir="$("$gcc" -print-file-name=plugin 2>/dev/null)" || dir=""
  if [[ "$dir" != /* || ! -f "$dir/include/plugin-version.h" ]]; then
    log "$gcc -print-file-name=plugin → '$dir' : pas d'en-têtes de plugins (include/plugin-version.h)"
    return 1
  fi
  return 0
}

# --- QEMU ---------------------------------------------------------------------

## @function qemu_accel()
## @function-brief Choisit l'accélérateur QEMU : `kvm` si `/dev/kvm` est utilisable, sinon `tcg`.
## @function-description `kvm` n'est choisi que si le périphérique existe **et** est lisible et inscriptible
## par l'utilisateur courant. Sinon repli sur `tcg` (émulation logicielle, bien plus lente) avec la raison
## sur stderr : périphérique absent (charger `kvm_amd`) ou droits insuffisants (groupe `kvm`).
## Voir le guide « Activer KVM ».
## @env KVM_DEV Périphérique testé (défaut : `/dev/kvm`) ; surchargeable pour les tests.
## @function-stdout `kvm` ou `tcg`.
## @function-stderr La raison du repli sur `tcg`.
qemu_accel() {
  local dev="${KVM_DEV:-/dev/kvm}"
  if [[ ! -e "$dev" ]]; then
    log "$dev absent : repli sur TCG (lent). Chargez le module : sudo modprobe kvm_amd (voir docs/guides/activer-kvm.md)"
    echo tcg
  elif [[ ! -r "$dev" || ! -w "$dev" ]]; then
    log "$dev présent mais inaccessible : repli sur TCG (lent). Ajoutez votre utilisateur au groupe kvm : sudo usermod -aG kvm \$USER, puis rouvrez la session"
    echo tcg
  else
    echo kvm
  fi
}

## @function qemu_build_cmd(variante, accel, extra_append...)
## @function-brief Construit la ligne de commande QEMU dans le tableau global `QEMU_CMD`.
## @function-description Point unique de construction de la commande, partagé par `run-vm.sh` et `boot-test.sh` :
## `qemu-system-x86_64 -accel <accel> -m 1G -smp 2 -nographic -no-reboot -kernel <bzImage> -initrd <initramfs>
## -append "console=ttyS0 panic=-1 <extra>"`. Sous `kvm`, `-cpu host` ; sous `tcg`, `-cpu max`.
## Si `QEMU_GDB=1`, QEMU reçoit en plus `-gdb tcp:127.0.0.1:1234 -S` (serveur gdb sur `127.0.0.1:1234`, CPU arrêté au démarrage) et
## la ligne de commande du noyau `nokaslr` (sans lui, KASLR décale `start_kernel` et les points d'arrêt
## matériels posés sur les adresses de `vmlinux` manquent leur cible).
## Si `QEMU_DEBIAN=1`, l'initramfs est remplacé par l'image de travail Debian : pas de `-initrd`,
## `-drive file=<image>,if=virtio,format=qcow2` et `root=$DEBIAN_ROOT rw` ajouté à la ligne de commande
## (le noyau monte la partition racine de l'image, puis systemd démarre).
## @env QEMU_GDB `1` active le mode gdb (défaut : `0`) ; `run-vm.sh --gdb` le positionne, `boot-test.sh` le force à `0`.
## @env QEMU_BIN Binaire QEMU (défaut : `qemu-system-x86_64`) ; surchargeable pour les tests.
## @env BUILD_DIR Répertoire de build de la variante (défaut : `$BUILD_ROOT/<variante>`).
## @env INITRAMFS_OUT Initramfs (défaut : `$BUILD_ROOT/initramfs.cpio.gz`).
## @env QEMU_DEBIAN `1` démarre l'image Debian au lieu de l'initramfs (défaut : `0`) ; `run-vm.sh --debian` le positionne, `boot-test.sh` le force à `0`.
## @env DEBIAN_IMAGE_OUT Image de travail Debian (défaut : `$BUILD_ROOT/debian.qcow2`).
## @env DEBIAN_ROOT Partition racine vue par l'invité (défaut : `/dev/vda1`) ; à confirmer sur l'image (voir le tutoriel 08).
## @function-argument variante Variante déjà validée par `variant_parse`.
## @function-argument accel `kvm` ou `tcg`.
## @function-argument extra_append Mots ajoutés à la ligne de commande du noyau.
## @function-return 1 bzImage, initramfs (ou image Debian avec `QEMU_DEBIAN=1`) absent (via `die`, avec la commande `make` à lancer),
## ou binaire QEMU introuvable (via `die`, avec le paquet à installer).
qemu_build_cmd() {
  local variant="${1:?variante}" accel="${2:?accel}" kernel cpu=max
  local -a gdb_args=() boot_args=()
  shift 2
  kernel="${BUILD_DIR:-$BUILD_ROOT/$variant}/arch/x86/boot/bzImage"
  [[ -f "$kernel" ]] || die "noyau introuvable : $kernel (lancez : make build VARIANT=$variant)"
  if [[ "${QEMU_DEBIAN:-0}" == 1 ]]; then
    local disk="${DEBIAN_IMAGE_OUT:-$BUILD_ROOT/debian.qcow2}"
    [[ -f "$disk" ]] || die "image Debian introuvable : $disk (lancez : make debian-image)"
    boot_args=(-drive "file=${disk//,/,,},if=virtio,format=qcow2")  # « , » doublée : séparateur des options QEMU
    set -- "root=${DEBIAN_ROOT:-/dev/vda1}" rw "$@"
  else
    local initrd="${INITRAMFS_OUT:-$BUILD_ROOT/initramfs.cpio.gz}"
    [[ -f "$initrd" ]] || die "initramfs introuvable : $initrd (lancez : make initramfs)"
    boot_args=(-initrd "$initrd")
  fi
  [[ "$accel" != kvm ]] || cpu=host
  if [[ "${QEMU_GDB:-0}" == 1 ]]; then
    # Pas de « -s » : il ouvrirait le serveur gdb, sans authentification, sur toutes les interfaces.
    gdb_args=(-gdb tcp:127.0.0.1:1234 -S)
    set -- nokaslr "$@"
  fi
  command -v "${QEMU_BIN:-qemu-system-x86_64}" >/dev/null 2>&1 \
    || die "QEMU introuvable : ${QEMU_BIN:-qemu-system-x86_64} (paquet Manjaro : qemu-system-x86 ; voir make doctor)"
  QEMU_CMD=("${QEMU_BIN:-qemu-system-x86_64}" -accel "$accel" -cpu "$cpu" -m 1G -smp 2
    -nographic -no-reboot "${gdb_args[@]}" -kernel "$kernel" "${boot_args[@]}"
    -append "console=ttyS0 panic=-1${*:+ $*}")
}

# --- Arbre source lié au tag vérifié ------------------------------------------

## @function ksrc_require_tag()
## @function-brief Refuse de continuer si `$KSRC` n'est pas exactement le tag vérifié, sans modification.
## @function-description `verify-sources.sh` vérifie la signature de l'**objet** tag ; ce n'est pas ce
## que Kbuild compile, qui lit l'arbre de travail. Cette fonction ferme l'écart : `HEAD` doit être le
## commit de `refs/tags/$KERNEL_TAG` et `git status --porcelain` doit être vide (aucun fichier suivi
## modifié, aucun fichier non suivi : les builds sont hors arbre, rien ne doit apparaître dans le clone).
## Chaque refus donne la commande qui remet le clone dans l'état attendu
## (`git -C $KSRC checkout --detach $KERNEL_TAG`, fait aussi par `make fetch`).
## Appelée par `build.sh` (après `verify-sources.sh`), `configure.sh` et `make menuconfig`.
## @env KSRC Clone de stable.git.
## @env KERNEL_TAG Tag figé.
## @function-return 0 `HEAD` = commit du tag et arbre propre.
## @function-return 1 Tag absent, `HEAD` ailleurs ou arbre modifié (via `die`).
ksrc_require_tag() {
  local head want
  want="$(git -C "$KSRC" rev-parse -q --verify "refs/tags/$KERNEL_TAG^{commit}" 2>/dev/null)" \
    || die "tag $KERNEL_TAG introuvable dans $KSRC (lancez : make fetch)"
  head="$(git -C "$KSRC" rev-parse -q --verify HEAD 2>/dev/null)" || head="aucun"
  [[ "$head" == "$want" ]] \
    || die "$KSRC : HEAD ($head) n'est pas le commit du tag $KERNEL_TAG ($want) ; aucun build. Corrigez avec : git -C $KSRC checkout --detach $KERNEL_TAG"
  [[ -z "$(git -C "$KSRC" status --porcelain 2>/dev/null)" ]] \
    || die "$KSRC : arbre de travail modifié (git status --porcelain non vide) ; aucun build. Inspectez avec : git -C $KSRC status ; mettez de côté avec : git -C $KSRC stash --include-untracked ; puis : git -C $KSRC checkout --detach $KERNEL_TAG"
}

# --- Environnement de build ---------------------------------------------------

## @function latent_entropy_seed([tag])
## @function-brief Affiche la graine fixe du plugin GCC latent_entropy, dérivée du tag.
## @function-description Valeur = `0x` suivi des 16 premiers chiffres hexadécimaux de
## `sha256(tag)` (le tag sans fin de ligne, comme `printf '%s' v7.3.9 | sha256sum`), soit 64 bits :
## GCC lit `-frandom-seed=<val>` avec `strtoul(val, &fin, 0)`, un `unsigned long` de 64 bits sur x86_64.
## Une graine nulle ramènerait le plugin sur `/dev/urandom` : elle est refusée.
## Pour `v7.3.9` : `0xd3b0d8be1bfc834e`.
## @function-argument tag Tag du noyau (défaut : `$KERNEL_TAG`).
## @function-stdout La graine, par exemple `0xd3b0d8be1bfc834e`.
## @function-return 1 Graine nulle (via `die`).
latent_entropy_seed() {
  local tag="${1:-$KERNEL_TAG}" hex
  hex="$(printf '%s' "$tag" | sha256sum)"
  hex="${hex:0:16}"
  [[ "$hex" =~ [1-9a-f] ]] || die "graine latent_entropy nulle pour '$tag'"
  printf '0x%s\n' "$hex"
}

## @function repro_env()
## @function-brief Exporte l'environnement de build reproductible.
## @function-description `KBUILD_BUILD_TIMESTAMP` = date ISO du commit du tag `$KERNEL_TAG` (et non l'heure
## courante), `KBUILD_BUILD_USER=paipro`, `KBUILD_BUILD_HOST=linux-kernel-custom` et
## `KCFLAGS` et `KAFLAGS` avec `-ffile-prefix-map` pour les chemins du source et du répertoire de build
## (`KAFLAGS` pour les fichiers assembleur `.S`, que `KCFLAGS` ne couvre pas ; voir
## `Documentation/kbuild/reproducible-builds.rst`), et `KBUILD_BUILD_VERSION=1` : sans lui, le compteur
## `#N` de `/proc/version` (fichier `.version`) s'incrémente à chaque build dans un même répertoire.
## @function-description Pour `VARIANT_CC=gcc`, `KCFLAGS` reçoit en plus `-frandom-seed=<graine>`
## (voir `latent_entropy_seed`). Le plugin `latent_entropy` appelle `get_random_seed(true)` de GCC :
## cette fonction renvoie la valeur de `-frandom-seed` si elle est donnée, sinon 0, et à 0 le plugin
## tire ses constantes dans `/dev/urandom` (build non reproductible). Coût : les constantes injectées
## deviennent publiques (calculables depuis le tag). Sans effet si le plugin n'est pas activé.
## @env BUILD_DIR Répertoire de build (obligatoire).
## @env VARIANT_CC Positionné par `variant_parse` ; `gcc` ajoute la graine latent_entropy.
## @function-return 1 Le tag est introuvable dans `$KSRC` (via `die`).
## @function-seealso latent_entropy_seed
repro_env() {
  : "${BUILD_DIR:?BUILD_DIR non défini}"
  local ts
  ts="$(git -C "$KSRC" log -1 --format=%cI "$KERNEL_TAG^{commit}" 2>/dev/null)" \
    || die "tag '$KERNEL_TAG' introuvable dans $KSRC (lancez : make fetch)"
  export KBUILD_BUILD_TIMESTAMP="$ts"
  export KBUILD_BUILD_USER=paipro
  export KBUILD_BUILD_HOST=linux-kernel-custom
  export KBUILD_BUILD_VERSION=1
  # Kbuild compile avec les chemins résolus (realpath) de srctree et objtree : un préfixe
  # passant par un lien symbolique ne correspondrait pas et les chemins absolus fuiraient.
  local src_real build_real
  src_real="$(realpath -m -- "$KSRC")"
  build_real="$(realpath -m -- "$BUILD_DIR")"
  export KCFLAGS="-ffile-prefix-map=$src_real=. -ffile-prefix-map=$build_real=."
  export KAFLAGS="$KCFLAGS"
  if [[ "${VARIANT_CC:-}" == gcc ]]; then
    local seed
    seed="$(latent_entropy_seed)" || die "graine latent_entropy impossible à calculer"
    KCFLAGS+=" -frandom-seed=$seed"
  fi
}

## @function kmake(args...)
## @function-brief Appelle Kbuild hors arbre pour la variante courante.
## @function-description Équivaut à `make -C $KSRC O=$BUILD_DIR LOCALVERSION=-paipro-<cc> <toolchain> args`.
## Toolchain : rien de plus pour gcc hôte, `LLVM=1` pour clang hôte ; pour l'origine `korg`,
## `LLVM=<toolchains>/llvm-<v>/bin/` (barre finale : Kbuild préfixe les noms d'outils) pour clang et
## `CROSS_COMPILE=<toolchains>/gcc-<v>/bin/x86_64-linux-` pour gcc, versions lues dans `TOOLCHAINS`.
## Toolchain kernel.org absente : `die` avec la commande à lancer (`make toolchains`).
## Avec `KMAKE_STUB=1` (tests uniquement), Kbuild n'est pas appelé : la commande complète est
## journalisée, `x86_64_defconfig` écrit un `.config` vide, tout le reste est sans effet.
## @env VARIANT_CC, VARIANT_ORIGIN Positionnés par `variant_parse`.
## @env BUILD_DIR Répertoire de build.
## @env TOOLCHAINS_DIR Racine des toolchains kernel.org.
## @function-argument args Cibles et variables passées à make.
## @function-return 1 Toolchain kernel.org non installée (via `die`).
## @function-seealso korg_toolchain_dir
kmake() {
  : "${BUILD_DIR:?BUILD_DIR non défini}"
  local -a tc=()
  local dir
  if [[ "$VARIANT_ORIGIN" == korg ]]; then
    if [[ "$VARIANT_CC" == clang ]]; then
      dir="$(korg_toolchain_dir llvm)" || die "version llvm introuvable dans TOOLCHAINS"
      [[ -x "$dir/bin/clang" ]] \
        || die "toolchain kernel.org non installée : $dir/bin/clang absent (lancez : make toolchains)"
      tc=("LLVM=$dir/bin/")
    else
      dir="$(korg_toolchain_dir gcc)" || die "version gcc introuvable dans TOOLCHAINS"
      [[ -x "$dir/bin/x86_64-linux-gcc" ]] \
        || die "toolchain kernel.org non installée : $dir/bin/x86_64-linux-gcc absent (lancez : make toolchains)"
      tc=("CROSS_COMPILE=$dir/bin/x86_64-linux-")
    fi
  elif [[ "$VARIANT_CC" == clang ]]; then
    tc=(LLVM=1)
  fi
  local -a cmd=(make -C "$KSRC" O="$BUILD_DIR" "LOCALVERSION=-paipro-$VARIANT_CC" "${tc[@]}" "$@")
  if [[ -n "${KMAKE_STUB:-}" ]]; then
    log "+ (stub) ${cmd[*]}"
    mkdir -p "$BUILD_DIR"
    [[ "${1:-}" != x86_64_defconfig ]] || : >"$BUILD_DIR/.config"
    return 0
  fi
  run "${cmd[@]}"
}

# --- Vérification de signatures détachées ------------------------------------

# _verify_refuse <fichier> <message> : journalise, supprime le fichier, renvoie 1.
_verify_refuse() {
  log "$1 : $2 ; fichier supprimé, rien n'est extrait"
  rm -f -- "$1"
  return 1
}

## @function verify_detached(fichier, signature, rôle, [mode])
## @function-brief Vérifie une signature GnuPG détachée et l'empreinte du signataire ; supprime le fichier sinon.
## @function-description Utilise le trousseau **dédié** `$VERIFY_GNUPGHOME` (défaut : `$REPO_ROOT/.gnupg`),
## jamais celui de l'utilisateur. La signature doit être valide (`VALIDSIG`) et l'empreinte de la clé
## primaire doit figurer, pour le `<rôle>` demandé, dans `$FINGERPRINTS` (défaut : `keys/fingerprints.txt`),
## comparaison insensible à la casse. Dans tous les autres cas (signature absente, invalide, clé hors
## liste, mauvais rôle) le `<fichier>` est **supprimé** : une archive non vérifiée ne doit jamais
## être extraite. Réutilisé pour BusyBox, les toolchains et l'image Debian.
## @function-description Mode `xz` : la signature porte sur le contenu **décompressé** de l'archive,
## convention des `.tar.sign` de kernel.org (une signature pour le `.tar.gz` et le `.tar.xz`).
## Équivaut à `xz -dc <fichier> | gpg --verify <signature> -` ; un flux xz corrompu est un refus.
## @env VERIFY_GNUPGHOME Trousseau dédié.
## @env FINGERPRINTS Fichier des empreintes de confiance.
## @function-argument fichier Archive à vérifier.
## @function-argument signature Signature détachée de l'archive.
## @function-argument rôle Rôle attendu dans `fingerprints.txt` (`busybox`, `toolchain-gcc`, `toolchain-llvm`, `debian`, ...).
## @function-argument mode Vide (signature du fichier tel quel) ou `xz` (signature du flux décompressé).
## @function-description Une ligne acceptée dont le commentaire contient `À RECOUPER` (empreinte pas encore
## confirmée par une seconde source) produit un avertissement sur stderr, sans refus.
## @function-return 0 Signature valide et empreinte autorisée pour ce rôle.
## @function-return 1 Refus ; le fichier a été supprimé.
verify_detached() {
  local file="${1:?fichier}" sig="${2:?signature}" role="${3:?rôle}" mode="${4:-}"
  local fprs_file="${FINGERPRINTS:-$REPO_ROOT/keys/fingerprints.txt}"
  local home="${VERIFY_GNUPGHOME:-$REPO_ROOT/.gnupg}"
  local status_out="" primary="" signer="" fpr
  local -a allowed=()

  [[ -f "$fprs_file" ]] || _verify_refuse "$file" "fichier d'empreintes introuvable ($fprs_file)" || return 1
  [[ -f "$file" ]] || { log "$file : fichier introuvable"; return 1; }
  [[ -f "$sig" ]] || { _verify_refuse "$file" "signature $sig absente" || return 1; }
  [[ -z "$mode" || "$mode" == xz ]] || _verify_refuse "$file" "mode de vérification '$mode' inconnu (vide ou xz)" || return 1

  mkdir -p "$home"
  chmod 700 "$home"
  mapfile -t allowed < <(awk -v r="$role" '$1 ~ /^[0-9A-Fa-f]{40}$/ && $2 == r {print toupper($1)}' "$fprs_file")

  if [[ "$mode" == xz ]]; then
    log "+ xz -dc $file | gpg --verify $sig -"
    # pipefail local : un flux xz corrompu fait échouer la vérification même si gpg sortait 0.
    status_out="$(set -o pipefail; xz -dc -- "$file" | GNUPGHOME="$home" gpg --batch --status-fd 1 --verify "$sig" - 2>&1)" \
      || { printf '%s\n' "$status_out" >&2; _verify_refuse "$file" "flux xz corrompu, signature invalide ou clé du signataire absente du trousseau" || return 1; }
  else
    log "+ gpg --verify $sig $file"
    status_out="$(GNUPGHOME="$home" gpg --batch --status-fd 1 --verify "$sig" "$file" 2>&1)" \
      || { printf '%s\n' "$status_out" >&2; _verify_refuse "$file" "signature invalide ou clé du signataire absente du trousseau" || return 1; }
  fi
  # gpg sort 0 avec VALIDSIG pour une clé expirée ou révoquée : refus explicite. On ne regarde
  # que les lignes qui portent sur la signature elle-même (EXPKEYSIG, REVKEYSIG, EXPSIG) :
  # KEYEXPIRED et KEYREVOKED sont aussi émis pour une sous-clé expirée ou révoquée **jamais
  # utilisée** (doc/DETAILS de GnuPG) et n'indiquent pas quelle clé est en cause.
  if grep -qE '^\[GNUPG:\] (EXPKEYSIG|REVKEYSIG|EXPSIG)( |$)' <<<"$status_out"; then
    _verify_refuse "$file" "clé du signataire expirée ou révoquée (EXPKEYSIG/REVKEYSIG/EXPSIG)" || return 1
  fi
  # VALIDSIG <empreinte-clé-signataire> ... <empreinte-clé-primaire>
  signer="$(awk '$1 == "[GNUPG:]" && $2 == "VALIDSIG" {print toupper($3); exit}' <<<"$status_out")"
  primary="$(awk '$1 == "[GNUPG:]" && $2 == "VALIDSIG" {print toupper($NF); exit}' <<<"$status_out")"
  [[ -n "$primary" ]] || _verify_refuse "$file" "aucune signature valide (VALIDSIG absent)" || return 1
  # Second contrôle, par empreinte : ni la clé qui a signé ni sa clé primaire ne doivent être
  # expirées (e) ou révoquées (r) dans le trousseau dédié ; les autres sous-clés sont ignorées.
  if GNUPGHOME="$home" gpg --batch --with-colons --list-keys "$primary" 2>/dev/null \
    | awk -F: -v a="$signer" -v b="$primary" '
        $1 == "pub" || $1 == "sub" { v = $2; next }
        $1 == "fpr" && (toupper($10) == a || toupper($10) == b) && (v == "e" || v == "r") { bad = 1 }
        $1 == "fpr" { v = "" }
        END { exit !bad }'; then
    _verify_refuse "$file" "clé du signataire expirée ou révoquée ($signer)" || return 1
  fi
  for fpr in "${allowed[@]}"; do
    if [[ "$primary" == "$fpr" ]]; then
      log "$file : signature valide ($primary, rôle $role)"
      # Ligne acceptée mais pas encore recoupée par une seconde source : on le dit à chaque usage.
      if awk -v f="$fpr" -v r="$role" 'toupper($1) == f && $2 == r && /À RECOUPER/ {found = 1} END {exit !found}' "$fprs_file"; then
        log "avertissement : l'empreinte $fpr (rôle $role) est marquée « À RECOUPER » dans $fprs_file ; confirmez-la par une seconde source (tutoriel 01, étape 0)"
      fi
      return 0
    fi
  done
  _verify_refuse "$file" "empreinte non autorisée $primary (absente des lignes $role de $fprs_file)" || return 1
}
