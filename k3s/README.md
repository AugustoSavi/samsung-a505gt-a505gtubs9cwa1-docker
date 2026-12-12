# k3s nativo no Galaxy A50 (Android + Termux + Magisk)

Este diretório documenta a instalação do **k3s nativo** no Galaxy A50
(`SM-A505GT`, Android 11, kernel `4.14.113-24323734`), rodando direto sobre o
Android/Termux, **sem VM**. O nó já foi instalado, validado e sobe no boot com
Termux:Boot.

## Resultado

```
NAME   STATUS   ROLES           AGE   VERSION
a50    Ready    control-plane   ...   v1.37.3+k3s1
```

- k3s `v1.37.3+k3s1` (Kubernetes `v1.37.3`, containerd `2.3.7-k3s1`).
- Nó único, `control-plane`, com kubelet, containerd, flannel (`host-gw`) e
  CoreDNS funcionando.
- DNS interno (`kubernetes.default.svc.cluster.local`), DNS externo, ClusterIP,
  egresso para a internet e volumes `local-path` testados.
- Serviços do stack Docker continuam com `network_mode: host`; este k3s não
  interfere nas portas deles.
- O Zot (`http://192.168.10.3:5000`) está configurado como registry HTTP
  inseguro para imagens próprias (seção 8).

## Por que essas escolhas

O kernel 4.14 do A50 é antigo e o Android não entrega o sistema como uma
distribuição Linux comum. Pontos que definiram a configuração:

| Recurso | Situação no A50 | Consequência |
| --- | --- | --- |
| cgroups | Somente **v1** (montagem híbrida, sem `cgroup2`) | k8s ≥ 1.35 exige `failCgroupV1: false`; a remoção do suporte está prevista para ≥ 1.38 |
| `nftables` | Ausente (`nf_tables`/`nft` não existem) | usar o iptables embutido do k3s (`--prefer-bundled-bin`, 1.8.11 **legacy**) |
| overlayfs | Presente, mas instável nesse kernel | `--snapshotter native` |
| `/run`, `/var`, `/tmp` | Não existem | symlinks para `/data/k3s` |
| `/etc` | É symlink para `/system/etc` (rootfs somente leitura) | remontar `rw`, criar arquivos e voltar para `ro` |
| `/dev/shm` | Não existe | montar `tmpfs` no boot |
| `/dev/kvm` | Não existe | sem VM; por isso k3s nativo |
| RAM | ~3,6 GB totais, ~1,2 GB disponíveis com o stack Docker | desabilitar addons que consomem RAM |
| IP | DHCP da rede `192.168.10.0/24` | reservar `192.168.10.3` no roteador |

Addons desabilitados para economizar RAM: `traefik`, `servicelb`,
`metrics-server` e `gateway-api-crd`.

## Pré-requisitos

- Galaxy A50 com root no Magisk e Termux + Termux:Boot.
- SSH no Termux (porta `8022`), usuário `u0_a260`.
- Diretório `/data` com espaço (a instalação usa `/data/k3s`).
- Rede Wi-Fi estável em `wlan0` e IP reservado no roteador.

## 1. Baixar e instalar o binário

Versão fixada: **v1.37.3+k3s1** (não use auto-update; veja “Limitações”).

No computador:

```bash
V='v1.37.3+k3s1'
BASE="https://github.com/k3s-io/k3s/releases/download/${V//+/%2B}"

curl -fLo /tmp/k3s-arm64 "$BASE/k3s-arm64"
curl -fLo /tmp/sha256sum-arm64.txt "$BASE/sha256sum-arm64.txt"

cd /tmp
grep ' k3s-arm64$' sha256sum-arm64.txt | sha256sum -c -
# k3s-arm64: OK
```

O SHA256 esperado é:

```
7bbdc4f00188922273a26ab6309a9faa5ae197bd9665a2c30f9449a51693af84  k3s-arm64
```

Envie para o celular e instale como root:

```bash
scp -P 8022 /tmp/k3s-arm64 u0_a260@192.168.10.3:~/k3s-arm64

ssh -p 8022 u0_a260@192.168.10.3 'su -c "
  mkdir -p /data/k3s/bin
  install -m 755 ~/k3s-arm64 /data/k3s/bin/k3s
  /data/k3s/bin/k3s --version
"'
# k3s version v1.37.3+k3s1 (77c47460)
```

