# Termux:Boot

Scripts para o app **Termux:Boot** subir, na ordem correta, o Docker, os
serviços deste repositório e o k3s após reiniciar o celular:

| Script | Serviço |
| --- | --- |
| `10-dockerd` | Inicia o `dockerd` (como root, via Magisk `su`) e prepara o socket para o Termux. |
| `20-sensor-exporter` | Inicia o exporter de sensores Android em `127.0.0.1:9101`. |
| `30-monitoring` | Sobe Prometheus e Grafana (`~/monitoring`). |
| `40-pihole` | Sobe o Pi-hole (`~/pihole`). |
| `50-zot` | Sobe o Zot Registry com dashboard web (`~/zot`). |
| `60-k3s` | Espera o Wi-Fi, inicia o k3s nativo (`/data/k3s/run-k3s.sh`) e aguarda o nó `Ready`. |
| `61-router-forward` | Sobe o forwarder socat `30081 -> 30080` da spring-router (ver [`../k3s/router-forward.sh`](../k3s/router-forward.sh)). |
| `62-vault` | Des-sela o Vault via `/data/vault/unseal.sh` depois que o k3s sobe (ver [`../vault/README.md`](../vault/README.md)). |

O `start-docker.sh` é chamado pelo `10-dockerd` e também pode ser executado
manualmente. O `60-k3s` depende dos scripts instalados em `/data/k3s` — veja
[`../k3s/README.md`](../k3s/README.md).

## Pré-requisitos

- Termux, Termux:API e Termux:Boot instalados.
- Abra o app **Termux:Boot** uma vez depois de instalar, para ele registrar o
  receiver de boot do Android.
- O Termux precisa ter permissão de root no Magisk. A permissão é por UID do
  aplicativo; depois de concedida uma vez, o `su` funciona sem prompt.
- Python e termux-api instalados no Termux:

  ```sh
  pkg install python termux-api
  ```

- As imagens de Prometheus, Grafana e Pi-hole já devem ter sido baixadas pelo
  menos uma vez (`docker compose pull` em cada pasta).
- Para o `60-k3s`, o k3s deve estar instalado e os scripts copiados para
  `/data/k3s` conforme [`../k3s/README.md`](../k3s/README.md).

## Instalar no celular

No computador, envie a pasta para o Termux:

```sh
scp -P 8022 -r termux-boot u0_a260@192.168.10.3:~/
```

No Termux:

```sh
mkdir -p ~/.termux/boot
cp ~/termux-boot/start-docker.sh ~/start-docker.sh
cp ~/termux-boot/10-dockerd \
   ~/termux-boot/20-sensor-exporter \
   ~/termux-boot/30-monitoring \
   ~/termux-boot/40-pihole \
   ~/termux-boot/50-zot \
   ~/termux-boot/60-k3s \
   ~/termux-boot/61-router-forward \
   ~/termux-boot/62-vault \
   ~/.termux/boot/
chmod 700 ~/start-docker.sh ~/.termux/boot/*
```

## Testar sem reiniciar

```sh
# daemon (pede root; aceite no Magisk)
su -c ~/start-docker.sh

# monitoring, pihole e zot
~/.termux/boot/30-monitoring
~/.termux/boot/40-pihole
~/.termux/boot/50-zot

# k3s (pede root; aguarda o Wi-Fi e o nó ficar Ready)
~/.termux/boot/60-k3s

# exporter (fica em primeiro plano; use setsid para soltar do terminal)
setsid ~/.termux/boot/20-sensor-exporter >/dev/null 2>&1 < /dev/null &
```

Confira:

```sh
docker compose -f ~/monitoring/compose.yaml ps
docker compose -f ~/pihole/compose.yaml ps
curl http://127.0.0.1:9101/metrics | head
su -c 'k3s kubectl get nodes,pods -A'
```

## Logs

| Arquivo | Conteúdo |
| --- | --- |
| `~/boot.log` | Saída do `10-dockerd`. |
| `~/dockerd.log` | Log do daemon Docker. |
| `~/sensor-exporter/exporter.log` | Log do exporter. |
| `~/monitoring/monitoring.log` | Saída do `docker compose up` do monitoring. |
| `~/pihole/pihole.log` | Saída do `docker compose up` do Pi-hole. |
| `~/zot/zot.log` | Saída do `docker compose up` do Zot. |
| `~/k3s-boot.log` | Saída do `60-k3s` (espera do Wi-Fi e do nó `Ready`). |
| `~/vault-boot.log` | Saída do `62-vault` (unseal do Vault no boot). |
| `/data/k3s/k3s.log` | Log do servidor k3s (root). |

## Observações

- O `dockerd` precisa de root para montar cgroups e usar o `overlay2`. Os
  comandos `docker`/`docker compose` em si rodam como o usuário normal do
  Termux, pois o socket fica em
  `/data/data/com.termux/files/usr/var/run/docker.sock` com o rótulo SELinux
  correto.
- O Pi-hole usa `network_mode: host` e ocupa as portas `53/TCP`, `53/UDP` e
  `8081/TCP`. Nenhum outro serviço deve estar usando essas portas.
- O Prometheus e o Grafana também usam `network_mode: host`: o Prometheus fica
  em `9090` e o Grafana em `3000`.
- O Zot usa `network_mode: host` e ocupa a porta `5000/TCP` (API OCI e
  dashboard web).
- Se o celular reiniciar sem rede Wi-Fi, o Docker e os containers sobem mesmo
  assim; o Pi-hole e o Grafana voltam a responder quando a rede conectar.
- O `60-k3s` espera até 5 minutos pelo IPv4 do `wlan0`; sem Wi-Fi ele sai com
  erro e o k3s pode ser iniciado depois com `su -c /data/k3s/run-k3s.sh`.
- O k3s depende de regras de `ip rule`/`iptables` que o `netd` do Android pode
  apagar ao reconectar a rede. O `run-k3s.sh` mantém um watcher
  (`/data/k3s/netfix-watch.sh`) que reaplica essas regras a cada 60 s.
