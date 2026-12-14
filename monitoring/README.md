# Prometheus e Grafana no Docker do celular

Esta configuração usa `network_mode: host`. Portanto:

- Prometheus busca o exporter do Termux em `127.0.0.1:9101`.
- Prometheus fica disponível em `http://IP_DO_CELULAR:9090`.

- Grafana fica disponível em `http://IP_DO_CELULAR:3000`.

Os arquivos persistentes ficam em `/data/docker/monitoring`, fora do diretório
do aplicativo Termux, para que o `overlay2` continue compatível.

## Preparar os arquivos

No computador, envie a configuração mantendo o `prometheus.yml` dentro de
`~/monitoring` no celular:

```sh
ssh -p 8022 USER_SSH@IP_DO_CELULAR 'mkdir -p ~/monitoring'
scp -P 8022 monitoring/prometheus.yml monitoring/compose.yaml \
  USER_SSH@IP_DO_CELULAR:~/monitoring/
```

No Termux, crie os diretórios persistentes (fora do diretório do aplicativo,
para o `overlay2` continuar compatível) e ajuste os donos:

```sh
su -c '
  mkdir -p /data/docker/monitoring/prometheus-data
  mkdir -p /data/docker/monitoring/grafana-data
  chown -R 65534:65534 /data/docker/monitoring/prometheus-data
  chown -R 472:472 /data/docker/monitoring/grafana-data
'
```

Antes de subir, edite `~/monitoring/compose.yaml` e troque
`change-this-before-exposing-grafana` por uma senha longa e única.

## Subir e validar

Com o exporter já rodando em `127.0.0.1:9101` e o `dockerd` em execução:

```sh
cd ~/monitoring
docker compose up -d
docker compose ps
```

Em outro computador da rede local, abra:

```text
http://IP_DO_CELULAR:9090/targets
http://IP_DO_CELULAR:3000
```

No Grafana, entre com `admin` e a senha definida. Adicione uma fonte de dados
Prometheus usando `http://127.0.0.1:9090`, depois crie painéis com, por exemplo:

```promql
android_sensor_value{sensor="ICM42605M Accelerometer"}
```

Para luz:

```promql
android_sensor_value{sensor="TCS3701 Light",index="0"}
```

Para confirmar se a coleta está saudável:

```promql
android_sensor_collector_up
```

## App Spring do homelab (job `spring-app`)

O `prometheus.yml` também raspa a aplicação Spring implantada no k3s
(job `spring-app`), via forwarder socat da tailnet em
`127.0.0.1:30081/actuator/prometheus` (o container usa rede host no
celular, então o localhost alcança o forwarder). Queries úteis:

```promql
up{job="spring-app"}
sum(rate(http_server_requests_seconds_count{application="spring-ping-lab"}[2m]))
histogram_quantile(0.95, sum by (le, uri) (rate(http_server_requests_seconds_bucket{application="spring-ping-lab"}[2m])))
```

Dashboard Grafana pronto para importar (JSON versionado no repo da app):
`spring-app-ping-lab/dashboard/spring-ping-lab-dashboard.json`
(Grafana → Dashboards → New → Import → selecionar a datasource
Prometheus). Depois de mexer no `prometheus.yml`, recopie o arquivo para
`~/monitoring/` no celular e reinicie o container:
`docker restart prometheus`.

## Inicialização no boot

O script `termux-boot/30-monitoring` sobe este stack depois do `dockerd` e do
exporter. A instalação dos scripts do Termux:Boot está em
[`termux-boot/README.md`](../termux-boot/README.md).

Para atualizar as imagens posteriormente:

```sh
cd ~/monitoring
docker compose pull
docker compose up -d
```

## Metricas do cluster k3s no Grafana

Dos addons em `k8s/` (namespace `kube-system`), o Prometheus do host faz
scrape via NodePort no localhost do celular (alcançável só no aparelho, como
o forwarder da app):

| Job                     | Alvo               | Origem                                   |
| ----------------------- | ------------------ | ---------------------------------------- |
| `kube-state-metrics`    | `127.0.0.1:30091`  | `k8s/kube-state-metrics.yaml` (estado de pods/services/HPA/PDB) |
| `node-exporter`         | `127.0.0.1:30092`  | `k8s/node-exporter.yaml` (CPU/memória/load do A50) |

Instalar/atualizar no cluster:

```sh
cat k8s/kube-state-metrics.yaml k8s/node-exporter.yaml \
  | ssh -p 8022 u0_a260@galaxy-a50 \
      "su -c '/data/k3s/bin/k3s kubectl apply -f -'"
```

Armadilhas do Android, já refletidas nos manifestos:

- **Sem `hostPort`** no node-exporter: o DNAT `multiport` do CNI portmap
  falha (`Extension multiport revision 0 not supported`) e o pod não sobe.
