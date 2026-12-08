# Falhas, causas e grau de confiança

O operador confirmou **um caminhão em operação**. As evidências combinam a cloud desse sistema, código de versões identificadas e ensaios sintéticos. Não há uma causa única demonstrada que explique simultaneamente perda de dados, congelamento de combustível e todos os timeouts.

## Comprovado no contexto indicado

| ID | Sintoma e mecanismo demonstrado | Alcance da prova |
|---|---|---|
| RC1 | Há cancelamentos reais de SQL. Em 24 h, 248 mensagens de statement_timeout no PostgreSQL. Também houve menções a lock timeout e pool nas camadas correspondentes. | Confirma o tipo de falha. A causa física e a consulta de cada ocorrência ainda exigem rastreio. [Logs agregados](evidence/locks-timeouts.csv) |
| RC2 | A leitura histórica por caminhão/seq e a RPC de campo da multimídia consomem tempo e I/O. A segunda escreveu 44,80 GiB de temporários acumulados. A primeira soma 158.743 chamadas. | O custo é observado em produção. No laboratório, uma página profunda leu 4.950 buffers contra 7 com cursor para as mesmas 50 linhas. A distribuição real dos offsets ainda é desconhecida. [Banco](DATABASE_AUDIT.md) · [Ensaio de páginas](evidence/query-results.jsonl) |
| RC3 | No boot 559 do Core legado, a falha de criação em FAT12 impediu persistência e deixou o bridge sem lote. A fila encheu e houve descarte antes da entrega. | Relação causal documentada para aquele boot. O motivo físico das entradas de raiz indisponíveis permanece aberto. [Registro original](https://github.com/rbasniak1989-lab/Truckbox/blob/9fcb0ee32b10ec964bacdc50172bd6468a222c31/firmware/espidf/FIELD_STORAGE_BOOT559_v0.2.20.md) |
| RC4 | A cota de 1 MiB da candidata Lite impõe perda após desconexão prolongada. Foram medidos primeiro descarte de saúde aos 310,9 min e primeiro operacional aos 331,1 min no perfil de teste. | Reproduzido nesta auditoria com o código da candidata. A duração na instalação depende de mídia, GPS e tamanho das mensagens. [Firmware e teste](TEST_RESULTS.md) |
| RC5 | A escrita da ingestão v30 é dividida em várias operações. Amostras e saúde deduplicam por dispositivo/seq. Eventos têm INSERT simples e o catálogo só garante unicidade pelo ID interno. A RPC de taxa pode terminar após o ACK. | Prova diferença de garantias entre classes e possibilidade de efeitos parciais. A contagem histórica de eventos duplicados na frota continua desconhecida. [Fluxo](CURRENT_ARCHITECTURE.md) |
| RC6 | Carga Alerta e TruckBox compartilham banco e jobs. Há inserts e updates repetidos em execuções/recibos de Carga Alerta e em projeções de TruckBox. A ingestão ativa consulta viagem e pode invocar cálculo por taxa. | Confirma trabalho concorrente e amplificação. A fração de CPU e latência de cada produto requer medição no mesmo período. [Atividade](evidence/table-activity.csv) · [Agendamentos](evidence/schedules.csv) |

**Limite comercial verificado.** A organização informa Free, com franquia pública de 500 MB, e a medição do banco foi de 907,4 MB. A sessão das 14:40 UTC tinha default_transaction_read_only=off. Validar eventuais restrições por quota nas janelas de falha junto aos dados do provedor. A causa dos cancelamentos continua indeterminada. [Evidência e alcance](DATABASE_AUDIT.md)

## Causas prováveis

| ID | Inferência sustentada | Experimento que pode refutá-la |
|---|---|---|
| RP1 | Repetição de leitura histórica, geração de temporários e fan-out do painel reduzem a margem de consultas simples. A página da base consulta a cada 5 s. | Na réplica, repetir o mesmo perfil com e sem histórico e projeção cara. Comparar p95 de SELECT pontual, spill, espera no pool e disco. Se não variar, investigar a próxima camada. |
| RP2 | O modo de selecionar a viagem ativa na chegada e a escrita separada de latest deixam replays sujeitos a divergência de viagem ou estado. O Motorista pode manter início/fim em revisão enquanto o servidor mostra outra viagem ativa. | Trace teste com abertura offline, fechamento tardio, duas origens e entrega invertida. Confrontar UUID da viagem, relógio de captura e revisão em todos os clientes. |
| RP3 | Fontes com granularidade e validade diferentes explicam parte das divergências 183/250 e do hodômetro. A candidata integra janelas e a rota de produção de taxa ainda referencia reconstrução histórica. | Repetir o mesmo trace de ECU com âncoras verificadas nos builds de campo, coletor e funções efetivamente ativas. Atribuir resultados por intervalo, qualidade e cobertura. |
| RP4 | Reenvios sincronizados podem agravar períodos de saturação. Na candidata, o atraso por código HTTP é determinístico e há lote de até oito. | Ensaiar cinco Links após indisponibilidade, medir 429, latência live, tamanho da fila e tempo de drenagem contra admissão com cotas e jitter. |

## Hipóteses em aberto

| Falha investigada | Limite da evidência | Próxima medição discriminante |
|---|---|---|
| PID 250 congelado ou cache que parece atual | 52 valores numéricos iguais no recorte de 08/12, sem taxa positiva na coluna examinada. Falta captura de movimento sob carga. | Quadro/MID original, idade por sinal, energia integrada desde o último incremento, estado de motor e contador antes/depois. |
| Hodômetro regressivo, reset e dupla contagem | Há guardas e âncoras no código, sem trace que isole escala, origem, reinício ou replay no incidente. | Comparar delta ECU e GPS com tempo monotônico e distância de referência, separar a origem dos deltas por boot. |
| Perda Link/cloud, Wi-Fi ou carimbo inválido | Falha de escrita local já produziu ausência de tráfego em versão antiga. A janela recente tem registros com validade de hora variável. | Correlacionar captura → ACK local → associação Wi-Fi → DNS/TLS → chegada → ACK remoto com relógio monotônico. Testar queda de cada enlace isoladamente. |
| Queda da cloud mesmo em SELECT simples | Não há traço distribuído nem série física de CPU, RAM ou fila de disco nas janelas. | Medir separadamente checkout do pool, execução e transmissão. Cruzar SQLSTATE, bloqueador, temporários por minuto, CPU e IOPS provisionados. |
| Carga Alerta seria a causa dominante | Há simultaneidade e tráfego, inclusive horas com cancelamentos e poucas chamadas deste serviço. | Reproduzir mix A/B em réplica com recurso fixo, usar queryids e tags de produto, confrontar com incidentes datados. |
| Reset por heap, watchdog ou alimentação | Relatório de placa e testes de RAM host disponíveis. Não há dump redigido nem curva de heap durante o reset da unidade atual. | Motivo de reset + heap mínimo/maior bloco + watchdog + tensão durante a mesma sessão. |
| Falha específica de Vercel/HERE ou autenticação | Configuração Vercel não foi localizada. Rotas HERE e verificação de credenciais foram inspecionadas estaticamente. | Vínculo do deployment, trace sem segredos, quota e código de erro do provedor. Em homologação validar renovação de identidade após período offline. |

## Classificação após a revisão 005

- **Comprovado.** No intervalo indicado há registros distintos de cancelamento PostgreSQL e de checkout PostgREST. A RPC de campo tem consumidor explícito na Edge v6. Nos mesmos 93,5028 km, T07 tem projeção cloud de 59,337594 L e soma de janelas 183 de 58,364859 L. O ponto A contém um incremento de diferença entre o total do envelope e os ticks da janela mais recente nele contida, segundo a escala candidata. [Banco](DATABASE_AUDIT.md) · [Combustível](FIRMWARE_AUDIT.md)
- **Provável e testável.** A cobertura descontínua e a política de recuperação contribuem para a divergência de T07. O registro conta lacunas e as janelas disponíveis cobrem apenas parte do tempo. Recalcular as duas políticas no mesmo trace completo e comparar por intervalo. O uso de leituras largas em tela amplifica o trabalho por atualização. O teste local demonstra a direção do efeito sobre linhas retornadas. Falta o ganho na implantação. [Ensaio](TEST_RESULTS.md)
- **Em aberto.** Saturação física do disco, incidência de quota ou interferência causal de CA em cada timeout, origem exclusiva da assinatura OFFSET, congelamento no barramento, origem nativa da âncora inicial e perda contínua durante A/B. As observações disponíveis não autorizam corrigir litros, comprar compute ou atribuir causa única. [Provas propostas](IMPLEMENTATION_PLAN.md)