## 2. Estrutura de diretórios e symlinks

O Android não tem `/run`, `/var` nem `/tmp`, e o rootfs é somente leitura. Como
esses caminhos persistem no sistema (não são `tmpfs`), crie symlinks de topo
apontando para `/data/k3s`:

```bash
su -c '
export PATH=/data/data/com.termux/files/usr/bin:/system/bin:/system/xbin:$PATH
mkdir -p /data/k3s/{bin,run,tmp,etc/rancher/k3s,etc/ssl/certs}
mkdir -p /data/k3s/var/lib/rancher/k3s /data/k3s/var/lib/kubelet
ln -sfn /data/k3s/run  /run
ln -sfn /data/k3s/var  /var
ln -sfn /data/k3s/tmp  /tmp
rm -rf /data/k3s/var/run
ln -sfn /run /data/k3s/var/run
'
```

> `ln -sfn` falha se o destino for um diretório real. Confira com
> `ls -ld /run /var /tmp` antes; no A50 esses caminhos não existem.

## 3. Ajustes em `/etc`

O `/etc` do Android é um symlink para `/system/etc`, que fica no rootfs. Ele é
montado somente leitura, mas pode ser remontado como `rw`. **Não substitua
`/etc` por um diretório**; crie apenas os arquivos que faltam.

```bash
su -c '
export PATH=/data/data/com.termux/files/usr/bin:/system/bin:/system/xbin:$PATH
mount -o remount,rw /

# containerd/kubelet resolvem DNS por /etc/resolv.conf
printf "nameserver 1.1.1.1\nnameserver 9.9.9.9\n" > /etc/resolv.conf

# CA bundle esperado pelo containerd. O Termux mantem um bundle PEM completo em
# $PREFIX/etc/tls/cert.pem; os certificados de /system/etc/security/cacerts sao
# DER e precisariam ser convertidos com openssl.
cp /data/data/com.termux/files/usr/etc/tls/cert.pem /etc/ssl/certs/ca-certificates.crt
cp /data/data/com.termux/files/usr/etc/tls/cert.pem /etc/ssl/cert.pem

# identidade da maquina
cat /proc/sys/kernel/random/uuid | tr -d "\n" > /etc/machine-id

# se /etc/passwd e /etc/group estiverem vazios, runc pode nao resolver root
grep -q "^root:" /etc/passwd || printf "root:x:0:0:root:/data:/bin/sh\n" > /etc/passwd
grep -q "^root:" /etc/group  || printf "root:x:0:\n" > /etc/group

# /etc/rancher e usado para o token/password do node
ln -sfn /data/k3s/etc/rancher /etc/rancher

mount -o remount,ro /
'
```

Verifique:

```bash
ls -l /etc/rancher /etc/resolv.conf /etc/ssl/certs/ca-certificates.crt
```

## 4. Scripts de inicialização

O repositório mantém três scripts em `k3s/`:

| Arquivo | Destino no celular | Função |
| --- | --- | --- |
| `run-k3s.sh` | `/data/k3s/run-k3s.sh` | prepara `/dev`, cgroups e `/etc` e inicia o servidor |
| `netfix.sh` | `/data/k3s/netfix.sh` | reaplica `ip rule` e regras de `FORWARD` |
| `netfix-watch.sh` | `/data/k3s/netfix-watch.sh` | chama `netfix.sh` a cada 60 s (o netd pode apagar as regras) |

Instale:

```bash
scp -P 8022 k3s/run-k3s.sh k3s/netfix.sh k3s/netfix-watch.sh \
  u0_a260@192.168.10.3:~/

ssh -p 8022 u0_a260@192.168.10.3 'su -c "
  install -m 755 ~/run-k3s.sh       /data/k3s/run-k3s.sh
  install -m 755 ~/netfix.sh        /data/k3s/netfix.sh
  install -m 755 ~/netfix-watch.sh  /data/k3s/netfix-watch.sh
"'
```

O comando principal executado pelo `run-k3s.sh` é:

