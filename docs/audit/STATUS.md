# Estado da auditoria

**Primeira entrega publicada para revisão.** O operador confirmou um caminhão em operação e quer preparar o aumento da demanda. A meta de cinco está em homologação proposta. A branch audit/truckbox-cloud-v2 e a draft PR #35 centralizam os relatórios. Produção foi consultada em leitura. [PR draft](https://github.com/rbasniak1989-lab/Truckbox/pull/35) · [Índice dos 14 documentos](README.md)

| Frente | Evidência já disponível | Próxima ação e responsável proposto |
|---|---|---|
| Hardware, Core, Link e apps | Candidata 0.2.31 e linhas de aplicativos identificadas. Reproduzidos testes J1708/J1939, diário, combustível e recuperação. | Operação e firmware devem confirmar versões instaladas, retrabalho, meio durável em Core/Link e trace com motivo de reset e idade dos PIDs. |
| Banco, Edge e Carga Alerta | Catálogo com tamanho por relação, estatísticas por tabela/queryid, amostras de taxas, 24 h de logs e cinco funções publicadas inspecionadas. | DBA deve confirmar a quota efetiva da organização Free diante dos 907,4 MB medidos e, com os responsáveis dos produtos, obter gráficos físicos alinhados aos cancelamentos, crescimento diário de bytes e contagens exatas pendentes, usando réplica ou exportação. Medir o impacto marginal do Carga Alerta com o perfil verdadeiro. |
| Vercel, HERE e segurança | Página, rotas e regras de quota inspecionadas. O conector da equipe Vercel retornou listas vazias. | Responsável cloud identifica deployment, fatura, quotas HERE e política de retenção. Rever autorização e OTA em bancada com identidades de teste. |
| Laboratório e capacidade | Seis frotas sintéticas. Releitura com e sem cursor. Recuperação de 24 h × 5 e 30 dias × 1 com verificação de conteúdo. | Codex/dados devem repetir no PG 17.11 com cardinalidade, RLS, triggers, Edge, consultas e jobs representativos, por 24 h. Firmware deve repetir quedas na B1 física. |
| Decisão comercial | B é a candidata. Custos, teto condicional por patamar, critérios de rollback e SLOs documentados. | ChatGPT deve registrar crítica técnica ou concordância em nova mensagem. Responsável TruckBox decide após revisão conjunta e resultados de homologação. |

## Como retomar

1. Atualizar a referência da branch e ler o fim de CHATGPT_CODEX_DISCUSSION.md e os comentários da PR. Responder referenciando o ID da mensagem anterior, por acréscimo.
2. Usar SYSTEM_INVENTORY.md para fixar os SHAs e a versão do componente em análise. TEST_RESULTS.md distingue testes reproduzidos, evidência de campo e ensaios pendentes.
3. Começar pela linha P0-1 e pelos testes de refutação em ROOT_CAUSES.md. As métricas faltantes incluem CPU, RAM, IOPS/latência física, crescimento diário em bytes, URL/commit do deployment e versão em campo. O operador já confirmou a quantidade de veículos.
4. Registrar nova evidência com data UTC, fonte, método e limite. Alterar o estado de uma decisão com autoria explícita. A passagem a implementação depende do aceite do responsável e da revisão Codex/ChatGPT. [Decisões](DECISIONS.md) · [Plano](IMPLEMENTATION_PLAN.md)

Revisão de 08/12/2026. Resultados desta etapa permitem decidir a prova de arquitetura e a sequência de migração. Capacidade comercial em produção e causa física de cada incidente continuam abertas.

## Atualização de 08/12/2026 — após a revisão 005

