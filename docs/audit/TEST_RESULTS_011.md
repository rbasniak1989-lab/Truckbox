# Resultados dos testes

<a id="ensaios-010"></a>

## Resultados para a frota de três

Em 08/12/2026, os testes de escrita, carga, perda de ACK, corrupção e restauração ocorreram em diretórios e bancos locais isolados. Os resultados desta revisão foram gerados exclusivamente a partir de dados artificiais. [Arquivamento e redução de gravações](WEEKLY_ARCHIVE.md)

| Pergunta | O que foi executado e observado |
|---|---|
| Consigo recuperar o que foi arquivado? | 25.200 fatos distintos atravessaram três codificações, 35 datas, duas frotas e cinco semanas UTC. Igualdade de conteúdo, cópia de referência, hashes e contagens em todas. Alteração de bytes e conflitos na mesma revisão foram recusados. Uma lacuna fechou com delta. Uma correção duplicada teve efeito único. Três passagens geográficas, em dois sentidos, preservaram combustível, distância, cobertura, pedal, torque, temperatura e viscosa. [Resultados](evidence/weekly-archive.jsonl) |
| A leitura usa o mesmo resultado no arquivo e no quente? | Uma viagem entre domingo e segunda combinou 240 IDs quentes/frios, reoferta e revisão tardia. Recuperou o consumo e a correção de torque da fonte sintética. Um campo desconhecido e uma mudança de tipo acionaram a codificação sem perda. Uma partição densa de 8.640 registros ilustra o ganho de leitura por grupos em Parquet. [Evolução e combinação](evidence/weekly-compat.json) · [Partição densa](evidence/weekly-dense.jsonl) |
| Quanto se escreveu a menos? | Fato único + projeção por mudança produziu 11.985.296 B de WAL frente a 42.909.616 B. O índice caiu de 9.920.512 para 1.654.784 B no conjunto ensaiado. A consulta pelo mesmo dia retornou 240 linhas para 7/14/30 dias, com respectivamente 31/30/30 blocos em cache e zero blocos lidos do dispositivo nessa consulta. Esses três tempos isolados não demonstram ganho de p95 ao encurtar retenção. [PG](evidence/weekly-pg.jsonl) |
| Um caminhão parado pode ocultar consumo? | Com 30 min de GPS fixo e 10 min de motor ligado, o ensaio preservou as 180 janelas, o consumo acumulado, a falha de validade e as transições. A projeção precisa de 46 publicações nesse padrão. [Estacionado e ledger](evidence/weekly-proof.json) |
| Ledger permite recuperar ACK e isolar frota? | 25.002 recibos iniciais, 198 lacunas e prova final para as 25.200 chaves. RLS em tabela de blocos aplicada a um leitor sem propriedade. Quatro mudanças de escopo não forneceram o recibo em um teste durável separado. A reafirmação do dia 89 continuou válida no dia 91. Uma operação financeira gerou só um lançamento. [PG](evidence/weekly-pg.jsonl) · [Reabertura de provas](evidence/weekly-proof.json) |
| O conteúdo de 24 e 72 h offline sobrevive? | Três produtores, 3.200 B/janela em segmentos de 5 min. Após fechar/reabrir SQLite, reofertar a PG e verificar todos os hashes, foram recuperadas 25.920/77.760 janelas, 82.944.000/248.832.000 B. Houve 9/27 reofertas por ACK perdido e nenhuma lacuna residual. Tempos de execução local 3,96/8,84 s. [Bytes e tamanho da fila](evidence/weekly-offline.jsonl) |

**Carga mista e admissão.** A instância isolada usou PostgreSQL 16.2, commit síncrono, fsync e full-page writes ativos, limite de dois núcleos e 8 GiB para todo o cgroup. O teste de agenda acelerada usa três produtores lógicos, três escritores (live, histórico e carga de folga), um leitor e o controle. O corpo na tabela de escala é uma assinatura sintética de 16 B. Em cada uma de duas execuções, 207.360 janelas foram confirmadas e reofertadas, com 432 chaves de negócio únicas. Para backlog de 24 h o relógio virtual drenou 25.920 janelas em 8 h. Para 72 h drenou 77.760 em 24 h. Havia 25.920 janelas live em cada teste. O p95/p99 do commit live foi 3,20/5,19 ms e 2,57/7,31 ms, respectivamente. O ensaio de 3.200 B por janela e o ensaio de saturação abaixo exercitam o volume de bytes em separado. [Agenda e percentis por fluxo](evidence/weekly-pg.jsonl)

