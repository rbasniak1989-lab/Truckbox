# Dimensionamento de 1 a 100 caminhões

<a id="carga-010"></a>

## Capacidade para três e expansão comercial

Um veículo ativo, três na primeira frota. A cadência base é uma janela a cada 10 s, com 3.200 B/janela incluindo bruto. Para três são 0,3 janela live/s, 82,944 MB/dia, 2,488 GB por mês de 30 dias e 7,68 kbit/s médios de uplink antes de TLS e reofertas. O modelo de linhas anterior sugere 1,91 gravação de linha/s e 0,66 transação/s no live. Medir separadamente bytes de WAL, bytes de objetos, operações por índice e gravações físicas. Agrupar o backfill em até 24 janelas por POST reduz overhead de rede. A admissão e o ACK continuam individuais. O modelo de tráfego de três estima 961.341 chamadas no mês normal e 1.891.131 no combinado de 31 dias. [Orçamento por recurso](evidence/weekly-budget.csv) · [Modelo de linhas e pacotes](lab/model.py)

| Caminhões | Live / pico com replay / piso 2×, janelas/s | Backlog 24 h, janelas | C enxuta normal / pico / recuperação / choque, R$/mês | Folga até teto no normal / choque | Disco livre modelado no pior mês¹ |
|---:|---:|---:|---:|---:|---:|
| 1 | 0,1 / 0,4 / 0,8 | 8.640 | 131,13 / 136,81 / 162,00 / 173,46 | −61,13 / −103,46 | 68,1% |
| **3** | **0,3 / 1,2 / 2,4** | **25.920** | **144,30 / 161,33 / 180,97 / 203,33** | **65,70 / 6,67** | **47,5%** |
| 5 | 0,5 / 2,0 / 4,0 | 43.200 | 241,39 / 269,77 / 283,61 / 316,86 | 108,61 / 33,14 | 53,5% |
| 10 | 1,0 / 4,0 / 8,0 | 86.400 | 442,44 / 499,33 / 498,98 / 559,47 | 257,56 / 140,53 | 38,2% |
| 25 | 2,5 / 10 / 20 | 216.000 | 860,79 / 1.002,96 / 960,17 / 1.102,38 | 889,21 / 647,62 | 55,3% |
| 50 | 5 / 20 / 40 | 432.000 | 1.353,43 / 1.637,91 / 1.524,28 / 1.802,72 | 2.146,57 / 1.697,28 | 42,5% |
| 100 | 10 / 40 / 80 | 864.000 | 2.338,84 / 2.907,80 / 2.662,61 / 3.215,26 | 4.661,16 / 3.784,74 | 32,3% |

¹ Domínios replicados, 12 GB/nó para SO, WAL e temporários mais ≥30% de disco livre. Pares dimensionados também pelo acervo primário de objetos. A simulação escolhe 2/2/4/4/4/6/10 nós para 1/3/5/10/25/50/100. Para cinco, comparar também dois nós maiores com SSD suficiente, failover integral e faturamento real. A elevação do quarto para o quinto custa R$ 90,51 no modelo de pares. Para três, o marginal do terceiro é R$ 6,59 e o rateado é R$ 48,10. O primeiro patamar que comporta o teto no choque é três. A fase de um tem um déficit próprio. A capacidade comercial sustentável depende da menor margem entre CPU, IOPS, RAM, disco, pool, recuperação, licença, gasto e SLOs medidos. Apenas a margem de disco foi estimada por SKU. [Todas as frotas, inclusive dois e quatro](evidence/weekly-budget.csv)

**Reconexão.** Reservar por veículo 0,1 janela/s para o novo e 0,3 para o histórico, com cotas justas por frota, jitter, recuo progressivo e filas separadas para viagem/financeiro. Três recuperam 25.920 janelas em oito horas a 0,9 histórica/s mais 0,3 live/s. Após 72 h simultâneas são 77.760 e 24 h de drenagem nominal. Em laboratório, os dois perfis de 24 h virtuais admitiram 207.360 janelas cada, com reoferta completa e 432 chaves de negócio distintas. Em ensaio separado, 82.944.000 / 248.832.000 bytes de três veículos offline por 24 / 72 h foram reabertos e restaurados byte a byte. Foram também exercitadas as taxas de 2,4/4/8 janelas/s em 30 s de relógio por tamanho, com o mesmo contrato de teste. Falta medir 24 h de relógio no SKU, com corpos reais, TLS/API, arquivamento, falha do primário, CA se houver compartilhamento e custo de uso medido. [Carga e percentis](evidence/weekly-pg.jsonl) · [Fila de 3.200 B/janela](evidence/weekly-offline.jsonl)

**Capacidade para arquivo e retenção.** A tabela abaixo usa três, 8.640 janelas/dia/veículo, 1.200 B quentes × 1,5 de provisão, 1 GB de base, 0,075 GB de negócio e 1,576600 GB de recibos no normal. O modelo 010 soma 0,093312 GB de sobreposição de dois dias e 0,001659 GB de catálogo. O disco calculado ainda inclui 0,3 GB de Carga Alerta e folga de 30% em A/B. O ensaio PG usou conjuntos independentes com uma amostra de 240 janelas por dia/veículo, duas estruturas de índice e o mesmo registro canônico em todas as variantes. [Matriz de retenção e cópias](evidence/weekly-retention.csv) · [PG medido](evidence/weekly-pg.jsonl)

| Quente | Somente janelas, GB | PG anterior, GB | PG com sobreposição/catálogo, GB | PG provisionado calculado | Fatos e índices PG medidos no ensaio | Canônico fora do PG até 180 dias, GB | Backup externo total, GB |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 7 dias | 0,326592 | 2,978192 | 3,073162 | 5 GB | 1.957.888 B | 0,902437 | 23,028503 |
| 14 dias | 0,653184 | 3,304784 | 3,399754 | 6 GB | 3.801.088 B | 0,865922 | 23,645173 |
| 30 dias | 1,399680 | 4,051280 | 4,146250 | 7 GB | 8.028.160 B | 0,782460 | 25,054702 |

Os três cenários cabem nos 8 GB de disco incluído do Pro. A economia projetada nessa rubrica é **R$ 0**. Com R2, a simulação B total cobra R$ 246,60 / 246,60 / 246,86. Reduzir de 30 para sete dias diminui em 76,7% a parcela quente e em 26,5% o PG do modelo anterior. Espaço lógico, bytes de backup e disco provisionado seguem medidores diferentes. Para o piloto proponho 14 dias em sombra para incluir a semana fechada e a corrente, com retorno a 30 se consultas, atrasos ou restore exigirem. Testar o custo separado de busca de arquivo com quatro consultas/veículo/dia no normal, três vezes mais em pico, até três objetos por consulta e 1,5 MB lidos por objeto. O modelo inclui os GET são orçados também na cópia para permitir uso em recuperação. São hipóteses mensuráveis. [Formatos e consulta](WEEKLY_ARCHIVE.md) · [Sensibilidades](evidence/weekly-sensitivity.csv)
