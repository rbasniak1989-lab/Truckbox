# Custo mensal e critério comercial

<a id="revisao-008"></a>

## Decisão em reais para cinco caminhões

O operador fixou **R$ 70 por caminhão/mês** como teto da infraestrutura e dos serviços atribuíveis ao TruckBox e **R$ 50** como meta. Para cinco, a meta é **R$ 250/mês** e o máximo **R$ 350/mês**. A diferença de R$ 100 é margem da frota. Banco, computação, hospedagem comercial, objetos, backup independente, recuperação, observabilidade, domínio, entrega de alertas, HERE, tráfego, tributos, spread e contingência entram na conta. Conectividade do veículo, hardware e mão de obra são contas separadas, por confirmação do operador. A conta descreve custo. O preço de venda depende de decisão comercial.

| Alternativa para cinco | Mês normal a R$ 6/US$ · frota | Por caminhão | Margem até R$ 350 | Pico + desastre, 31 dias, dólar a R$ 6,50, spread 5% e tributos 15% |
|---|---:|---:|---:|---:|
| A · corrigir leitores, manter Supabase e Vercel Pro, histórico largo e proteção externa | R$ 489,80 | R$ 97,96 | −R$ 139,80 | R$ 765,00 |
| B · Supabase Pro Micro, estado incremental, processamento no compute contratado, site e exportador em Workers Paid, cópia externa R2 | **R$ 249,04** | **R$ 49,81** | **R$ 100,96** | **R$ 376,87** |
| C · duas VPS em reais a preço de lista, serviço e PG replicados, backup externo e roteamento de contingência | R$ 257,22 | R$ 51,44 | R$ 92,78 | **R$ 327,63** |
| C · mesmos recursos, se o preço de renovação divulgado de R$ 63,92 por nó for garantido no contrato | **R$ 223,67** | **R$ 44,73** | **R$ 126,33** | **R$ 294,07** |

A permanece como mitigação reversível dos leitores. **B atinge a meta por R$ 0,96 no mês normal e excede o teto em R$ 26,87 no choque combinado. C em reais merece prova em paralelo**, particularmente se o fornecedor confirmar preço, localidade, discos independentes e capacidade de recuperação. O preço de lista de C já comporta o choque testado, mas excede a meta normal da frota em R$ 7,22. Nenhuma combinação tem fatura, licença HERE e homologação que sustentem hoje um compromisso comercial. [Planilha editável](evidence/budget-brl.xlsx) · [432 cenários em CSV](evidence/budget-brl.csv) · [Opções para cinco](evidence/budget-options.csv)

### Taxas e composição do orçamento B

A planilha usa dólar de planejamento a R$ 6,00, spread de 3%, tributos efetivos hipotéticos de 8% sobre o importado convertido e contingência de 5% sobre o subtotal. A conta em reais é **(USD × câmbio × 1,03 × 1,08 + despesas locais em BRL) × 1,05**, arredondada para cima ao centavo da frota. Despesas cotadas em reais entram pelo valor final da fatura. IOF, impostos sobre serviços, créditos recuperáveis, tarifas e incidência efetiva dependem de contrato e meio de pagamento. Os 5% já estão no valor previsto. A margem até R$ 350 é adicional.

| Conta do mês normal · cinco | Valor orçado | Critério |
|---|---:|---|
| Supabase Pro e Micro | US$ 25,00 | Uma organização e um Micro coberto pelo crédito de compute. CPU e memória do processamento assíncrono sujeitos à prova a 4 janelas/s. |
| Disco adicional | US$ 0,25 | Orçamento de 10 GB, dos quais 8 GB incluídos. Reserva física de 30%. Objetos e egress primários estão nas respectivas franquias no cenário normal. |
| Hospedagem comercial, TLS, agendamento e exportador | US$ 5,00 | Workers Paid serve arquivos estáticos e agenda a cópia. A ingestão roda no Supabase. A linha de exportação é independente do banco. |
| Arquivo externo e operações | US$ 0,5365 | 38,804 GB-mês no R2. Os blocos tarifários acima da franquia somam 29 GB. 51.994 operações A e 163.482 B modeladas no mês ficam nas franquias disponíveis. |
| Ensaio periódico de restauração | US$ 1,00 | Provisão para ambiente efêmero adicional no mês normal. Na recuperação o modelo usa US$ 5 e mais 20 GB de saída primária. Cotar a duração e o ambiente reais. |
| HERE | US$ 2,25 | Provisão mensal para cinco. Licença comercial de frota, mínimos, unidades e preços efetivos precisam de proposta. |
| Domínio/DNS, sonda externa, SMTP e alertas | R$ 10,00 | R$ 4 + R$ 6 mensais provisionados. Validar renovações, sede da sonda, entrega e excedentes. |
| Total | **R$ 249,04** | US$ 34,0365 convertidos em R$ 227,17 + R$ 10,00 locais + cerca de R$ 11,86 de contingência. |

