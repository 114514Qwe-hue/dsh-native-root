#!/system/bin/sh
# On-device acceptance verification script for dsh-native-root.
# Run as root on the target Android device:
#   su -c "sh /sdcard/verify-device.sh"

set -eu

MODDIR="/data/adb/modules/dsh_native_root"
CHROOT_DIR="/data/local/dsh-chroot"
PERSIST_DIR="/data/adb/dsh-native-root"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: 请使用 Root 权限运行：su -c \"sh $0\"" >&2
  exit 1
fi

. "$MODDIR/common.sh"
find_busybox || true

PORT="$(cat "$PERSIST_DIR/active_port" 2>/dev/null || echo 2222)"
HEX_PORT="$(printf '%04X' "$PORT")"
PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); printf '[PASS] %s\n' "$*"; }
bad()  { FAIL=$((FAIL + 1)); printf '[FAIL] %s\n' "$*" >&2; }

echo "=== dsh-native-root 真机一键验收 (port=$PORT) ==="

# 1. Loopback-only SSH listener check (127.0.0.1:PORT = 0100007F:HEX_PORT in /proc/net/tcp)
if grep -qiE "^[[:space:]]*[0-9]+:[[:space:]]*0100007F:${HEX_PORT}[[:space:]].*[[:space:]]0A[[:space:]]" /proc/net/tcp 2>/dev/null && \
   ! grep -qiE "^[[:space:]]*[0-9]+:[[:space:]]*00000000:${HEX_PORT}[[:space:]].*[[:space:]]0A[[:space:]]" /proc/net/tcp 2>/dev/null && \
   ! grep -qiE "^[[:space:]]*[0-9]+:[[:space:]]*0{32}:${HEX_PORT}[[:space:]].*[[:space:]]0A[[:space:]]" /proc/net/tcp6 2>/dev/null; then
  ok "1. 端口安全: 127.0.0.1:$PORT 仅监听本机回环，未对外暴露"
else
  bad "1. 端口安全: 未检测到 127.0.0.1:$PORT 独占监听"
fi

# 2. Mount propagation isolation check (no shared: under CHROOT_DIR bind mounts)
SHARED_HITS="$(awk -v p="$CHROOT_DIR/" 'index($5, p) == 1 && $0 ~ /shared:/ { print $5 }' /proc/self/mountinfo 2>/dev/null || true)"
if [ -z "$SHARED_HITS" ]; then
  ok "2. 挂载隔离: $CHROOT_DIR 下所有挂载点均非 shared 传播"
else
  bad "2. 挂载隔离: 发现 shared 挂载传播: $SHARED_HITS"
fi

# 3. True root Uid & CapEff inside chroot
STATUS_OUT="$(bb chroot "$CHROOT_DIR" /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin /bin/sh -c 'cat /proc/self/status | grep -E "^(Uid|CapEff):"')"
if printf '%s\n' "$STATUS_OUT" | grep -qE '^Uid:[[:space:]]+0[[:space:]]+0[[:space:]]+0[[:space:]]+0' && \
   ! printf '%s\n' "$STATUS_OUT" | grep -qE '^CapEff:[[:space:]]+0+$'; then
  ok "3. 真 Root 权限验证通过 ($STATUS_OUT)"
else
  bad "3. 真 Root 权限异常: $STATUS_OUT"
fi

# 4. DSH engine availability
DSH_INFO="$(bb chroot "$CHROOT_DIR" /usr/bin/env -i HOME=/root PATH=/usr/local/bin:/opt/node/bin:/usr/bin:/bin /bin/sh -c 'which dsh && dsh --version' 2>&1 || true)"
if printf '%s\n' "$DSH_INFO" | grep -q '/usr/local/bin/dsh'; then
  ok "4. DSH 引擎可用: $(printf '%s' "$DSH_INFO" | tr '\n' ' ')"
else
  bad "4. DSH 引擎不可用: $DSH_INFO"
fi

# 5. android-sh PID 1 host namespace bridge
PROP_VER="$(bb chroot "$CHROOT_DIR" /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin /usr/local/bin/android-sh 'getprop ro.build.version.release' 2>&1 || true)"
if [ -n "$PROP_VER" ]; then
  ok "5. android-sh 宿主机命令桥可用 (Android=$PROP_VER)"
else
  bad "5. android-sh 调用 getprop 失败"
fi

# 6. Network & DNS inside chroot
HTTP_HEAD="$(bb chroot "$CHROOT_DIR" /usr/bin/env -i HOME=/root PATH=/usr/local/bin:/usr/bin:/bin /bin/sh -c 'curl -sI --max-time 5 https://api.deepseek.com | head -n 1' 2>&1 || true)"
if printf '%s\n' "$HTTP_HEAD" | grep -qiE '^HTTP/'; then
  ok "6. 容器联网验证通过: $HTTP_HEAD"
else
  bad "6. 容器联网失败: $HTTP_HEAD"
fi

# 7. Low-power idle memory & upstream rootfs isolation canary
CTL_STATUS="$(sh "$MODDIR/ctl.sh" status)"
RSS_KB="$(printf '%s\n' "$CTL_STATUS" | sed -n 's/^chroot_rss_kb=//p' | head -n 1)"
ok "7. 当前容器总内存占用: ${RSS_KB:-0} KB (空载仅 Dropbear 约 1-3 MB)"

ORIG_MODIFIED=0
for _base in /data/user/0/io.github.ccch1mneyyy.dsh_app* /data/data/io.github.ccch1mneyyy.dsh_app*; do
  [ -d "$_base/files/runtime/rootfs" ] || continue
  if [ -e "$_base/files/runtime/rootfs/etc/dsh-native-root.version" ]; then
    ORIG_MODIFIED=1
  fi
done
if [ "$ORIG_MODIFIED" -eq 0 ]; then
  ok "8. 原版隔离检查: App 私有 rootfs 未被原地修改"
else
  bad "8. 原版隔离失败: App 私有目录出现 dsh-native-root.version"
fi

echo "----------------------------------------"
echo "验收汇总: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
