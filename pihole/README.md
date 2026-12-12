# Pi-hole

Este diretório executa o Pi-hole como servidor DNS da rede, bloqueando domínios de anúncios e rastreadores.

## Portas

| Serviço | Porta no host | Motivo |
| --- | --- | --- |
| DNS TCP/UDP | `53` | É a porta padrão de DNS; roteadores e dispositivos normalmente não permitem escolher outra. |
| Interface web | `8081` | Substitui a porta HTTP padrão `80`, reduzindo conflito com outros serviços web. |

O Compose usa a rede do host (`network_mode: host`), portanto não há mapeamento de portas Docker: o Pi-hole escuta diretamente nessas portas do celular. O DNS fica limitado à interface `wlan0`, sem escutar pela interface do Tailscale. Não habilitei DHCP (`67/udp`) nem HTTPS (`443`): o roteador deve continuar sendo o servidor DHCP e o painel ficará acessível somente pela rede local em HTTP. Não o exponha à internet.

## Instalação

No Termux (a pasta foi copiada para `~/pihole`):

```bash
cd ~/pihole
cp .env.example .env
chmod 600 .env
```

Edite `.env` e substitua `PIHOLE_PASSWORD` por uma senha longa. Em seguida:

```bash
./validar-portas.sh
docker compose config
docker compose up -d
docker compose ps
docker compose logs -f pihole
```

Abra `http://IP_DO_SERVIDOR:8081/admin/` e entre com a senha definida. Descubra o IP local do servidor com `ip -br addr` (em muitos ambientes Android também pode ser o IP exibido pelo roteador na lista de clientes).

Os dados persistentes ficam no volume Docker `pihole-data`. Ele evita o erro `Required key not available` que pode ocorrer ao montar diretórios de `~/` no Android/Termux. Para inspecioná-lo, use `docker volume inspect pihole_pihole-data`; não o remova ao atualizar a imagem. Para atualizar a imagem:

```bash
docker compose pull
docker compose up -d
```

## Configurar os demais dispositivos

O modo recomendado é ajustar o **DNS entregue pelo DHCP do roteador**. No painel do roteador, nas opções de LAN/DHCP, informe o `IP_DO_SERVIDOR` como DNS primário e remova quaisquer DNS secundários públicos. Depois, renove a conexão Wi-Fi dos dispositivos ou reinicie-os.

> Não use `IP_DO_SERVIDOR:5353`: configurações comuns de DNS em roteadores, Android, iOS, Windows e TVs aceitam apenas o endereço IP e sempre consultam a porta `53`.

Se não puder alterar o roteador, configure manualmente o DNS de cada aparelho para o `IP_DO_SERVIDOR`:

- **Android:** Wi-Fi → rede atual → editar → opções avançadas → IP estático → DNS 1. Para bloquear de forma consistente, deixe “DNS privado” desativado ou automático.
- **iPhone/iPad:** Ajustes → Wi-Fi → toque em `i` na rede → Configurar DNS → Manual → adicione o IP do servidor e remova os demais DNS.
- **Windows:** Configurações → Rede e Internet → propriedades do adaptador → atribuição de DNS → Manual → IPv4 → informe o IP do servidor.
- **Linux/macOS:** ajuste o DNS da conexão de rede nas configurações do sistema, usando somente o IP do servidor.

Navegadores com DNS seguro/DoH, VPNs e alguns antivírus podem ignorar o DNS local; desative essa função se quiser que o tráfego passe pelo Pi-hole.

## Verificação

Em outro dispositivo, consulte explicitamente o Pi-hole:

```bash
nslookup example.com IP_DO_SERVIDOR
```

Também abra o painel e confirme que novas consultas aparecem em **Query Log**.

## Se a porta 53 estiver ocupada

Antes de subir, ou se o Docker informar que não consegue publicar a porta, identifique o processo:

```bash
./validar-portas.sh
```

O script mostra o processo que está escutando em `53/TCP`, `53/UDP` ou `8081/TCP`; se a porta vier de um contêiner Docker, também tenta mostrar o nome do contêiner. Libere ou reconfigure o serviço que já está usando a porta `53` (por exemplo, outro resolvedor DNS). Não altere o mapeamento para `5353:53` se a intenção é atender a rede normalmente: clientes DNS convencionais não consultam essa porta. Se não for possível liberar a porta no host, a alternativa correta é dar ao Pi-hole um IP próprio na LAN com uma rede `macvlan`, o que exige conhecer a sub-rede e o gateway do roteador.

## Rede bridge no Android

Esta instalação usa a rede do host e, por isso, **não precisa** de configuração de rota/NAT da bridge. O script `configurar-rota-android.sh` é mantido apenas para outros contêineres que usem uma rede Docker `bridge`.

Em uma implantação futura que use bridge, execute:

```bash
sudo ./configurar-rota-android.sh
```

O script localiza o gateway da interface física nas tabelas de rota do Android e cria uma tabela exclusiva para a sub-rede Docker. Ele também adiciona NAT e encaminhamento limitados a essa sub-rede, necessários quando o Docker foi iniciado com `--iptables=false`. Ele não muda a rota padrão nem as tabelas do Tailscale, portanto não redireciona o tráfego dos aplicativos do telefone. O endereço do aparelho, por exemplo `192.168.10.3/24`, não prova que o gateway seja `192.168.10.1`; confirme com `ip -4 route show table all`.

As regras precisam ser reaplicadas após reiniciar o telefone ou trocar de rede Wi-Fi. Se você executou uma versão anterior do script que criou a regra global `30000: from all lookup main`, remova-a antes: `sudo ip -4 rule del pref 30000`.

## Inicialização no boot (Termux)

O script `termux-boot/40-pihole` sobe o Pi-hole depois do `dockerd` e do stack
de monitoring. A instalação dos scripts do Termux:Boot está em
[`termux-boot/README.md`](../termux-boot/README.md).
