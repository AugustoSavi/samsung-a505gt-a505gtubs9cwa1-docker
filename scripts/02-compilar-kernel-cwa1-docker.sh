#!/usr/bin/env bash
# Compila o kernel CWA1 com o conjunto mínimo exigido pelo Docker/overlay2.

set -euo pipefail

usage() {
  cat <<'EOF'
Uso: 02-compilar-kernel-cwa1-docker.sh [diretório-do-kernel] [diretório-de-saída]

O primeiro uso cria a configuração a partir de exynos9610-a50dtvvj_defconfig.
Usos posteriores preservam .config no diretório de saída, permitindo ajustes
com menuconfig. Defina JOBS=N para controlar o paralelismo.
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac
if [ "$#" -gt 2 ]; then usage >&2; exit 2; fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
KERNEL_DIR="${1:-$ROOT_DIR/KERNEL/SM-A505GT/SM-A505GT_CWA1_merged/Kernel}"
OUT_DIR="${2:-$KERNEL_DIR/out-docker}"
TOOLCHAIN_DIR="$ROOT_DIR/KERNEL/SM-A505GT/toolchains"
CLANG_DIR="$TOOLCHAIN_DIR/clang/clang-4639204"
CROSS_COMPILE="$TOOLCHAIN_DIR/gcc-aarch64/bin/aarch64-linux-android-"
JOBS="${JOBS:-$(nproc)}"

for required in "$KERNEL_DIR/Makefile" "$KERNEL_DIR/scripts/config" "$CLANG_DIR/bin/clang" "${CROSS_COMPILE}gcc"; do
  [ -e "$required" ] || { echo "erro: ausente: $required" >&2; exit 1; }
done

export ARCH=arm64
export PLATFORM_VERSION=11
export ANDROID_MAJOR_VERSION=r
export CROSS_COMPILE CC="$CLANG_DIR/bin/clang"
export CLANG_TRIPLE="$CLANG_DIR/bin/aarch64-linux-gnu-"
export LD_LIBRARY_PATH="$TOOLCHAIN_DIR/compat-libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

make_kernel() {
  make -C "$KERNEL_DIR" "O=$OUT_DIR" ARCH="$ARCH" \
    PLATFORM_VERSION="$PLATFORM_VERSION" ANDROID_MAJOR_VERSION="$ANDROID_MAJOR_VERSION" \
    CROSS_COMPILE="$CROSS_COMPILE" CC="$CC" CLANG_TRIPLE="$CLANG_TRIPLE" \
    LOCALVERSION=-24323734 "KCFLAGS=-I$KERNEL_DIR" "$@"
}

mkdir -p "$OUT_DIR"
if [ ! -f "$OUT_DIR/.config" ]; then
  make_kernel exynos9610-a50dtvvj_defconfig
fi

"$KERNEL_DIR/scripts/config" --file "$OUT_DIR/.config" \
  --enable IPC_NS --enable CGROUP_DEVICE --enable VETH --enable BRIDGE \
  --enable BRIDGE_NETFILTER --enable OVERLAY_FS --enable IP6_NF_NAT \
  --enable IP6_NF_TARGET_MASQUERADE --enable NETFILTER_XT_MATCH_ADDRTYPE \
  --enable POSIX_MQUEUE
make_kernel olddefconfig

required_symbols='IPC_NS|CGROUP_DEVICE|VETH|BRIDGE|BRIDGE_NETFILTER|OVERLAY_FS|IP6_NF_NAT|IP6_NF_TARGET_MASQUERADE|NETFILTER_XT_MATCH_ADDRTYPE|POSIX_MQUEUE'
if grep -Eq "^# CONFIG_($required_symbols) is not set" "$OUT_DIR/.config"; then
  echo 'erro: dependência do Docker permaneceu desabilitada; revise a configuração.' >&2
  exit 1
fi

make_kernel -j"$JOBS" Image
IMAGE="$OUT_DIR/arch/arm64/boot/Image"
[ -s "$IMAGE" ] || { echo "erro: Image não gerada: $IMAGE" >&2; exit 1; }
echo "kernel gerado: $IMAGE"
sha256sum "$IMAGE"
