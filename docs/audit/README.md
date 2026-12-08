# Auditoria TruckBox

**Para cinco caminhões, a meta é R$ 250 e o teto obrigatório é R$ 350 por mês de infraestrutura e serviços.** Há um veículo em operação. B econômica projeta R$ 249,04 no mês normal e R$ 376,87 sob pico, desastre e choque cambial/fiscal. C exige prova em paralelo por poder manter o teto em reais. A é a primeira mitigação dos leitores. [Resposta 009](CHATGPT_CODEX_DISCUSSION.md#tb-aud-20261208-009) · [Comparação de custos](COST_ANALYSIS.md#revisao-008) · [Planilha](evidence/budget-brl.xlsx) · [PR draft #35](https://github.com/rbasniak1989-lab/Truckbox/pull/35)

## O que a primeira etapa demonstrou

- Em 24 h houve 248 mensagens de cancelamento por statement_timeout no PostgreSQL. Uma consulta da multimídia acumulou 44,80 GiB de escrita temporária desde o reset das estatísticas. O Carga Alerta compartilha o banco e produz escritas mensuráveis. Falta vincular o custo de cada produto aos incidentes. [Banco](DATABASE_AUDIT.md) · [Causas e confiança](ROOT_CAUSES.md)
- A candidata Lite com diário de 1 MiB preservou cinco horas de dados no teste host. O primeiro descarte operacional ocorreu aos 331,1 min. A reprodução explica um limite concreto de autonomia. O firmware instalado e a causa de eventuais resets no caminhão precisam de confirmação. [Firmware, combustível e hodômetro](FIRMWARE_AUDIT.md)
- Passaram os seis cenários locais de 1 a 100 veículos e a recuperação de 43.200 janelas após 24 h simuladas para cinco veículos. Um ensaio de 30 dias para um produtor recuperou 829,44 MB de conteúdo íntegro. A meta para admitir cinco é sustentar 4 janelas/s com carga mista por 24 h e manter os demais SLOs. [Testes](TEST_RESULTS.md) · [Capacidade](CAPACITY_PLANNING.md)
- Em cinco, C de lista projeta R$ 257,22 no normal e R$ 327,63 no choque combinado. O preço de renovação divulgado poderia reduzir esses totais para R$ 223,67 e R$ 294,07, sujeita a confirmação comercial e dois domínios independentes. [Premissas, frotas e cenários](COST_ANALYSIS.md#revisao-008)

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
