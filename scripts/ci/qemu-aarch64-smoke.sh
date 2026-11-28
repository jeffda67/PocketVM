#!/usr/bin/env bash
set -euo pipefail

BUILDROOT_DIR="${1:-.}"
KERNEL="${BUILDROOT_DIR}/output/images/Image"
ROOTFS="${BUILDROOT_DIR}/output/images/rootfs.ext4"
LOG_FILE="${RUNNER_TEMP:-/tmp}/pocketvm-qemu-aarch64.log"
BOOT_TIMEOUT_SECONDS="${POCKETVM_QEMU_BOOT_TIMEOUT:-90}"

for required in qemu-system-aarch64 timeout grep; do
  if ! command -v "$required" >/dev/null 2>&1; then
    echo "Missing required command: $required" >&2
    exit 2
  fi
done

if [[ ! -s "$KERNEL" || ! -s "$ROOTFS" ]]; then
  echo "Buildroot output is incomplete. Expected:" >&2
  echo "  $KERNEL" >&2
  echo "  $ROOTFS" >&2
  exit 2
fi

rm -f "$LOG_FILE"
qemu-system-aarch64 \
  -machine virt \
  -cpu cortex-a53 \
  -m 512M \
  -smp 1 \
  -display none \
  -serial stdio \
  -monitor none \
  -no-reboot \
  -kernel "$KERNEL" \
  -append "rootwait root=/dev/vda console=ttyAMA0,115200" \
  -drive "file=$ROOTFS,if=none,format=raw,id=hd0" \
  -device virtio-blk-device,drive=hd0 \
  >"$LOG_FILE" 2>&1 &
QEMU_PID=$!

cleanup() {
  if kill -0 "$QEMU_PID" 2>/dev/null; then
    kill -TERM "$QEMU_PID" 2>/dev/null || true
  fi
  wait "$QEMU_PID" 2>/dev/null || true
}
trap cleanup EXIT

for ((second = 0; second < BOOT_TIMEOUT_SECONDS; second++)); do
  if grep -Fq "buildroot login:" "$LOG_FILE"; then
    echo "PASS: AArch64 Linux reached the Buildroot serial login prompt."
    cat "$LOG_FILE"
    exit 0
  fi

  if ! kill -0 "$QEMU_PID" 2>/dev/null; then
    echo "QEMU exited before the guest reached its login prompt." >&2
    cat "$LOG_FILE" >&2
    exit 1
  fi

  sleep 1
done

echo "AArch64 guest did not reach its login prompt within ${BOOT_TIMEOUT_SECONDS}s." >&2
cat "$LOG_FILE" >&2
exit 1
