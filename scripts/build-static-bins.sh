#!/usr/bin/env bash
# Cross-compile fully static arm64 (aarch64-linux-musl) dropbearmulti + sftp-server
# from official upstream source tarballs.
#
# Usage:
#   scripts/build-static-bins.sh [OUTPUT_DIR]
# Default OUTPUT_DIR: <repo>/module/bin
set -euo pipefail

ROOT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
OUT_DIR="${1:-$ROOT_DIR/module/bin}"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/.build-static}"
CACHE_DIR="${CACHE_DIR:-$WORK_DIR/cache}"
DEPS_PREFIX="$WORK_DIR/deps-arm64"

ZLIB_VERSION="${ZLIB_VERSION:-1.3.1}"
MUSL_VERSION="${MUSL_VERSION:-1.2.5}"
DROPBEAR_VERSION="${DROPBEAR_VERSION:-2024.86}"
OPENSSH_VERSION="${OPENSSH_VERSION:-9.9p2}"

log() { printf '[build-static] %s\n' "$*" >&2; }
die() { printf '[build-static] ERROR: %s\n' "$*" >&2; exit 1; }

mkdir -p "$OUT_DIR" "$WORK_DIR" "$CACHE_DIR" "$DEPS_PREFIX"
OUT_DIR="$(CDPATH= cd -- "$OUT_DIR" && pwd)"

fetch() {
  local dest="$1"
  shift
  if [ -s "$dest" ]; then
    log "Using cached $(basename "$dest")"
    return 0
  fi
  local url
  for url in "$@"; do
    [ -n "$url" ] || continue
    log "Downloading $url"
    if curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 10 --max-time 90 -o "$dest.part" "$url"; then
      mv -f "$dest.part" "$dest"
      sha256sum "$dest" >&2 || true
      return 0
    fi
  done
  rm -f "$dest.part"
  die "Failed to download $(basename "$dest")"
}

setup_toolchain() {
  if command -v aarch64-linux-musl-gcc >/dev/null 2>&1; then
    TC_BIN="$(dirname "$(command -v aarch64-linux-musl-gcc)")"
    TC_PREFIX="aarch64-linux-musl"
    log "Using preinstalled aarch64-linux-musl-gcc at $TC_BIN"
    return 0
  fi
  if [ "$(uname -m)" = "aarch64" ] && ldd --version 2>&1 | grep -qi musl; then
    log "Running natively on musl aarch64"
    TC_BIN=""
    return 0
  fi

  command -v aarch64-linux-gnu-gcc >/dev/null 2>&1 || \
    die "Neither aarch64-linux-musl-gcc nor aarch64-linux-gnu-gcc found"

  local musl_sysroot="$WORK_DIR/musl-sysroot"
  local tc_bin="$WORK_DIR/tc-bin"
  if [ ! -x "$tc_bin/aarch64-linux-musl-gcc" ] || [ ! -f "$musl_sysroot/lib/musl-gcc.specs" ]; then
    local src_tar="$CACHE_DIR/musl-${MUSL_VERSION}.tar.gz"
    fetch "$src_tar" \
      "https://deb.debian.org/debian/pool/main/m/musl/musl_${MUSL_VERSION}.orig.tar.gz" \
      "https://musl.libc.org/releases/musl-${MUSL_VERSION}.tar.gz" \
      "http://archive.ubuntu.com/ubuntu/pool/universe/m/musl/musl_${MUSL_VERSION}.orig.tar.gz"
    local bdir="$WORK_DIR/musl-${MUSL_VERSION}"
    rm -rf "$bdir" "$musl_sysroot" "$tc_bin"
    mkdir -p "$bdir" "$musl_sysroot" "$tc_bin"
    tar -xzf "$src_tar" --strip-components=1 -C "$bdir"
    (
      cd "$bdir"
      CC=aarch64-linux-gnu-gcc \
      CROSS_COMPILE=aarch64-linux-gnu- \
      ./configure --prefix="$musl_sysroot" --host=aarch64-linux-gnu --disable-shared --enable-wrapper=gcc
      make -j"$(nproc 2>/dev/null || echo 2)"
      make install
      [ -f "$musl_sysroot/lib/musl-gcc.specs" ] || die "musl-gcc.specs was not generated"
    )
    # Expose Linux UAPI headers from cross sysroot alongside musl libc headers
    for hdr_dir in linux asm asm-generic; do
      if [ -d "/usr/aarch64-linux-gnu/include/$hdr_dir" ]; then
        ln -sfn "/usr/aarch64-linux-gnu/include/$hdr_dir" "$musl_sysroot/include/$hdr_dir"
      fi
    done
    cat > "$tc_bin/aarch64-linux-musl-gcc" <<EOF
#!/usr/bin/env sh
exec aarch64-linux-gnu-gcc -specs "${musl_sysroot}/lib/musl-gcc.specs" "\$@"
EOF
    chmod 0755 "$tc_bin/aarch64-linux-musl-gcc"
    for tool in ar ranlib strip ld nm objcopy; do
      ln -sfn "$(command -v "aarch64-linux-gnu-${tool}")" "$tc_bin/aarch64-linux-musl-${tool}"
    done
  fi
  TC_BIN="$tc_bin"
  TC_PREFIX="aarch64-linux-musl"
  export PATH="$TC_BIN:$PATH"
  log "Toolchain ready via musl-${MUSL_VERSION} + gcc-aarch64-linux-gnu: dir=$TC_BIN"
}

