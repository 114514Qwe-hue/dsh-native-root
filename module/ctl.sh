#!/system/bin/sh
# Management CLI for dsh-native-root:
#   status | init | stop-dsh | restart-ssh | clean-key | update-dsh | set-safe-mount <0|1>

MODDIR="${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)}"
. "$MODDIR/common.sh"

find_busybox || true

cmd_status() {
  load_config
  _init="no"
  [ -x "$CHROOT_DIR/bin/sh" ] && _init="yes"

  _mounted=0
  for _mp in proc sys dev dev/pts dev/shm sdcard data/local; do
    if bb mountpoint -q "$CHROOT_DIR/$_mp" 2>/dev/null; then
      _mounted=$((_mounted + 1))
    fi
  done

  _db_pid="$(get_dropbear_pid || true)"
  _active_port="$(cat "$PERSIST_DIR/active_port" 2>/dev/null || echo "${SSH_PORT:-2222}")"
  _listening="no"
  if [ -n "$_db_pid" ] && is_port_busy "$_active_port"; then
    _listening="yes"
  fi

  _dsh_count=0
  _rss_kb=0
  for _pdir in /proc/[0-9]*; do
    _pid="${_pdir#/proc/}"
    [ -d "$_pdir" ] || continue
    _root="$(bb readlink "$_pdir/root" 2>/dev/null || true)"
    [ "$_root" = "$CHROOT_DIR" ] || continue
    _r="$(awk '/^VmRSS:/ {print $2}' "$_pdir/status" 2>/dev/null || echo 0)"
    _rss_kb=$((_rss_kb + ${_r:-0}))
    _exe="$(bb readlink "$_pdir/exe" 2>/dev/null || true)"
    _cmd="$(tr '\0' ' ' < "$_pdir/cmdline" 2>/dev/null || true)"
    case "$_exe:$_cmd" in
      */opt/node/*|*"/usr/local/bin/dsh"*|*"@deepseek-ai/dsh"*)
        _dsh_count=$((_dsh_count + 1))
        ;;
    esac
  done

  _sd="$(detect_sdcard || true)"
  _key_exported="no"
  if [ -n "$_sd" ] && [ -f "$_sd/Download/DSH-Root/dsh_root_id_ed25519" ]; then
    _key_exported="yes"
  fi

  printf 'initialized=%s\n' "$_init"
  printf 'mounts_ok=%s/7\n' "$_mounted"
  printf 'safe_mount=%s\n' "${SAFE_MOUNT:-1}"
  printf 'ssh_listen=%s\n' "$_listening"
  printf 'ssh_addr=127.0.0.1:%s\n' "$_active_port"
  printf 'dropbear_pid=%s\n' "${_db_pid:-none}"
  printf 'dsh_procs=%s\n' "$_dsh_count"
  printf 'chroot_rss_kb=%s\n' "$_rss_kb"
  printf 'plaintext_key_exported=%s\n' "$_key_exported"
}

cmd_init() {
  rm -f "$PERSIST_DIR/.key_cleaned" 2>/dev/null || true
  init_rootfs || return $?
  mount_chroot || return $?
  ensure_keys || return $?
  start_dropbear
}

cmd_stop_dsh() {
  _n="$(stop_dsh_procs)"
  printf '已停止 %s 个容器内 DSH/Node 进程（Dropbear SSH 保持低功耗待命）\n' "$_n"
}

cmd_restart_ssh() {
  [ -x "$CHROOT_DIR/bin/sh" ] || { init_rootfs || return $?; }
  mount_chroot || return $?
  ensure_keys || return $?
  stop_dropbear
  start_dropbear
}

cmd_clean_key() {
  mkdir -p "$PERSIST_DIR"
  touch "$PERSIST_DIR/.key_cleaned"
  _removed=0
  for _cand in \
    /mnt/pass_through/0/emulated/0/Download/DSH-Root/dsh_root_id_ed25519 \
    /mnt/runtime/full/emulated/0/Download/DSH-Root/dsh_root_id_ed25519 \
    /storage/emulated/0/Download/DSH-Root/dsh_root_id_ed25519 \
    /data/media/0/Download/DSH-Root/dsh_root_id_ed25519; do
    if [ -f "$_cand" ]; then
      rm -f "$_cand" && _removed=1
    fi
  done
  _active_port="$(cat "$PERSIST_DIR/active_port" 2>/dev/null || echo "$DEFAULT_PORT")"
  write_params_file "$_active_port"
  log_msg "clean-key removed=$_removed"
  printf '已清理共享存储中的明文私钥（DSH Go Keystore 已导入的私钥不受影响）\n'
}

cmd_update_dsh() {
  [ -x "$CHROOT_DIR/bin/sh" ] || { echo "容器尚未初始化，请先执行 init" >&2; return 1; }
  _src="$(detect_dsh_go_rootfs || true)"
  [ -n "$_src" ] || { echo "未找到 DSH Go 私有 rootfs，无法同步引擎" >&2; return 1; }

  stop_dsh_procs >/dev/null
  log_msg "Updating engine in $CHROOT_DIR from $_src (preserving /root and /etc/dropbear)..."
  for _dir in opt/dsh opt/node opt/dsh-go opt/dsh-app; do
    if [ -d "$_src/$_dir" ]; then
      rm -rf "${CHROOT_DIR}/${_dir}.new"
      bb cp -a "$_src/$_dir" "${CHROOT_DIR}/${_dir}.new" || return 1
      rm -rf "${CHROOT_DIR}/${_dir}.old"
      [ -e "${CHROOT_DIR}/${_dir}" ] && mv -f "${CHROOT_DIR}/${_dir}" "${CHROOT_DIR}/${_dir}.old"
      mv -f "${CHROOT_DIR}/${_dir}.new" "${CHROOT_DIR}/${_dir}"
      rm -rf "${CHROOT_DIR}/${_dir}.old"
    fi
  done
  [ -f "$_src/usr/local/bin/dsh" ] && bb cp -a "$_src/usr/local/bin/dsh" "$CHROOT_DIR/usr/local/bin/dsh"
  [ -f "$_src/etc/dsh-app/dsh-web.patch.yml" ] && cp -f "$_src/etc/dsh-app/dsh-web.patch.yml" "$CHROOT_DIR/etc/dsh-app/dsh-web.patch.yml"
  [ -f "$_src/etc/dsh-app/runtime.json" ] && cp -f "$_src/etc/dsh-app/runtime.json" "$CHROOT_DIR/etc/dsh-app/runtime.json"
  [ -f "$(dirname "$_src")/rootfs.version" ] && cp -f "$(dirname "$_src")/rootfs.version" "$CHROOT_DIR/etc/dsh-app/rootfs.version"

  deploy_binaries_and_config
  printf '已升级容器内 DSH/Node 引擎，/root 与 SSH 指纹完整保留\n'
}

cmd_set_safe_mount() {
  _val="${1:-}"
  case "$_val" in
    0|1) ;;
    *) echo "用法: $0 set-safe-mount <0|1>" >&2; return 1 ;;
  esac
  load_config
  SAFE_MOUNT="$_val"
  save_config
  if [ "$_val" = "1" ]; then
    # Unmount extra unsafe host binds if currently mounted
    _mps="$(awk -v p="$CHROOT_DIR/mnt/android" '$2 == p || index($2, p "/") == 1 { print length($2) "\t" $2 }' /proc/mounts 2>/dev/null | sort -rn | cut -f2-)"
    for _mp in $_mps; do
      bb umount "$_mp" 2>/dev/null || bb umount -l "$_mp" 2>/dev/null || true
    done
    printf 'SAFE_MOUNT=1 已生效（仅保留必要伪文件系统、/sdcard 与 /data/local）\n'
  else
    [ -x "$CHROOT_DIR/bin/sh" ] && mount_chroot || true
    printf 'SAFE_MOUNT=0 已生效（已额外私有 bind 宿主目录到 /mnt/android/）\n'
  fi
}

case "${1:-status}" in
  status) cmd_status ;;
  init) cmd_init ;;
  stop-dsh) cmd_stop_dsh ;;
  restart-ssh) cmd_restart_ssh ;;
  clean-key) cmd_clean_key ;;
  update-dsh) cmd_update_dsh ;;
  set-safe-mount) shift; cmd_set_safe_mount "${1:-}" ;;
  *)
    echo "用法: $0 {status|init|stop-dsh|restart-ssh|clean-key|update-dsh|set-safe-mount <0|1>}" >&2
    exit 1
    ;;
esac
