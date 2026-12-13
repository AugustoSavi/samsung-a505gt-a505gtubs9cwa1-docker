# Recovery Magisk com kernel Docker — Samsung SM-A505GT (CWA1)

> **Visão de portfólio do homelab completo** (k3s, CI/CD, apps, observabilidade):
> [`PORTFOLIO.md`](PORTFOLIO.md) · decisões e problemas: [`docs/adr/`](docs/adr/)
> · drill de restore do MariaDB: [`docs/drill-mariadb.md`](docs/drill-mariadb.md)

```bash
         -o          o-            user@localhost 
          +hydNNNNdyh+             ----------------- 
        +mMMMMMMMMMMMMm+           OS: Android 11 aarch64 
      `dMMm:NMMMMMMN:mMMd`         Host: samsung SM-A505GT 
      hMMMMMMMMMMMMMMMMMMh         Kernel: 4.14.113-24323734 
  ..  yyyyyyyyyyyyyyyyyyyy  ..     Uptime: 1 day, 2 hours, 10 mins 
.mMMm`MMMMMMMMMMMMMMMMMMMM`mMMm.   Packages: 124 (dpkg), 1 (pkg) 
:MMMM-MMMMMMMMMMMMMMMMMMMM-MMMM:   Shell: bash 5.3.15 
:MMMM-MMMMMMMMMMMMMMMMMMMM-MMMM:   Terminal: /dev/pts/1 
:MMMM-MMMMMMMMMMMMMMMMMMMM-MMMM:   CPU: (8) @ 1.742GHz 
:MMMM-MMMMMMMMMMMMMMMMMMMM-MMMM:   Memory: 2414MiB / 3603MiB 
-MMMM-MMMMMMMMMMMMMMMMMMMM-MMMM-
 +yy+ MMMMMMMMMMMMMMMMMMMM +yy+                            
      mMMMMMMMMMMMMMMMMMMm                                 
      `/++MMMMh++hMMMM++/`
          MMMMo  oMMMM
          MMMMo  oMMMM
          oNMm-  -mMNs
```

## Docker info

```bash
Client:
 Version:    v24.0.6-ce
 Context:    default
 Debug Mode: false
 Plugins:
  compose: Docker Compose (Docker Inc.)
    Version:  dev
    Path:     /data/data/com.termux/files/usr/libexec/docker/cli-plugins/docker-compose

Server:
 Containers: 2
  Running: 2
  Paused: 0
  Stopped: 0
 Images: 5
 Server Version: dev
 Storage Driver: overlay2
  Backing Filesystem: extfs
  Supports d_type: true
  Using metacopy: false
  Native Overlay Diff: true
  userxattr: false
 Logging Driver: json-file
 Cgroup Driver: cgroupfs
 Cgroup Version: 1
 Plugins:
  Volume: local
  Network: bridge host ipvlan macvlan null overlay
  Log: awslogs fluentd gcplogs gelf journald json-file local logentries splunk syslog
 Swarm: inactive
 Runtimes: io.containerd.runc.v2 runc
 Default Runtime: runc
 Init Binary: docker-init
 containerd version: 3dce8eb055cbb6872793272b4f20ed16117344f8.m
 runc version: 
 init version: N/A
 Security Options:
  seccomp
   Profile: builtin
 Kernel Version: 4.14.113-24323734
 OSType: linux
 Architecture: aarch64
 CPUs: 8
 Total Memory: 3.519GiB
 Name: localhost
 Docker Root Dir: /data/docker/lib/docker
 Debug Mode: false
 Experimental: false
 Insecure Registries:
  127.0.0.0/8
 Live Restore Enabled: false
```