setup_toolchain
TC_PREFIX="${TC_PREFIX:-aarch64-linux-musl}"
export CC="${TC_PREFIX}-gcc"
export AR="${TC_PREFIX}-ar"
export RANLIB="${TC_PREFIX}-ranlib"
export STRIP="${TC_PREFIX}-strip"
if ! command -v "$CC" >/dev/null 2>&1; then
  export CC="gcc" AR="ar" RANLIB="ranlib" STRIP="strip"
fi
"$CC" --version >&2

NPROC="$(nproc 2>/dev/null || echo 2)"

build_zlib() {
  local src_tar="$CACHE_DIR/zlib-${ZLIB_VERSION}.tar.gz"
  fetch "$src_tar" \
    "https://github.com/madler/zlib/releases/download/v${ZLIB_VERSION}/zlib-${ZLIB_VERSION}.tar.gz" \
    "https://zlib.net/zlib-${ZLIB_VERSION}.tar.gz"
  local bdir="$WORK_DIR/zlib-${ZLIB_VERSION}"
  rm -rf "$bdir"
  tar -xzf "$src_tar" -C "$WORK_DIR"
  (
    cd "$bdir"
    CHOST="${TC_PREFIX}" ./configure --prefix="$DEPS_PREFIX" --static
    make -j"$NPROC"
    make install
  )
}

build_dropbear() {
  local src_tar="$CACHE_DIR/dropbear-${DROPBEAR_VERSION}.tar.bz2"
  fetch "$src_tar" \
    "https://github.com/mkj/dropbear/releases/download/DROPBEAR_${DROPBEAR_VERSION}/dropbear-${DROPBEAR_VERSION}.tar.bz2" \
    "https://matt.ucc.asn.au/dropbear/releases/dropbear-${DROPBEAR_VERSION}.tar.bz2"
  local bdir="$WORK_DIR/dropbear-${DROPBEAR_VERSION}"
  rm -rf "$bdir"
  tar -xjf "$src_tar" -C "$WORK_DIR"
  cat > "$bdir/localoptions.h" <<'EOF'
#ifndef LOCALOPTIONS_H_
#define LOCALOPTIONS_H_

#define SFTPSERVER_PATH "/usr/local/libexec/sftp-server"
#define DROPBEAR_SVR_LOCALTCPFWD 1
#define DROPBEAR_SVR_REMOTETCPFWD 1
#define DEFAULT_PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/node/bin:/opt/python/bin"
#define DEFAULT_ROOT_PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/node/bin:/opt/python/bin"
#define DO_MOTD 0

#endif
EOF
  (
    cd "$bdir"
    LDFLAGS="-static -L${DEPS_PREFIX}/lib" ./configure \
      --host="${TC_PREFIX}" \
      --with-zlib="$DEPS_PREFIX" \
      --enable-static \
      --disable-lastlog \
      --disable-utmp \
      --disable-utmpx \
      --disable-wtmp \
      --disable-wtmpx \
      --disable-loginfunc \
      --disable-pututline \
      --disable-pututxline
    make PROGRAMS="dropbear dbclient dropbearkey dropbearconvert scp" MULTI=1 STATIC=1 LDFLAGS="-static -L${DEPS_PREFIX}/lib" -j"$NPROC"
    cp dropbearmulti "$OUT_DIR/dropbearmulti"
    "$STRIP" "$OUT_DIR/dropbearmulti" || true
    chmod 0755 "$OUT_DIR/dropbearmulti"
  )
}

build_sftp_server() {
  local src_tar="$CACHE_DIR/openssh-${OPENSSH_VERSION}.tar.gz"
  fetch "$src_tar" \
    "https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-${OPENSSH_VERSION}.tar.gz" \
    "https://ftp.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-${OPENSSH_VERSION}.tar.gz"
  local bdir="$WORK_DIR/openssh-${OPENSSH_VERSION}"
  rm -rf "$bdir"
  tar -xzf "$src_tar" -C "$WORK_DIR"
  (
    cd "$bdir"
    CPPFLAGS="-I${DEPS_PREFIX}/include" \
    LDFLAGS="-static -L${DEPS_PREFIX}/lib" \
    ac_cv_func_malloc_0_nonnull=yes \
    ac_cv_func_realloc_0_nonnull=yes \
    ./configure \
      --host="${TC_PREFIX}" \
      --with-zlib="$DEPS_PREFIX" \
      --without-zlib-version-check \
      --without-openssl \
      --without-pam \
      --without-selinux \
      --without-audit \
      --without-libedit \
      --disable-lastlog \
      --disable-utmp \
      --disable-utmpx \
      --disable-wtmp \
      --disable-wtmpx \
      --disable-strip
    make -j"$NPROC" sftp-server
    cp sftp-server "$OUT_DIR/sftp-server"
    "$STRIP" "$OUT_DIR/sftp-server" || true
    chmod 0755 "$OUT_DIR/sftp-server"
  )
}

build_zlib
build_dropbear
build_sftp_server

log "Built binaries in $OUT_DIR:"
ls -lh "$OUT_DIR/dropbearmulti" "$OUT_DIR/sftp-server" >&2
file "$OUT_DIR/dropbearmulti" "$OUT_DIR/sftp-server" >&2 || true
