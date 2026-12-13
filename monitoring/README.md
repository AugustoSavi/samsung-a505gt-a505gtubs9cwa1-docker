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
