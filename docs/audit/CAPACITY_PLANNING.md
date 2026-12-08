# Dimensionamento de 1 a 100 caminhões

**Um caminhão opera hoje. Cinco são a primeira meta.** Para cinco, a alternativa B tem carga de projeto de 0,5 janela/s ao vivo e 2 janelas/s durante a reconexão simultânea. A homologação precisa sustentar **4 janelas/s por 24 h**, além dos leitores e das integrações, para deixar 100% de folga sobre o pico combinado. O teste local já exercitou 4/s durante um minuto. A capacidade máxima sustentável do ambiente gerenciado ainda precisa ser medida. [Ensaio executado](TEST_RESULTS.md)

## Premissas reproduzíveis

24 h/dia, mês de 30 dias e unidades decimais para tráfego e capacidade comercial. Cada caminhão produz uma janela operacional a cada 10 s, duas posições a cada 10 s e uma saúde por minuto. Envelope quente de 1.200 B por janela e 2.000 B equivalentes de detalhe bruto comprimido na mesma janela. O bruto sobe em blocos de cinco minutos, com cerca de 60 kB de conteúdo. Sinais no barramento podem exigir cadência muito superior. Estes tamanhos são hipóteses de engenharia. O diário físico do Link e a tabela atual têm formatos diferentes.

Por janela, modelamos uma escrita de entrada/recibo, uma janela, duas posições, 1/6 de saúde, uma atualização de último estado e uma de conclusão. Somamos um manifesto por cinco minutos e um upsert por minuto, hora e dia. Para transações, orçamos duas por janela e mais uma por manifesto/agregação. Chegada de eventos, correção de viagem e financeiro têm volume baixo presumido e entram na reserva de pico. O ensaio SQL simplificou recibo e projeção, por isso sua contagem de transações difere do orçamento. A coluna pacote mede lotes lógicos na aplicação. Fragmentos IP, ACK de TCP e chamadas de leitura são unidades à parte. [Modelo executável](lab/model.py) · [CSV completo](evidence/capacity-model.csv)

| Caminhões | Pacotes live/s + blocos brutos/s | Transações SQL/s | Gravações de linha/s | Entrada MB/dia | Entrada GB/mês | Uplink médio kbit/s |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 0,10 + 0,003 | 0,22 | 0,64 | 27,65 | 0,83 | 2,56 |
| **5** | **0,50 + 0,017** | **1,10** | **3,18** | **138,24** | **4,15** | **12,80** |
| 10 | 1,00 + 0,033 | 2,20 | 6,37 | 276,48 | 8,29 | 25,60 |
| 25 | 2,50 + 0,083 | 5,51 | 15,92 | 691,20 | 20,74 | 64,00 |
| 50 | 5,00 + 0,167 | 11,01 | 31,85 | 1.382,40 | 41,47 | 128,00 |
| 100 | 10,00 + 0,333 | 22,03 | 63,70 | 2.764,80 | 82,94 | 256,00 |

## Retenção, processamento, WAL e disco

Quente por 30 dias a 1.200 B/janela já incluindo estimativa de índices, com 50% de reserva e 1 GB de base compartilhada. Objetos por 180 dias a 2.000 B/janela, com 10% de reserva. Backups e projeções históricas de 24 meses precisam ter volume e recuperação medidos à parte. Orçamento de CPU ativa de 5 ms por janela e 1,5 ms por leitura a cada 5 s por caminhão. A leitura modelada busca o estado atual de um veículo. O modelo pressupõe caminho curto. A RPC histórica de 1,35 s observada em produção altera completamente o orçamento quando executada repetidamente.

Para I/O, assumimos 3.600 B de WAL e 2.400 B de escrita de dados/índices por janela, mais 10% de misses num acesso de 8 KiB por consulta de estado. Os valores em kB/s são estimativas de demanda. A taxa de commits dá a ordem de grandeza dos pedidos de flush antes de group commit. IOPS físicos, latência de fsync e escrita de checkpoint dependem do disco, cache, concorrência e spill. Um cenário onde cada commit exija um flush e cada miss exija uma leitura adicionaria cerca de 0,24 operação/s por caminhão, além do writeback dos dados. Confirmar IOPS e burst no provedor.