```bash
/data/k3s/bin/k3s server \
  --data-dir /data/k3s/var/lib/rancher/k3s \
  --write-kubeconfig /data/k3s/kubeconfig.yaml \
  --write-kubeconfig-mode 644 \
  --node-name a50 \
  --node-ip "$(ip -4 -o addr show wlan0 | awk '{print $4}' | cut -d/ -f1 | head -n1)" \
  --tls-san "$NODE_IP" \
  --flannel-iface wlan0 \
  --flannel-backend host-gw \
  --disable traefik --disable servicelb --disable metrics-server --disable gateway-api-crd \
  --prefer-bundled-bin \
  --snapshotter native \
  --kubelet-arg=fail-cgroupv1=false \
  --kubelet-arg=cgroup-driver=cgroupfs \
  --kubelet-arg=root-dir=/data/k3s/var/lib/kubelet \
  --kubelet-arg=volume-plugin-dir=/data/k3s/var/lib/kubelet/plugins \
  --kubelet-arg='eviction-hard=memory.available<100Mi' \
  --kubelet-arg=image-gc-high-threshold=85 \
  --kubelet-arg=image-gc-low-threshold=70
```

## 5. Primeira subida

```bash
su -c /data/k3s/run-k3s.sh
# k3s iniciado (pid NNNN)
```

Acompanhe a subida (o primeiro boot baixa as imagens do CoreDNS e do
local-path-provisioner e pode levar alguns minutos):

```bash
su -c 'tail -f /data/k3s/k3s.log'
```

Verifique o nó e os pods:

```bash
export KUBECONFIG=/data/k3s/kubeconfig.yaml

k3s kubectl get nodes -o wide
k3s kubectl get pods -A -o wide
```

Resultado esperado:

```
NAME   STATUS   ROLES           AGE   VERSION
a50    Ready    control-plane   ...   v1.37.3+k3s1

NAMESPACE     NAME                                      READY   STATUS
kube-system   coredns-...                               1/1     Running
kube-system   local-path-provisioner-...                1/1     Running
```

> O kubeconfig também está acessível pelo caminho padrão
> `/etc/rancher/k3s/k3s.yaml` (symlink criado pelo script), então
> `k3s kubectl ...` funciona sem exportar `KUBECONFIG`.

## 6. Verificação funcional

DNS interno e externo:

```bash
k3s kubectl run bb --image=busybox:1.36 --restart=Never --command -- sleep 600
k3s kubectl wait --for=condition=Ready pod/bb --timeout=180s

k3s kubectl exec bb -- nslookup kubernetes.default.svc.cluster.local
k3s kubectl exec bb -- nslookup one.one.one.one
```

ClusterIP:

```bash
k3s kubectl exec bb -- wget -q -O- --timeout=5 http://10.43.0.10:9153/metrics | head
```

Volume `local-path`. O PVC fica `Pending` até um pod usá-lo; isso é o
`WaitForFirstConsumer` do provisioner e é normal.

```bash
cat <<'YAML' | k3s kubectl apply -f -
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: teste-pvc
spec:
  accessModes: ["ReadWriteOnce"]
  storageClassName: local-path
  resources:
    requests:
      storage: 10Mi
---
apiVersion: v1
kind: Pod
metadata:
  name: pvc-teste
spec:
  restartPolicy: Never
  containers:
  - name: app
    image: busybox:1.36
    command: ["sh", "-c", "echo persistencia-ok > /dados/teste && sleep 300"]
    volumeMounts:
    - name: dados
      mountPath: /dados
  volumes:
  - name: dados
    persistentVolumeClaim:
      claimName: teste-pvc
YAML

k3s kubectl wait --for=condition=Ready pod/pvc-teste --timeout=120s
k3s kubectl exec pvc-teste -- cat /dados/teste   # persistencia-ok
```

Limpeza do teste:

```bash
k3s kubectl delete pod bb pvc-teste --ignore-not-found
k3s kubectl delete pvc teste-pvc --ignore-not-found
```

## 7. Boot automático (Termux:Boot)

O script `termux-boot/60-k3s` espera o `wlan0` ter IPv4, chama
`/data/k3s/run-k3s.sh` como root e aguarda o nó ficar `Ready`.

```bash
scp -P 8022 termux-boot/60-k3s u0_a260@192.168.10.3:~/

ssh -p 8022 u0_a260@192.168.10.3 '
mkdir -p ~/.termux/boot
cp ~/60-k3s ~/.termux/boot/60-k3s
chmod 700 ~/.termux/boot/60-k3s
'
```

