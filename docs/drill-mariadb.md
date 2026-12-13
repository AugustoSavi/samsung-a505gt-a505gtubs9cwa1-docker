# Drill de backup/restore — MariaDB do ledger (2026-12-13)

Exercício real, não só documentação: backup do banco `payment`
(StatefulSet `mariadb-0`, namespace `apps`) e restore cronometrado num
banco descartável no mesmo pod, com conferência de contagens.

## Procedimento

Script versionado: [`monitoring/mariadb-drill.sh`](../monitoring/mariadb-drill.sh)
(roda no aparelho como root; usa a senha do pod via env
`MARIADB_ROOT_PASSWORD`, que nunca sai do container):

```sh
su -c 'export PATH=/data/data/com.termux/files/usr/bin:$PATH \
  KUBECONFIG=/data/k3s/kubeconfig.yaml; \
  bash /data/data/com.termux/files/home/monitoring/mariadb-drill.sh'
```

1. `mariadb-dump --single-transaction --routines --triggers payment`
   via `kubectl exec`, gravado em
   `~/backups/mariadb/payment-<ts>.sql.gz` (fora do Git) + `sha256sum`.
2. Cria `payment_drill_restore`, restaura o dump (**cronômetro ligado**).
3. Compara `SELECT COUNT(*) FROM ledger_entries` origem × restaurado.
4. Derruba o banco descartável (trap de saída).

## Resultado executado (2026-12-13, ~17:57 no aparelho)

```text
backup: .../backups/mariadb/payment-20261213-175708.sql.gz
        (1436 bytes, sha256=849bc9596cc802d0196c7354282023d209f688d398301656c69a58c675b389ba)
linhas em payment.ledger_entries: 2
linhas restauradas: 2 (restore em 4s)
DRILL PASS
```

- **RTO de restore medido: 4 s** — com ressalva honesta: o volume de
  teste é minúsculo (2 lançamentos do smoke). O número que importa é o
  procedimento ponta a ponta (dump→checksum→restore→conferência) já
  provado; à medida que o ledger crescer, re-rodar o drill e registrar
  o novo tempo aqui.
- Primeira execução falhou por um bug nosso: `kubectl exec` **sem `-i`**
  não encaminha stdin — o import lia EOF, criava banco vazio e a
  conferência de contagem acusava erro (o drill “pegou” o bug, como
  deve ser). Correção: import via `kubectl exec -i` na função
  `kexec_i` do script.

## Limites

- Backup fica no mesmo aparelho (disco único): protege contra corrupção
  lógica/`DROP` acidental, **não** contra perda do telefone. Cópia para
  fora (workstation via `scp`) é passo manual futuro, se o dado passar a
  importar fora do lab.
- Sem Point-in-Time Recovery (binlog) — restore = último dump.
