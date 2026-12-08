# Resultados dos testes

Em 08/12/2026 foram executados testes host do firmware, testes de combustível e três ensaios em PostgreSQL local, com dados sintéticos. A produção forneceu metadados, estatísticas e amostras agregadas sob limite de tempo. O único caminhão em operação permaneceu fora dos testes de carga.

## Firmware e combustível

| Teste | Resultado desta execução |
|---|---|
| J1939 e transporte BAM | Aprovados catálogo de 76 linhas / 29 PGNs, estados SAE, isolamento de origem, deltas, sequência, timeout e capacidade de BAM. O próprio catálogo classifica 55 mapeamentos comprovados, 15 parciais/brutos e seis pendentes. |
| J1708 ativo, UART e guarda RX | Aprovados agendamento de 17 PIDs, espaçamento, eco/colisão, wrap, FIFO, recepção parcial e guarda. Para a guarda RX, a primeira execução encontrou restrição de LeakSanitizer sob ptrace. O ensaio funcional passou com detecção de vazamentos desabilitada. Memória física do ESP ainda requer bancada. |
| Diário Lite de 1 MiB | 15 min / 105 registros / 43.456 B, 60 min / 420 / 189.223 B e 300 min / 2.100 / 950.400 B. Nas três janelas, zero perdas ou duplicatas de registros admitidos. Quarenta oscilações deram 681 registros únicos e sete reofertas após corte antes do ACK. Fila drenada. Na saturação, primeira perda de saúde aos 310,9 min, limiar operacional aos 331,1 min. |
| Contabilidade de viagem no Core | A/B do checkpoint, CRC, reboot, intervalo desconhecido, perda de UTC, contabilização offline, reset de hodômetro e exclusão de PID 250 provisório passaram. Estado de combustível do fixture de 672 B. |
| Consumo na cloud emulação isolada | O teste fuel_v2 passou para correção negativa, idempotência e isolamento entre viagens. Em PGlite 0.6.2 a migração candidata manteve 6,2 L via PID 183 em 31 janelas com PID 250 imóvel ou com um degrau. No trecho estável integrou 12,4 L e aplicou correção limitada de +0,151294 L. Passaram replay, reboot, validade e fechamento. |