| Caminhões | Quente provisionado GB | Objetos GB | CPU ativa ms/s | WAL kB/s | Escrita kB/s inclusiva de WAL | Leitura por miss kB/s | Pico / teste de 24 h, janelas/s |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 1,47 | 3,42 | 0,8 | 0,36 | 0,60 | 0,16 | 0,4 / 0,8 |
| **5** | **3,33** | **17,11** | **4,0** | **1,80** | **3,00** | **0,82** | **2 / 4** |
| 10 | 5,67 | 34,21 | 8,0 | 3,60 | 6,00 | 1,64 | 4 / 8 |
| 25 | 12,66 | 85,54 | 20,0 | 9,00 | 15,00 | 4,10 | 10 / 20 |
| 50 | 24,33 | 171,07 | 40,0 | 18,00 | 30,00 | 8,19 | 20 / 40 |
| 100 | 47,66 | 342,14 | 80,0 | 36,00 | 60,00 | 16,38 | 40 / 80 |

O total acima não dimensiona RAM por si. Na réplica, medir working set das páginas quentes, memória simultânea de sorts/hash por plano, cache do SO e limite do pool. Registrar p95/p99 da consulta de estado com a maior cardinalidade da etapa. Os [custos por cenário](COST_ANALYSIS.md) incluem preço por caminhão.

## Operação sem internet e tamanho da mídia

Para o perfil de 3.200 B por dez segundos, 30 dias exigem 829,44 MB úteis por veículo. Com fator 2 para metadados, picos e recuperação, são **1,66 GB**. Se a instrumentação detalhada produzir mais 10 kB/s por duas horas diárias, acrescenta 72 MB/dia. A provisão com o mesmo fator passa a **5,98 GB**. Propor **8 GB úteis de mídia durável por caminhão** para essa hipótese e medir com sensores ativos por 24 h. No ensaio com SQLite, 30 dias de carga-base em um caminhão ocuparam 831.815.680 B depois de fechar e reabrir a fila. O conteúdo foi recuperado byte a byte. [Resultado](evidence/outage-results.jsonl)

A captura contínua de barramento integral pode ultrapassar esse envelope. Recalcular com bytes/s medidos por classe e retenção. Medir também amplificação da flash, ciclos de escrita, espaço para reconstrução e capacidade de leitura após corte. Uma cota no Link de 1 MiB não atende ao objetivo de 30 dias.

A autonomia só protege o trecho que consegue gravar na mídia. Validar persistência no Core se a LAN cai, filas separadas do GPS e do financeiro e compromisso do ACK após persistência. Alerta de horas até lotação usa espaço livre dividido pela taxa de crescimento enquanto offline. A captura de alta resolução tem política explícita de reserva. Registrar qualquer lacuna e preservar contadores, eventos, viagens e financeiro. [Desenho offline](ARCHITECTURE_PROPOSALS.md)

## Capacidade de drenagem e admissão

Se cada veículo gera r = 0,1 janela/s e o servidor admite três vezes essa taxa para histórico além do fluxo atual, H horas offline drenam em H/3 horas, com link estável e volume por janela comparável. Cinco veículos após 24 h trazem 43.200 janelas atrasadas. Com 1,5 janela histórica/s elas drenam em 8 h, enquanto o live segue a 0,5/s. Trinta dias exigiriam cerca de dez dias de drenagem na mesma política. Objetos e bits reais também devem caber no orçamento. O limite do backfill pode cair a zero durante pressão do banco sem bloquear a captura.

Definir Q como **janelas/s efetivamente mantidas por 24 h** com p95, orçamento de recursos, leituras, Carga Alerta e integridade dentro das metas. Com 2× de margem e pico de 4r, o teto por ingestão é piso(Q / 0,8). O teto comercial é o menor entre ingestão, leitura, espaço, banda de recuperação, quota HERE e custo. Assim Q de 4 aprovaria no máximo cinco por ingestão e Q de 80 aprovaria 100, sujeitos às outras dimensões. O benchmark de rajada local não determina Q. Aumentar o patamar somente após uma passagem que inclua backup/restauração e reconexão concorrente. [SLO e critérios](IMPLEMENTATION_PLAN.md)

## Reservas acrescentadas pela revisão 005

Em cinco caminhões a uma janela por 10 s, 90 dias de chaves de transporte correspondem a **3.888.000 recibos** antes de tentativas tardias, comandos e manifestos. A 128–256 B/recibo **incluindo índice**, são 0,498–0,995 GB decimais. Se o orçamento quente de 30 dias já contiver integralmente essa representação, provisionar apenas os 60 dias adicionais, 0,332–0,664 GB. Se representar só os fatos, provisionar a faixa integral e medir com `pg_total_relation_size`. Retentativas tardias estendem o prazo. A chave de operação financeira tem horizonte próprio. Segmentar ou compactar tombstones somente após testar dedup no retorno de um veículo e depois da restauração de backup.

