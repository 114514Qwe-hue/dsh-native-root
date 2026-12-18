#!/system/bin/sh
# Asynchronous boot service for dsh-native-root (Magisk / KernelSU / APatch).
# Never blocks early boot (no post-fs-data.sh).

MODDIR="${0%/*}"
. "$MODDIR/common.sh"

run_boot_service() {
  find_busybox || true
  log_msg "service.sh started (MODDIR=$MODDIR, BB=${BB:-none})"

  # 1. Wait for Android boot completion
  _i=0
  while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$_i" -lt 120 ]; do
    sleep 2
    _i=$((_i + 1))
  done

  # 2. Wait for FBE user 0 storage unlock (detect_sdcard checks Android/ folder)
  _j=0
  while ! detect_sdcard >/dev/null 2>&1 && [ "$_j" -lt 150 ]; do
    sleep 2
    _j=$((_j + 1))
  done

  if ! detect_sdcard >/dev/null 2>&1; then
    log_msg "WARN: sdcard still unavailable after 300s; continuing initialization"
  fi

  # 3. Initialize rootfs on first boot (no-op if already initialized)
  init_rootfs
  _rc=$?
  if [ "$_rc" -ne 0 ]; then
    exit 0
  fi

  # 4. Idempotent mounts + persistent SSH keys + low-power Dropbear daemon
  if ! mount_chroot; then
    log_msg "ERROR: mount_chroot failed"
    set_desc "❌ 容器挂载失败，请查看 /data/local/tmp/dsh-native-root.log"
    exit 1
  fi

  if ! ensure_keys; then
    log_msg "ERROR: ensure_keys failed"
    set_desc "❌ 密钥初始化失败，请查看 /data/local/tmp/dsh-native-root.log"
    exit 1
  fi

  # Only start Dropbear (~2-3 MB RSS); NEVER autostart `dsh web`.
  start_dropbear
}

( run_boot_service ) >/dev/null 2>&1 &
