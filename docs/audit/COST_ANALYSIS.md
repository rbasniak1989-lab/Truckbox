# Custo mensal e critério comercial

**Para cinco caminhões, o cenário B estima US$ 52/mês de serviços, ou US$ 10,40 por caminhão.** O exemplo sobe para US$ 153,50/mês ao incluir quatro horas mensais de operação e uma provisão hipotética de HERE. Os números dependem das premissas de tráfego, assentos, suporte e contratos abaixo. O projeto atual compartilha recursos com Carga Alerta. Não tivemos acesso à divisão da fatura entre os produtos.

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

Aprovar um aumento de plano somente com limite identificado (por exemplo, IOPS saturado com lag e CPU folgada), comparação de custo por caminhão e repetição do mesmo ensaio em configuração alternativa. A decisão atual é financiar diagnóstico e homologação, com hipóteses explícitas para calcular preço e margem comercial total quando houver faturas e custos de conectividade reais.
