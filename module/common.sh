#!/system/bin/sh
# Shared POSIX helpers for dsh-native-root (Magisk / KernelSU / APatch).

MODDIR="${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)}"
CHROOT_DIR="${CHROOT_DIR:-/data/local/dsh-chroot}"
PERSIST_DIR="${PERSIST_DIR:-/data/adb/dsh-native-root}"
CONFIG_FILE="${CONFIG_FILE:-$PERSIST_DIR/config.env}"
LOG_FILE="${LOG_FILE:-/data/local/tmp/dsh-native-root.log}"
SSHD_LOG_FILE="${SSHD_LOG_FILE:-/data/local/tmp/dsh-native-root-sshd.log}"
DEFAULT_PORT=2222
MIN_DATA_FREE_KB=2097152

BB=""

find_busybox() {
  if [ -n "${DSH_NO_BUSYBOX:-}" ]; then
    BB=""
    return 1
  fi
  if [ -n "${BB:-}" ] && [ -x "$BB" ]; then
    return 0
  fi
  for _cand in \
    /data/adb/magisk/busybox \
    /data/adb/ksu/bin/busybox \
    /data/adb/ap/bin/busybox \
    /system/bin/busybox \
    /vendor/bin/busybox; do
    if [ -x "$_cand" ]; then
      BB="$_cand"
      return 0
    fi
  done
  _cand="$(command -v busybox 2>/dev/null || true)"
  if [ -n "$_cand" ] && [ -x "$_cand" ]; then
    BB="$_cand"
    return 0
  fi
  BB=""
  return 1
}

bb() {
  if [ -n "${BB:-}" ]; then
    "$BB" "$@"
  else
    "$@"
  fi
}

log_msg() {
  _ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo '0000-00-00 00:00:00')"
  _dir="$(dirname "$LOG_FILE")"
  [ -d "$_dir" ] || mkdir -p "$_dir" 2>/dev/null || true
  printf '[%s] %s\n' "$_ts" "$*" >> "$LOG_FILE" 2>/dev/null || true
  # Bound log size without overflowing tmpfs/data
  if [ -f "$LOG_FILE" ]; then
    _lines="$(wc -l < "$LOG_FILE" 2>/dev/null || echo 0)"
    if [ "${_lines:-0}" -gt 2000 ] 2>/dev/null; then
      tail -n 1000 "$LOG_FILE" > "${LOG_FILE}.tmp.$$" 2>/dev/null && mv -f "${LOG_FILE}.tmp.$$" "$LOG_FILE" 2>/dev/null || true
    fi
  fi
}

# Pure POSIX line-by-line module.prop updater (zero sed delimiter injection risk).
set_desc() {
  _new_desc="$(printf '%s' "$1" | tr -d '\r\n')"
  _prop="${2:-$MODDIR/module.prop}"
  [ -f "$_prop" ] || return 1
  _tmp="${_prop}.tmp.$$"
  _replaced=0
  : > "$_tmp" || return 1
  while IFS= read -r _line || [ -n "$_line" ]; do
    case "$_line" in
      description=*)
        printf 'description=%s\n' "$_new_desc" >> "$_tmp"
        _replaced=1
        ;;
      *)
        printf '%s\n' "$_line" >> "$_tmp"
        ;;
    esac
  done < "$_prop"
  if [ "$_replaced" -eq 0 ]; then
    printf 'description=%s\n' "$_new_desc" >> "$_tmp"
  fi
  mv -f "$_tmp" "$_prop"
}

