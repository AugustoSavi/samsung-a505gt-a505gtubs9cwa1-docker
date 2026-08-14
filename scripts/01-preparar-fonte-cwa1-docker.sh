#!/usr/bin/env bash
# Produz uma árvore derivada: base CWA2 + atualização CWA1 + patches Docker.
# A árvore-base e o pacote de atualização nunca são modificados.

set -euo pipefail

usage() {
  cat <<'EOF'
Uso: 01-preparar-fonte-cwa1-docker.sh [diretório-de-destino]

Cria uma cópia da fonte-base, aplica A505GTUBS9CWA1 por sobreposição e aplica
os patches necessários ao Docker. O destino padrão é:
  KERNEL/SM-A505GT/SM-A505GT_CWA1_merged/Kernel

O destino deve não existir. Isso evita apagar uma árvore de trabalho por
engano; para refazê-lo, mova ou remova manualmente apenas esse diretório.
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac

if [ "$#" -gt 1 ]; then
  usage >&2
  exit 2
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BASE_DIR="$ROOT_DIR/KERNEL/SM-A505GT/SM-A505F_SWA_RR_Opensource/Kernel"
UPDATE_ARCHIVE="$ROOT_DIR/KERNEL/SM-A505GT/SM-A505GT_LA_RR_Opensource_A505GTUBS9CWA1/A505GTUBS9CWA1_Kernel.tar.gz"
TARGET_DIR="${1:-$ROOT_DIR/KERNEL/SM-A505GT/SM-A505GT_CWA1_merged/Kernel}"
PATCH_DIR="$ROOT_DIR/patches/a505gt-cwa1-docker"

for required in "$BASE_DIR" "$UPDATE_ARCHIVE" "$PATCH_DIR/0001-xt-qtaguid-null-stats.patch" "$PATCH_DIR/0002-overlayfs-rkp-build.patch"; do
  [ -e "$required" ] || { echo "erro: ausente: $required" >&2; exit 1; }
done

if [ -e "$TARGET_DIR" ]; then
  echo "erro: o destino já existe: $TARGET_DIR" >&2
  echo "      a fonte original não foi alterada." >&2
  exit 1
fi

mkdir -p "$(dirname "$TARGET_DIR")"
cp -a "$BASE_DIR" "$TARGET_DIR"
tar -xzf "$UPDATE_ARCHIVE" -C "$TARGET_DIR" --strip-components=1

apply_patch() {
  local patch_file="$1"
  if ! patch -d "$TARGET_DIR" -p1 --dry-run --batch < "$patch_file"; then
    echo "erro: o patch não se aplica: $patch_file" >&2
    echo "      confira se a fonte-base é a A505FDDS9CWA2 exigida pelo pacote CWA1." >&2
    exit 1
  fi
  patch -d "$TARGET_DIR" -p1 --batch < "$patch_file"
}

# docker.md exige que /proc/config.gz seja gerado a partir da configuração real.
grep -Fq '$(obj)/config_data.gz: $(KCONFIG_CONFIG) FORCE' "$TARGET_DIR/kernel/Makefile" || {
  echo 'erro: kernel/Makefile não contém o patch KCONFIG_CONFIG de docker.md.' >&2
  exit 1
}

apply_patch "$PATCH_DIR/0001-xt-qtaguid-null-stats.patch"
apply_patch "$PATCH_DIR/0002-overlayfs-rkp-build.patch"

echo "árvore preparada: $TARGET_DIR"
echo "próximo passo: $SCRIPT_DIR/02-compilar-kernel-cwa1-docker.sh $TARGET_DIR"
