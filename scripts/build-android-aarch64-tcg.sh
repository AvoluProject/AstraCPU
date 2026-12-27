#!/usr/bin/env bash
# Research-only Android ARM64 build of QEMU's AArch64 system emulator.
# This produces a CPU smoke-test executable, not an iPhone X/T8015 machine.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
[ -f "$REPO/scripts/build.env" ] && . "$REPO/scripts/build.env"

: "${QEMU_IOS:=$HOME/git-projects/qemu-ios}"
: "${LT_INPUTS:=$HOME/Documents/LightTouch-Development/port-workspace/builds}"
: "${ANDROID_HOME:=$HOME/Android/Sdk}"
: "${ANDROID_NDK_VERSION:=28.2.13676358}"
: "${ANDROID_API:=29}"
: "${JOBS:=$(nproc 2>/dev/null || echo 2)}"
: "${LT_BUILD_ROOT:=$REPO/build}"

OUT="$LT_BUILD_ROOT/android/aarch64-tcg/arm64-v8a"
BUILD="$LT_BUILD_ROOT/obj/android-aarch64-tcg"
DEPS="$LT_INPUTS/backend/deps/arm64-v8a/prefix"
CRYPTO="$LT_INPUTS/backend/crypto/arm64-v8a/prefix"
NDK="$ANDROID_HOME/ndk/$ANDROID_NDK_VERSION"
NDK_BIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
CC="$NDK_BIN/aarch64-linux-android${ANDROID_API}-clang"
CXX="$NDK_BIN/aarch64-linux-android${ANDROID_API}-clang++"
READELF="$NDK_BIN/llvm-readelf"

log() { printf '== %s\n' "$*"; }
need() { [ -e "$1" ] || { printf 'missing %s: %s\n' "$2" "$1" >&2; exit 1; }; }

case "${1:-}" in
  "") ;;
  --clean) rm -rf "$BUILD" "$OUT" ;;
  -h|--help)
    sed -n '1,12p' "$0"
    printf '\nUsage: %s [--clean]\n' "$0"
    exit 0
    ;;
  *) printf 'unknown argument: %s\n' "$1" >&2; exit 2 ;;
esac

need "$QEMU_IOS/configure" "QEMU-iOS source configure script"
need "$QEMU_IOS/contrib/portable" "QEMU-iOS portable source helpers"
need "$DEPS/lib" "Android ARM64 dependency prefix"
need "$CRYPTO/lib" "Android ARM64 crypto dependency prefix"
need "$CC" "Android NDK Clang compiler"
need "$CXX" "Android NDK Clang++ compiler"
need "$READELF" "Android NDK llvm-readelf"
need /usr/bin/cc "host C compiler"
need /usr/bin/python3 "host Python 3"
need "$(command -v ninja || true)" "Ninja"
need "$(command -v pkg-config || true)" "pkg-config"

mkdir -p "$BUILD" "$OUT/lib"
cat > "$BUILD/target-pkg-config" <<'WRAPPER'
#!/bin/sh
exec pkg-config --static "$@"
WRAPPER
chmod +x "$BUILD/target-pkg-config"

# Keep host .pc files out of cross configuration. Dependencies are the same
# Android/Bionic ARM64 prefixes used by the existing Android engine build.
export PKG_CONFIG="$BUILD/target-pkg-config"
export PKG_CONFIG_PATH="$CRYPTO/lib/pkgconfig:$DEPS/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$CRYPTO/lib/pkgconfig:$DEPS/lib/pkgconfig"

if [ ! -f "$BUILD/build.ninja" ]; then
  log "configure qemu-system-aarch64 for Android arm64-v8a (API $ANDROID_API)"
  (
    cd "$BUILD"
    "$QEMU_IOS/configure" \
      --target-list=aarch64-softmmu \
      --without-default-features \
      --without-default-devices \
      --with-devices-arm=portable \
      --enable-tcg \
      --enable-pixman \
      --enable-gcrypt \
      --enable-slirp \
      --disable-kvm \
      --disable-docs \
      --disable-tools \
      --disable-werror \
      --disable-containers \
      --audio-drv-list= \
      --python=/usr/bin/python3 \
      --cross-prefix= \
      --host-cc=/usr/bin/cc \
      --cpu=aarch64 \
      --cc="$CC" \
      --cxx="$CXX" \
      "--extra-cflags=-O2 -fPIE -DQEMU_IOS_PORTABLE_CRYPTO" \
      "--extra-ldflags=-L$DEPS/lib -pie" \
      > "$BUILD/configure.out" 2>&1
  ) || { tail -60 "$BUILD/configure.out" >&2; exit 1; }
fi

log "build qemu-system-aarch64"
ninja -C "$BUILD" -j"$JOBS" > "$BUILD/ninja.out" 2>&1 || {
  tail -80 "$BUILD/ninja.out" >&2
  exit 1
}

QEMU_BIN="$BUILD/qemu-system-aarch64"
need "$QEMU_BIN" "AArch64 system emulator output"

HEADER="$("$READELF" -h "$QEMU_BIN")"
printf '%s\n' "$HEADER" > "$OUT/elf-header.txt"
printf '%s\n' "$("$READELF" -l "$QEMU_BIN")" > "$OUT/elf-program-headers.txt"
printf '%s\n' "$("$READELF" -d "$QEMU_BIN" 2>/dev/null || true)" > "$OUT/elf-dynamic.txt"

