# Prometheus e Grafana no Docker do celular

Esta configuração usa `network_mode: host`. Portanto:

- Prometheus busca o exporter do Termux em `127.0.0.1:9101`.
- Prometheus fica disponível em `http://IP_DO_CELULAR:9090`.

- Grafana fica disponível em `http://IP_DO_CELULAR:3000`.

Os arquivos persistentes ficam em `/data/docker/monitoring`, fora do diretório
do aplicativo Termux, para que o `overlay2` continue compatível.

## Preparar os arquivos

No computador, envie a configuração:

```sh
scp -P 8022 sensor-exporter/monitoring/prometheus.yml \
  sensor-exporter/monitoring/compose.yaml \
  USER_SSH@IP_DO_CELULAR:~/
```

No Termux, crie os diretórios persistentes e mova somente a configuração do
Prometheus para eles:

```sh
sudo mkdir -p /data/docker/monitoring/prometheus-data
sudo mkdir -p /data/docker/monitoring/grafana-data
sudo mkdir -p /data/docker/monitoring
sudo cp ~/prometheus.yml /data/docker/monitoring/prometheus.yml
sudo chown -R 65534:65534 /data/docker/monitoring/prometheus-data
sudo chown -R 472:472 /data/docker/monitoring/grafana-data

mkdir -p ~/monitoring
mv ~/compose.yaml ~/monitoring/
```

Antes de subir, edite `~/monitoring/compose.yaml` e troque
`change-this-before-exposing-grafana` por uma senha longa e única.

## Subir e validar

Com o exporter já rodando em `127.0.0.1:9101` e o `dockerd` em execução:

```sh
cd ~/monitoring
sudo docker compose up -d
sudo docker compose ps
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

## Inicialização no boot

Depois de confirmar que ambos os serviços funcionam, crie um script do
Termux:Boot. O nome `30-` faz com que ele rode depois de `10-dockerd` e
`20-sensor-exporter`.

```sh
cat > ~/.termux/boot/30-monitoring <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh

sleep 30
cd /data/data/com.termux/files/home/monitoring || exit 1
exec sudo /data/data/com.termux/files/usr/bin/docker compose up -d \
  >> /data/data/com.termux/files/home/monitoring/monitoring.log 2>&1
EOF
chmod 700 ~/.termux/boot/30-monitoring
```

Para atualizar as imagens posteriormente:

```sh
cd ~/monitoring
sudo docker compose pull
sudo docker compose up -d
```
