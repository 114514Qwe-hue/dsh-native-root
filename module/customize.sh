#!/system/bin/sh
# Fast flash-time installer (<3s): no network, no rootfs copy, no mounts.

if [ "${ARCH:-}" != "arm64" ]; then
  abort "! 仅支持 arm64 (aarch64) 设备，当前架构: ${ARCH:-unknown}"
fi

ui_print "- 正在安装 DSH Native Root (v1.0.0)..."

mkdir -p /data/adb/dsh-native-root
chmod 0700 /data/adb/dsh-native-root

for f in "$MODPATH"/*.sh "$MODPATH"/bin/*; do
  [ -e "$f" ] && chmod 0755 "$f"
done

if [ -d "$MODPATH/webroot" ]; then
  chmod 0755 "$MODPATH/webroot"
  chmod 0644 "$MODPATH"/webroot/* 2>/dev/null || true
fi

ui_print "- 架构校验通过 (arm64)，已保留持久化密钥目录"
ui_print "- 重启手机后将自动完成首次初始化并启动 127.0.0.1 SSH"
ui_print "- 也可在管理器点击「操作」按钮随时触发初始化或省电停机"