- **Coletores mínimos** no node-exporter (`--collector.disable-defaults` +
  cpu/meminfo/loadavg/time/uname/os): os defaults `filesystem`, `diskstats`
  e `processes` travam o scrape varrendo mounts/tabela de processos do
  Android. Consequência: sem `node_filesystem_*` (disco) por enquanto.
- Uso **por pod** (CPU/memória) não vem do kube-state-metrics — ele expõe
  estado e requests/limits. Uso real por pod exigiria cAdvisor (não
  instalado por peso/risco no A50); o uso do nó vem do node-exporter e o da
  app, do Actuator (`spring-app`).

Dashboard pronto para importar no Grafana (Datasources → Import): 
`grafana/k3s-galaxy-a50-dashboard.json` (painéis validados via API do
Prometheus: pods Running/prontos, services, CPU/memória do nó, tabela de
pods com restarts/requests e HPA). Validado em 2026-12-12: 4 targets `up=1`
(android_sensors, spring-app, kube-state-metrics, node-exporter).

## Dashboard de servicos do celular (Docker + processos + k3s)

`grafana/a50-services-dashboard.json` (uid `galaxy-a50-services`, já
importado): containers Docker do aparelho (tabela nome/imagem/estado/CPU/
memória/restarts + séries de CPU/memória, do exporter `android_sensors`
9101, que já expõe `docker_*`), pods do k3s, processos do host
(`host_processes`), filesystems e bateria. Consultas validadas via API.

Se o painel "Exporter do celular" mostrar DOWN (e o SSH :8022 também cair),
os processos do Termux morreram (sshd + sensor-exporter) — Docker e k3s
seguem de pé. Recuperar abrindo o Termux no aparelho:

```sh
sshd
~/.termux/boot/20-sensor-exporter
```

Nota: a segunda sessão fica "travada" — o exporter roda em foreground
(saída redirecionada para `sensor-exporter/exporter.log`). Não é Ctrl+C
nela; para usar o terminal, abra uma nova sessão do Termux.

## Dashboard do celular: bateria e estado

`grafana/phone-battery-dashboard.json` (uid `galaxy-a50-phone`, já
importado em `/d/galaxy-a50-phone`): temperatura da bateria (°C, com
thresholds visual em 30/35 °C), carga (%), tensão, corrente (atual e
média), contador de carga (Ah), estado de saúde/status (`android_battery_state`),
`host_info`, exporter 9101 e sensores reportando — tudo do exporter
`android_sensors`.

## Alertas: Prometheus → Alertmanager → Discord

12 regras em `alerts.yml` (exporter fora, pods não prontos/reiniciando,
HPA no teto, bateria <20% ou **temperatura >30,0 °C**
(`BatteryTemperatureHigh`, `for: 2m`), disco >90%, scrapes de
spring-app/payment-app, **error budget do SLO acabando**
(`SLOErrorBudgetLow`, <25% por 1h))
são avaliadas pelo Prometheus e entregues ao Alertmanager
(`alertmanager.yml`, porta 9093), que posta no relay local
`discord-relay/app.py` (porta **19094** — a 9094 estava ocupada no netns
do host). O relay traduz o payload genérico do Alertmanager para embeds
do Discord (sem isso o Discord responde `400 Cannot send an empty
message`) e usa um User-Agent próprio (o default do `urllib` leva `403`).

O webhook do Discord é segredo: mora só no aparelho em
`~/monitoring/secrets/discord-webhook-url.txt` (dir `700`, fora do Git —
`monitoring/.gitignore` cobre `secrets/`). Instalar/rotacionar rodando
no Termux, sem o valor aparecer em comando versionado:

```sh
cd ~/monitoring
./install-discord-secret.sh   # prompt interativo, input oculto
docker compose up -d discord-relay alertmanager
```

Subir/atualizar o conjunto (inclui o job `payment-app` no
`prometheus.yml` e o volume de regras no `compose.yaml`):

```sh
cd ~/monitoring
docker compose up -d
curl -s http://127.0.0.1:9093/-/healthy
```

Validado em 2026-12-13: 5/5 targets `up`, alerta de teste manual
entregue ao Discord (relay `POST /notify 200`), e uma alerta real
(`FilesystemUsageHigh`) chegou a disparar durante a implantação.

## SLO e error budget (blackbox)

O `blackbox-exporter` (`blackbox.yml`, porta 9115) sonda `GET /ping` da
ping-lab (via socat 30081) e da payment-api (NodePort local) a cada 15 s
exigindo HTTP 200 + corpo `pong` — disponibilidade do usuário, não do
Actuator. As recording rules em `recording-rules.yml` calculam
disponibilidade em janelas de 5m/1h/6h/24h/7d/30d e o **error budget**
para o alvo de **99,5% em 30 dias** (restante %, consumido % e minutos de
downtime; no bootstrap, "30d" cobre o período já coletado). Dashboard:
`/d/galaxy-a50-slo` (`grafana/slo-dashboard.json`, já importado).