```bash
info: reading kernel config from /proc/config.gz ...

Generally Necessary:
- cgroup hierarchy: properly mounted [/dev]
- CONFIG_NAMESPACES: enabled
- CONFIG_NET_NS: enabled
- CONFIG_PID_NS: enabled
- CONFIG_IPC_NS: enabled
- CONFIG_UTS_NS: enabled
- CONFIG_CGROUPS: enabled
- CONFIG_CGROUP_CPUACCT: enabled
- CONFIG_CGROUP_DEVICE: enabled
- CONFIG_CGROUP_FREEZER: enabled
- CONFIG_CGROUP_SCHED: enabled
- CONFIG_CPUSETS: enabled
- CONFIG_MEMCG: enabled
- CONFIG_KEYS: enabled
- CONFIG_VETH: enabled
- CONFIG_BRIDGE: enabled
- CONFIG_BRIDGE_NETFILTER: enabled
- CONFIG_IP_NF_FILTER: enabled
- CONFIG_IP_NF_MANGLE: enabled
- CONFIG_IP_NF_TARGET_MASQUERADE: enabled
- CONFIG_IP6_NF_FILTER: enabled
- CONFIG_IP6_NF_MANGLE: enabled
- CONFIG_IP6_NF_TARGET_MASQUERADE: enabled
- CONFIG_NETFILTER_XT_MATCH_ADDRTYPE: enabled
- CONFIG_NETFILTER_XT_MATCH_CONNTRACK: enabled
- CONFIG_NETFILTER_XT_MATCH_IPVS: enabled
- CONFIG_NETFILTER_XT_MARK: enabled
- CONFIG_IP_NF_RAW: enabled
- CONFIG_IP_NF_NAT: enabled
- CONFIG_NF_NAT: enabled
- CONFIG_IP6_NF_RAW: enabled
- CONFIG_IP6_NF_NAT: enabled
- CONFIG_NF_NAT: enabled
- CONFIG_POSIX_MQUEUE: enabled
- CONFIG_NF_NAT_IPV4: enabled
- CONFIG_NF_NAT_NEEDED: enabled

Optional Features:
- CONFIG_USER_NS: enabled
- CONFIG_SECCOMP: enabled
- CONFIG_SECCOMP_FILTER: enabled
- CONFIG_CGROUP_PIDS: enabled
- CONFIG_MEMCG_SWAP: enabled
- CONFIG_MEMCG_SWAP_ENABLED: enabled
    (cgroup swap accounting is currently enabled)
- CONFIG_IOSCHED_CFQ: enabled
- CONFIG_CFQ_GROUP_IOSCHED: enabled
- CONFIG_BLK_CGROUP: enabled
- CONFIG_BLK_DEV_THROTTLING: enabled
- CONFIG_CGROUP_PERF: enabled
- CONFIG_CGROUP_HUGETLB: missing
- CONFIG_NET_CLS_CGROUP: enabled
- CONFIG_CGROUP_NET_PRIO: enabled
- CONFIG_CFS_BANDWIDTH: enabled
- CONFIG_FAIR_GROUP_SCHED: enabled
- CONFIG_IP_NF_TARGET_REDIRECT: enabled
- CONFIG_IP_SCTP: missing
- CONFIG_IP_VS: enabled
- CONFIG_IP_VS_NFCT: enabled
- CONFIG_IP_VS_PROTO_TCP: enabled
- CONFIG_IP_VS_PROTO_UDP: enabled
- CONFIG_IP_VS_RR: enabled
- CONFIG_SECURITY_SELINUX: enabled
- CONFIG_SECURITY_APPARMOR: missing
- CONFIG_NFT_CT: missing
- CONFIG_NFT_FIB_IPV4: missing
- CONFIG_NFT_FIB_IPV6: missing
- CONFIG_NFT_FIB: missing
- CONFIG_NFT_MASQ: missing
- CONFIG_NFT_NAT: missing
- CONFIG_NF_TABLES: missing
- CONFIG_EXT3_FS: enabled
- CONFIG_EXT3_FS_XATTR: missing
- CONFIG_EXT3_FS_POSIX_ACL: missing
- CONFIG_EXT3_FS_SECURITY: missing
    (enable these ext3 configs if you are using ext3 as backing filesystem)
- CONFIG_EXT4_FS: enabled
- CONFIG_EXT4_FS_POSIX_ACL: enabled
- CONFIG_EXT4_FS_SECURITY: enabled
- Network Drivers:
  - "bridge":
    - sysctl net.ipv4.ip_forward: enabled
    - sysctl net.ipv6.conf.all.forwarding: enabled
    - sysctl net.ipv6.conf.default.forwarding: enabled
  - "overlay":
    - CONFIG_VXLAN: enabled
    - CONFIG_BRIDGE_VLAN_FILTERING: missing
      Optional (for encrypted networks):
      - CONFIG_CRYPTO: enabled
      - CONFIG_CRYPTO_AEAD: enabled
      - CONFIG_CRYPTO_GCM: enabled
      - CONFIG_CRYPTO_SEQIV: enabled
      - CONFIG_CRYPTO_GHASH: enabled
      - CONFIG_XFRM: enabled
      - CONFIG_XFRM_USER: enabled
      - CONFIG_XFRM_ALGO: enabled
      - CONFIG_INET_ESP: enabled
      - CONFIG_NETFILTER_XT_MATCH_BPF: enabled
      - CONFIG_INET_XFRM_MODE_TRANSPORT: enabled
  - "ipvlan":
    - CONFIG_IPVLAN: missing
  - "macvlan":
    - CONFIG_MACVLAN: enabled
    - CONFIG_DUMMY: enabled
  - "ftp,tftp client in container":
    - CONFIG_NF_NAT_FTP: enabled
    - CONFIG_NF_CONNTRACK_FTP: enabled
    - CONFIG_NF_NAT_TFTP: enabled
    - CONFIG_NF_CONNTRACK_TFTP: enabled
- Storage Drivers:
  - "btrfs":
    - CONFIG_BTRFS_FS: missing
    - CONFIG_BTRFS_FS_POSIX_ACL: missing
  - "overlay":
    - CONFIG_OVERLAY_FS: enabled
  - "zfs":
    - /dev/zfs: missing
    - zfs command: missing
    - zpool command: missing

Limits:
- /proc/sys/kernel/keys/root_maxkeys: 1000000
```