load_config() {
  SAFE_MOUNT=1
  SSH_PORT="$DEFAULT_PORT"
  if [ -f "$CONFIG_FILE" ]; then
    while IFS= read -r _line || [ -n "$_line" ]; do
      _line="$(printf '%s' "$_line" | tr -d '\r')"
      case "$_line" in
        ""|\#*) continue ;;
        SAFE_MOUNT=0) SAFE_MOUNT=0 ;;
        SAFE_MOUNT=1) SAFE_MOUNT=1 ;;
        SSH_PORT=*)
          _p="${_line#SSH_PORT=}"
          case "$_p" in
            ''|*[!0-9]*) ;;
            *)
              if [ "$_p" -ge 1024 ] && [ "$_p" -le 65535 ] 2>/dev/null; then
                SSH_PORT="$_p"
              fi
              ;;
          esac
          ;;
      esac
    done < "$CONFIG_FILE"
  fi
}

save_config() {
  mkdir -p "$PERSIST_DIR" 2>/dev/null || return 1
  chmod 0700 "$PERSIST_DIR" 2>/dev/null || true
  _tmp="${CONFIG_FILE}.tmp.$$"
  {
    printf '# dsh-native-root persistent configuration\n'
    printf 'SAFE_MOUNT=%s\n' "${SAFE_MOUNT:-1}"
    printf 'SSH_PORT=%s\n' "${SSH_PORT:-$DEFAULT_PORT}"
  } > "$_tmp" && chmod 0600 "$_tmp" && mv -f "$_tmp" "$CONFIG_FILE"
}

detect_sdcard() {
  for _cand in \
    /mnt/pass_through/0/emulated/0 \
    /mnt/runtime/full/emulated/0 \
    /storage/emulated/0 \
    /data/media/0; do
    if [ -d "$_cand/Android" ]; then
      if [ "$_cand" = "/data/media/0" ]; then
        log_msg "WARN: falling back to /data/media/0 for sdcard"
      fi
      printf '%s\n' "$_cand"
      return 0
    fi
  done
  return 1
}

detect_dsh_go_rootfs() {
  for _base in \
    /data/user/0/io.github.ccch1mneyyy.dsh_app* \
    /data/data/io.github.ccch1mneyyy.dsh_app*; do
    [ -d "$_base" ] || continue
    _r="$_base/files/runtime/rootfs"
    if [ -x "$_r/usr/local/bin/dsh" ] && [ -x "$_r/opt/node/bin/node" ]; then
      printf '%s\n' "$_r"
      return 0
    fi
  done
  return 1
}

safe_bind_mount() {
  _src="$1"
  _dst="$2"
  [ -e "$_src" ] || return 1
  if [ -d "$_src" ]; then
    [ -d "$_dst" ] || mkdir -p "$_dst" || return 1
  else
    [ -d "$(dirname "$_dst")" ] || mkdir -p "$(dirname "$_dst")" || return 1
    [ -e "$_dst" ] || : > "$_dst" || return 1
  fi
  if bb mountpoint -q "$_dst" 2>/dev/null; then
    return 0
  fi
  bb mount --bind "$_src" "$_dst" || return 1
  # Prevent MS_SHARED propagation back to Android host mounts.
  bb mount --make-private "$_dst" 2>/dev/null || true
  return 0
}

