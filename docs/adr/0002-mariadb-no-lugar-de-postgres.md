# ADR 0002 — MariaDB em vez de Postgres para o ledger

**Status:** aceito · **Data:** 2026-12

## Contexto e problema

A Payment API foi desenhada sobre Postgres. Ao subir o pod no A50, o
servidor morria na inicialização:

```text
could not create shared memory segment: ...
```

Causa raiz: o kernel do aparelho tem `# CONFIG_SYSVIPC is not set` — o
Postgres precisa de SysV IPC (segmento de memória compartilhada principal)
e não existe configuração que contorne isso em runtime.

## Decisão

Trocar o banco para **MariaDB 11** (InnoDB usa `mmap` anônimo, sem SysV):
StatefulSet 1 réplica no `apps`, PVC local-path 512Mi, `--performance-schema=OFF`
e buffer pool de 64M. Probes de readiness/liveness com timeouts folgados
(init frio no A50 é lento; o timeout default de 1s do probe matava o
container no meio do init, gerando “Access denied” eternos).

O schema (DDL da tabela única `ledger_entries`), DML de exemplo e os
manifestos MariaDB/Redis vivem no repo próprio `ddl-dml-payment-api-lab`;
a aplicação não tem mais Flyway — o schema é aplicado externamente antes
do deploy (e os testes sobem MariaDB real via Testcontainers aplicando o
mesmo DDL).

## Consequências

- Banco transacional real, com o mesmo contrato (BIGINT AUTO_INCREMENT,
  CHECKs de direção/valor, UNIQUE de idempotência) — o ledger em si não
  mudou.
- Custo: dialeto/performance medidos só no MariaDB; qualquer troca futura
  de banco exige revisar o ADR.
- Backup/restore virou drill operacional documentado
  (`docs/drill-mariadb.md`).