Este repositório registra um procedimento reproduzível para gerar uma imagem
de **recovery** com Magisk para o Galaxy A50 `SM-A505GT`, firmware
`A505GTUBS9CWA1`. A imagem resultante mantém o ramdisk já corrigido pelo
Magisk e troca apenas o kernel por uma compilação com os recursos mínimos para
Docker/`overlay2`.

O fluxo é deliberadamente separado em quatro partes:

```text
fonte-base SM-A505F/CWA2 + update SM-A505GT/CWA1
                         │
                         ├─ sobreposição + patches de docker.md
                         ▼
                   Kernel Image (arm64)
                         │
                         ├─ magiskboot: preserva ramdisk Magisk
                         ▼
              recovery-cwa1-docker-magisk.img
                         │
                         └─ Heimdall, partição RECOVERY, Download Mode
```

## Escopo e riscos

Use somente no `SM-A505GT` com a base `A505GTUBS9CWA1`. Imagens para outro
modelo, bootloader ou revisão podem impedir o boot. Desbloquear o bootloader e
instalar Magisk normalmente apaga os dados e altera o Knox; faça backup antes.
Tenha o firmware original e uma imagem de recovery conhecida como funcional
antes de gravar qualquer build.

O código-fonte da atualização CWA1 informa que sua base é
`A505FDDS9CWA2`; neste repositório ela está em
`KERNEL/SM-A505GT/SM-A505F_SWA_RR_Opensource/Kernel`. A pasta derivada criada
abaixo nunca altera essa fonte-base nem o pacote CWA1.

## Conteúdo usado

baixe o kernel e os patch atraves do site da samsumg pesquisando por A505GTUBS9CWA1 e descompacte dentro da pasta `KERNEL/SM-A505GT`

https://opensource.samsung.com/uploadList
![image](.github/resources/image.png)


| Finalidade | Caminho |
| --- | --- |
| Fonte-base do kernel | `KERNEL/SM-A505GT/SM-A505F_SWA_RR_Opensource/Kernel` |
| Update Samsung CWA1 (14 arquivos) | `KERNEL/SM-A505GT/SM-A505GT_LA_RR_Opensource_A505GTUBS9CWA1/A505GTUBS9CWA1_Kernel.tar.gz` |
| Toolchains necessárias (não versionadas) | Clang `4639204`, GCC aarch64 `4.9` e bibliotecas de compatibilidade em `KERNEL/SM-A505GT/toolchains` |
| Imagem CWA1 já corrigida pelo Magisk | `ISO/SM-A505GT/magisk_patched-30700_6s7q1.img` |
| MagiskBoot | `tools/magiskboot` |
| Patches locais | `patches/a505gt-cwa1-docker/` |

A imagem-base do Magisk tem kernel de `30.613.516` bytes e ramdisk contendo
`overlay.d/sbin/magisk.xz` e `.backup/.magisk`. O script de empacotamento
verifica esses dois itens novamente, além de comparar o kernel extraído da
recovery final byte a byte com o `Image` compilado.

## Pré-requisitos no computador

