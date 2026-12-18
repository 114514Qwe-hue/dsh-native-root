#!/usr/bin/env sh
# Automated unit tests for:
# 1. uninstall.sh residual-mount safety guard (never rm -rf if mount remains)
# 2. uninstall.sh deepest-path-first unmount ordering
# 3. common.sh set_desc() with special chars (|, &, /, \, $, quotes)

set -eu

ROOT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
TMP_TEST="$(mktemp -d 2>/dev/null || mktemp -d -t dsh_test)"
cleanup() {
  rm -rf "$TMP_TEST"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

# ---- Test 1: set_desc() with special delimiter characters ----
cp "$ROOT_DIR/module/module.prop" "$TMP_TEST/module.prop"
MODDIR="$ROOT_DIR/module"
. "$ROOT_DIR/module/common.sh"

TRICKY='✅ 已就绪 · 127.0.0.1:2222 | a&b \1 /tmp/$HOME "q" '\''s'\'''
set_desc "$TRICKY" "$TMP_TEST/module.prop"

GOT="$(sed -n 's/^description=//p' "$TMP_TEST/module.prop" | head -n 1)"
[ "$GOT" = "$TRICKY" ] || fail "set_desc mismatch: got=[$GOT] want=[$TRICKY]"
grep -q '^id=dsh_native_root$' "$TMP_TEST/module.prop" || fail "set_desc corrupted id="
grep -q '^author=pxphuzu$' "$TMP_TEST/module.prop" || fail "set_desc corrupted author="
printf 'PASS: Test 1 set_desc special characters\n'

# ---- Test 2: uninstall.sh aborts BEFORE rm -rf when residual mount exists ----
FAKE_BIN="$TMP_TEST/bin"
FAKE_CHROOT="$TMP_TEST/chroot"
FAKE_PERSIST="$TMP_TEST/persist"
FAKE_SDCARD="$TMP_TEST/sdcard"
FAKE_MOUNTS="$TMP_TEST/mounts"
UMOUNT_LOG="$TMP_TEST/umount.log"
mkdir -p "$FAKE_BIN" "$FAKE_CHROOT/dev/pts" "$FAKE_CHROOT/proc" "$FAKE_PERSIST" "$FAKE_SDCARD/Download/DSH-Root"
printf 'canary-must-survive\n' > "$FAKE_CHROOT/canary.txt"

cat > "$FAKE_BIN/umount" <<EOF
#!/usr/bin/env sh
# Mock umount: log primary umount order (without -l), keep FAKE_MOUNTS untouched
LAZY=0
TARGET=""
for a in "\$@"; do
  case "\$a" in
    -l) LAZY=1 ;;
    -*) ;;
    *) TARGET="\$a" ;;
  esac
done
if [ "\$LAZY" -eq 0 ] && [ -n "\$TARGET" ]; then
  printf '%s\n' "\$TARGET" >> "$UMOUNT_LOG"
fi
exit 1
EOF
chmod 0755 "$FAKE_BIN/umount"

cat > "$FAKE_MOUNTS" <<EOF
proc $FAKE_CHROOT/proc proc rw,relatime 0 0
devtmpfs $FAKE_CHROOT/dev devtmpfs rw 0 0
devpts $FAKE_CHROOT/dev/pts devpts rw 0 0
EOF

: > "$UMOUNT_LOG"
set +e
PATH="$FAKE_BIN:$PATH" \
  MODDIR="$ROOT_DIR/module" \
  CHROOT_DIR="$FAKE_CHROOT" \
  PERSIST_DIR="$FAKE_PERSIST" \
  MOUNTS_FILE="$FAKE_MOUNTS" \
  SDCARD_ROOT="$FAKE_SDCARD" \
  DSH_NO_BUSYBOX=1 \
  DSH_TEST_NO_PROC_KILL=1 \
  sh "$ROOT_DIR/module/uninstall.sh" 2>/dev/null
RC=$?
set -e

[ "$RC" -eq 1 ] || fail "uninstall.sh should exit 1 when residual mount exists (got $RC)"
[ -f "$FAKE_CHROOT/canary.txt" ] || fail "CRITICAL: uninstall.sh deleted canary.txt despite residual mount!"

# Verify deepest-path-first umount order
FIRST_UMOUNT="$(sed -n '1p' "$UMOUNT_LOG")"
SECOND_UMOUNT="$(sed -n '2p' "$UMOUNT_LOG")"
THIRD_UMOUNT="$(sed -n '3p' "$UMOUNT_LOG")"
[ "$FIRST_UMOUNT" = "$FAKE_CHROOT/dev/pts" ] || fail "Expected deepest mount first ($FAKE_CHROOT/dev/pts), got [$FIRST_UMOUNT]"
[ "$SECOND_UMOUNT" = "$FAKE_CHROOT/proc" ] || fail "Expected second deepest ($FAKE_CHROOT/proc), got [$SECOND_UMOUNT]"
[ "$THIRD_UMOUNT" = "$FAKE_CHROOT/dev" ] || fail "Expected shallowest last ($FAKE_CHROOT/dev), got [$THIRD_UMOUNT]"
printf 'PASS: Test 2 uninstall residual-mount guard & deepest-first umount order\n'

# ---- Test 3: uninstall.sh succeeds and cleans directories once all mounts are gone ----
: > "$UMOUNT_LOG"
cat > "$FAKE_BIN/umount" <<EOF
#!/usr/bin/env sh
# Mock umount: remove matching mountpoint from FAKE_MOUNTS on clean unmount
TARGET=""
for a in "\$@"; do
  case "\$a" in
    -*) ;;
    *) TARGET="\$a" ;;
  esac
done
printf '%s\n' "\$TARGET" >> "$UMOUNT_LOG"
grep -vF " \$TARGET " "$FAKE_MOUNTS" > "$FAKE_MOUNTS.tmp" || true
mv -f "$FAKE_MOUNTS.tmp" "$FAKE_MOUNTS"
exit 0
EOF
chmod 0755 "$FAKE_BIN/umount"

cat > "$FAKE_MOUNTS" <<EOF
tmpfs /data/local/tmp tmpfs rw 0 0
proc $FAKE_CHROOT/proc proc rw,relatime 0 0
devtmpfs $FAKE_CHROOT/dev devtmpfs rw 0 0
devpts $FAKE_CHROOT/dev/pts devpts rw 0 0
EOF

PATH="$FAKE_BIN:$PATH" \
  MODDIR="$ROOT_DIR/module" \
  CHROOT_DIR="$FAKE_CHROOT" \
  PERSIST_DIR="$FAKE_PERSIST" \
  MOUNTS_FILE="$FAKE_MOUNTS" \
  SDCARD_ROOT="$FAKE_SDCARD" \
  DSH_NO_BUSYBOX=1 \
  DSH_TEST_NO_PROC_KILL=1 \
  sh "$ROOT_DIR/module/uninstall.sh"

[ ! -e "$FAKE_CHROOT" ] || fail "uninstall.sh did not remove clean FAKE_CHROOT"
[ ! -e "$FAKE_PERSIST" ] || fail "uninstall.sh did not remove clean FAKE_PERSIST"
[ ! -e "$FAKE_SDCARD/Download/DSH-Root" ] || fail "uninstall.sh did not remove Download/DSH-Root"
grep -qF "/data/local/tmp" "$FAKE_MOUNTS" || fail "uninstall.sh touched unrelated mount!"
printf 'PASS: Test 3 uninstall clean cleanup preserves unrelated mounts\n'
