#!/usr/bin/env sh
# Package the Magisk / KernelSU / APatch module zip with strict LF & sh -n checks.
#
# Usage:
#   ./build.sh [OUTPUT_DIR]
set -eu

ROOT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
MOD_DIR="$ROOT_DIR/module"
OUT_DIR="${1:-$ROOT_DIR/dist}"

log() { printf '[build] %s\n' "$*"; }
die() { printf '[build] ERROR: %s\n' "$*" >&2; exit 1; }

[ -f "$MOD_DIR/module.prop" ] || die "Missing $MOD_DIR/module.prop"

# 1. Verify LF line endings and POSIX sh -n syntax for all shell scripts
for f in $(find "$ROOT_DIR" -maxdepth 3 -type f -name '*.sh' ! -path '*/node_modules/*' ! -path '*/.build-static/*' ! -path '*/_refs/*' | sort); do
  if grep -q "$(printf '\r')" "$f"; then
    die "CRLF detected in $f (only LF is allowed)"
  fi
  if head -n 1 "$f" | grep -q 'bash'; then
    bash -n "$f" || die "bash -n syntax check failed for $f"
  else
    sh -n "$f" || die "sh -n syntax check failed for $f"
  fi
done
log "LF and sh -n checks passed for all shell scripts."

# 2. Verify required static binaries exist when packaging release zip
[ -f "$MOD_DIR/bin/dropbearmulti" ] || die "Missing $MOD_DIR/bin/dropbearmulti (run scripts/build-static-bins.sh first)"
[ -f "$MOD_DIR/bin/sftp-server" ] || die "Missing $MOD_DIR/bin/sftp-server (run scripts/build-static-bins.sh first)"

VERSION="$(sed -n 's/^version=//p' "$MOD_DIR/module.prop" | head -n 1 | tr -d '\r')"
[ -n "$VERSION" ] || die "Cannot read version= from module.prop"

mkdir -p "$OUT_DIR"
OUT_DIR="$(CDPATH= cd -- "$OUT_DIR" && pwd)"
ZIP_FIXED="$OUT_DIR/dsh-native-root-arm64.zip"
ZIP_VERSIONED="$OUT_DIR/dsh-native-root-${VERSION}-arm64.zip"
rm -f "$ZIP_FIXED" "$ZIP_VERSIONED" "$OUT_DIR/SHA256SUMS.txt"

(
  cd "$MOD_DIR"
  if command -v zip >/dev/null 2>&1; then
    zip -r9 "$ZIP_FIXED" . -x 'bin/.gitkeep'
  elif command -v python3 >/dev/null 2>&1; then
    python3 - "$MOD_DIR" "$ZIP_FIXED" <<'PYEOF'
import os, sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(dst, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
    for root, dirs, files in os.walk(src):
        dirs.sort()
        for name in sorted(files):
            if name == ".gitkeep":
                continue
            full = os.path.join(root, name)
            rel = os.path.relpath(full, src).replace(os.sep, "/")
            zi = zipfile.ZipInfo.from_file(full, rel)
            if rel.endswith(".sh") or rel.startswith("bin/"):
                zi.external_attr = (0o100755 & 0xFFFF) << 16
            else:
                zi.external_attr = (0o100644 & 0xFFFF) << 16
            with open(full, "rb") as fp:
                zf.writestr(zi, fp.read(), compress_type=zipfile.ZIP_DEFLATED)
PYEOF
  else
    die "Neither zip nor python3 is available to build module archive"
  fi
)

cp -f "$ZIP_FIXED" "$ZIP_VERSIONED"

(
  cd "$OUT_DIR"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$(basename "$ZIP_FIXED")" "$(basename "$ZIP_VERSIONED")" > SHA256SUMS.txt
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$(basename "$ZIP_FIXED")" "$(basename "$ZIP_VERSIONED")" > SHA256SUMS.txt
  fi
)

log "Packaged:"
ls -lh "$ZIP_FIXED" "$ZIP_VERSIONED" "$OUT_DIR/SHA256SUMS.txt"
cat "$OUT_DIR/SHA256SUMS.txt"
