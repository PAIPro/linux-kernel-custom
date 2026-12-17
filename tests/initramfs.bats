#!/usr/bin/env bats
# Tests de scripts/initramfs.sh avec un faux « BusyBox » (script shell) : on vérifie
# l'assemblage de l'arborescence, puis (si cpio est installé) l'archive et sa reproductibilité.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO/scripts/initramfs.sh"
  export BUSYBOX="$BATS_TEST_TMPDIR/busybox"
  cat >"$BUSYBOX" <<'FAKE'
#!/bin/sh
[ "$1" = "--list-full" ] && printf 'bin/busybox\nbin/sh\nbin/ls\nsbin/poweroff\nusr/bin/awk\n'
exit 0
FAKE
  chmod +x "$BUSYBOX"
  export SOURCE_DATE_EPOCH=1700000000
  export INITRAMFS_TREE="$BATS_TEST_TMPDIR/tree"
  export INITRAMFS_OUT="$BATS_TEST_TMPDIR/out.cpio.gz"
}

@test "arborescence : répertoires, /init exécutable, liens d'applets relatifs à /bin/busybox" {
  INITRAMFS_TREE_ONLY=1 run "$SCRIPT"
  [ "$status" -eq 0 ]
  for d in bin sbin usr/bin usr/sbin dev proc sys; do [ -d "$INITRAMFS_TREE/$d" ]; done
  [ -x "$INITRAMFS_TREE/init" ]
  [ -x "$INITRAMFS_TREE/bin/busybox" ]
  [ "$(readlink "$INITRAMFS_TREE/bin/sh")" = /bin/busybox ]
  [ "$(readlink "$INITRAMFS_TREE/usr/bin/awk")" = /bin/busybox ]
  [ "$(readlink "$INITRAMFS_TREE/sbin/poweroff")" = /bin/busybox ]
}

@test "mtimes fixés sur SOURCE_DATE_EPOCH (fichiers, répertoires, liens)" {
  INITRAMFS_TREE_ONLY=1 run "$SCRIPT"
  [ "$status" -eq 0 ]
  run bash -c 'find "$1" -printf "%T@\n" | sort -u' _ "$INITRAMFS_TREE"
  [ "$output" = "1700000000.0000000000" ]
}

@test "BusyBox absent : échec avec un message qui renvoie à make busybox" {
  BUSYBOX="$BATS_TEST_TMPDIR/nope" run "$SCRIPT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"make busybox"* ]]
}

@test "archive : /init présent et exécutable, liens présents" {
  command -v cpio >/dev/null || skip "cpio non installé sur cette machine"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  listing="$(gzip -dc "$INITRAMFS_OUT" | cpio -tv --quiet 2>/dev/null)"
  grep -Eq '^-rwxr-xr-x .* init$' <<<"$listing"
  grep -q 'bin/sh -> /bin/busybox' <<<"$listing"
}

@test "reproductibilité : deux exécutions donnent la même archive octet pour octet" {
  command -v cpio >/dev/null || skip "cpio non installé sur cette machine"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  sha1="$(sha256sum <"$INITRAMFS_OUT")"
  sleep 1.1
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$sha1" = "$(sha256sum <"$INITRAMFS_OUT")" ]
}

@test "initramfs/init : marqueur exact, montages avant lecture de cmdline, poweroff -f par défaut" {
  init="$REPO/initramfs/init"
  [ -x "$init" ]
  grep -qxF 'echo "PAIPRO-BOOT-OK $(uname -r)"' "$init"
  grep -q 'paipro.interactive=1' "$init"
  grep -qx 'poweroff -f' "$init"
  # l'ordre compte : proc/sys/devtmpfs, puis marqueur, puis lecture de /proc/cmdline
  mount_l="$(grep -n 'mount -t devtmpfs' "$init" | cut -d: -f1)"
  mark_l="$(grep -n 'PAIPRO-BOOT-OK' "$init" | cut -d: -f1)"
  cmd_l="$(grep -n '/proc/cmdline' "$init" | tail -1 | cut -d: -f1)"
  [ "$mount_l" -lt "$mark_l" ]
  [ "$mark_l" -lt "$cmd_l" ]
}

@test "initramfs/init : redirection vers /dev/console après le montage de devtmpfs et avant le marqueur" {
  init="$REPO/initramfs/init"
  mount_l="$(grep -n 'mount -t devtmpfs' "$init" | cut -d: -f1)"
  redir_l="$(grep -n '^\[ -c /dev/console \] && exec >/dev/console 2>&1 </dev/console$' "$init" | cut -d: -f1)"
  mark_l="$(grep -n '^echo "PAIPRO-BOOT-OK' "$init" | cut -d: -f1)"
  [ -n "$redir_l" ]
  [ "$mount_l" -lt "$redir_l" ]
  [ "$redir_l" -lt "$mark_l" ]
}

@test "initramfs/init : messages console réduits avant le marqueur (pas de ligne coupée par printk)" {
  init="$REPO/initramfs/init"
  quiet_l="$(grep -n '^echo 1 >/proc/sys/kernel/printk$' "$init" | cut -d: -f1)"
  mark_l="$(grep -n '^echo "PAIPRO-BOOT-OK' "$init" | cut -d: -f1)"
  [ "$quiet_l" -lt "$mark_l" ]
}
