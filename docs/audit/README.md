# Auditoria TruckBox

**O caminhão atual segue em operação. Para expandir a cinco, a recomendação inicial é homologar a arquitetura B** — captura e operações duráveis no veículo, ACK após persistência, processamento assíncrono e leituras de estado separadas do histórico. A prioridade imediata é confirmar a quota efetiva do Supabase Free para um banco de 907,4 MB, reduzir o custo das consultas identificadas e demonstrar que o veículo conserva os dados durante a perda de rede e de energia. A implementação aguarda revisão conjunta. [Comparação A/B/C](ARCHITECTURE_PROPOSALS.md) · [PR draft #35](https://github.com/rbasniak1989-lab/Truckbox/pull/35)

## O que a primeira etapa demonstrou

- Em 24 h houve 248 mensagens de cancelamento por statement_timeout no PostgreSQL. Uma consulta da multimídia acumulou 44,80 GiB de escrita temporária desde o reset das estatísticas. O Carga Alerta compartilha o banco e produz escritas mensuráveis. Falta vincular o custo de cada produto aos incidentes. [Banco](DATABASE_AUDIT.md) · [Causas e confiança](ROOT_CAUSES.md)
- A candidata Lite com diário de 1 MiB preservou cinco horas de dados no teste host. O primeiro descarte operacional ocorreu aos 331,1 min. A reprodução explica um limite concreto de autonomia. O firmware instalado e a causa de eventuais resets no caminhão precisam de confirmação. [Firmware, combustível e hodômetro](FIRMWARE_AUDIT.md)
- Passaram os seis cenários locais de 1 a 100 veículos e a recuperação de 43.200 janelas após 24 h simuladas para cinco veículos. Um ensaio de 30 dias para um produtor recuperou 829,44 MB de conteúdo íntegro. A meta para admitir cinco é sustentar 4 janelas/s com carga mista por 24 h e manter os demais SLOs. [Testes](TEST_RESULTS.md) · [Capacidade](CAPACITY_PLANNING.md)
- Para cinco veículos, a alternativa B estima US$ 52/mês de serviços ou US$ 10,40 por caminhão, nas premissas comerciais documentadas. O ensaio físico e a fatura precisam confirmar o orçamento antes de prometer preço ou margem. [Custos](COST_ANALYSIS.md)

## Roteiro de leitura

| Finalidade | Documento |
|---|---|
| Continuar o trabalho, ver pendências e responsáveis | [Estado atual](STATUS.md) |
| Localizar componentes e distinguir código de instalação em campo | [Inventário](SYSTEM_INVENTORY.md) · [Arquitetura atual](CURRENT_ARCHITECTURE.md) |
| Investigar lentidão, consumo de disco e falhas de dados | [Supabase/PostgreSQL](DATABASE_AUDIT.md) · [Firmware](FIRMWARE_AUDIT.md) · [Causas](ROOT_CAUSES.md) |
| Escolher arquitetura offline, telemetria, capacidade e orçamento | [Alternativas](ARCHITECTURE_PROPOSALS.md) · [Dimensionamento](CAPACITY_PLANNING.md) · [Custos](COST_ANALYSIS.md) |
| Reproduzir testes, homologar cinco e manter o caminhão funcionando | [Resultados dos testes](TEST_RESULTS.md) · [Plano P0–P3 e alertas](IMPLEMENTATION_PLAN.md) |
| Revisar conjuntamente ou propor alteração | [Discussão assíncrona](CHATGPT_CODEX_DISCUSSION.md) · [Registro de decisões](DECISIONS.md) |

Coleta de 08/12/2026 UTC. A coleta de produção foi de leitura. Os ensaios usaram software local, dados sintéticos e revisões Git identificadas. Os CSVs contêm agregados e catálogo técnico. [Evidências](evidence/) · [Laboratório](lab/)
