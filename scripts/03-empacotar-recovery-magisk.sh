#!/usr/bin/env bash
# Etapa 03: reempacota a recovery Magisk sem alterar a imagem-base nem o kernel original.

set -euo pipefail

usage() {
  cat <<'EOF'
Uso: 03-empacotar-recovery-magisk.sh [--force] [imagem-de-saída]

Substitui somente o kernel da imagem de recovery já corrigida pelo Magisk e
verifica tanto o novo kernel quanto os arquivos do ramdisk do Magisk.

Saída padrão:
  deploy-kernel/recovery-cwa1-docker-magisk.img

--force permite sobrescrever uma imagem de saída existente.
EOF
}

FORCE=false
case "${1:-}" in
  --force)
    FORCE=true
    shift
    ;;
  --help|-h)
    usage
    exit 0
    ;;
esac

if [ "$#" -gt 1 ]; then
  usage >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DEPLOY_DIR="$PROJECT_DIR/deploy-kernel"
MAGISKBOOT="$PROJECT_DIR/tools/magiskboot"
BASE_RECOVERY="$PROJECT_DIR/ISO/SM-A505GT/magisk_patched-30700_6s7q1.img"
KERNEL_IMAGE="$PROJECT_DIR/KERNEL/SM-A505GT/SM-A505GT_CWA1_merged/Kernel/out-docker/arch/arm64/boot/Image"
QTAGUID_SOURCE="$PROJECT_DIR/KERNEL/SM-A505GT/SM-A505GT_CWA1_merged/Kernel/net/netfilter/xt_qtaguid.c"
OUTPUT_IMAGE="${1:-$DEPLOY_DIR/recovery-cwa1-docker-magisk.img}"

for required in "$MAGISKBOOT" "$BASE_RECOVERY" "$KERNEL_IMAGE" "$QTAGUID_SOURCE"; do
  if [ ! -e "$required" ]; then
    echo "erro: arquivo necessário não encontrado: $required" >&2
    exit 1
  fi
done

if [ ! -x "$MAGISKBOOT" ]; then
  echo "erro: magiskboot não é executável: $MAGISKBOOT" >&2
  exit 1
fi

if [ ! -s "$KERNEL_IMAGE" ]; then
  echo "erro: imagem de kernel vazia: $KERNEL_IMAGE" >&2
  exit 1
fi

if [ "$KERNEL_IMAGE" -ot "$QTAGUID_SOURCE" ]; then
  echo "erro: Image é mais antigo que net/netfilter/xt_qtaguid.c." >&2
  echo "      recompile antes de empacotar:" >&2
  echo "      JOBS=\"\$(nproc)\" $PROJECT_DIR/scripts/02-compilar-kernel-cwa1-docker.sh" >&2
  exit 1
fi

if [ "$OUTPUT_IMAGE" = "$DEPLOY_DIR/recovery-cwa1-docker-magisk.img" ]; then
  mkdir -p "$DEPLOY_DIR"
fi

if [ -e "$OUTPUT_IMAGE" ] && [ "$FORCE" != true ]; then
  echo "erro: a saída já existe: $OUTPUT_IMAGE" >&2
  echo "      escolha outro caminho ou execute novamente com --force." >&2
  exit 1
fi

OUTPUT_DIR="$(dirname "$OUTPUT_IMAGE")"
if [ ! -d "$OUTPUT_DIR" ]; then
  echo "erro: diretório de saída inexistente: $OUTPUT_DIR" >&2
  exit 1
fi

PACK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/a505gt-repack.XXXXXX")"
VERIFY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/a505gt-verify.XXXXXX")"
cleanup() {
  rm -rf "$PACK_DIR" "$VERIFY_DIR"
}
trap cleanup EXIT HUP INT TERM

echo "info: recovery-base: $BASE_RECOVERY"
echo "info: kernel:        $KERNEL_IMAGE"
echo "info: saída:         $OUTPUT_IMAGE"

(
  cd "$PACK_DIR"
  "$MAGISKBOOT" unpack "$BASE_RECOVERY"
  cp "$KERNEL_IMAGE" kernel
  "$MAGISKBOOT" repack "$BASE_RECOVERY" "$OUTPUT_IMAGE"
)

(
  cd "$VERIFY_DIR"
  "$MAGISKBOOT" unpack "$OUTPUT_IMAGE" >/dev/null
  if ! cmp -s kernel "$KERNEL_IMAGE"; then
    echo "erro: verificação falhou: o kernel da recovery difere do build" >&2
    exit 1
  fi
  "$MAGISKBOOT" cpio ramdisk.cpio 'exists overlay.d/sbin/magisk.xz'
  "$MAGISKBOOT" cpio ramdisk.cpio 'exists .backup/.magisk'
)

echo "sucesso: recovery gerada e verificada: $OUTPUT_IMAGE"
sha256sum "$KERNEL_IMAGE" "$OUTPUT_IMAGE"