Em uma distribuição Linux, instale `bash`, `make`, `patch`, `tar`,
`sha256sum`, `adb`, `git` e [Heimdall](https://github.com/Benjamin-Dobell/Heimdall).
O repositório fornece o `magiskboot`, mas **não versiona as toolchains**: elas
ocupam vários gigabytes, incluem históricos Git internos e devem ser baixadas
da fonte oficial para o build ser reproduzível.

Baixe a revisão `android-9.0.0_r6` nos caminhos esperados pelos scripts:

```bash
mkdir -p KERNEL/SM-A505GT/toolchains

git clone --depth 1 --branch android-9.0.0_r6 \
  https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9 \
  KERNEL/SM-A505GT/toolchains/gcc-aarch64

git clone --depth 1 --branch android-9.0.0_r6 \
  https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86 \
  KERNEL/SM-A505GT/toolchains/clang
```

O compilador esperado é
`toolchains/clang/clang-4639204/bin/clang`. Se a distribuição exigir
`libtinfo.so.5` para executá-lo, coloque a biblioteca compatível em
`KERNEL/SM-A505GT/toolchains/compat-libs/`; o script de build já inclui esse
diretório em `LD_LIBRARY_PATH`.

Confira se o aparelho e o host estão prontos:

```bash
adb devices
heimdall detect
```

`heimdall detect` só funciona quando o aparelho já está em Download Mode. Não
execute o comando de flash até concluir as verificações descritas abaixo.

## 00. Verificar o aparelho conectado

Com a depuração USB autorizada, confira se o aparelho conectado é o modelo e a
revisão esperados antes de alterar qualquer partição:

```bash
./scripts/00-verificar-dispositivo-a505gt.sh
```

## 01. Mesclar CWA2/SM-A505F com a atualização CWA1/SM-A505GT

No diretório raiz do projeto, execute:

```bash
./scripts/01-preparar-fonte-cwa1-docker.sh
```

Ele cria `KERNEL/SM-A505GT/SM-A505GT_CWA1_merged/Kernel`, copia a base e extrai
o `A505GTUBS9CWA1_Kernel.tar.gz` por cima dela. Se esse destino já existir, o
script para sem apagar nada; remova ou arquive manualmente apenas a árvore
derivada se desejar criá-la de novo.

Em seguida são aplicados os patches abaixo. Eles vêm dos problemas descritos
em [docker.md](docker.md), mas agora estão versionados e executados de forma
determinística.

| Patch | Motivo |
| --- | --- |
| `kernel/Makefile` já presente na fonte-base | Faz `/proc/config.gz` refletir `KCONFIG_CONFIG`, logo a configuração Docker realmente compilada. O script confere essa pré-condição. |
| `0001-xt-qtaguid-null-stats.patch` | Evita o caminho de `xt_qtaguid` que pode desreferenciar estatísticas de uma interface inválida após iniciar containers. Para essa saída de contabilidade, usa estatísticas zeradas. |
| `0002-overlayfs-rkp-build.patch` | Ao habilitar `OVERLAY_FS`, declara as funções RKP de flags de mount, torna `fs/mount.h` visível ao OverlayFS e adapta o ponteiro de credenciais para `rkp_override_creds`. `CONFIG_RKP_NS_PROT` permanece habilitado. |

Para revisar exatamente o que será aplicado:

```bash
git diff --no-index /dev/null patches/a505gt-cwa1-docker/0001-xt-qtaguid-null-stats.patch
git diff --no-index /dev/null patches/a505gt-cwa1-docker/0002-overlayfs-rkp-build.patch
```

## 02. Compilar com os recursos mínimos do Docker

```bash
JOBS="$(nproc)" ./scripts/02-compilar-kernel-cwa1-docker.sh
```

O script parte de `exynos9610-a50dtvvj_defconfig`, usa `PLATFORM_VERSION=11`,
`ANDROID_MAJOR_VERSION=r`, Clang `4639204`, GCC aarch64 `4.9` e
`LOCALVERSION=-24323734`. Ele habilita como built-in (`y`):

```text
IPC_NS CGROUP_DEVICE VETH BRIDGE BRIDGE_NETFILTER OVERLAY_FS
IP6_NF_NAT IP6_NF_TARGET_MASQUERADE NETFILTER_XT_MATCH_ADDRTYPE POSIX_MQUEUE
```

O resultado é:

```text
KERNEL/SM-A505GT/SM-A505GT_CWA1_merged/Kernel/out-docker/arch/arm64/boot/Image
```

Para modificar a configuração sem perder a base, passe os diretórios
explicitamente e abra `menuconfig` com o mesmo ambiente do script, ou edite
`out-docker/.config` e rode o script novamente. Recursos adicionais como
`USER_NS`, `CGROUP_PIDS`, `VXLAN`, `IP_VS` e nftables são opcionais; a lista e
a justificativa estão em [docker.md](docker.md#222-modifications). Comece com
o conjunto mínimo e teste antes de ampliar a configuração.

## 03. Montar a recovery Magisk

Com o `Image` compilado, execute:

```bash
./scripts/03-empacotar-recovery-magisk.sh
```

O arquivo gerado é `deploy-kernel/recovery-cwa1-docker-magisk.img`. O script
descompacta a imagem Magisk CWA1, substitui somente o arquivo `kernel`, gera a
nova recovery e a descompacta em outro diretório temporário para verificar:

```text
kernel extraído == Image compilado
ramdisk contém overlay.d/sbin/magisk.xz
ramdisk contém .backup/.magisk
```

Ele se recusa a sobrescrever a saída. Para recriar deliberadamente a mesma
imagem, use:

```bash
./scripts/03-empacotar-recovery-magisk.sh --force
```

## 04. Validar a configuração do kernel

Antes do flash, valide a configuração incluída no build:

```bash
./scripts/04-validar-config-kernel-docker.sh \
  KERNEL/SM-A505GT/SM-A505GT_CWA1_merged/Kernel/out-docker/.config
```

## 05. Gravar RECOVERY em Download Mode

Depois de conferir o hash mostrado pelo passo anterior, reinicie em Download
Mode e grave **somente** `RECOVERY`:

```bash
adb reboot download
heimdall detect

sudo heimdall flash \
  --RECOVERY "$PWD/deploy-kernel/recovery-cwa1-docker-magisk.img" \
  --no-reboot
```

Não acrescente `--BOOT`, `--VBMETA`, `--BL` ou outra partição a esse comando.
Ao fim, mantenha **Volume− + Power** até a tela apagar e troque imediatamente
para **Volume+ + Power**; solte ao aparecer o logo Samsung. Esse é o caminho
de inicialização exigido pelo Magisk neste aparelho. Manter Volume+ pode abrir
o recovery em vez do Android.

Valide após iniciar:

```bash
adb wait-for-device
adb shell uname -a
adb shell su -c id
adb shell su -c 'cat /proc/config.gz' > /tmp/a505gt-config.gz
./scripts/04-validar-config-kernel-docker.sh /tmp/a505gt-config.gz
```

Para Docker com rede bridge, habilite temporariamente o encaminhamento antes
do teste:

```bash
adb shell su -c 'sysctl -w net.ipv4.ip_forward=1'
adb shell su -c 'sysctl -w net.ipv6.conf.all.forwarding=1'
```

## Recuperação de boot loop

Se o aparelho não iniciar, volte para Download Mode e restaure uma recovery
testada. Mantenha um backup próprio em local seguro; se
`deploy-kernel/recovery-from-phone.img` existir e for seu backup confirmado,
o comando é:

```bash
sudo heimdall flash \
  --RECOVERY "$PWD/deploy-kernel/recovery-from-phone.img" \
  --no-reboot
```

Depois repita a sequência de botões do Magisk. Não use uma recovery de outro
modelo ou de outra revisão de firmware para tentar recuperar o aparelho.

## Verificação dos scripts

Antes de iniciar uma compilação longa, valide a sintaxe dos scripts locais:

```bash
bash -n scripts/00-verificar-dispositivo-a505gt.sh \
  scripts/01-preparar-fonte-cwa1-docker.sh \
  scripts/02-compilar-kernel-cwa1-docker.sh \
  scripts/03-empacotar-recovery-magisk.sh \
  scripts/04-validar-config-kernel-docker.sh
```

`docker.md` permanece como a referência completa para executar Docker no
Android; este README cobre especificamente a preparação, compilação e deploy
da recovery necessária para aquele tutorial.

`docker.md` é uma copia do gist https://gist.github.com/FreddieOliveira/efe850df7ff3951cb62d74bd770dce27

para mais informações ou atualizações acesse o gist


O script opcional de remoção de aplicativos Samsung não pertence a esse fluxo:
ele está em `extras/mini-debloat-samsung.sh` e deve ser usado somente após
revisar os pacotes que serão desinstalados para o usuário atual.