Detalhes em [`../termux-boot/README.md`](../termux-boot/README.md).

## 8. Registry local (Zot)

O k3s usa o Zot (`http://192.168.10.3:5000`) como registry **HTTP inseguro**
para imagens próprias. Isso é configurado no `registries.yaml` do k3s:

```bash
su -c 'cat > /data/k3s/etc/rancher/k3s/registries.yaml <<YAML
mirrors:
  "192.168.10.3:5000":
    endpoint:
      - "http://192.168.10.3:5000"
YAML'
```

> `/etc/rancher` é um symlink para `/data/k3s/etc/rancher`, então
> `/etc/rancher/k3s/registries.yaml` é o mesmo arquivo.

Reinicie o k3s e confira o `hosts.toml` gerado:

```bash
su -c 'pkill -f "[k]3s server"; sleep 5; /data/k3s/run-k3s.sh'

su -c 'cat /data/k3s/var/lib/rancher/k3s/agent/etc/containerd/certs.d/192.168.10.3:5000/hosts.toml'
```

Saída esperada (trecho):

```toml
server = "https://192.168.10.3:5000/v2"

[host."http://192.168.10.3:5000/v2"]
  capabilities = ["pull", "resolve"]
```

No Docker do celular, envie a imagem usando `localhost:5000` (o daemon já trata
`127.0.0.0/8` como inseguro por padrão):

```bash
docker tag busybox:1.36 localhost:5000/k3s/busybox:1.36
docker push localhost:5000/k3s/busybox:1.36
```

No k3s, use o IP do celular no nome da imagem:

```bash
k3s kubectl run zot-teste --image=192.168.10.3:5000/k3s/busybox:1.36 \
  --restart=Never --command -- sleep 180
k3s kubectl wait --for=condition=Ready pod/zot-teste --timeout=120s
k3s kubectl describe pod zot-teste | grep -i pulled
# Successfully pulled image "192.168.10.3:5000/k3s/busybox:1.36" in 110ms
```

Observações:

- O Zot está **sem TLS e sem autenticação**. Use apenas na rede local; não
  exponha a porta `5000` na internet.
- Isto vale para imagens próprias. O Zot **não é um cache/mirror do Docker
  Hub** (a extensão `sync` não está habilitada), então `docker.io/...` continua
  vindo da internet.
- Para imagens de outros computadores, o Docker do cliente precisa de
  `"insecure-registries": ["192.168.10.3:5000"]`; veja
  [`../zot/README.md`](../zot/README.md).

## Workarounds (o que realmente quebrou e por quê)

### 1. cgroups: Android monta cada controlador em um lugar

O `containerd/cgroups` descobre os controladores assumindo uma hierarquia única
no diretório pai do primeiro mount cgroup. No Android o primeiro é
`/dev/blkio`, então ele procura `/dev/memory`, `/dev/cpu`, etc. — que não
existem. Erro típico no log:

```
failed to find memory cgroup, you may need to add "cgroup_memory=1 ..."
```

Solução aplicada no `run-k3s.sh` (a cada boot, pois `/dev` é `tmpfs`):

```bash
for c in blkio cpu cpuacct cpuset devices freezer memory pids; do
  [ -e "/dev/$c" ] || ln -s "/sys/fs/cgroup/$c" "/dev/$c"
done
```

Além disso, o Termux roda dentro do cgroup `/apps`. O k3s precisa do
controlador `memory` na raiz para o kubelet criar seus próprios cgroups, então o
script move o processo para a raiz de cada controlador:

```bash
for d in /sys/fs/cgroup/*; do
  echo $$ > "$d/cgroup.procs" 2>/dev/null || true
done
```

### 2. Policy routing: o Android termina com `unreachable`

O `ip rule` do Android não consulta a tabela `main` para o tráfego dos pods; a
última regra é `32000: from all unreachable`. Com isso o pod não alcançava nem
o gateway `10.42.0.1`, nem a internet (DNS externo dava timeout). O
`netfix.sh` adiciona:

```bash
ip rule add pref 18000 from 10.42.0.0/16 lookup main
ip rule add pref 18001 from 10.42.0.0/16 lookup wlan0
ip rule add pref 18002 to   10.42.0.0/16 lookup main
```

