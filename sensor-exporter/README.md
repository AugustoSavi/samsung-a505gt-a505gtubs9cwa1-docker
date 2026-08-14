# Exporter de sensores Android para Prometheus

`sensor-exporter.py` lê o JSON de `termux-sensor` e publica as leituras em
`/metrics`. Ele deve rodar no Termux como o usuário normal, pois um container
Docker não pode acessar a Termux:API diretamente.

Não há dependências Python externas. Cada posição de `values` é preservada na
métrica genérica abaixo, pois sensores de fabricantes diferentes usam vetores
com tamanhos e significados distintos:

```text
android_sensor_value{sensor="ICM42605M Accelerometer",index="0"} -0.21068
android_sensor_value{sensor="ICM42605M Accelerometer",index="1"} -0.07182
android_sensor_value{sensor="ICM42605M Accelerometer",index="2"} 9.53131
```

Também são expostas `android_sensor_collector_up`,
`android_sensor_collection_age_seconds` e
`android_sensor_last_update_timestamp_seconds` para monitorar a saúde da
coleta.

O exporter também expõe todo o inventário retornado por `termux-sensor -l`:

```text
android_sensor_available{sensor="Significant Motion"} 1
android_sensor_reporting{sensor="Significant Motion"} 0
```

`available=1` significa que o Android disponibiliza o sensor. `reporting=0`
significa que ele não entregou valores numéricos na última coleta. Isso é
normal para sensores de evento e gesto — por exemplo `Significant Motion`,
`Step Detector`, `Tilt Detector`, `Pick Up Gesture` e `Pocket Mode` só emitem
quando o respectivo evento ocorre. As leituras numéricas recebidas continuam
em `android_sensor_value`.

## Bateria

Bateria não aparece em `termux-sensor -l`: é uma fonte Android separada, lida
por `termux-battery-status`. O exporter a coleta automaticamente e publica,
quando fornecidas pelo aparelho:

```text
android_battery_percentage
android_battery_temperature_celsius
android_battery_voltage_volts
android_battery_current_amperes
android_battery_current_average_amperes
android_battery_charge_counter_ampere_hours
android_battery_state{field="status",value="CHARGING"}
android_battery_state{field="health",value="GOOD"}
android_battery_state{field="plugged",value="AC"}
```

`android_battery_raw_value{field="..."}` preserva também todos os campos
numéricos adicionais retornados pelo seu Android.

## Instalação no Termux

No computador, envie o arquivo ao celular (ajuste usuário e IP):

```sh
scp -P 8022 sensor-exporter/sensor-exporter.py u0_a260@192.168.10.6:~/
```

No Termux:

```sh
pkg install python termux-api
mkdir -p ~/sensor-exporter
mv ~/sensor-exporter.py ~/sensor-exporter/
chmod 700 ~/sensor-exporter/sensor-exporter.py
python ~/sensor-exporter/sensor-exporter.py
```

Em outro terminal Termux, valide primeiro no próprio aparelho:

```sh
curl http://127.0.0.1:9101/metrics
```

Para receber o scrape de um Prometheus em outra máquina da rede, exponha a
porta conscientemente:

```sh
python ~/sensor-exporter/sensor-exporter.py --host 0.0.0.0
```

O intervalo padrão é cinco segundos. Para reduzi-lo para um segundo, por
exemplo, acrescente `--interval 1`; isso aumenta consumo de bateria e dados.

## Inicialização após boot

Depois de testar manualmente, crie este script para o Termux:Boot:

```sh
cat > ~/.termux/boot/20-sensor-exporter <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh

sleep 20
exec /data/data/com.termux/files/usr/bin/python \
  /data/data/com.termux/files/home/sensor-exporter/sensor-exporter.py \
  --host 0.0.0.0 \
  >> /data/data/com.termux/files/home/sensor-exporter/exporter.log 2>&1
EOF
chmod 700 ~/.termux/boot/20-sensor-exporter
```

Não use `sudo` nesse script.

## Configuração do Prometheus

Se o Prometheus estiver em outro computador, use o IP atual do celular:

```yaml
scrape_configs:
  - job_name: android_sensors
    scrape_interval: 5s
    static_configs:
      - targets: ["IP_DO_CELULAR:9101"]
```

Se o Prometheus estiver em Docker no próprio celular com `network_mode: host`,
o alvo pode ser `127.0.0.1:9101` e o exporter pode manter o padrão seguro
`127.0.0.1` em vez de `0.0.0.0`.
