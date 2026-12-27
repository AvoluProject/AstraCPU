#!/data/data/com.termux/files/usr/bin/sh
# Run from a private Termux directory, not /sdcard (shared storage is noexec).
# Extract the full runtime-smoke ZIP, then:
#   mkdir -p "$HOME/idroid-x-aarch64"
#   cp -R /sdcard/Download/iDroid-X-AArch64-Android-Runtime-Smoke/. "$HOME/idroid-x-aarch64/"
#   cd "$HOME/idroid-x-aarch64"
#   sh ./run-on-android.sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BIN="$ROOT/libqemu-system-aarch64.so"
GUEST="$ROOT/virt-uart-smoke.bin"
MANIFEST="$ROOT/aarch64-smoke-manifest.json"
REPORT="$ROOT/android-runtime-smoke.txt"
MARKER="IDROID-X AARCH64 VIRT GUEST BOOT OK"
QEMU_PID=""

fail() {
    printf 'FAIL: %s\n' "$*" | tee -a "$REPORT"
    exit 1
}

cleanup_qemu() {
    if [ -n "$QEMU_PID" ]; then
        kill "$QEMU_PID" 2>/dev/null || true
        wait "$QEMU_PID" 2>/dev/null || true
        QEMU_PID=""
    fi
}
trap cleanup_qemu EXIT INT TERM

: > "$REPORT"
printf 'iDroid X Android AArch64 runtime smoke\n' | tee -a "$REPORT"
printf 'Date: %s\n' "$(date 2>/dev/null || echo unknown)" | tee -a "$REPORT"
printf 'Host: %s\n' "$(uname -m 2>/dev/null || echo unknown)" | tee -a "$REPORT"
printf 'Android ABI: %s\n\n' "$(getprop ro.product.cpu.abi 2>/dev/null || echo unknown)" | tee -a "$REPORT"

[ -f "$BIN" ] || fail "Missing QEMU executable: $BIN"
[ -f "$GUEST" ] || fail "Missing bare-metal guest: $GUEST"
[ "$(uname -m 2>/dev/null || true)" = "aarch64" ] || fail "This build requires an ARM64 Android device"
chmod 700 "$BIN" 2>/dev/null || fail "QEMU executable cannot be marked executable"

[ -f "$MANIFEST" ] || fail "Missing QEMU build manifest"
EXPECTED_QEMU_SHA="$(grep -m1 '"sha256"' "$MANIFEST" | cut -d '"' -f4)"
[ -n "$EXPECTED_QEMU_SHA" ] || fail "QEMU build manifest has no executable hash"
ACTUAL_QEMU_SHA="$(sha256sum "$BIN" | cut -d ' ' -f1)"
[ "$EXPECTED_QEMU_SHA" = "$ACTUAL_QEMU_SHA" ] || fail "QEMU executable SHA-256 does not match its build manifest"

if [ -f "$ROOT/SHA256SUMS" ]; then
    (cd "$ROOT" && sha256sum -c SHA256SUMS) >> "$REPORT" 2>&1 || fail "Guest test-file checksum verification failed"
fi

export LD_LIBRARY_PATH="$ROOT/lib:$ROOT${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

run_check() {
    label="$1"
    shift
    printf '\n--- %s ---\n' "$label" | tee -a "$REPORT"
    if "$BIN" "$@" >> "$REPORT" 2>&1; then
        printf 'PASS: %s\n' "$label" | tee -a "$REPORT"
    else
        code="$?"
        printf 'FAIL: %s (exit %s)\n' "$label" "$code" | tee -a "$REPORT"
        tail -40 "$REPORT"
        exit "$code"
    fi
}

run_check "QEMU version" --version
run_check "AArch64 machine registry" -machine help
grep -Eq '(^|[[:space:]])virt([-.[:space:]]|$)' "$REPORT" || fail "QEMU does not list the generic ARM virt machine"
run_check "Available accelerators" -accel help

printf '\n--- Boot a tiny AArch64 guest on generic virt ---\n' | tee -a "$REPORT"
GUEST_LOG="$ROOT/virt-guest-boot.log"
: > "$GUEST_LOG"
"$BIN" \
    -machine virt,gic-version=2 \
    -cpu cortex-a57 \
    -accel tcg,thread=single \
    -m 64M \
    -nographic -monitor none -serial stdio \
    -kernel "$GUEST" > "$GUEST_LOG" 2>&1 &
QEMU_PID="$!"

elapsed=0
while [ "$elapsed" -lt 15 ]; do
    if grep -F "$MARKER" "$GUEST_LOG" >/dev/null 2>&1; then
        cat "$GUEST_LOG" >> "$REPORT"
        printf 'PASS: generic virt executed the AArch64 guest and printed its UART marker.\n' | tee -a "$REPORT"
        cleanup_qemu
        break
    fi
    if ! kill -0 "$QEMU_PID" 2>/dev/null; then
        wait "$QEMU_PID" 2>/dev/null && code=0 || code="$?"
        cat "$GUEST_LOG" >> "$REPORT"
        fail "QEMU exited before the guest marker (exit $code)"
    fi
    sleep 1
    elapsed=$((elapsed + 1))
done

if grep -F "$MARKER" "$GUEST_LOG" >/dev/null 2>&1; then
    printf '\nPASS: Android ARM64 process startup and generic AArch64 guest execution completed.\n' | tee -a "$REPORT"
else
    cat "$GUEST_LOG" >> "$REPORT"
    fail "Guest did not print its UART marker within 15 seconds"
fi

printf 'Report saved to: %s\n' "$REPORT"
printf 'This validates generic ARM virt only. It does not emulate iPhone X/T8015 or boot iOS.\n' | tee -a "$REPORT"