- `18000`: saída dos pods e respostas locais pela tabela `main` (tem a rota do
  `cni0`).
- `18001`: quando a `main` não tem rota (internet), usa a tabela `wlan0`, que
  tem o `default via 192.168.10.1`.
- `18002`: garante a volta para `10.42.0.0/16` mesmo quando a origem é o IP do
  nó (`192.168.10.3`), e não `10.42.0.1`.

### 3. `FORWARD DROP` do Android antes do flannel

A cadeia `tetherctrl_FORWARD` do Android tem `-j DROP` incondicional, e ela
aparece **antes** da `FLANNEL-FWD` no `FORWARD`. Resultado: pods sem saída e
`local-path-provisioner` falhando com:

```
dial tcp 10.43.0.1:443: i/o timeout
```

O `netfix.sh` insere accepts no topo:

```bash
iptables -I FORWARD 1 -s 10.42.0.0/16 -j ACCEPT
iptables -I FORWARD 2 -d 10.42.0.0/16 -j ACCEPT
```

### 4. Kubeconfig com link circular

Na primeira tentativa o `--write-kubeconfig` apontava para
`/data/k3s/etc/rancher/k3s/k3s.yaml`, que era o mesmo caminho do link
`/etc/rancher/k3s`. O k3s criava um symlink apontando para si mesmo:

```
error loading config file "...": too many levels of symbolic links
```

Correção: escrever em `/data/k3s/kubeconfig.yaml` e criar manualmente
`/etc/rancher/k3s/k3s.yaml -> /data/k3s/kubeconfig.yaml`.

### 5. `netd` reaplica as regras do Android

Ao reconectar o Wi-Fi, o `netd` pode recriar as cadeias e apagar as regras
acima. Por isso o `netfix-watch.sh` roda em background e reaplica tudo a cada
60 s. O `run-k3s.sh` garante apenas uma instância do watcher.

### 6. NodePort inacessível a partir da tailnet

Services `NodePort` respondem do host do celular (`curl 127.0.0.1:30080`, IP da
LAN e IP da tailnet), mas conexões de outros dispositivos da tailnet dão
**timeout**. O netstack userspace do Tailscale no Android só entrega conexões
de peers para *sockets reais* escutando no host (é por isso que o SSH em 8022
funciona); a NodePort do kube-proxy é só DNAT via iptables, sem socket — e o
caminho ainda esbarra no `FORWARD DROP` do Android (item 3).

Workaround: um forwarder `socat` como socket real na frente da NodePort
(`k3s/router-forward.sh`, subido por `~/.termux/boot/61-router-forward`):

```bash
socat TCP-LISTEN:30081,fork,reuseaddr TCP:127.0.0.1:30080
```

Acesso final de qualquer dispositivo da tailnet:
`http://galaxy-a50:30081/ping` (MagicDNS) ou `http://100.94.196.72:30081/ping`.

## Troubleshooting

| Sintoma / erro no log | Causa | Correção |
| --- | --- | --- |
| `failed to find memory cgroup` | cgroups v1 em caminhos separados + processo em `/apps` | symlinks `/dev/<controlador>` e mover para a raiz (já no `run-k3s.sh`) |
| Pod não pinga `10.42.0.1`; DNS externo dá timeout | policy routing do Android | `netfix.sh` (`ip rule 18000-18002`) |
| `dial tcp 10.43.0.1:443: i/o timeout` | `tetherctrl_FORWARD` com `DROP` | accepts no topo do `FORWARD` (`netfix.sh`) |
| `too many levels of symbolic links` no kubeconfig | link circular em `/etc/rancher/k3s` | `--write-kubeconfig /data/k3s/kubeconfig.yaml` + link manual |
| `k3s: Permission denied` ao rodar como usuário Termux | SELinux/seccomp do app bloqueiam o binário | execute sempre via `su -c` |
| `SIGSYS: bad system call` (`faccessat2`) | seccomp do Termux | não rode o k3s como usuário; use root |
| `unshare: operation not permitted` | restrições do Android | não é necessário para o k3s nativo com os ajustes acima |
| Pods reiniciam após reconectar o Wi-Fi | `netd` apagou regras | verifique o `netfix-watch.sh` e `iptables -S FORWARD` |
| Node `NotReady` após reboot | `/dev/shm` ou symlinks de cgroup ausentes | veja `/data/k3s/k3s.log`; os ajustes estão no `run-k3s.sh` |