Revisão de firmware `9fcb0ee32b10ec964bacdc50172bd6468a222c31`. Rodar em host Linux os scripts run_j1939.sh, run_j1939_tp.sh, run_j1708_active.sh, run_j1708_uart.sh, run_j1708_rx_guard.sh e run_accounting.sh dos testes do Core e run_lite.sh do Link. O cJSON usado pelo host está fixado pelo ESP-IDF v5.5.2 em `c859b25da02955fef659d658b8f324b5cde87be3`. Para o SQL de combustível, executar test_continuous_fuel.mjs com TRUCKBOX_TEST_PGLITE apontando para o módulo local e test_fuel_v2.mjs com Node 24. [Testes do Core](https://github.com/rbasniak1989-lab/Truckbox/tree/9fcb0ee32b10ec964bacdc50172bd6468a222c31/firmware/espidf/components/tb_core/tests) · [Testes do Link](https://github.com/rbasniak1989-lab/Truckbox/tree/9fcb0ee32b10ec964bacdc50172bd6468a222c31/firmware/espidf/components/tb_link/tests) · [Teste SQL](https://github.com/rbasniak1989-lab/Truckbox/blob/9fcb0ee32b10ec964bacdc50172bd6468a222c31/firmware/espidf/cloud/test_continuous_fuel.mjs)

## Ingestão e reconexão simultânea

PostgreSQL nativo 16.2, cota de duas CPUs, limite de memória do ambiente de 8 GiB, shared_buffers de 128 MiB e fsync/synchronous_commit ligados. O serviço escutou apenas em socket Unix privado. Cada veículo entregou 36 janelas recentes e 360 antigas, estas em lotes de 30. Quatro conexões de trabalho serviram dados recentes e duas serviram o replay. O banco gerou o payload sintético determinístico. Cada ensaio verificou cobertura de 1 a 396 por veículo, unicidade, número de GPS, saúde, recibos e a posição final após ACK perdido e reagrupamento de um lote.

| Caminhões simulados | Janelas únicas | Transações antes das reofertas | Tempo (s) | p95 commit live / replay (ms) | WAL medido (B) |
|---:|---:|---:|---:|---:|---:|
| 1 | 396 | 48 | 0,0613 | 10,876 / 10,122 | 221.448 |
| 5 | 1.980 | 240 | 0,1040 | 4,237 / 4,896 | 1.138.816 |
| 10 | 3.960 | 480 | 0,1960 | 3,618 / 4,653 | 2.301.680 |
| 25 | 9.900 | 1.200 | 0,4802 | 3,806 / 4,469 | 5.774.032 |
| 50 | 19.800 | 2.400 | 1,1192 | 3,553 / 4,071 | 11.511.512 |
| 100 | 39.600 | 4.800 | 2,0229 | 3,490 / 4,044 | 23.100.592 |

Passaram as asserções dos seis cenários. No ensaio cadenciado, cinco caminhões sintéticos entregaram 240 janelas a 4,0/s em 59,753 s. O p95 do commit foi 2,739 ms e o da consulta ao estado foi 1,182 ms. Latência de commit começa quando o worker recebe trabalho. A duração total da rajada inclui a fila de tarefas do cliente. Leituras iniciadas no teste cadenciado podem ver a revisão anterior enquanto a transação atual está em andamento. [Resultados brutos](evidence/load-results.jsonl)

O modelo de rajadas usa um único boot sintético por veículo e poucos campos, sem TLS, Edge, objeto bruto, RLS, triggers de produção ou latência do celular. O lote de 30 representa a proposta, acima do limite de oito da candidata Lite. A execução acelerou uma hora de atraso por caminhão e mediu um minuto de fluxo controlado. A autonomia física de 30 dias na B1, a capacidade sustentada da cloud sob carga mista e o custo real aguardam validação. Os limites comerciais de admissão estão no [dimensionamento](CAPACITY_PLANNING.md).

## Captura prolongada e recuperação verificadas byte a byte

Em um terceiro ensaio, uma fila SQLite com journal WAL e sincronização FULL persistiu segmentos de 30 janelas de dez segundos. O tráfego ficou local. Cada segmento tinha 96.000 B sintéticos, gerados deterministicamente por veículo e sequência. O produtor fechou e reabriu o banco durante a aquisição. Também se simulou perda do ACK após commit no receptor. A retomada intercalou os veículos em rodízio. Ao final, recuperamos cada segmento do PostgreSQL por cursor, verificamos SHA-256 e comparamos todo o conteúdo com o original regenerado.

| Duração simulada e caminhões | Janelas | Conteúdo | Fila SQLite após reabrir | Reofertas após perda de ACK | Resultado |
|---|---:|---:|---:|---:|---|
| 24 h × 5 | 43.200 | 138.240.000 B | 138.645.504 B | 15 | 1.440 segmentos únicos, conteúdo íntegro |
| 30 dias × 1 | 259.200 | 829.440.000 B | 831.815.680 B | 90 | 8.640 segmentos únicos, conteúdo íntegro |

O tempo simulado de captura foi acelerado. As execuções completas duraram 6,75 s e 41,74 s. Esta prova valida o volume do modelo, a persistência e a recuperação do fixture em host. Falta medir o intervalo entre captura e escrita durável na B1, sua autonomia real, desgaste, queda de energia e a taxa de drenagem disponível pela rede móvel. [Resultados do replay](evidence/outage-results.jsonl) · [Gerador e verificador](lab/outage.py)

## Consulta equivalente e concorrência

Em outro cluster novo, criamos 120 mil registros e um índice por caminhão/seq. Buscamos as mesmas 50 linhas por OFFSET 60.000 e por cursor, confirmando a igualdade do resultado. Cada mediana usa 15 EXPLAIN (ANALYZE, BUFFERS) locais. Em carga concorrente, outra conexão ordenava as 120 mil linhas por hash com work_mem de 1 MiB. As quatro ordenações escreveram 5.576 blocos temporários. A concorrência representa trabalho sintético de disco e CPU. Falta o perfil real de Carga Alerta para atribuir impacto ao produto.

| Leitura | Mediana isolada | Mediana com ordenação concorrente | Acessos a buffers por consulta |
|---|---:|---:|---:|
| OFFSET | 12,709 ms | 17,596 ms | 4.950 |
| Cursor | 0,030 ms | 0,019 ms | 7 |

A diferença de centésimos nas consultas muito curtas é compatível com ruído. O custo de percorrer o prefixo da página aparece nos buffers. Testar a consulta real com os offsets observados, distribuição por caminhão e seletividade de filtros antes de alterar o dashboard. [Resultados brutos](evidence/query-results.jsonl)

## Reprodução dos ensaios de banco

Em Linux x86-64, a partir de docs/audit, usar um virtualenv privado. Cada execução cria seu próprio cluster em /tmp e o encerra ao sair. Os dados dessa execução ficam no diretório informado.

```sh
python3 -m venv /tmp/truckbox-audit-venv
. /tmp/truckbox-audit-venv/bin/activate
python -m pip install 'pgserver==0.1.4' 'psycopg[binary]==3.3.3'
sh lab/run.sh load
sh lab/run.sh queries
sh lab/run.sh outage
```

[Inicialização](lab/run.sh) · [Carga e integridade](lab/load.py) · [Consultas](lab/queries.py)

## Ensaios pendentes e aceitação

- **Réplica PG 17.11.** Restaurar um conjunto anonimizado que preserve cardinalidade, distribuição, largura do JSON, índices e políticas. Repetir com um e cinco produtores, carga comercial de painéis e o perfil de jobs Carga Alerta. Medir 24 h, cache quente/frio, checkpoints, autovacuum, atraso de réplica e orçamento de I/O. Acrescentar 10–100 somente após passar os limites de cada estágio.
- **Falhas e energia.** Em bancada B1, testar internet e LAN indisponíveis separadamente, disco cheio, reboot entre append/ACK/checkpoint, relógio sem UTC e troca de mídia. Conferir sequência, bytes admitidos, correções e itens rejeitados por classe. Reproduzir 30 dias de dados e 24 h de reconexão simultânea. Validar também endurance e temperatura em tempo real.
- **Operações e segurança.** Abrir/encerrar viagem e registrar abastecimento/despesa em modo avião. Alternar celular e multimídia, inverter a ordem de entrega, revogar credencial de teste e restaurar backup. Conferir exatamente um efeito por UUID, totais por revisão, isolamento de dois veículos fictícios e capacidade de voltar ao leitor antigo.
