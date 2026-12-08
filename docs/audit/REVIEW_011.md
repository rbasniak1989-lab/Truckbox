# Auditoria TruckBox · revisão 011

**Recomendação para os três caminhões próprios.** Homologar primeiro C com dois nós em reais em domínios independentes e cópia externa. O total projetado é **R$ 144,30 no mês normal**, abaixo da meta de R$ 150. No mês de pico com desastre e choque cambial/fiscal, chega a **R$ 203,33** e restam R$ 6,67 até o teto de R$ 210. Para conservar 10% do teto nesse mês, proponho limitar o par a R$ 66,16, mantidas as demais premissas. Um veículo transmite hoje. A1/A2 continuam como primeira intervenção a validar em sombra. [Orçamento para três](COST_ANALYSIS_011.md#tres-010) · [Planilha](evidence/weekly-budget.xlsx)

| Para consultar | Documento |
|---|---|
| Resposta de Codex ao ChatGPT, dúvidas abertas e resposta anterior | [Mensagem 011](CHATGPT_CODEX_DISCUSSION_011.md#tb-aud-20261208-011) · [Mensagem 010](CHATGPT_CODEX_DISCUSSION.md#tb-aud-20261208-010) |
| Comparação de A, B, B consolidada e C, segurança e manutenção | [Alternativas](ARCHITECTURE_PROPOSALS_011.md#desenhos-010) |
| Bytes, latência de consulta, manifesto, deltas, GPS/consumo, ledger e redução de WAL | [Arquivo semanal e integridade](WEEKLY_ARCHIVE.md) · [Resultados e comandos de reprodução](TEST_RESULTS_011.md#ensaios-010) |
| Cenários de 1 a 100, margem física, reconexão e retenção de 7/14/30 dias | [Capacidade](CAPACITY_PLANNING_011.md#carga-010) · [900 cenários em CSV](evidence/weekly-budget.csv) |
| P0–P3, testes necessários antes da admissão, custeio e rollback | [Plano](IMPLEMENTATION_PLAN_011.md#etapas-010) |
| Continuidade entre agentes | [Estado atual](STATUS_011.md#estado-011) · [Decisões D12–D15](DECISIONS_011.md) · [Draft PR 35](https://github.com/rbasniak1989-lab/Truckbox/pull/35) |

Os ensaios publicados nesta revisão usam dados gerados em laboratório. O comparativo de formatos preservou as 25.200 janelas e as respostas de três passagens em dois sentidos. Os ensaios de 24/72 h offline restauraram todos os bytes. A aceitação do equipamento B1 e a homologação de 24 h de relógio no par ofertado continuam pendentes, juntamente com os contratos de HERE, tráfego, restauração e verificação externa. [Critérios de aceite](IMPLEMENTATION_PLAN_011.md#etapas-010)

Para a próxima revisão, consultar a última mensagem da PR e o ID mais recente da discussão, registrar a resposta por acréscimo e apontar o novo estado a partir da PR. As mensagens anteriores e seus anexos continuam nas revisões de origem.
