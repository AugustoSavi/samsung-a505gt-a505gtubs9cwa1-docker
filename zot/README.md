# Zot Registry

Registro OCI compatível com Docker/Podman/ORAS, com dashboard web embutido.

## Portas

| Serviço | Porta no host |
| --- | --- |
| API OCI + dashboard web | `5000/TCP` |

O Compose usa `network_mode: host` pelo mesmo motivo dos outros serviços no
Android: a rede bridge do Docker não é roteada pelas regras do Android.

A configuração habilita `http.compat: ["docker2s2"]` para que `docker push`
(manifestos Docker v2) funcione; sem isso o Zot aceita apenas manifestos OCI.

O dashboard fica em:

```text
http://IP_DO_CELULAR:5000/
```

## Preparar e subir

No computador:

```sh
ssh -p 8022 USER_SSH@IP_DO_CELULAR 'mkdir -p ~/zot'
scp -P 8022 zot/config.json zot/compose.yaml \
  USER_SSH@IP_DO_CELULAR:~/zot/
```

No Termux, crie o diretório de dados (fora de `~/`, para evitar
fscrypt/overlay2) e suba o serviço:

```sh
su -c 'mkdir -p /data/docker/zot'
cd ~/zot
docker compose up -d
docker compose ps
docker compose logs -f zot
```

Valide no próprio celular:

```sh
curl -I http://127.0.0.1:5000/v2/
curl -s http://127.0.0.1:5000/ | head
```

A primeira resposta deve ser `200 OK` e a segunda deve conter o HTML do
dashboard.

## Usar o registro

No próprio celular, `localhost:5000` é aceito como registro HTTP inseguro por
padrão:

```sh
docker tag alpine:latest localhost:5000/alpine:latest
docker push localhost:5000/alpine:latest
docker pull localhost:5000/alpine:latest
```

De outro computador da rede, use `IP_DO_CELULAR:5000` e configure o daemon
Docker **do cliente** para aceitar HTTP inseguro em
`/etc/docker/daemon.json`:

```json
{
  "insecure-registries": ["192.168.10.3:5000"]
}
```

Depois reinicie o Docker do cliente. Para produção, configure TLS no Zot em vez
de usar HTTP inseguro.

## Consumir no k3s

O k3s roda no mesmo celular e acessa o Zot por `http://192.168.10.3:5000`. Como
o registry é HTTP, o containerd do k3s precisa de um endpoint explícito em
`/data/k3s/etc/rancher/k3s/registries.yaml`:

```yaml
mirrors:
  "192.168.10.3:5000":
    endpoint:
      - "http://192.168.10.3:5000"
```

Depois reinicie o k3s (`su -c 'pkill -f "[k]3s server"; sleep 5;
/data/k3s/run-k3s.sh'`). O passo a passo e a verificação estão em
[`../k3s/README.md`](../k3s/README.md#8-registry-local-zot).

Uso:

```sh
# enviar do Docker do celular (localhost e tratado como inseguro)
docker tag busybox:1.36 localhost:5000/k3s/busybox:1.36
docker push localhost:5000/k3s/busybox:1.36

# consumir no k3s, sempre pelo IP do celular
su -c 'k3s kubectl run zot-teste --image=192.168.10.3:5000/k3s/busybox:1.36 \
  --restart=Never --command -- sleep 180'
```

O Zot não é um cache do Docker Hub: só serve as imagens que foram enviadas a
ele.

## Dados

Os blobs e metadados ficam em `/data/docker/zot` no celular. Para backup, pare o
container e copie esse diretório:

```sh
cd ~/zot
docker compose stop
su -c 'tar -C /data/docker -czf /data/data/com.termux/files/home/zot-backup.tar.gz zot'
docker compose start
```

## Autenticação

Esta configuração sobe **sem autenticação**, acessível apenas pela rede local.
Não exponha a porta `5000` na internet. Para exigir usuário e senha, adicione
`http.auth.htpasswd` no `config.json` e um arquivo `htpasswd`; veja:

<https://zotregistry.dev/latest/articles/authn-authz/>

## Inicialização no boot

O script `termux-boot/50-zot` sobe o Zot depois do `dockerd`. A instalação dos
scripts do Termux:Boot está em
[`termux-boot/README.md`](../termux-boot/README.md).

Para atualizar a imagem:

```sh
cd ~/zot
docker compose pull
docker compose up -d
```