# Resolve any tawcroot or PRoot .l2s link targets left inside a copied rootfs.
fix_proot_links() {
  _src_rootfs="$1"
  _dst_rootfs="$2"
  _tawc_store="$(dirname "$_src_rootfs")/tawcroot/link"
  _src_l2s="$_src_rootfs/root/.l2s"
  if [ ! -d "$_tawc_store" ] && [ ! -d "$_dst_rootfs/root/.l2s" ]; then
    return 0
  fi
  log_msg "Checking PRoot/tawcroot link compatibility in copied rootfs..."
  bb find "$_dst_rootfs" -xdev -type l 2>/dev/null | while IFS= read -r _lnk; do
    _tgt="$(bb readlink "$_lnk" 2>/dev/null || true)"
    case "$_tgt" in
      tawcroot:link:*)
        _tok="${_tgt#tawcroot:link:}"
        if [ -e "$_tawc_store/$_tok" ]; then
          rm -f "$_lnk" && bb cp -a "$_tawc_store/$_tok" "$_lnk" 2>/dev/null || true
        fi
        ;;
      "$_src_l2s"/*)
        _rel="${_tgt#"$_src_rootfs"}"
        rm -f "$_lnk" && ln -s "$_rel" "$_lnk" 2>/dev/null || true
        ;;
    esac
  done
}

deploy_binaries_and_config() {
  mkdir -p \
    "$CHROOT_DIR/usr/local/bin" \
    "$CHROOT_DIR/usr/local/libexec" \
    "$CHROOT_DIR/etc/dropbear" \
    "$CHROOT_DIR/etc/apt/apt.conf.d" \
    "$CHROOT_DIR/root/.ssh" \
    "$CHROOT_DIR/run" \
    "$CHROOT_DIR/tmp"

  # Static dropbearmulti + symlinks
  [ -f "$MODDIR/bin/dropbearmulti" ] || { log_msg "ERROR: missing $MODDIR/bin/dropbearmulti"; return 1; }
  [ -f "$MODDIR/bin/sftp-server" ] || { log_msg "ERROR: missing $MODDIR/bin/sftp-server"; return 1; }
  cp -f "$MODDIR/bin/dropbearmulti" "$CHROOT_DIR/usr/local/bin/dropbearmulti"
  chmod 0755 "$CHROOT_DIR/usr/local/bin/dropbearmulti"
  for _app in dropbear dbclient dropbearkey dropbearconvert scp; do
    ln -sf dropbearmulti "$CHROOT_DIR/usr/local/bin/$_app"
  done

  cp -f "$MODDIR/bin/sftp-server" "$CHROOT_DIR/usr/local/libexec/sftp-server"
  chmod 0755 "$CHROOT_DIR/usr/local/libexec/sftp-server"

  # Ownership & permissions
  bb chown -R 0:0 "$CHROOT_DIR/root" "$CHROOT_DIR/etc" "$CHROOT_DIR/var" "$CHROOT_DIR/run" "$CHROOT_DIR/usr/local" 2>/dev/null || true
  chmod 0700 "$CHROOT_DIR/root" "$CHROOT_DIR/root/.ssh" "$CHROOT_DIR/etc/dropbear"
  chmod 1777 "$CHROOT_DIR/tmp"

  # DNS & hosts
  rm -f "$CHROOT_DIR/etc/resolv.conf"
  cat > "$CHROOT_DIR/etc/resolv.conf" <<'EOF'
nameserver 223.5.5.5
nameserver 8.8.8.8
options timeout:2 attempts:2
EOF
  chmod 0644 "$CHROOT_DIR/etc/resolv.conf"

  cat > "$CHROOT_DIR/etc/hosts" <<'EOF'
127.0.0.1 localhost
::1 localhost
EOF
  chmod 0644 "$CHROOT_DIR/etc/hosts"

  # /etc/shells must include root login shell for Dropbear
  touch "$CHROOT_DIR/etc/shells"
  for _sh in /bin/sh /bin/bash /usr/bin/sh /usr/bin/bash; do
    grep -qxF "$_sh" "$CHROOT_DIR/etc/shells" 2>/dev/null || printf '%s\n' "$_sh" >> "$CHROOT_DIR/etc/shells"
  done
  chmod 0644 "$CHROOT_DIR/etc/shells"

  # apt under true root without _apt user sandbox noise
  cat > "$CHROOT_DIR/etc/apt/apt.conf.d/99dsh-root" <<'EOF'
APT::Sandbox::User "root";
Acquire::Retries "3";
EOF
  chmod 0644 "$CHROOT_DIR/etc/apt/apt.conf.d/99dsh-root"

  # Ensure aid_inet (gid 3003) includes root for paranoid network kernels
  if [ -f "$CHROOT_DIR/etc/group" ]; then
    if ! grep -q ':3003:' "$CHROOT_DIR/etc/group" 2>/dev/null; then
      printf 'aid_inet:x:3003:root\n' >> "$CHROOT_DIR/etc/group"
    elif ! grep -qE ':3003:.*(^|,)root(,|$)' "$CHROOT_DIR/etc/group" 2>/dev/null; then
      awk -F: 'BEGIN{OFS=":"} $3=="3003" { if ($4=="") $4="root"; else $4=$4",root" } { print }' \
        "$CHROOT_DIR/etc/group" > "$CHROOT_DIR/etc/group.tmp.$$" && \
        mv -f "$CHROOT_DIR/etc/group.tmp.$$" "$CHROOT_DIR/etc/group"
    fi
  fi

  # PATH in /etc/profile and /root/.bashrc
  _path_line='export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/node/bin:/opt/python/bin"'
  for _rc in "$CHROOT_DIR/etc/profile" "$CHROOT_DIR/root/.bashrc"; do
    touch "$_rc"
    grep -qF '/opt/node/bin' "$_rc" 2>/dev/null || printf '\n%s\n' "$_path_line" >> "$_rc"
  done

  # Host command bridge via PID 1 mount namespace (no full / bind mount needed)
  cat > "$CHROOT_DIR/usr/local/bin/android-sh" <<'EOF'
#!/bin/sh
NSENTER=""
if [ -x /usr/bin/nsenter ]; then
  NSENTER=/usr/bin/nsenter
elif command -v nsenter >/dev/null 2>&1; then
  NSENTER="$(command -v nsenter)"
else
  echo "android-sh: nsenter not found in container" >&2
  exit 127
fi
if [ "$#" -eq 0 ]; then
  exec "$NSENTER" -t 1 -m -- /system/bin/env -i PATH=/system/bin:/vendor/bin:/apex/com.android.runtime/bin /system/bin/sh
fi
exec "$NSENTER" -t 1 -m -- /system/bin/env -i PATH=/system/bin:/vendor/bin:/apex/com.android.runtime/bin /system/bin/sh -c "$*"
EOF
  chmod 0755 "$CHROOT_DIR/usr/local/bin/android-sh"

  # Record installed module & rootfs version
  _mod_ver="$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | tr -d '\r')"
  printf '%s\n' "${_mod_ver:-1.0.0}" > "$CHROOT_DIR/etc/dsh-native-root.version"
  chmod 0644 "$CHROOT_DIR/etc/dsh-native-root.version"
}

init_rootfs() {
  if [ -x "$CHROOT_DIR/bin/sh" ]; then
    deploy_binaries_and_config
    return $?
  fi

  rm -rf "${CHROOT_DIR}.tmp" 2>/dev/null || true

  # Check free space on /data (>= 2 GB)
  _avail_kb="$(bb df -Pk /data 2>/dev/null | awk 'NR==2 {print $4}')"
  case "$_avail_kb" in
    ''|*[!0-9]*) _avail_kb="$(df -k /data 2>/dev/null | awk 'NF>=4{a=$4} END{print a}')" ;;
  esac
  if [ -n "$_avail_kb" ] && [ "$_avail_kb" -lt "$MIN_DATA_FREE_KB" ] 2>/dev/null; then
    _avail_mb=$((_avail_kb / 1024))
    log_msg "ERROR: /data free space ${_avail_mb}MB < 2048MB"
    set_desc "⚠️ /data 空间不足 2GB（剩余 ${_avail_mb}MB），清理后重启或点「操作」"
    return 2
  fi

  _src_rootfs="$(detect_dsh_go_rootfs || true)"
  if [ -z "$_src_rootfs" ]; then
    log_msg "WARN: DSH Go rootfs not found yet"
    set_desc "⚠️ 未找到 DSH Go 运行时，请先打开一次 DSH Go 初始化引擎后再点「操作」"
    return 3
  fi

  log_msg "Copying DSH Go rootfs from $_src_rootfs to $CHROOT_DIR..."
  set_desc "⏳ 正在复制 DSH Go 运行时到独立容器..."
  mkdir -p "$(dirname "$CHROOT_DIR")"
  if ! bb cp -a "$_src_rootfs" "${CHROOT_DIR}.tmp"; then
    rm -rf "${CHROOT_DIR}.tmp" 2>/dev/null || true
    log_msg "ERROR: cp -a failed"
    set_desc "❌ 复制 rootfs 失败，请检查日志 /data/local/tmp/dsh-native-root.log"
    return 1
  fi

  fix_proot_links "$_src_rootfs" "${CHROOT_DIR}.tmp"

  if [ -f "$(dirname "$_src_rootfs")/rootfs.version" ]; then
    cp -f "$(dirname "$_src_rootfs")/rootfs.version" "${CHROOT_DIR}.tmp/etc/dsh-app/rootfs.version" 2>/dev/null || true
  fi

  mv -f "${CHROOT_DIR}.tmp" "$CHROOT_DIR" || {
    rm -rf "${CHROOT_DIR}.tmp" 2>/dev/null || true
    log_msg "ERROR: mv staging chroot failed"
    return 1
  }

  deploy_binaries_and_config
}

mount_chroot() {
  [ -x "$CHROOT_DIR/bin/sh" ] || return 1
  load_config

  mkdir -p \
    "$CHROOT_DIR/proc" \
    "$CHROOT_DIR/sys" \
    "$CHROOT_DIR/dev" \
    "$CHROOT_DIR/dev/pts" \
    "$CHROOT_DIR/dev/shm" \
    "$CHROOT_DIR/sdcard" \
    "$CHROOT_DIR/storage/emulated/0" \
    "$CHROOT_DIR/data/local"

  if ! bb mountpoint -q "$CHROOT_DIR/proc" 2>/dev/null; then
    bb mount -t proc proc "$CHROOT_DIR/proc" || return 1
  fi
  if ! bb mountpoint -q "$CHROOT_DIR/sys" 2>/dev/null; then
    bb mount -t sysfs sysfs "$CHROOT_DIR/sys" || return 1
  fi

  safe_bind_mount /dev "$CHROOT_DIR/dev" || return 1
  mkdir -p "$CHROOT_DIR/dev/pts" "$CHROOT_DIR/dev/shm" 2>/dev/null || true

  if ! bb mountpoint -q "$CHROOT_DIR/dev/pts" 2>/dev/null; then
    bb mount -t devpts devpts "$CHROOT_DIR/dev/pts" -o rw,nosuid,noexec,gid=5,mode=620,ptmxmode=0666 2>/dev/null || \
    bb mount -t devpts devpts "$CHROOT_DIR/dev/pts" -o rw,nosuid,noexec,gid=5,mode=620 || return 1
  fi

  if ! bb mountpoint -q "$CHROOT_DIR/dev/shm" 2>/dev/null; then
    bb mount -t tmpfs tmpfs "$CHROOT_DIR/dev/shm" -o rw,nosuid,nodev,mode=1777 || return 1
    chmod 1777 "$CHROOT_DIR/dev/shm" 2>/dev/null || true
  fi

  _sd="$(detect_sdcard || true)"
  if [ -n "$_sd" ]; then
    safe_bind_mount "$_sd" "$CHROOT_DIR/sdcard" || log_msg "WARN: bind /sdcard failed"
    safe_bind_mount "$_sd" "$CHROOT_DIR/storage/emulated/0" || log_msg "WARN: bind /storage/emulated/0 failed"
  fi

  safe_bind_mount /data/local "$CHROOT_DIR/data/local" || log_msg "WARN: bind /data/local failed"

  if [ "${SAFE_MOUNT:-1}" = "0" ]; then
    for _extra in /data/adb /system /vendor /apex; do
      if [ -d "$_extra" ]; then
        safe_bind_mount "$_extra" "$CHROOT_DIR/mnt/android$_extra" || true
      fi
    done
  fi
  return 0
}

ensure_keys() {
  mkdir -p "$PERSIST_DIR" "$CHROOT_DIR/etc/dropbear" "$CHROOT_DIR/root/.ssh"
  chmod 0700 "$PERSIST_DIR" "$CHROOT_DIR/etc/dropbear" "$CHROOT_DIR/root/.ssh"

  _host_key="$PERSIST_DIR/ssh_host_ed25519_key"
  if [ ! -s "$_host_key" ]; then
    log_msg "Generating persistent Dropbear ED25519 host key..."
    "$CHROOT_DIR/usr/local/bin/dropbearkey" -t ed25519 -f "$_host_key" >/dev/null || return 1
    chmod 0600 "$_host_key"
  fi
  cp -f "$_host_key" "$CHROOT_DIR/etc/dropbear/dropbear_ed25519_host_key"
  chmod 0600 "$CHROOT_DIR/etc/dropbear/dropbear_ed25519_host_key"
  bb chown 0:0 "$CHROOT_DIR/etc/dropbear/dropbear_ed25519_host_key" 2>/dev/null || true

  _db_client="$PERSIST_DIR/id_ed25519_dropbear"
  _openssh_client="$PERSIST_DIR/dsh_root_id_ed25519"
  if [ ! -s "$_db_client" ]; then
    log_msg "Generating persistent client ED25519 keypair..."
    "$CHROOT_DIR/usr/local/bin/dropbearkey" -t ed25519 -f "$_db_client" >/dev/null || return 1
    chmod 0600 "$_db_client"
    rm -f "$PERSIST_DIR/.key_cleaned"
  fi

  if [ ! -s "$_openssh_client" ]; then
    "$CHROOT_DIR/usr/local/bin/dropbearconvert" dropbear openssh "$_db_client" "$_openssh_client" >/dev/null || return 1
    chmod 0600 "$_openssh_client"
  fi

  # Verify PEM/OpenSSH private key header
  _hdr="$(head -n 1 "$_openssh_client" 2>/dev/null || true)"
  if [ "$_hdr" != "-----BEGIN OPENSSH PRIVATE KEY-----" ]; then
    log_msg "ERROR: invalid OpenSSH key header: $_hdr"
    return 1
  fi

  if [ ! -s "$PERSIST_DIR/authorized_keys" ]; then
    "$CHROOT_DIR/usr/local/bin/dropbearkey" -y -f "$_db_client" | grep '^ssh-' > "$PERSIST_DIR/authorized_keys" || return 1
    chmod 0600 "$PERSIST_DIR/authorized_keys"
  fi

  cp -f "$PERSIST_DIR/authorized_keys" "$CHROOT_DIR/root/.ssh/authorized_keys"
  chmod 0600 "$CHROOT_DIR/root/.ssh/authorized_keys"
  bb chown -R 0:0 "$CHROOT_DIR/root/.ssh" 2>/dev/null || true

  # Export plaintext key & instructions to Download/DSH-Root unless user explicitly cleaned key
  _sd="$(detect_sdcard || true)"
  if [ -n "$_sd" ]; then
    _export_dir="$_sd/Download/DSH-Root"
    mkdir -p "$_export_dir" 2>/dev/null || true
    if [ ! -f "$PERSIST_DIR/.key_cleaned" ]; then
      cp -f "$_openssh_client" "$_export_dir/dsh_root_id_ed25519" 2>/dev/null || true
      chmod 0644 "$_export_dir/dsh_root_id_ed25519" 2>/dev/null || true
    fi
  fi
}

is_port_busy() {
  _port="$1"
  _hex="$(printf '%04X' "$_port")"
  if grep -qiE "^[[:space:]]*[0-9]+:[[:space:]]*[0-9A-F]+:${_hex}[[:space:]].*[[:space:]]0A[[:space:]]" /proc/net/tcp /proc/net/tcp6 2>/dev/null; then
    return 0
  fi
  return 1
}

get_dropbear_pid() {
  _pidfile="$CHROOT_DIR/run/dropbear-dsh.pid"
  [ -f "$_pidfile" ] || return 1
  _pid="$(cat "$_pidfile" 2>/dev/null | tr -d ' \r\n')"
  [ -n "$_pid" ] || return 1
  kill -0 "$_pid" 2>/dev/null || return 1
  _root="$(bb readlink "/proc/$_pid/root" 2>/dev/null || true)"
  [ "$_root" = "$CHROOT_DIR" ] || return 1
  printf '%s\n' "$_pid"
}

pick_free_port() {
  load_config
  _p="${SSH_PORT:-$DEFAULT_PORT}"
  _end=$((_p + 50))
  while [ "$_p" -le "$_end" ]; do
    if ! is_port_busy "$_p"; then
      printf '%s\n' "$_p"
      return 0
    fi
    _p=$((_p + 1))
  done
  printf '%s\n' "$DEFAULT_PORT"
}

write_params_file() {
  _port="$1"
  _sd="$(detect_sdcard || true)"
  [ -n "$_sd" ] || return 0
  _export_dir="$_sd/Download/DSH-Root"
  mkdir -p "$_export_dir" 2>/dev/null || true
  _key_note="/sdcard/Download/DSH-Root/dsh_root_id_ed25519"
  if [ -f "$PERSIST_DIR/.key_cleaned" ]; then
    _key_note="（明文私钥已清理；若需重新导出请执行 ctl.sh init 或删除 $PERSIST_DIR/.key_cleaned）"
  fi
  cat > "$_export_dir/DSH_Go_填写参数.txt" <<EOF
=== DSH Go「添加 SSH 主机」填写清单 ===
名称：本机真 Root
主机：127.0.0.1
端口：${_port}
用户名：root
登录方式：私钥
私钥路径：${_key_note}
实例管理：托管启动
启动命令：/usr/local/bin/dsh web
（如需在 SSH 会话启用原生插件插槽桥接，启动命令改填：/usr/local/bin/dsh web --patch /etc/dsh-app/dsh-web.patch.yml）
工作目录（可选）：/root/workspace

=== 省电与维护命令 ===
一键省电（停 DSH 保留 SSH）：su -c "sh $MODDIR/ctl.sh stop-dsh"
查看状态：su -c "sh $MODDIR/ctl.sh status"
清理明文私钥：su -c "sh $MODDIR/ctl.sh clean-key"
EOF
}

start_dropbear() {
  _existing="$(get_dropbear_pid || true)"
  if [ -n "$_existing" ]; then
    _active="$(cat "$PERSIST_DIR/active_port" 2>/dev/null || echo "$SSH_PORT")"
    write_params_file "$_active"
    set_desc "✅ 已就绪 · 127.0.0.1:${_active} · 参数见 Download/DSH-Root"
    return 0
  fi

  _port="$(pick_free_port)"
  printf '%s\n' "$_port" > "$PERSIST_DIR/active_port"
  rm -f "$CHROOT_DIR/run/dropbear-dsh.pid"

  bb chroot "$CHROOT_DIR" /usr/bin/env -i \
    HOME=/root USER=root LOGNAME=root TERM=xterm-256color TMPDIR=/tmp \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/node/bin:/opt/python/bin \
    /usr/local/bin/dropbear -E -s -g -p "127.0.0.1:${_port}" \
    -P /run/dropbear-dsh.pid -r /etc/dropbear/dropbear_ed25519_host_key \
    >> "$SSHD_LOG_FILE" 2>&1

  sleep 1
  if _pid="$(get_dropbear_pid)"; then
    log_msg "Dropbear started pid=$_pid on 127.0.0.1:$_port"
    write_params_file "$_port"
    set_desc "✅ 已就绪 · 127.0.0.1:${_port} · 参数见 Download/DSH-Root"
    if command -v cmd >/dev/null 2>&1; then
      cmd notification post -S bigtext -t "DSH Native Root 已就绪" "dsh_native_root" \
        "SSH: 127.0.0.1:${_port} | 参数见 Download/DSH-Root" >/dev/null 2>&1 || true
    fi
    return 0
  fi

  log_msg "ERROR: Dropbear failed to start on 127.0.0.1:$_port"
  set_desc "❌ Dropbear 启动失败，请检查 $SSHD_LOG_FILE"
  return 1
}

stop_dropbear() {
  _pid="$(get_dropbear_pid || true)"
  if [ -n "$_pid" ]; then
    kill -TERM "$_pid" 2>/dev/null || true
    sleep 1
    kill -KILL "$_pid" 2>/dev/null || true
  fi
  rm -f "$CHROOT_DIR/run/dropbear-dsh.pid"
}

stop_dsh_procs() {
  _killed=0
  for _pdir in /proc/[0-9]*; do
    _pid="${_pdir#/proc/}"
    [ -d "$_pdir" ] || continue
    [ "$_pid" = "$$" ] && continue
    _root="$(bb readlink "$_pdir/root" 2>/dev/null || true)"
    [ "$_root" = "$CHROOT_DIR" ] || continue
    _exe="$(bb readlink "$_pdir/exe" 2>/dev/null || true)"
    _cmd="$(tr '\0' ' ' < "$_pdir/cmdline" 2>/dev/null || true)"
    case "$_exe:$_cmd" in
      */opt/node/*|*"/usr/local/bin/dsh"*|*"@deepseek-ai/dsh"*)
        kill -TERM "$_pid" 2>/dev/null || true
        _killed=$((_killed + 1))
        ;;
    esac
  done
  if [ "$_killed" -gt 0 ]; then
    sleep 2
    for _pdir in /proc/[0-9]*; do
      _pid="${_pdir#/proc/}"
      [ -d "$_pdir" ] || continue
      _root="$(bb readlink "$_pdir/root" 2>/dev/null || true)"
      [ "$_root" = "$CHROOT_DIR" ] || continue
      _exe="$(bb readlink "$_pdir/exe" 2>/dev/null || true)"
      _cmd="$(tr '\0' ' ' < "$_pdir/cmdline" 2>/dev/null || true)"
      case "$_exe:$_cmd" in
        */opt/node/*|*"/usr/local/bin/dsh"*|*"@deepseek-ai/dsh"*)
          kill -KILL "$_pid" 2>/dev/null || true
          ;;
      esac
    done
  fi
  rm -f "$CHROOT_DIR/root/.dsh-app-remote/web.pid" "$CHROOT_DIR/tmp/dsh-web.pid" 2>/dev/null || true
  log_msg "stop-dsh killed=$_killed"
  printf '%s\n' "$_killed"
}

kill_chroot_procs() {
  _self="$$"
  for _sig in TERM KILL; do
    _found=0
    for _pdir in /proc/[0-9]*; do
      _pid="${_pdir#/proc/}"
      [ -d "$_pdir" ] || continue
      [ "$_pid" = "$_self" ] && continue
      _root="$(bb readlink "$_pdir/root" 2>/dev/null || true)"
      if [ "$_root" = "$CHROOT_DIR" ]; then
        kill "-$_sig" "$_pid" 2>/dev/null || true
        _found=1
      fi
    done
    [ "$_found" -eq 0 ] && break
    [ "$_sig" = "TERM" ] && sleep 2
  done
}

umount_chroot() {
  _mps="$(awk -v p="$CHROOT_DIR" '$2 == p || index($2, p "/") == 1 { print length($2) "\t" $2 }' /proc/mounts 2>/dev/null | sort -rn | cut -f2-)"
  for _mp in $_mps; do
    bb umount "$_mp" 2>/dev/null || bb umount -l "$_mp" 2>/dev/null || true
  done
}