Logs:

```bash
su -c 'tail -n 100 /data/k3s/k3s.log'
su -c 'tail -n 100 /data/k3s/var/lib/rancher/k3s/agent/containerd/containerd.log'
```

## Operação

```bash
# ver estado
su -c 'k3s kubectl get nodes,pods -A -o wide'

# reiniciar o k3s
su -c '
  pkill -f "[k]3s server"
  sleep 5
  /data/k3s/run-k3s.sh
'

# parar o k3s (o watcher pode ficar; ele só reaplica regras)
su -c '
  pkill -f "[k]3s server"
  pkill -f "[n]etfix-watch" 2>/dev/null
'
```

Arquivos importantes:

| Caminho | Conteúdo |
| --- | --- |
| `/data/k3s/bin/k3s` | binário fixado em v1.37.3+k3s1 |
| `/data/k3s/var/lib/rancher/k3s/` | banco SQLite, certificados, token do servidor |
| `/data/k3s/var/lib/rancher/k3s/server/token` | token do cluster (não versionar) |
| `/data/k3s/kubeconfig.yaml` | kubeconfig (modo 644, em `/data` privado do root) |
| `/etc/rancher/k3s/k3s.yaml` | link para o kubeconfig acima |
| `/data/k3s/k3s.log` | log principal |
| `~/k3s-boot.log` | saída do script de boot do Termux |

## Limitações e avisos

- **Não atualize o k3s.** O Kubernetes ≥ 1.38 remove o suporte a cgroup v1.
  Este aparelho só tem cgroup v1; a versão `v1.37.3+k3s1` é a última adequada.
  Não habilite auto-update nem troque a tag em `run-k3s.sh` sem testar.
- É um cluster de **um nó**. `--flannel-backend host-gw` foi escolhido por não
  depender de VXLAN; para adicionar outros nós seria preciso reavaliar a rede.
- Sem `traefik`, `servicelb`, `metrics-server` e `gateway-api-crd`. Para
  expor serviços, use `NodePort`, `hostPort` ou um pod com `hostNetwork`.
- Os serviços Docker deste repositório usam `network_mode: host` por causa do
  roteamento da bridge no Android; não há conflito com o CNI do k3s
  (`cni0`/`10.42.0.0/16` e serviços `10.43.0.0/16`).
- O IP do nó é lido do `wlan0` a cada início. **Reserve `192.168.10.3` no
  roteador**; se o IP mudar, o certificado/`--tls-san` e o kubeconfig precisam
  ser refeitos.
- Alterações em `/etc` são feitas no rootfs remontado como `rw` e voltam para
  `ro`. Se o rootfs for restaurado/atualizado, refaça o passo 3.
- A memória é apertada. Com o stack Docker completo sobram ~1,2 GB. Evite pods
  pesados e acompanhe com `free -m` e `k3s kubectl top` (sem metrics-server,
  use `ps`/`free` no host).

## Anexo: diagnóstico inicial

Os comandos abaixo foram usados para confirmar que o kernel suporta o k3s
nativo (veth, netns, overlay, cgroups, iptables, certificados e espaço):

```bash
su -c '
export PATH=/data/data/com.termux/files/usr/bin:/system/bin:/system/xbin:$PATH

uname -a
cat /proc/self/cgroup
cat /proc/cgroups
zcat /proc/config.gz | grep -E "CONFIG_(VETH|NET_NS|CGROUPS|OVERLAY_FS|VXLAN|IP_NF_NAT|BRIDGE_NETFILTER)="

ip link add veth-k3s-test type veth peer name veth-k3s-peer && ip link del veth-k3s-test
unshare -n true; echo "netns: $?"
unshare -m true; echo "mountns: $?"

ls -l /dev/kvm 2>&1
iptables --version
command -v nft || echo "sem nft"
df -h /data
'
```

No A50: kernel 4.14 com `VETH`, `NET_NS`, `CGROUPS`, `MEMCG`, `OVERLAY_FS`,
`VXLAN`, `BRIDGE_NETFILTER`, `IP_NF_NAT`; sem `/dev/kvm`, sem `nft`/`nf_tables`,
iptables legacy 1.8.4.
