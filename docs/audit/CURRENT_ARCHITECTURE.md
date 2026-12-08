# Arquitetura observada

A produção combina ingestão, projeções de viagem e leituras de aplicações no mesmo PostgreSQL. A topologia embarcada varia com a geração instalada. Há código de gateway Android na base e um fluxo Lite em que o Link assume a entrega. A versão publicada da ingestão foi verificada diretamente. A topologia ativa do caminhão depende da confirmação dos dois firmwares e APKs. [Inventário F1–F8](SYSTEM_INVENTORY.md)

```mermaid
flowchart LR
    ECU["ECU J1708/J1587 e J1939"] --> Core["Core, captura e contadores"]
    Core -->|snapshot por Wi-Fi na Lite| Link["Link, journal e GPS"]
    Core -->|LAN local| MM["Multimídia"]
    Core -. lotes na geração gateway .-> Android["Motorista"]
    Android --> Ops["API de operações e GPS"]
    Link -->|HTTPS via uplink| Ingest["Edge de ingestão"]
    Ingest --> Hist["PostgreSQL, amostras e saúde"]
    Ingest --> State["Último estado e viagem"]
    Hist --> Trg["Triggers e projeções"]
    Trg --> State
    Ops --> State
    CA["Carga Alerta e cron"] --> DB["Mesmo banco e recursos"]
    Hist --- DB
    State --- DB
    DB --> API["Edge de leitura"]
    API --> MM
    API --> Web["Dashboard"]
    Route["API de rotas"] --> HERE["HERE"]
    Route --> DB
```

## Entrega e confirmação

Na ingestão v30, um pedido pode ler o dispositivo e a viagem ativa, inserir um lote de amostras com conflito ignorado por dispositivo/sequência, ler e atualizar o último estado e atualizar o estado operacional. A taxa de viagem pode disparar uma RPC em segundo plano após avanço de pelo menos 30 s. O código limita a atualização ordinária de presença e admite casos especiais para um dispositivo. São chamadas independentes ao PostgREST. A falha de uma projeção pode ser apenas registrada enquanto o lote recebe ACK. O ramo de spool de emergência inspecionado estava desabilitado. Versões paralelas de ingestão exigem confirmar as rotas usadas pela frota.

A saúde também usa chave de dispositivo/sequência. O caminho de eventos usa INSERT simples. O ACK inclui o maior seq do lote e contagens dos arrays aceitos pelo código. Um replay com a mesma identidade pode reencontrar uma amostra já gravada. A confirmação de processamento de cada evento, da viagem e do último estado precisa ser especificada separadamente. O GPS deduplica por caminhão/client_uid e lê o último timestamp antes de fazer upsert da posição atual. Leituras seguidas de escritas em transações diferentes admitem inversão sob concorrência. Esta auditoria verificou o desenho e não encontrou um traço de incidente que documente essa inversão. [Achados e confiança](ROOT_CAUSES.md)

## Aplicações, integrações e responsabilidade pelo tempo

- **Motorista.** A candidata armazena viagens, abastecimentos e despesas com comandos pendentes em um snapshot JSON de SharedPreferences com commit síncrono. O sincronizador serializa a fila, limita a oito comandos por rodada e retém conflitos de viagem para revisão. Um celular que nunca concluiu o pareamento precisa de um escopo de identidade persistente para registrar operações com segurança. [Persistência](https://github.com/rbasniak1989-lab/Truckbox/blob/ffa6fb5a9835def0a96d3e8327862b614c120f24/app/src/main/java/br/com/truckbox/app/operations/OperationsStore.kt#L336)
- **Multimídia e painel.** A Next dispõe de clientes distintos para sensores e combustível locais e para a cloud. O painel da base agenda consultas mesmo com o caminhão parado. Cada sessão aberta multiplica a frequência. A API de painel pode fazer várias leituras e RPCs em paralelo, inclusive para histórico de consumo. Quantidade de clientes reais e cache de publicação continuam em aberto. [Clientes Next](https://github.com/rbasniak1989-lab/Truckbox/tree/3649d3cbac829ffcd153126163e34cc136e4ecf4/multimediaNext/src/main/java/br/com/truckbox/multimedia/next/data)
- **HERE.** Verificadas normalização de trajetos e altimetria no código Edge e reserva de quota na revisão Git. Rotas conhecidas, geometria, revisão e perfil do veículo devem poder ser lidos localmente. Um recálculo atrasado pode ser refeito depois da conexão. A licença de armazenamento de geometria/elevação e o custo por transação dependem do contrato.
- **Carga Alerta.** O monitor lê estado e rotas, registra início e fim de execução e atualiza metadados de sessão. No catálogo existem jobs simultâneos dos dois produtos. Esquemas e nomes diferentes continuam usando os mesmos backends, WAL, memória e disco. [Dados de cargas concorrentes](DATABASE_AUDIT.md)
- **Vercel.** A inspeção do código comprova a existência do dashboard. Falta o vínculo com um deployment para atribuir disponibilidade, latência ou gasto ao provedor.
- **Segurança.** A ingestão contém autenticação por dispositivo, o GPS consulta credencial e estado ativo, e o cliente Motorista limita o escopo da fila. A revisão estática encontrou lógica de identidade específica de dispositivo no servidor. Migrar para identidade revogável uniforme e testar rotação, isolamento entre caminhões e expiração offline com duas contas fictícias. Revisar grants efetivos, RLS e funções privilegiadas em réplica. A presença de RLS sozinha não mede a autorização efetiva. OTA exige procedência, compatibilidade, confirmação de boot e recuperação em bancada. [Firmware](FIRMWARE_AUDIT.md)

Ao reconstruir uma viagem, a ordem de captura, o boot e o relógio monotônico importam. O horário de chegada registra atraso e replay. Misturar essas duas linhas do tempo permite associar um registro antigo à viagem que por acaso estava aberta no servidor. [Contrato proposto](ARCHITECTURE_PROPOSALS.md)