A R$ 6,00/US$, o teto e a meta brutos equivaleriam a US$ 58,33 e US$ 41,67 antes de encargos. Depois de R$ 10 locais, spread, tributos e contingência, o máximo **de todos os serviços em USD** é **US$ 48,44 para o teto e US$ 34,17 para a meta**. Mantidas as demais linhas, a compra de HERE pode custar até **US$ 2,38/mês** para sustentar a meta normal (limite arredondado para baixo) ou **US$ 16,65** para respeitar o teto nesse perfil. No choque combinado de B o limite para HERE cai a cerca de **US$ 1,39**, diante de US$ 4,65 orçados. Cobrir o choque demanda reduzir pelo menos US$ 3,27 de custo estrangeiro equivalente, contratar preço previsível em reais ou adotar outro desenho comprovado.

### Sensibilidade de B por mês · cinco veículos

| Perfil | R$ 5,00/USD | R$ 5,50/USD | R$ 6,00/USD | R$ 6,50/USD | R$ 6,50/USD e encargos de 5%/15% |
|---|---:|---:|---:|---:|---:|
| Normal · tela 4 h/dia, 2% de tentativas adicionais | 209,28 | 229,16 | 249,04 | 268,91 | 291,01 |
| Pico · tela 24 h/dia, 10% adicionais, cinco filas de 24 h, HERE 2× | 245,89 | 269,43 | 292,97 | 316,51 | 342,67 |
| Recuperação · tela 8 h/dia, 15% adicionais, restore e cinco filas de 24 h | 251,00 | 275,05 | 299,10 | 323,15 | 349,88 |
| Pico e desastre · 31 dias, tela 24 h/dia, restore, 15% adicionais e HERE 2× | 270,13 | 296,09 | 322,05 | 348,01 | **376,87** |