printf '%s\n' "$HEADER" | grep -Eq 'Class:.*ELF64' || { echo 'output is not ELF64' >&2; exit 1; }
printf '%s\n' "$HEADER" | grep -Eq 'Machine:.*AArch64' || { echo 'output is not AArch64' >&2; exit 1; }
grep -q 'INTERP' "$OUT/elf-program-headers.txt" || {
  echo 'output has no PT_INTERP; expected an Android PIE executable, not a shared library' >&2
  exit 1
}

# Copy the executable under a jniLibs-compatible name. It remains a child
# process executable; the .so suffix is only for Android's native-library
# extraction into ApplicationInfo.nativeLibraryDir.
cp "$QEMU_BIN" "$OUT/libqemu-system-aarch64.so"

# Copy any non-platform shared-library dependencies into the sidecar lib/ directory.
# Android platform libraries are supplied by Bionic; third-party libraries are
# staged in lib/ and recorded for the future process adapter's LD_LIBRARY_PATH.
SYSROOT="$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android"
find_system_lib() {
  local soname="$1" candidate
  for candidate in "$SYSROOT/$ANDROID_API/$soname" "$SYSROOT/$soname"; do
    [ -f "$candidate" ] && { printf '%s\n' "$candidate"; return 0; }
  done
  return 1
}
find_third_party_lib() {
  local root soname
  soname="$1"
  for root in "$DEPS/lib" "$CRYPTO/lib"; do
    [ -d "$root" ] || continue
    find -L "$root" -maxdepth 1 -type f -name "$soname" -print -quit 2>/dev/null
  done
}

declare -A seen=()
queue=("$OUT/libqemu-system-aarch64.so")
while ((${#queue[@]})); do
  current="${queue[0]}"
  queue=("${queue[@]:1}")
  while IFS= read -r soname; do
    [ -n "$soname" ] || continue
    [ -z "${seen[$soname]+x}" ] || continue
    seen[$soname]=1
    if find_system_lib "$soname" >/dev/null; then
      continue
    fi
    if [ "$soname" = "libc++_shared.so" ]; then
      CXX_RUNTIME="$NDK_BIN/../sysroot/usr/lib/aarch64-linux-android/libc++_shared.so"
      need "$CXX_RUNTIME" "NDK libc++_shared runtime"
      cp "$CXX_RUNTIME" "$OUT/lib/$soname"
      queue+=("$OUT/lib/$soname")
      continue
    fi
    source="$(find_third_party_lib "$soname" | head -n 1)"
    [ -n "$source" ] || {
      printf 'unresolved non-platform DT_NEEDED library: %s (from %s)\n' "$soname" "$current" >&2
      exit 1
    }
    destination="$OUT/lib/$soname"
    cp -L "$source" "$destination"
    queue+=("$destination")
  done < <("$READELF" -d "$current" 2>/dev/null | sed -n 's/.*Shared library: \[\([^]]*\)\].*/\1/p')
done

# Android's C++ runtime is app-bundled for a child executable, not assumed to
# exist in the platform namespace.
QEMU_REVISION="$(git -C "$QEMU_IOS" rev-parse HEAD 2>/dev/null || echo unknown)"
REPO_REVISION="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo unknown)"
python3 - "$OUT" "$QEMU_REVISION" "$REPO_REVISION" "$ANDROID_NDK_VERSION" "$ANDROID_API" "$READELF" <<'PY'
import hashlib, json, pathlib, subprocess, sys
out = pathlib.Path(sys.argv[1])
qemu_revision, repo_revision, ndk_revision, api, readelf = sys.argv[2:]
executable = out / "libqemu-system-aarch64.so"
needed_text = subprocess.run([readelf, "-d", str(executable)], check=False, text=True, capture_output=True).stdout
needed = []
for line in needed_text.splitlines():
    marker = "Shared library: ["
    if marker in line:
        needed.append(line.split(marker, 1)[1].split("]", 1)[0])
third_party_libraries = []
for library in sorted((out / "lib").glob("*.so")):
    third_party_libraries.append({
        "file_name": library.name,
        "size_bytes": library.stat().st_size,
        "sha256": hashlib.sha256(library.read_bytes()).hexdigest(),
    })
manifest = {
    "artifact": "AstraCPU AArch64 TCG system-emulation executable",
    "status": "experimental-unvalidated",
    "host_abi": "arm64-v8a",
    "guest_target": "aarch64-softmmu",
    "guest_machine": "virt",
    "guest_os": "bare-metal smoke guest only",
    "android_api": int(api),
    "ndk_revision": ndk_revision,
    "repository_revision": repo_revision,
    "qemu_source_revision": qemu_revision,
    "executable": executable.name,
    "sha256": hashlib.sha256(executable.read_bytes()).hexdigest(),
    "size_bytes": executable.stat().st_size,
    "dt_needed": sorted(set(needed)),
    "third_party_library_directory": "lib/",
    "third_party_libraries": third_party_libraries,
    "limitations": [
        "CPU/system-target smoke build only; no T8015/D22AP machine model",
        "not integrated into the Android app process adapter",
        "not a bootable iOS 11 engine",
    ],
}
(out / "aarch64-smoke-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
PY

log "built research artifact: $OUT/libqemu-system-aarch64.so"
log "manifest: $OUT/aarch64-smoke-manifest.json"
log "This is not an iPhone X/iOS 11 boot engine."
