#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ "$#" -lt 1 ]; then
    echo "Usage: build-aarch64-virt-smoke-guest.sh OUTPUT_DIR" >&2
    exit 2
fi
OUT="$1"
AS="aarch64-linux-gnu-as"
LD="aarch64-linux-gnu-ld"
OBJCOPY="aarch64-linux-gnu-objcopy"
READELF="aarch64-linux-gnu-readelf"

for tool in "$AS" "$LD" "$OBJCOPY" "$READELF"; do
    command -v "$tool" >/dev/null 2>&1 || { echo "Missing AArch64 binutils tool: $tool" >&2; exit 1; }
done

mkdir -p "$OUT"
"$AS" -o "$OUT/virt-uart-smoke.o" "$ROOT/tests/aarch64/virt-uart-smoke.S"
"$LD" -T "$ROOT/tests/aarch64/virt-uart-smoke.ld" -o "$OUT/virt-uart-smoke.elf" "$OUT/virt-uart-smoke.o"
"$OBJCOPY" -O binary "$OUT/virt-uart-smoke.elf" "$OUT/virt-uart-smoke.bin"

HEADER="$("$READELF" -h "$OUT/virt-uart-smoke.elf")"
printf '%s\n' "$HEADER" | grep -Eq 'Class:.*ELF64'
printf '%s\n' "$HEADER" | grep -Eq 'Machine:.*AArch64'
test -s "$OUT/virt-uart-smoke.bin"

echo "Built AArch64 bare-metal guest:"
"$READELF" -h "$OUT/virt-uart-smoke.elf" | grep -E 'Class:|Machine:|Entry point'
ls -lh "$OUT/virt-uart-smoke.elf" "$OUT/virt-uart-smoke.bin"
