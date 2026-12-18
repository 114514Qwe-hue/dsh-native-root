#!/system/bin/sh
# Safe uninstaller for dsh-native-root (reboot uninstall & online uninstall).
# CRITICAL GUARD: never run rm -rf on CHROOT_DIR if ANY mountpoint remains.

MODDIR="${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)}"
CHROOT_DIR="${CHROOT_DIR:-/data/local/dsh-chroot}"
PERSIST_DIR="${PERSIST_DIR:-/data/adb/dsh-native-root}"
MOUNTS_FILE="${MOUNTS_FILE:-/proc/mounts}"
SDCARD_ROOT="${SDCARD_ROOT:-}"

# Allow sourcing common helpers when present
if [ -f "$MODDIR/common.sh" ]; then
  . "$MODDIR/common.sh"
  find_busybox || true
else
  bb() { "$@"; }
fi

# 1. Kill any process whose root points to CHROOT_DIR (skip during unit tests if proc root absent)
if [ -d "$CHROOT_DIR" ] && [ -z "${DSH_TEST_NO_PROC_KILL:-}" ]; then
  kill_chroot_procs 2>/dev/null || true
fi

# 2. Unmount all CHROOT_DIR mounts strictly deepest-path first
_mps="$(awk -v p="$CHROOT_DIR" '$2 == p || index($2, p "/") == 1 { print length($2) "\t" $2 }' "$MOUNTS_FILE" 2>/dev/null | sort -rn | cut -f2-)"
for _mp in $_mps; do
  bb umount "$_mp" 2>/dev/null || bb umount -l "$_mp" 2>/dev/null || true
done

# 3. MANDATORY SAFETY LINE: abort immediately if ANY mount remains under CHROOT_DIR
if grep -qE "[[:space:]]${CHROOT_DIR}(/|[[:space:]])" "$MOUNTS_FILE" 2>/dev/null; then
  printf 'ABORT: residual mountpoint detected under %s in %s; refusing rm -rf!\n' "$CHROOT_DIR" "$MOUNTS_FILE" >&2
  exit 1
fi

# 4. Safe cleanup after confirming zero remaining mounts
rm -rf "$CHROOT_DIR" "${CHROOT_DIR}.tmp" "$PERSIST_DIR" \
  /data/local/tmp/dsh-native-root.log /data/local/tmp/dsh-native-root-sshd.log 2>/dev/null || true

# Best-effort removal of exported Download folder (ignore errors if FBE locked)
if [ -n "$SDCARD_ROOT" ] && [ -d "$SDCARD_ROOT/Download/DSH-Root" ]; then
  rm -rf "$SDCARD_ROOT/Download/DSH-Root" 2>/dev/null || true
else
  for _sd in \
    /mnt/pass_through/0/emulated/0 \
    /mnt/runtime/full/emulated/0 \
    /storage/emulated/0 \
    /data/media/0; do
    if [ -d "$_sd/Download/DSH-Root" ]; then
      rm -rf "$_sd/Download/DSH-Root" 2>/dev/null || true
    fi
  done
fi

exit 0
