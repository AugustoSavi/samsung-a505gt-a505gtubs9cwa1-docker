#!/usr/bin/env bash
# Etapa 00: mostra dados de compatibilidade do aparelho conectado via ADB.

set -euo pipefail

if ! command -v adb >/dev/null 2>&1; then
  echo 'erro: adb não encontrado no PATH.' >&2
  exit 1
fi

if [ "$(adb get-state 2>/dev/null || true)" != device ]; then
  echo 'erro: nenhum aparelho autorizado foi encontrado via ADB.' >&2
  exit 1
fi

mostrar_propriedade() {
  printf '%-40s' "$1:"
  adb shell getprop "$1"
}

echo 'Informações do aparelho conectado:'
mostrar_propriedade ro.product.model
mostrar_propriedade ro.boot.bootloader
mostrar_propriedade ro.build.version.release
mostrar_propriedade ro.build.version.security_patch
mostrar_propriedade ro.boot.flash.locked
mostrar_propriedade ro.csc.country_code
mostrar_propriedade ro.boot.em.status
mostrar_propriedade ro.boot.sales_code
mostrar_propriedade ro.csc.sales_code
mostrar_propriedade ril.sales_code