O arquivo sazonal hipotético adiciona 6,3072 GB em 730 dias para cinco caminhões, antes de catálogo e cópias. A mídia local tem patamares de 24 h, 72 h e 30 dias, separados por classe e origem. O orçamento de comparação passa a explicitar worker, PITR, recuperação e segundo projeto. O piso de 4 janelas/s permanece condicionado a bytes reais, número de operações, custo, recurso mais pressionado e integridade no ensaio de 24 h. [Borda](FIRMWARE_AUDIT.md#mídia-de-bancada-e-falhas-de-energia) · [Custos adicionais](COST_ANALYSIS.md#orcamento-ampliado-para-cinco) · [Matriz de aceitação](IMPLEMENTATION_PLAN.md#aceitação-para-cinco-e-promoção-pelo-primeiro-caminhão)

<a id="perfil-008"></a>

## Medidas de campo e perfil de custo da revisão 008

O único caminhão fornece uma referência observada. Em 05, 06 e 07/12, os totais diários disponíveis no banco foram respectivamente 5.888/4.189, 2.281/1.765 e 1.490/2.566 registros de telemetria/GPS. No recorte de 24 h dos logs houve 1.633 menções à ingestão e 1.524 a CA. São origens e unidades diferentes. Nenhuma delas mede CPU provisionada, invocações faturadas ou tráfego direto do Android. O dimensionamento de cinco usa o perfil 24 h/dia para preservar margem inclusive quando todos dirigem ou se reconectam juntos. [Contagens de campo](evidence/daily-samples.csv) · [Logs por hora](evidence/hourly-load.csv) · [Preços, frotas e margens](COST_ANALYSIS.md#revisao-008)

| Grandeza para B em cinco | Construção e valor de projeto |
|---|---|
| Captura e transporte | Um envelope operacional por 10 s, dois pontos GPS e saúde por minuto, por caminhão. Empacotar GPS/saúde e preservar ID, horário e validade de cada item. O vivo sai no prazo de 10 s, mesmo com lote incompleto. 43.200 janelas/dia, 4,1472 GB úteis por mês normal e 1.596.475 invocações projetadas de TB, incluindo UI, retries e exportador. Entrada e operação de banco são unidades separadas. |
| Pico e reconexão | Cinco veículos com 24 h offline oferecem 43.200 janelas anteriores. Em lotes de 24 × 1.200 B quentes e blocos brutos separados de cinco minutos, até 1.800 POSTs quentes e 1.440 de bruto/manifesto no perfil. Modelar a passagem entre faturamentos e a reoferta sem criar novamente originais/recibos. No pico mensal são 2.912.575 chamadas de TB e 600 mil de CA estimadas. A carga de homologação continua em 4 janelas/s × 24 h com fila de 1,5 histórica/s além de 0,5 live/s e drenagem em até 8 h. |
| Recibos e histórico | O número de 3.888.000 em 90 dias cobre só janelas operacionais. Orçamento conservador por fato, com GPS, saúde e manifesto, dá **12.441.600 identidades** antes de comandos e renovações. São 192 B/chave com índice, 10% para extensão da retenção em operação normal, total 2,628 GB de ledger. Aumentar folga para 20/25% em pico/recuperação. Identidades permanentes de negócio e tombstones preservam viagem e financeiro. O orçamento inclui 0,025 GB por veículo para esse acervo no horizonte modelado e exige medir seu crescimento contínuo. |
| Dados primários | 6,085 GB de PG para TB no mês normal, incluindo reserva de dados quentes, catálogo, ledger e referência financeira. Com 0,3 GB de CA e 30% de disco livre, provisionar 10 GB se a medição o exigir. Objetos primários 24,987 GB, dos quais 17,107 de brutos por 180 dias, 6,938 de segmentos e 0,942 de agregados por 730 dias. Os 1.200 B quentes não incluem a tabela de recibos, que é dimensionada uma só vez. |
| Cópia independente | 38,804 GB-mês para uma segunda cópia dos objetos, duas bases completas e 14 dias de incrementais. Até 8.640 lotes de exportação de 5 min/mês. O orçamento de egress primário inclui quatro bases transferidas/mês, incrementais, objetos novos, recibos, telas e tráfego adicional. Em B normal são 32,995 GB/mês, mais 20 GB de CA estimados. Um desastre modelado prevê +20 GB no primário e leitura do arquivo externo. Dedup/versões do backup e estimativa de WAL requerem medição em restauração real. |

Os valores de B para 1/2/3/4/5/10/25/50/100, frequências, bytes e disco constam do CSV. Os perfis cobrem mês normal, pico, recuperação após indisponibilidade e um mês de 31 dias com pico e desastre simultâneos. O limite comercial aplica-se à menor capacidade comprovada entre custo, I/O, latência, integridade, restore e capacidade de campo. Todos os limites de admissão anteriores de disponibilidade e integridade continuam ativos. [Modelo econômico e de carga](evidence/budget-brl.csv)
