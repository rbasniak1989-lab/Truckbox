# Supabase e PostgreSQL

**Dois custos foram medidos diretamente.** A listagem de telemetria por caminhão/seq acumulou 85,25 milhões de ms de execução. A RPC de campo da multimídia acumulou 5.871.832 blocos temporários escritos, equivalentes a 44,80 GiB a 8 KiB por bloco. Ambos pertencem ao TruckBox. Carga Alerta também consome recursos do projeto. A atribuição do pico físico de disco e dos cancelamentos a cada carga permanece em aberto. [Top 20](evidence/statements.csv) · [Concorrência por hora](evidence/hourly-load.csv)

## Quota efetiva e risco de continuidade

A API de gestão informou **Free** para a organização e ACTIVE_HEALTHY para o projeto no instante consultado. O catálogo público desse plano informa 500 MB de banco por projeto. A medição via pg_database_size registrou 907,4 MB decimais. A documentação do provedor descreve restrições de escrita possíveis conforme uso e plano. Na sessão de leitura das 14:40:48 UTC, default_transaction_read_only estava off e pg_is_in_recovery era falso. Também houve aumento de inserts/updates nas amostras anteriores. Falta o histórico de contabilização, tolerância e eventual aplicação da quota à conta. Essa divergência exige atenção P0 e ainda não identifica a causa dos timeouts. [Planos e franquias](https://supabase.com/pricing) · [Tamanho de banco e disco](https://supabase.com/docs/guides/platform/database-size)

## Inventário físico e retenção

O primeiro snapshot registrou 907.400.883 B no banco. As tabelas de aplicação, catálogos e schemas gerenciados foram inventariados com 203 relações e 454 índices principais. O mapa auxiliar relaciona 154 relações TOAST à tabela que as contém. O catálogo é uma coleta em instantes próximos, sem snapshot atômico do tamanho físico. A aquisição inclui relações de pg_catalog e exclui objetos temporários de sessões. Em table-sizes, data_b inclui TOAST e estruturas auxiliares, idx_b mede índices da tabela e total_b é o total da relação. Os arquivos de índices e de TOAST detalham valores já contabilizados. [Tabelas em bytes](evidence/table-sizes.csv) · [Índices individuais](evidence/index-sizes.csv) · [TOAST](evidence/toast-sizes.csv)

| Relação | Dados com TOAST (MiB) | Índices (MiB) | Total (MiB) |
|---|---:|---:|---:|
| public.telemetry_samples | 492,93 | 131,25 | 624,18 |
| public.health_minute_samples | 38,39 | 4,85 | 43,24 |
| truckbox_ai.j1708_windows_v1 | 33,34 | 6,66 | 40,00 |
| public.gps_samples | 11,78 | 13,58 | 25,36 |
| public.ca_runs | 5,54 | 1,22 | 6,76 |

Telemetria sozinha ocupa cerca de 72% do banco. O caminho de ingestão grava colunas extraídas e o envelope raw. A saúde também pode incluir o registro de firmware no contexto. Os campos replicados no último estado, no histórico e nas janelas têm usos diferentes. Para estimar a parcela eliminável, medir em réplica bytes por tipo de registro, ganho de compactação, frequência de acesso e custo de reconstrução. O banco tem tabelas ordinárias, sem particionamento declarativo nas quatro séries principais. As extensões listadas incluem pg_stat_statements e pg_cron. Não apareceu extensão de séries temporais no projeto.

Há 13 jobs, dos quais cinco ativos no catálogo examinado. Um ativo contém referência textual a retenção/arquivo/expiração. O corpo do job, seu último sucesso e a política de expiração dos buckets precisam ser validados antes de assumir um prazo para os dados. Para crescimento líquido diário, capturar os mesmos tamanhos às 00:00 UTC por 14 dias, com separado por tabela, TOAST, índice e bucket. A diferença observada do banco foi +32.768 B em 472,601 s. Os três dias de amostras abaixo medem atividade por hora de captura, sujeita a replay tardio. [Horários sem comandos privados](evidence/schedules.csv) · [Coleta reproduzível](lab/snapshot.sql)

## Caminhões, dispositivos e crescimento

Na consulta de cadastro havia **um caminhão vinculado** a cinco dispositivos ativos. Na consulta indexada de 7/12, um dispositivo contribuiu com 1.490 amostras e os outros quatro com zero. Isso mede carga recebida com aquele dia de captura. A inspeção de dois IDs de dispositivo históricos no catálogo não significa dois caminhões.

| Data UTC da captura | Telemetria | GPS |
|---|---:|---:|
| 05/12/2026 | 5.888 | 4.189 |
| 06/12/2026 | 2.281 | 1.765 |
| 07/12/2026 | 1.490 | 2.566 |

Para o caminhão cadastrado, foram contadas **58.246 posições GPS** e **25.702 janelas J1708**. Os contadores estatísticos estimam 249.597 linhas vivas de telemetria e 26.083 de saúde na tabela inteira. O planejador viu um único truck_id nas estatísticas dessas tabelas. As contagens exatas maiores atingiram o limite de leitura imposto à sessão. Dias 1–4 também tiveram erro do conector ou atingiram o limite. Repetir a contagem completa em réplica e vincular a taxa de gravação à hora de ingestão. [Atividade diária](evidence/daily-samples.csv) · [Atividade acumulada por tabela](evidence/table-activity.csv)

## Taxas e saturação

Dois snapshots do PostgreSQL 17.11 em 08/12, de 14:01:44,883 a 14:09:37,484 UTC, deram as taxas abaixo. A auditoria também gera leituras e o intervalo inclui duas consultas de diagnóstico canceladas. São medidas do banco compartilhado naquele intervalo. Contadores de tuplas, blocos e transações têm unidades diferentes. [Snapshots](evidence/snapshots.csv) · [I/O por backend](evidence/postgres-io.csv)

| Medida | Delta | Taxa por segundo |
|---|---:|---:|
| Transações confirmadas / revertidas | 839 / 2 | 1,775 / 0,004 |
| INSERT / UPDATE / DELETE de tuplas | 43 / 113 / 26 | 0,091 / 0,239 / 0,055 |
| Tuplas buscadas por índice / retornadas nos acessos | 117.797 / 386.192 | 249,3 / 817,2 |
| Blocos lidos / hits de buffers | 669 / 191.776 | 1,42 / 405,79 |
| WAL do cluster | 313.676 B | 664 B/s |
| Bytes temporários do banco | 73.079.564 B | 154.633 B/s |

Uma segunda amostragem de pg_stat_statements entre 14:29:38 e 14:33:30 UTC mediu 143 chamadas classificadas sintaticamente como SELECT (0,615/s), 20 INSERT (0,086/s), 50 UPDATE (0,215/s), zero DELETE e 193 outras (0,830/s). O reset e o contador de evicções ficaram estáveis. A classificação reconhece o verbo inicial e o padrão PostgREST. SELECT também pode chamar uma função que grava dados. Essas taxas descrevem chamadas registradas pelo PostgreSQL. [Contadores de chamadas](evidence/statement-rates.csv)

Nas duas fotografias foram observados 15 backends de cliente, limite configurado de 60 e zero sessões esperando Lock. Há 30 mensagens contendo “lock timeout” nos logs de PostgreSQL da janela de 24 h. O dado instantâneo admite bloqueios curtos entre coletas. O reset de WAL foi em 07/11. O pg_stat_statements informa reset em 20/08. O banco retornou stats_reset nulo em pg_stat_database. Não dividir os totais entre essas origens como se fossem do mesmo período.

Uma sonda isolada de SELECT 1, com EXPLAIN ANALYZE e sem ler tabela da aplicação, registrou 0,065 ms de planejamento e 0,109 ms de execução no PostgreSQL. A sonda descreve um instante fora de um incidente identificado. Para testar o sintoma de consulta simples, instrumentar separadamente conexão, espera no pool, execução SQL e tempo até a resposta da API durante o próximo incidente. [Plano da sonda](evidence/simple-select.json)

O track_io_timing estava desligado e track_functions em none. pg_stat_io expôs contadores do PostgreSQL. Cache do sistema, writeback, checkpoints e armazenamento do provedor impedem converter esses contadores em IOPS faturados. Faltam CPU, RAM, latências e profundidade da fila do disco, saldo de burst e série de conexões máximas. Cruzar gráficos por minuto no fuso UTC com as janelas de incidentes, usando no mínimo um dia de operação e outro de baixa atividade. Um contador de 295 GB de temporários acumulados não é espaço simultaneamente ocupado. [Métricas do provedor](https://supabase.com/docs/guides/observability/inspect)

## Consultas, índices e manutenção

| Consulta ou operador | Observação | Consequência para o diagnóstico |
|---|---|---|
| Listagem de telemetry_samples por truck_id e seq decrescente, LIMIT/OFFSET | 158.743 chamadas, média 537,02 ms, 8.261.183 blocos lidos e 1,436 bilhão de hits acumulados. | O índice (truck_id, seq DESC) já existe e registrava 2 scans. Um EXPLAIN sem execução com LIMIT 100/OFFSET 0 escolheu esse índice. Identificar offset, projeção e plano histórico/reutilizado. Em réplica testar paginação por cursor e projeção estreita para valores reais de página. |
| truckbox_multimedia_trip_field_v1 | 38.341 chamadas, média 1.350,39 ms, 51,78 milhões de ms totais e 44,80 GiB de blocos temporários escritos. A função referencia outra RPC de campo. | Medir ações internas, tamanho de resultado e sort/hash com EXPLAIN (ANALYZE, BUFFERS) só na réplica. Projetar resposta de estado atual com atualização incremental. |
| truckbox_rolling_fuel_metrics | 160.119 chamadas, média 48,14 ms. A definição referencia o histórico de telemetria. | Separar tempo de espera da aplicação de CPU/IO do banco. Medir chamadas por sessão do painel e substituir releituras por agregação se preservar o resultado. |
| Escrita de telemetry_samples via PostgREST | 105.694 chamadas, média 66,13 ms para uma assinatura de INSERT. Há cinco triggers de usuário associados à tabela. | Um é por instrução e quatro por linha. Dois têm condição no catálogo. Perfil por evento/trigger requer instrumentação na réplica. |

As estatísticas de telemetry_samples indicam 8.538 scans sequenciais e 541.398.020 tuplas visitadas por esses scans. Isso não identifica a consulta responsável nem demonstra que toda varredura é dispensável. O catálogo contém dez índices nessa tabela. A comparação estrutural das chaves, método, ordem, classe, predicado, expressões e unicidade encontrou zero pares equivalentes nos schemas de aplicação examinados. Há índices com poucos scans, inclusive o de viagem/odômetro. Validar dependências de unicidade, idade do índice e consultas raras antes de considerar remoção. Colunas de json e filtros temporais devem ser testados com distribuição real.

A tabela de telemetria apresentou 17.384 dead tuples e 249.597 vivas, cerca de 6,5% das vivas mais mortas. Último autovacuum observado em 25/11 e autoanalyze em 05/12. O catálogo registrou três autovacuums na tabela. Não há dados de duração/atraso suficientes para atribuir o incidente ao autovacuum. Comparar limiar absoluto + fator de escala × tamanho, progresso, transações antigas e páginas all-visible em réplica. [Manutenção por tabela](evidence/autovacuum.csv)

## Execução repetida e Carga Alerta

Foram inventariados 31 triggers explícitos e 146 assinaturas de função nos cinco schemas de aplicação. Só no schema public há 104 funções, 29 com execução no contexto do definidor. A auditoria dos privilégios precisa considerar grants da API, schema exposto e regras de identidade. Contagem de funções privilegiadas não demonstra acesso indevido. Os checks de saúde, desempenho e segurança do serviço retornaram “complete” sem ocorrências de nível warning na consulta realizada. [Triggers](evidence/triggers.csv) · [Funções agrupadas por nome](evidence/functions.csv)

telemetry_latest acumulou 49.438 updates, operation_state 47.889 e devices 13.501. ca_runs acumulou 8.366 inserts e 8.364 updates. ca_ingest_receipts acumulou 10.951 inserts e 10.949 updates na coleta posterior. A conta de gravações por dispositivo não é recuperável com exatidão de pg_stat_user_tables. Para o piloto, contar por produtor na admissão, medir efeitos por lote no worker e correlacionar com pg_stat_statements por família de consulta. Não gravar uma linha de métrica por sinal.

Na janela de 07/12 13:55 a 08/12 13:55 UTC, o filtro literal de cancelamento por statement_timeout encontrou **248 mensagens** nos logs do PostgreSQL. PostgREST registrou 90 mensagens equivalentes e 78 menções a pool de conexões. As camadas podem registrar a mesma falha. Às 22 h UTC de 07/12 ocorreram 37 cancelamentos, 29 menções a invocação de Carga Alerta e 13 de ingestão na série horária. Às 02 h UTC foram 27, 10 e 4. O número de menções usa o nome da função na mensagem e depende da cobertura do log. Para testar causalidade, reproduzir em réplica as mesmas frequências com e sem o monitor, mantendo ingestão, consultas, dados e cache controlados, e comparar p95 e spill. [Série horária](evidence/hourly-load.csv) · [Mensagens por camada](evidence/locks-timeouts.csv)

## Critério para investir em infraestrutura

Primeiro medir com o perfil comercial previsto para cinco caminhões, incluindo leitura de painel, HERE e a carga concorrente de Carga Alerta. A réplica deve usar cardinalidade e índices da produção e preservar as distribuições sem identificadores privados. Validar resultados de viagem antes/depois, WAL por janela, IOPS/latência física, CPU sustentada e restauração de backup. Considerar mais compute ou disco somente se a configuração ajustada descumprir as metas com margem e a limitação física for observada. [Dimensionamento](CAPACITY_PLANNING.md) · [Custos](COST_ANALYSIS.md)

## Janela da revisão 005 e rastreio dos leitores

De 07/12 21:29 a 08/12 10:28 UTC, intervalo de 779 minutos com o limite final exclusivo, a busca nos logs encontrou **157 mensagens de cancelamento por statement timeout em 126 minutos**, **16 de lock timeout em 14** e **50 de checkout PostgREST em 24**. A contagem independente sobre o intervalo completo reproduziu os três totais. Somente três minutos tiveram simultaneamente cancelamento PG e timeout de checkout. Em 24 dos 126 minutos com cancelamento também houve menção a Carga Alerta, em 60 à multimídia e em sete à ingestão. O CSV guarda os 363 minutos com ocorrência em ao menos um filtro. Ausência de linha significa ausência de correspondência nos logs disponíveis. Uma tentativa pode gerar mensagens em várias camadas. Essas sobreposições localizam a investigação e não identificam o causador. [Minutos UTC](evidence/review-005-log-minutes.csv)

| Assinatura e rota | Evidência diretamente confrontada | O que falta para atribuir custo |
|---|---|---|
| RPC de campo, queryid `-8462843806302709952` | O `index.ts:7` da Edge publicada `multimedia-trip-homolog-v1` v6 passa explicitamente `truckbox_multimedia_trip_field_v1` ao adaptador, que invoca a RPC em `field-test.ts:121`. No APK candidato o cliente seleciona esse canal sob condição. Há 224 registros de gateway para a rota REST dessa RPC na janela. | A agregação por trace não vinculou essas chamadas a um pai Edge identificado. O código comprova um consumidor possível em serviço e o gateway comprova tráfego da RPC. Faltam o APK instalado, a ação da tela e a fração efetiva de chamadas por consumidor. [Cliente Android](https://github.com/rbasniak1989-lab/Truckbox/blob/3649d3cbac829ffcd153126163e34cc136e4ecf4/multimediaNext/src/main/java/br/com/truckbox/multimedia/next/data/CloudHttpClient.kt#L32) |
| Lista larga de 24 colunas por seq, queryid `-6908031694691613685` | A v21 de `truckbox-dashboard-data` em `index.ts:325` pede as mesmas 24 colunas por **ts**, limite 180. `truckbox-dashboard` v6 L35 e `truckbox-live` v10 L55 pedem listas menores por **seq**, limites 120 e 180. O painel Git chama a primeira rota a cada 5 s. Entre 168 registros de gateway da tabela na janela, a busca por lista integral, filtro de caminhão e ordem seq não produziu correspondência exata. | O emissor e a distribuição de OFFSET da assinatura histórica seguem em aberto. PostgREST pode gerar OFFSET 0. Não há base para atribuir suas 158.743 chamadas ao painel atual ou presumir paginação profunda. Em réplica reproduzir também a página inicial. [Entrada do painel](https://github.com/rbasniak1989-lab/Truckbox/blob/06a9309d104367a49c88167d8f2b70bd7c1ffd1e/index.html#L106) |

**Trace mínimo redigido.** Na réplica instrumentada propagar um identificador aleatório por requisição entre tela, Edge e backend. Reter minuto UTC, versão/ação/visibilidade do cliente, rota, hash da lista de colunas, ordem, tamanho e faixa de offset ou cursor, revisão, status, espera por pool, execução SQL, blocos/temporários e bytes. Agrupar por queryid com PG 17 e o mesmo contrato. Usar o queryid como assinatura normalizada, sem tratá-lo como ID da requisição. Para fechar a origem de produção, a operação pode exportar agregados equivalentes de versões antigas e o deployment Vercel. Omitir valores dos filtros, cabeçalhos, identificadores de dispositivo e dados de localização.

**Exportações que decidem quota e I/O.** Do proprietário da conta, solicitar Organization → Billing/Usage para o projeto e as datas, bytes computados para a franquia, plano, restrições, créditos e avisos com horário. Do painel de observabilidade, exportar a série a um minuto (ou granularidade nativa declarada) de CPU, RAM/swap, conexões e fila do pool, IOPS/throughput de leitura e escrita, latências, fila e saldo/limite de burst se expostos, checkpoints/WAL, datas e política do backup. Usar UTC e incluir uma hora saudável comparável. Os contadores acessíveis via SQL e logs medem blocos, temporários, WAL, conexões e cancelamentos. A leitura de `track_io_timing` estava desligada e a coleta não produziu saturação física, fatura, aviso de quota nem prova de backup restaurável. [Orçamento revisado](COST_ANALYSIS.md#orcamento-ampliado-para-cinco)