Primeiras quatro colunas em reais por frota com encargos centrais. O cenário a R$ 5,50 é sensibilidade. Na consulta oficial de 08/12, o último fechamento disponível foi **PTAX de venda R$ 5,6706 em 07/12/2026**, confirmado na série SGS 1. A consulta do próprio dia ainda não retornava fechamento. Pela referência do dia 07, B normal ficaria em R$ 235,94 com os mesmos encargos hipotéticos. A operação precisa reconciliar moeda e valor efetivamente liquidado em cada fatura. A meta normal de B vira déficit perto de R$ 6,0244 por dólar nas demais premissas centrais. [Série oficial de venda do Banco Central](https://api.bcb.gov.br/dados/serie/bcdata.sgs.1/dados?formato=json&dataInicial=01%2F12%2F2026&dataFinal=08%2F12%2F2026)

### Frotas e custo incremental

Mês normal, câmbio central e 5% de contingência. Valores em reais, com unidade arredondada para apresentação. Cada célula de A/C mostra **frota / caminhão**. O marginal de B é o custo adicional de um caminhão sobre N−1, inclusive nos saltos de compute, disco e franquias. O CSV contém as mesmas medidas, inclusive margens e marginais, para as três alternativas em cada perfil.

| Caminhões | A frota / unidade | B frota | B unidade | B marginal | Margem de B até o teto da frota | C lista frota / unidade |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 379,28 / 379,28 | 230,91 | 230,91 | 230,91 | −160,91 | 239,25 / 239,25 |
| 2 | 395,93 / 197,97 | 234,97 | 117,49 | 4,06 | −94,97 | 243,31 / 121,66 |
| 3 | 427,60 / 142,53 | 239,16 | 79,72 | 4,19 | −29,16 | 247,50 / 82,50 |
| 4 | 459,14 / 114,79 | 243,22 | 60,81 | 4,06 | 36,78 | 252,05 / 63,01 |
| **5** | **489,80 / 97,96** | **249,04** | **49,81** | **5,82** | **100,96** | **257,22 / 51,44** |
| 10 | 794,36 / 79,44 | 338,81 | 33,88 | 19,83 | 361,19 | 442,95 / 44,30 |
| 25 | 1.622,19 / 64,89 | 494,33 | 19,77 | 20,71 | 1.275,67 | 848,73 / 33,95 |
| 50 | 3.348,58 / 66,97 | 1.115,03 | 22,30 | 23,49 | 2.384,97 | 1.319,01 / 26,38 |
| 100 | 6.505,41 / 65,05 | 2.165,19 | 21,65 | 10,35 | 4.834,81 | 2.268,21 / 22,68 |

Calculando N inteiro de 1 a 100, no primeiro ponto normal que cabe em R$ 70, A tem 17, B quatro e C de lista quatro. Para R$ 50, B chega a cinco e C de lista a nove. A fica acima da meta em todos os N testados. Essas quantidades são econômicas e podem mudar nos degraus de configuração. No choque fiscal combinado, o primeiro N orçamentariamente compatível com o teto é sete para B e cinco para C de lista. **O único caminhão atual não pode carregar o custo projetado de B a R$ 70.** O desembolso real do piloto ainda depende das faturas existentes. O operador pode preservar o fluxo atual enquanto mede A e faz provas locais. Compra dedicada antes do ponto de viabilidade exige decisão explícita sobre financiamento.

### Custos compartilhados, licenças e decisões extraordinárias

O modelo atribui **100% do custo fixo compartilhado ao TruckBox**. Para A/B, soma ao consumo TruckBox uma hipótese de CA de 0,3 GB de PG e 5 GB de objetos, 120 mil chamadas/20 GB de saída no mês normal, até 600 mil/45 GB em estresse. O campo `pressao_ca_compartilhada_brl` é o total com essa carga menos o mesmo desenho sem CA. Em B normal, R$ 248,16 sem CA e R$ 249,04 com CA. No pico, a pressão adicional é R$ 14,02. O valor adicional pode ser zero quando ambos cabem no mesmo degrau. HERE/assinaturas exclusivas de CA pertencem ao centro de custo CA e são conciliadas pela chave de produto no extrato. Gastos comuns sem atribuição comprovada ficam integralmente na prova conservadora do TruckBox. Caso a conciliação mostre um adicional indivisível, somá-lo antes da admissão. Os recursos permanentes de CA fora do TruckBox demandam orçamento próprio.

Em leitura agregada de 08/11 a 08/12 00:00 UTC, o registro TruckBox continha **58 pedidos HERE, todos 2xx, em dois dias, nove com elevação**. CA tinha **305 tentativas em 14 dias**. Isso não inclui necessariamente tiles carregados direto pelo Android, todos os produtos, reaplicação de rotas ou unidades da fatura. A hipótese mensal por caminhão é de 1.200 unidades de mapa, 60 de busca, 30 de rota pesada e seis de elevação, a US$ 0,25 / 1,00 / 2,80 / 1,00 por mil, respectivamente. Se a elevação já estiver incluída na rota faturada, ajustar as duas linhas ao contrato. São valores de simulação. Confirmar tracking/navegação comercial, mínimos por veículo, sessões, tiles, geocodificação, rota pesada, elevação, armazenamento offline e atribuição por produto. A página pública HERE não retornou tabela de preços verificável nesta coleta. O conector Vercel não listou projeto associado a este repositório. Nenhuma fatura individual de Supabase, HERE ou Vercel foi identificada. [Consulta agregada dos dois produtos](lab/budget_usage.sql) · [Catálogo HERE](https://www.here.com/get-started/pricing)

Com a composição de B, um worker adicional de US$ 10 ou um segundo Micro na mesma organização projeta **R$ 319,12 no normal** e **R$ 459,28 no choque combinado**. São decisões independentes. Uma segunda organização Pro projeta R$ 424,24 no normal. PITR de sete dias a cerca de US$ 100 adicionais projeta **R$ 949,85 no normal** antes de eventual compute mínimo adicional. Perder a franquia disponível do R2 elevaria B a R$ 284,39 no normal e R$ 418,44 no choque combinado. Manter a cópia fora do provedor primário em todas as alternativas. Os valores históricos da 006 (US$ 62,79–64,59 compartilhado, US$ 72,79–74,59 em dois projetos e US$ 87,79–89,59 em duas organizações) já correspondem, só após conversão central com spread/tributos, a **R$ 419,09–431,10**, **R$ 485,83–497,84** e **R$ 585,95–597,96**. A versão dedicada histórica de C a US$ 135,52 também excede o teto. [Opções e choques](evidence/budget-options.csv)

**Fora do teto por orientação do operador.** Contabilizar separadamente o SIM ou plano veicular contratado × N, hardware/mídia/instalação como CAPEX por veículo, e operação humana. A premissa anterior de 8/4/12 h mensais para A/B/C, respectivamente, a R$ 100/h ilustrativos, daria R$ 800/400/1.200 para a frota. A autogestão de C exige responsável por patches, réplica, notificações e restauração. Serviços gerenciados contratados de terceiros, inclusive monitoramento ou backup, continuam dentro do teto. Reportar esses itens à parte ajuda a comparar o custo econômico integral. [Mídia e faixas indicativas](FIRMWARE_AUDIT.md#mídia-de-bancada-e-falhas-de-energia)

### Fontes de preço e reprodução

Referências de catálogo consultadas em **08/12/2026**. Supabase Pro US$ 25, 8 GB de disco por projeto, 100 GB de objetos, 2 milhões de invocações e 250 GB de egress. Excesso de invocações em blocos de US$ 2/milhão e egress uncached a US$ 0,09/GB. Compute hipotético cresce em degraus para 6–25, 26–50 e 51–100, sujeito ao ensaio de cada patamar. Free de 500 MB e o banco medido em 907,4 MB motivam a verificação da quota real do piloto. O teto comercial não altera a evidência sobre a causa dos timeouts. [Planos](https://supabase.com/pricing) · [Compute](https://supabase.com/docs/guides/platform/manage-your-usage/compute) · [Disk](https://supabase.com/docs/guides/platform/manage-your-usage/disk-size) · [PITR](https://supabase.com/docs/guides/platform/manage-your-usage/point-in-time-recovery)

Vercel Pro entra a US$ 20 com um assento em A. B usa Cloudflare Workers **Paid** de US$ 5, com ativos estáticos, 10 milhões de requisições dinâmicas e 30 milhões de ms de CPU incluídos. No R2 Standard, o modelo usa **US$ 0,0185/GB-mês** para orçamento futuro. O catálogo informa US$ 0,015 para o calendário anterior à transição anunciada para 2027. Inclui 10 GB-mês, 1 milhão de operações A e 10 milhões B, US$ 4,50/0,36 por milhão adicional e arredondamento de unidade para cima. Validar franquias disponíveis na conta. A proposta usa contratos comerciais e exclui Vercel Hobby da operação comercial. [Vercel Pro](https://vercel.com/docs/plans/pro) · [Uso comercial Vercel](https://vercel.com/docs/limits/fair-use-guidelines) · [Workers](https://developers.cloudflare.com/workers/platform/pricing/) · [R2](https://developers.cloudflare.com/r2/pricing/) · [Termos Cloudflare](https://www.cloudflare.com/terms/)

Para C, o catálogo brasileiro consultado exibe VPS Linux com 2 vCPUs, 4 GB RAM e 70 GB SSD, preço de referência R$ 79,90, promoção equivalente a R$ 32,90/mês por 24 meses e renovação anunciada a R$ 63,92. O preço-base usa lista. A linha condicional usa renovação apenas como valor a obter em proposta escrita por nó, sem recorrer ao preço promocional. Confirmar valor final em reais, periodicidade, antecipação, IP, tráfego, folga de disco, domínio de falha, suporte e valor da segunda zona/provedor. O custo muda se a redundância real exigir outro SKU. Escalas maiores usam nós de 200 GB e pares adicionais quando exige a reserva de 30%. [VPS Locaweb](https://www.locaweb.com.br/servidor-vps/)

Reprodução a partir da raiz do repositório. O CSV usa Python padrão. A opção XLSX precisa de `xlsxwriter`. Na planilha, as células amarelas permitem alterar câmbio, encargos, reserva e multiplicador HERE. Para preços, volumes, mínimos, número de dias e franquias, editar uma cópia das premissas e passá-la com `--params`. A leitura da planilha não precisa de macros. [Premissas](lab/budget-inputs.json) · [Modelo](lab/budget_brl.py)

```sh
python3 docs/audit/lab/budget_brl.py --csv /tmp/truckbox-brl.csv --options /tmp/truckbox-opcoes.csv --xlsx /tmp/truckbox-brl.xlsx
```

## Histórico dos cálculos anteriores em USD

**Para cinco caminhões, o cenário-base de B estima US$ 52/mês. O orçamento ampliado da revisão 005 estima US$ 62,79–64,59 no projeto compartilhado, antes de PITR e excedentes reais.** O cenário-base sobe para US$ 153,50/mês ao incluir quatro horas mensais de operação e uma provisão hipotética de HERE. Os números dependem das premissas de tráfego, assentos, suporte e contratos abaixo. O projeto atual compartilha recursos com Carga Alerta. Não tivemos acesso à divisão da fatura entre os produtos.

## O que o plano atual comporta

A organização conectada está no **Free**, segundo a API de gestão em 08/12. A referência pública é 500 MB por projeto, 1 GB de objetos e 500.000 invocações Edge/mês. O banco já mediu 907,4 MB. No perfil B para **cinco caminhões**, só as janelas quentes por 30 dias consomem **1,5552 GB** antes da reserva e da base, os objetos por 180 dias exigem **15,552 GB** antes da reserva e estimam-se **2.635.200 invocações mensais**. Os três valores excedem as franquias públicas da configuração gratuita. [Banco](DATABASE_AUDIT.md) · [Modelo](evidence/capacity-model.csv)

Portanto, para manter esses requisitos em um único projeto Supabase, o planejamento precisa prever cobertura paga ou retirar carga/armazenamento do projeto e recalcular os custos. A comparação de planos é tecnicamente justificável para a expansão. A incidência da quota no incidente atual e qualquer necessidade de compute maior precisam de evidência independente.

## Parâmetros

- Preços públicos consultados em 08/12/2026, USD, antes de tributos. Referência Supabase Pro de US$ 25 para um projeto com uso de Micro compensado pelo crédito de compute de US$ 10. Disco gp3 inclui 8 GB, excedente de US$ 0,125/GB-mês. Storage inclui 100 GB, excedente de US$ 0,0213/GB-mês. Edge inclui dois milhões de invocações. Cada pacote adicional iniciado de um milhão custa US$ 2. Egress uncached além da franquia de 250 GB custa US$ 0,09/GB. O cenário Pro é uma referência de orçamento para os volumes projetados. [Plano](https://supabase.com/pricing) · [Compute](https://supabase.com/docs/guides/platform/manage-your-usage/compute) · [Disco](https://supabase.com/docs/guides/platform/manage-your-usage/disk-size) · [Storage](https://supabase.com/docs/guides/platform/manage-your-usage/storage-size) · [Edge](https://supabase.com/docs/guides/platform/manage-your-usage/edge-function-invocations) · [Egress](https://supabase.com/docs/guides/platform/manage-your-usage/egress)
- A e B orçam US$ 20/mês para Vercel Pro, um assento incluído, e US$ 5/mês de reserva de monitoramento. Logo, US$ 50 de base. O deployment efetivo e seu plano permanecem sem confirmação. O exemplo admite até 0,30 GB/mês de saída por caminhão e uso de CDN dentro do crédito. Cobrar separadamente excesso de tráfego, assentos adicionais, PITR, restauração, retenção longa e cópias fora do provedor quando contratados. [Vercel Pro](https://vercel.com/docs/plans/pro)
- **A.** Para uma tela continuamente aberta por caminhão, normalizar envio a cada 10 s, GPS a cada 5 s, painel a cada 5 s e IA a cada 30 s. Para estimar 180 dias em PG, usar 2.622 B por linha de telemetria e 456 B por GPS, calibrados aproximadamente pelos tamanhos e contagens atuais, mais 50% de reserva e 1 GB de base. É uma alternativa ilustrativa com detalhe equivalente ao que chega hoje. Não inclui aquisição adicional de sinais brutos nem aumento de compute por consultas caras.
- **B.** Usar quente de 30 dias e objetos de 180 dias conforme o dimensionamento. Invocações faturáveis mensais = caminhões × 2.592.000 × (1/10 de ingestão + 1/10 de leitura que chega à Edge + 1/300 de manifesto). O worker é orçado em compute já alocado. Medir seu custo antes de adotar processo externo. Backfill agrupado, consumidores extras e requisições de objetos devem entrar na medição do piloto. [Modelo e unidades](CAPACITY_PLANNING.md)
- **C.** Envelope ilustrativo, sujeito a cotação local, de US$ 40 para dois nós de aplicação/broker, US$ 80 para banco com réplica e US$ 15 para backup/monitoramento, mais US$ 0,08/GB quente e US$ 0,015/GB de objetos. Esses valores representam uma hipótese de compra. O par de nós, a réplica, o domínio de falha e a capacidade precisam ser validados em oferta concreta.
- **Operação e HERE.** Exemplificar a US$ 25/h com A = 8 h, B = 4 h e C = 12 h/mês. Para tornar visível o efeito de HERE, reservar 300 transações/caminhão/mês a US$ 1 por mil **hipotéticos**, equivalentes a US$ 0,30/caminhão. Não há tarifa HERE contratual verificada. Substituir pela categoria de serviço, transações de mapa/tiles, geocodificação, roteamento, mínimos e franquias do contrato. SIM/Starlink, tributos, hardware/mídia, homologação e assistência de campo variam por cliente e ficam fora da tabela. Se a conectividade incremental custar X por veículo, somar N × X. [Catálogo HERE](https://www.here.com/get-started/pricing)

## Cenários de 30 dias

| Caminhões | A serviços US$ | B serviços US$ | C serviços US$ | B serviços/caminhão US$ | B com operação e reserva HERE US$ |
|---:|---:|---:|---:|---:|---:|
| 1 | 50,16 | 50,00 | 135,17 | 50,00 | 150,30 |
| **5** | **64,28** | **52,00** | **135,52** | **10,40** | **153,50** |
| 10 | 83,43 | 58,00 | 135,97 | 5,80 | 161,00 |
| 25 | 140,89 | 74,58 | 137,30 | 2,98 | 182,08 |
| 50 | 236,65 | 103,55 | 139,51 | 2,07 | 218,55 |
| 100 | 426,18 | 162,11 | 143,94 | 1,62 | 292,11 |

Em cinco, A e C com operação e reserva HERE seriam US$ 265,78 e US$ 437,02/mês respectivamente. Em 100, a infraestrutura de C poderia custar menos que a de B na simulação. Com a mão de obra assumida, C passaria a US$ 473,94 e B a US$ 292,11. A comparação exige que as duas opções cumpram os mesmos SLOs, retenção e recuperação com cota real. [Planilha em CSV](evidence/capacity-model.csv) · [Fórmulas executáveis](lab/model.py)

## Sensibilidade e decisão

Em B com cinco veículos, 2,6352 milhões de invocações acionam um pacote adicional de US$ 2. Se cada leitura de tela passar pela Edge cinco vezes mais frequentemente que no modelo, as chamadas extras serão 5,184 milhões/mês nessa frota. Medir sessões simultâneas e egress do cache. Dobrar o tamanho do bruto dobra a parcela de objetos e reduz à metade a autonomia local na mesma mídia. Uma segunda instância/projeto do Supabase tem sua própria linha de compute e partilha os créditos da organização segundo o contrato. Incluir custo de isolamento do Carga Alerta no experimento de alocação.

Aprovar aumento de compute somente com limitação física demonstrada, comparação de custo por caminhão e repetição do mesmo ensaio em configuração alternativa. A decisão atual é financiar diagnóstico e homologação, com hipóteses explícitas para calcular preço e margem comercial total quando houver faturas e custos de conectividade reais.

<a id="orcamento-ampliado-para-cinco"></a>

## Orçamento ampliado para cinco

**D07a, cobertura comercial.** Comparar o uso faturável e as notificações da organização Free com o banco de 907,4 MB e a referência pública de 500 MB. O PG aceitou leituras e a configuração padrão de escrita consultada estava ativa. Isso não resolve a diferença entre o medidor comercial e o tamanho lógico/físico reportado. Somente o responsável pela conta decide eventual Pro mínimo (US$ 25/mês de referência). A retenção, o congelamento de dados e a compra de compute têm decisões próprias.

**D07b, capacidade física e isolamento.** Os US$ 52/mês do cenário base embutem worker no compute existente, um assento Vercel, invocações modeladas e monitoramento. Abaixo, um orçamento incremental **ilustrativo**, com worker separado provisionado a US$ 10/mês, cópia externa de 25 GB a US$ 0,02/GB-mês (US$ 0,50), 50 mil escritas de objeto a US$ 0,005/mil e 100 mil leituras a US$ 0,0004/mil (US$ 0,29 juntas). As tarifas de cópia e operações são premissas de um fornecedor hipotético. Não duplicar custos de operações já incluídas. Exemplo de recuperação de 20 GB de saída faturável, de US$ 0 na franquia a US$ 1,80 além dela. A entrada de replay do veículo e a saída para restore têm direções e critérios de cobrança diferentes.

| Cinco caminhões, 30 dias | Serviços USD/mês | Serviços USD/caminhão | Limite do exemplo |
|---|---:|---:|---|
| B no projeto compartilhado, com as premissas ampliadas | 62,79–64,59 | 12,56–12,92 | Inclui o worker e uma recuperação no mês. Medir e somar o uso marginal do Carga Alerta que exceder a franquia conjunta. |
| B e Carga Alerta em projetos separados na mesma organização Pro | 72,79–74,59 | 14,56–14,92 | Acréscimo de cerca de US$ 10 por um segundo Micro por mês cheio. O crédito de compute já foi usado no primeiro. Alocar separadamente excedentes, objetos, cópias e tráfego de CA. A organização e o provedor permanecem compartilhados. |
| Separação também em duas organizações Pro | 87,79–89,59 | 17,56–17,92 | Hipótese de mais US$ 25 por organização, incluindo seu crédito para o Micro elegível. A independência comercial não garante domínios físicos distintos. |

Um assento Vercel adicional a US$ 20/mês acrescentaria US$ 4 por caminhão. PITR de 7 dias tem referência aproximada de **US$ 100/mês por projeto protegido**. Confirmar elegibilidade e eventual tamanho mínimo de compute no painel. Por exemplo, migrar do Micro de US$ 10 ao Small de US$ 15 acrescentaria mais US$ 5/mês se exigido. No compartilhado com PITR, antes dessa diferença de compute, o orçamento de serviços seria US$ 162,79–164,59 ou US$ 32,56–32,92 por caminhão, acima da meta provisória de US$ 15. Uma cópia mensal ilustrativa não satisfaz sozinha o RPO de 15 minutos. Comparar PITR e cópias contínuas externas com replay verificável, incluindo armazenamento dos segmentos, leitura dos objetos, credenciais de recuperação e horas de mobilização. Medir tempo até saldos e recibos conciliados. [PITR e preços](https://supabase.com/docs/guides/platform/manage-your-usage/point-in-time-recovery) · [Backups](https://supabase.com/docs/guides/platform/backups) · [Créditos por organização](https://supabase.com/docs/guides/platform/manage-your-usage/compute) · [Vercel Pro](https://vercel.com/docs/plans/pro)

Para comparar com o custo total do cenário base, somar US$ 100/mês de operação e US$ 1,50 de provisão HERE nas mesmas hipóteses. Com cinco, o compartilhado ampliado dá US$ 164,29–166,09 (US$ 32,86–33,22/veículo), antes de SIM, impostos, CAPEX, mensalidade efetiva HERE e eventuais excedentes de CA. Reservar instalação e mídia separadamente. O isolamento de CA será avaliado pela redução de interferência em cenários pareados e pelo resultado da restauração. [Mídia por unidade](FIRMWARE_AUDIT.md)
