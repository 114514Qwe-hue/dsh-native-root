#!/system/bin/sh
# Non-interactive manager "Action" button handler (Magisk / KernelSU / APatch).
# Never uses getevent or blocking TTY reads.

MODDIR="${0%/*}"
. "$MODDIR/common.sh"

find_busybox || true

echo "========================================"
echo " DSH Native Root 快速操作"
echo "========================================"

if [ ! -x "$CHROOT_DIR/bin/sh" ]; then
  echo "-> 容器尚未初始化，开始执行初始化..."
  sh "$MODDIR/ctl.sh" init
  exit $?
fi

_db_pid="$(get_dropbear_pid || true)"
if [ -z "$_db_pid" ]; then
  echo "-> Dropbear 未运行，正在拉起 127.0.0.1 SSH..."
  sh "$MODDIR/ctl.sh" restart-ssh
  exit $?
fi

_status="$(sh "$MODDIR/ctl.sh" status)"
printf '%s\n' "$_status"
_dsh_procs="$(printf '%s\n' "$_status" | sed -n 's/^dsh_procs=//p' | head -n 1)"
_key_exported="$(printf '%s\n' "$_status" | sed -n 's/^plaintext_key_exported=//p' | head -n 1)"

if [ "${_dsh_procs:-0}" -gt 0 ] 2>/dev/null; then
  echo ""
  echo "-> 检测到运行中的 DSH/Node 进程，正在省电停机..."
  sh "$MODDIR/ctl.sh" stop-dsh
  if [ "$_key_exported" = "yes" ]; then
    echo "-> 顺便清理已导入的共享存储明文私钥..."
    sh "$MODDIR/ctl.sh" clean-key
  fi
  exit 0
fi

_port="$(cat "$PERSIST_DIR/active_port" 2>/dev/null || echo 2222)"
echo ""
echo "-> 环境健康待命（低功耗模式：仅 Dropbear 运行，DSH 引擎未常驻）"
echo "-> 连接地址: root@127.0.0.1:${_port}"
echo "-> 托管命令: /usr/local/bin/dsh web"
echo "-> 完整参数: /sdcard/Download/DSH-Root/DSH_Go_填写参数.txt"
