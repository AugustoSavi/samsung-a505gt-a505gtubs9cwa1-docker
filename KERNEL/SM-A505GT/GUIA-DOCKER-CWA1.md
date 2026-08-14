# Guia de build CWA1 para Docker

Este arquivo é um atalho para o procedimento canônico no
[README da raiz](../../README.md). Ele substitui as anotações de tentativas
anteriores, que referenciavam árvores e imagens de recovery não incluídas no
repositório.

No diretório raiz, a sequência reproduzível é:

```bash
./scripts/00-verificar-dispositivo-a505gt.sh
./scripts/01-preparar-fonte-cwa1-docker.sh
JOBS="$(nproc)" ./scripts/02-compilar-kernel-cwa1-docker.sh
./scripts/03-empacotar-recovery-magisk.sh
./scripts/04-validar-config-kernel-docker.sh \
  KERNEL/SM-A505GT/SM-A505GT_CWA1_merged/Kernel/out-docker/.config
```

Isso cria a árvore derivada `SM-A505GT_CWA1_merged/Kernel`, habilita o conjunto
mínimo de Docker e gera
`deploy-kernel/recovery-cwa1-docker-magisk.img`. A etapa de preparação aplica
o update `A505GTUBS9CWA1` sobre a fonte-base e os patches de `docker.md`; a
etapa de recovery preserva e verifica o ramdisk Magisk.

O deploy deve gravar somente `RECOVERY` pelo Heimdall, com o aparelho em
Download Mode:

```bash
sudo heimdall flash \
  --RECOVERY "$PWD/deploy-kernel/recovery-cwa1-docker-magisk.img" \
  --no-reboot
```

Leia o [README](../../README.md) antes de gravar: ele contém a validação do
kernel e do ramdisk, a sequência de botões do Magisk e o procedimento de
recuperação em caso de boot loop.