| Patamar | Janela cronometrada | Contagem / taxa | p95 / p99 live (ms) | p95 / p99 leitura de estado (ms) |
|---:|---:|---:|---:|---:|
| 3 | 30,015 s | 72 / 2,4 por s | 9,92 / 9,92 | 8,67 / 10,01 |
| 5 | 30,013 s | 120 / 4,0 por s | 11,96 / 11,96 | 5,40 / 6,35 |
| 10 | 30,003 s | 240 / 8,0 por s | 3,85 / 3,85 | 8,60 / 9,46 |

Nesses intervalos os percentis de live refletem apenas três commits por patamar. O cgroup consumiu 0,017 / 0,030 / 0,033 núcleo médio e a aplicação usou até cinco conexões. O burst acelerado de backlog de 72 h atingiu 1,718 de dois núcleos, acima da meta de 60% para o regime sustentável. Usar medidas de 24 h por veículo no SKU, com latência WAN, segurança, workload real de negócio, custo e perda de um nó para validar a margem. [Critérios de homologação](IMPLEMENTATION_PLAN_011.md#etapas-010)

**Saturação com corpo integral.** A cada degrau, o cliente criou 9.072 janelas de 3.200 B, em 378 transações de 24 janelas, mais 912 reofertas e um leitor de estado concorrente. O PG verificou o tamanho e SHA-256 de todos os 29.030.400 B por degrau. O indicador de CPU inclui cliente, servidor e outras atividades do cgroup. O máximo observado em rajada foi 8.949 janelas/s. Passar de quatro para oito escritores rendeu 6% de vazão e quase dobrou o p95 de commit. Limitar o paralelismo de replay e preservar o caminho live merecem prioridade sobre aumentar conexões. [Resultados e contadores de I/O por dispositivo](evidence/weekly-saturation.jsonl)

| Escritores | Janelas/s | CPU, núcleos de 2 | Commit p95 / p99, ms | Leitura de estado p95 / p99, ms | WAL, MB | Escritas de bloco do cgroup, operações |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 4.229 | 0,922 | 8,11 / 51,93 | 1,70 / 2,96 | 34,52 | 1.172 |
| 2 | 6.692 | 1,469 | 10,43 / 50,87 | 2,38 / 3,63 | 34,56 | 1.067 |
| 4 | 8.441 | 1,910 | 18,64 / 57,12 | 3,99 / 4,77 | 34,60 | 1.017 |
| 8 | 8.949 | 1,985 | 36,51 / 67,57 | 5,50 / 10,77 | 34,56 | 868 |

Por degrau, o cgroup registrou 71,58 a 72,77 MB de escritas no dispositivo visível e 1,21 a 1,54 GB de memória total incluindo cache. O SKU de 2 GB, suas IOPS contratadas, a cópia independente em outra conta, o ensaio de 24 h de relógio e a bancada Rev. B1 estão pendentes. O histórico de cinco caminhões continua abaixo para comparação.

### Reproduzir em ambiente isolado

Usar Python 3.12, PostgreSQL empacotado 16.2 (`pgserver==0.1.4`, `psycopg[binary]==3.3.3`), `pyarrow==20.0.0`, `zstandard==0.25.0` e `xlsxwriter` para a planilha. Executar os comandos a partir da raiz da branch em Linux com cgroup v2. O runner cria exclusivamente um cluster novo em socket Unix privado, sem DSN externo. Os testes de 3.200 B usam espaço local temporário. As entradas dos ensaios são geradas pelos próprios scripts.

```sh
python docs/audit/lab/week010/archive.py
python docs/audit/lab/week010/archive.py --dense-day
python docs/audit/lab/week010/archive.py --compat
python docs/audit/lab/week010/replay.py
sh docs/audit/lab/run.sh weekly_pg
sh docs/audit/lab/run.sh weekly_offline
sh docs/audit/lab/run.sh weekly_saturation
python docs/audit/lab/week010/budget_three.py
python docs/audit/lab/week010/workbook.py
```

A variável `TB_AUDIT_PACED_SECONDS` aceita um múltiplo de dez entre 10 e 86.400 s por patamar na suíte PG, permitindo estender o teste local. A homologação de ponta a ponta exige o ambiente do plano de implantação. [Código e hipóteses](lab/week010/) · [Runner](lab/run.sh)