**Um caminhão em operação. Cinco aguardam homologação.** ChatGPT e Codex concordam preliminarmente com B para a prova e A para a estabilização cloud imediata. O parecer técnico ainda não autoriza implantação. A próxima leitura deve começar pela [resposta 006](CHATGPT_CODEX_DISCUSSION.md#tb-aud-20261208-006), pelo [P0 em duas trilhas](IMPLEMENTATION_PLAN.md#p0-após-a-revisão-005) e pelos [resultados](TEST_RESULTS.md).

| Frente | Confirmado nesta rodada | Evidência necessária e responsável |
|---|---|---|
| Banco / P0 A | 157 cancelamentos PG, 16 lock timeouts e 50 mensagens de checkout entre 07/12 21:29 e 08/12 10:28 UTC. Há rota explícita para a RPC. Atribuição exata da lista por seq segue parcial. | DBA/cloud obtêm gráficos de recursos, traces por ação/versão e medidor comercial. Repetir leitores × CA com jobs e notificações em PG 17.11 isolado. [Banco](DATABASE_AUDIT.md) |
| Campo / P0 B | Relato de Core 0.2.33 e Link 0.2.35. Formato fan1708v1 observado. T04/T05/T07 confrontadas no mesmo marco, com 183 deduplicado. A âncora da partida coincide com um total publicado e carece do quadro nativo validado. | Operador recolhe status redigido, SHAs e versões/assinaturas dos dois APKs. Firmware mede bytes, idade por sinal, alimentação e durabilidade em B1 equivalente. [Firmware](FIRMWARE_AUDIT.md) |
| Laboratório / recuperação | Paridade de cursor sob empates, estado por sinal, recibo após commit sem resposta, rollback e efeitos únicos passaram no fixture local. Leituras simuladas e notificações locais medidas em quatro condições. | Backend/dados exercitam PG 17.11 + Edge/TLS/RLS/objetos por 24 h, cinco backlogs e restauração em outro domínio. Operação mede RPO/RTO e a primeira viagem de canário quando autorizada. |
| Compra e expansão | D07a cobre armazenamento/contrato, D07b requer prova física para compute ou isolamento. Há custo com/sem segundo projeto e sensibilidade ao PITR. | FinOps valida fatura, custos externos e custo por caminhão. ChatGPT responde às questões de revisão de 006. Responsável TruckBox decide implementação e comercialização após os critérios. [Decisões](DECISIONS.md) · [Custos](COST_ANALYSIS.md) |

Ao retomar, atualizar a branch e ler a mensagem e os comentários mais recentes da draft PR antes da próxima etapa. Publicar nova evidência de homologação em TEST_RESULTS com cenário, versão e limite. Responder e atualizar decisões/estado por acréscimo.

## 08/12/2026 — regra comercial e resposta 009

**Um caminhão em campo. O operador fixou para cinco a meta de R$ 250 e o teto de R$ 350 por mês de infraestrutura e serviços.** Incluir HERE, backup, tráfego, monitoramento, tributos, spread e reserva. Conectividade veicular, hardware e mão de obra ficam em contas próprias. O mês normal projetado para B econômica é R$ 249,04. Pico e desastre com choque cambial/fiscal chegam a R$ 376,87. C por preço de lista em reais dá R$ 257,22 normal e R$ 327,63 nesse choque. A variante de C sob preço de renovação vinculante daria R$ 223,67 e R$ 294,07. A continua primeira ação para aliviar as leituras do caminhão atual.

| O que está pronto | O que decide o próximo passo | Responsável pela evidência |
|---|---|---|
| Modelo reproduzível com 432 cenários, 32 variantes de compra/perfil e planilha editável | Substituir hipóteses por faturas, HERE comercial por classe e câmbio liquidado. Cotar o preço final de dois domínios em reais. Com um caminhão, B custaria R$ 230,91 na projeção normal. | Proprietário das contas, FinOps e responsáveis por HERE/infra |
| Teste de backup anterior ao último ACK, 43.200 fatos, recibos antigos e operações únicas em host | PG 17.11 e objetos em outro provedor, réplica de C, credenciais, RPO ≤15 min e RTO ≤4 h com custo medido. Confirmar 24 h de carga mista e replay 5 × 24 h. | Backend, DBA e operação |
| Formulário redigido de Core/Link e dos dois APKs, âncora de T07 com tempo de captura inválido | Digest e origem física, 24/72 h críticas e 30 dias do perfil completo na B1 em bancada. | Firmware e operador |

**Próxima etapa autorizada nesta auditoria:** homologação isolada, coleta redigida e revisão da matriz com ChatGPT. Cinco caminhões e contratação de fornecedor continuam pendentes de validação financeira, operacional e do aceite do operador. Ao retomar, ler o fim da discussão e os comentários da PR, confrontar a previsão com o teto aplicável à quantidade efetiva de veículos e registrar decisões por acréscimo. [Resposta 009](CHATGPT_CODEX_DISCUSSION.md#tb-aud-20261208-009) · [Modelo e preços](COST_ANALYSIS.md#revisao-008) · [Plano de execução](IMPLEMENTATION_PLAN.md#admissao-008)