## Backup diário do MariaDB (com aviso em caso de erro)

[`mariadb-backup-daemon.sh`](mariadb-backup-daemon.sh) (usuário Termux,
hook `~/.termux/boot/70-mariadb-backup`) dorme até as **03:00** e roda
[`mariadb-backup.sh`](mariadb-backup.sh) como root via `su`: dump do banco
`payment` → `~/backups/mariadb/payment-<ts>.sql.gz` (fora do Git) com
`gzip -t` + sha256, retenção de 7 dias. **Qualquer falha** (dump, gzip,
contagem, su) posta um alerta `MariaDBBackupFailed` no relay local do
Discord — sucesso fica só no log (`~/monitoring/mariadb-backup.log`).

```sh
# manual, quando quiser:
~/monitoring/mariadb-backup-daemon.sh --now
# testar o aviso no Discord sem nenhuma falha:
su -c 'bash ~/monitoring/mariadb-backup.sh --test-notify'
```

## Drill de backup/restore do MariaDB (ledger)

[`mariadb-drill.sh`](mariadb-drill.sh) faz dump do banco `payment`,
restaura num banco descartável cronometrado e confere as contagens —
executado com sucesso no cluster (detalhes e RTO em
[`../docs/drill-mariadb.md`](../docs/drill-mariadb.md)).

## Logs JSON + tracing (item 4) — Loki ativo no aparelho; Tempo opt-in

O `spring-payment-api-lab` emite logs JSON (MDC com `correlationId` e,
com o agent ligado, `trace_id`) e pode exportar traces via OTel
`javaagent` para o **Tempo**. Os backends ficam versionados aqui como
**perfis opt-in** do compose (não sobem com o stack padrão — o A50 tem
~850 MB livres):

```sh
docker compose --profile tracing up -d tempo   # OTLP :4318, UI/API :3200
docker compose --profile logs up -d loki        # :3100
```

- Configs: [`tempo.yaml`](tempo.yaml) (single-binary, retenção 48 h —
  `grafana/tempo:2.6.1` fixado porque ≥2.8 mudou o schema) e
  [`loki.yaml`](loki.yaml) (single-binary, retenção 7 d). Dados em
  `/data/docker/monitoring/{tempo,loki}-data`.
- O Grafana monta os arquivos de provisioning **um a um**
  (`grafana/provisioning/datasources/{loki,tempo}.yml`, UIDs `loki`/`tempo`;
  nomes novos — não colidem com o Prometheus via API). Mount de diretório
  a partir do home do Termux falha com ENOKEY („Required key not
  available") ao ler o conteúdo dentro do container — mounts de arquivo
  único (como `prometheus.yml`) funcionam.
- O Loki roda com `user: 65532` (o UID default `10001` da imagem não abre
  socket neste kernel Android — §7.1 do `AGENTS.md`; idem para o Tempo).
- O shipping dos logs dos pods usa o DaemonSet
  [`k8s/fluent-bit.yaml`](k8s/fluent-bit.yaml) → **aplicado e validado no
  aparelho em 2026-12-14**: `hostNetwork` (Loki :3100 e API :6443 em
  `127.0.0.1`), tail CRI em `/var/log/containers/*.log` (parser grava no
  campo `log` para o filtro kubernetes mesclar o JSON da app), filtro
  kubernetes via API local com RBAC mínimo. POST com
  `X-Correlation-Id: corr-dash-43` apareceu no Loki com `level` e
  `correlationId` mesclados no topo da linha.
- Dashboard de logs [`grafana/dashboards/payment-api-logs.json`](grafana/dashboards/payment-api-logs.json)
  (uid `payment-api-logs`, `/d/payment-api-logs/spring-payment-api-e28094-logs`,
  **já importado**): volume, linhas por nível, WARN/ERROR, logs filtráveis
  por `level`/`corrId` (variáveis) e lançamentos do ledger; `correlationId`
  clicável (derived field) e `trace_id` com link ao Tempo.
- Na app (`spring-payment-api-lab`), o tracing é desligado por padrão
  (`OTEL_ENABLED=false` nos values); ativar exige também elevar o
  limite de memória pelo overhead do agent.

Validação feita na estação de trabalho (2026-12-14): suíte `Tests run:
25, Failures: 0`; stack local com essas configs — POST com
`X-Correlation-Id` gerou trace `POST /ledger/entries → SELECT/INSERT`
no Tempo e a linha JSON localizável no Loki por LogQL via
`correlationId`/`trace_id`.
