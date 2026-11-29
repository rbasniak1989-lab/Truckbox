# TruckBox Multimídia 0.2.7

O mapa da aba **Viagem atual** usa MapLibre Native e OpenFreeMap. O modo diurno usa Liberty e o noturno usa Dark. O serviço de GPS existente fornece posição e rumo à tela inclusive durante interrupções da internet. O mapa preserva a rota recebida enquanto o vínculo operacional e a validade da rota permitem a exibição. O traçado simplificado fica disponível quando o estilo ou a cartografia da região estiver indisponível. O cache ambiente ocupa até 50 MiB, reutiliza os blocos visualizados e pode ser limpo em **Configurações → Tela e aparência → Cartografia**. A mesma tela permite trocar os estilos HTTPS ou selecionar o traçado simplificado.

A Cloud acompanha a posição autenticada por caminhão. A troca da rota revisa somente o vínculo de planejamento da viagem ativa. O mapa reaproveita a elevação da revisão vigente. As projeções por relevo e histórico mantêm o modelo `terrain-passcells-v2-nearby`, e o validador usa o PID 250 contínuo como referência prioritária.

## Configuração na Cloud

As tabelas de configuração estão no esquema privado `truckbox_trip_v1`. As configurações por veículo usam o `truck_id` do cadastro existente. Os valores são lidos pelo monitor e pelos limites da API durante a operação.

| Coluna de `route_monitor_settings` | Inicial | Unidade ou condição |
| --- | --- | --- |
| `monitor_enabled` | `true` | Inspeção da rota do veículo |
| `automatic_enabled` | `false` | Liberação de chamadas automáticas para o veículo |
| `check_seconds` | 10 | Segundos, múltiplos de 5 |
| `minimum_off_route_m` | 500 | Metros além dos segmentos, com a margem da precisão GPS |
| `confirmation_seconds` | 60 | Segundos entre posições consecutivas distintas |
| `minimum_speed_kmh` | 20 | km/h |
| `maximum_accuracy_m` | 50 | Metros |
| `sample_max_age_seconds` | 30 | Idade máxima e atraso de recepção |
| `sample_gap_seconds` | 25 | Lacuna que encerra a sequência |
| `cooldown_seconds` | 300 | Pausa mínima entre tentativas automáticas |
| `vehicle_profile` | Cadastro por caminhão ou perfil do plano | `lengthCm`, `widthCm`, `heightCm`, `grossKg`, `axles` e opcionalmente `weightPerAxleKg` |
| `here_daily_limit` / `here_monthly_limit` | 80 / 500 | Chamadas TruckBox à HERE por caminhão, UTC |

O peso em viagem vem da carga da viagem mais a tara do caminhão. O recálculo exige que esse peso caiba no PBTC confirmado. O perfil encaminhado em novas rotas manuais fica associado ao plano. Para habilitar uma rota antiga, preencha o cadastro do conjunto com as dimensões, os eixos e o PBTC verificados. A rota do rodotrem em uso registra 72 t e 9 eixos. O comprimento de 25 m consta no Motorista.

`route_runtime` define os limites globais iniciais de 240 chamadas por dia, 1.500 por mês e 10 por segundo, a confirmação de passagem a 200 m do ponto obrigatório e o limite inicial de uma hora para o intervalo progressivo local. O intervalo informado pela HERE em `Retry-After` é respeitado até 24 h. `here_usage_v2` mostra período, caminhão, categoria, contagem, erros e chamadas que pediram elevação. A elevação é pedida na resposta de roteamento e contabilizada como uma característica da chamada. Geocodificações indispensáveis também consomem a cota. Esses controles abrangem o canal TruckBox `truckbox-trip-v1`.

`route_closures` recebe segmentos HERE de fonte confirmada com validade, incluindo sentido quando aplicável. O roteador usa a incidência de tráfego no horário da solicitação. Uma posição desviada alimenta a detecção e o histórico. O registro de uma interdição depende da informação da fonte.

As revisões vinculadas ficam em `route_revisions` e os resultados de todas as tentativas automáticas em `route_attempts`. As previsões originais ficam em `forecast_snapshots_v1`. O reprocessamento controlado usa `truckbox_trip_v1.reprocess_forecast_v2(truck_id, snapshot_id, horizon, false)` para produzir uma prévia. O último argumento `true` grava a avaliação quando há GPS comparável e PID 250 contínuo, com a versão anterior em `forecast_evaluation_revisions`.

## Licenciamento e ativação

O cache OpenFreeMap é formado pela visualização normal, com os créditos de OpenFreeMap, OpenMapTiles e OpenStreetMap indicados na tela. Os termos da instância pública definem condições próprias para downloads offline iniciados pelo usuário. [Termos do OpenFreeMap](https://openfreemap.org/tos/), [Créditos do OpenStreetMap](https://www.openstreetmap.org/copyright).

Confirme no contrato da HERE os direitos de rastreamento, recálculo e análise por veículo, exibição em camada sobre cartografia de terceiros, uso de elevação e retenção para operação e auditoria. Os planos públicos descrevem exclusões de gerenciamento de ativos. A retenção operacional usa o prazo contratado, limitado a 30 dias pelo parâmetro do serviço. As projeções e revisões têm acesso privado para auditoria. [Restrições do plano básico HERE](https://www.here.com/get-started/pricing/base-plan-restrictions), [Termos da plataforma HERE](https://legal.here.com/us-en/terms/here-platform-terms).

Com os direitos, o perfil e os limites confirmados, o operador pode colocar `automatic_enabled=true` no cadastro do primeiro caminhão e acompanhar a tentativa seguinte. O ponto de entrada interno exige a credencial do Vault `truckbox_route_worker_v2`. `route_runtime.worker_url` identifica o ponto de entrada no mesmo projeto. A chave de roteamento e o prazo `HERE_ROUTE_RETENTION_HOURS` ficam nas configurações da função Edge.

A função `truckbox-trip-v1` versão 7 e as migrações de monitoramento, revisões, validação e agendamento estão no Supabase. O monitor acompanha o GPS em modo de observação. A ativação das chamadas automáticas para o rodotrem atual aguarda a confirmação do contrato, da altura, da largura e do PBTC.

## APK e atualização preservando os dados

O alvo de compilação é `:multimediaNext:assembleHomologRelease`. O pacote continua `br.com.truckbox.multimedia.next.gps.consumo.tempo`, com `versionCode 10`. Os nomes dos armazenamentos de Cloud, GPS, preferências e fila permanecem os da 0.2.6. A cartografia usa um armazenamento próprio.

Assine o APK de release com o keystore original em um ambiente autorizado. A verificação com `apksigner verify --print-certs` deve retornar o certificado SHA-256 `3ab267aee6aaa5c3e32afa446487836a8fe8a5a7143315fdad19a9c2c8734f90`, igual ao APK de referência 0.2.6. Confira o pacote e o `versionCode` com `aapt2 dump badging`. Valide a instalação por cima com `adb install -r` em homologação e confira que os acessos Cloud e GPS, o ID da central, a fila e as preferências seguem operantes.

O APK 0.2.7 foi compilado e aguarda a chave de assinatura original. A cópia 0.2.6 no GitHub permite verificar o certificado público. [APK de referência 0.2.6](https://github.com/rbasniak1989-lab/Truckbox/blob/6afa083ab89facb4cb34897332be4a6e5ff6828e/multimediaNext/releases/v0.2.6/TruckBox-Multimidia-0.2.6.apk)

## Validação executada em 29/11/2026

- Android compilou o APK de release e o pacote de testes instrumentados. Os 121 testes JVM/Robolectric passaram. O lint registrou zero erros e 18 avisos. Foram conferidos o pacote, a versão, o alinhamento e o conteúdo do APK.
- A suíte Cloud passou 46 testes automatizados. A simulação usou Postgres isolado e respostas HERE controladas. Os cenários cobriram condução em rota, desvio de curta duração, distâncias abaixo e acima do limiar, posto, lacunas, GPS duplicado ou atrasado, três caminhões, 429, vias obrigatórias, interdição, histórico e preservação da viagem.
- A falha e o retorno da internet foram exercitados no coordenador da Multimídia. Os dois estilos públicos do OpenFreeMap responderam. A renderização dos blocos em cache, a indisponibilidade do provedor na central e as medições de memória, fluidez e atualização do APK permanecem para homologação na central de 13 polegadas.
- O teste da migração de abastecimento usou a mesma função implantada. A simulação recuperou o tanque após a lacuna de telemetria e rejeitou uma referência fora da faixa de deslocamento. A definição em produção permaneceu com MD5 `cc969ebff766059c26c16495f68851f5`.
- A reprodução usou as amostras reais de Pitanga e o traçado da revisão vinculada. O desvio confirmou às 05h58min22s e a posição voltou ao corredor às 07h00min24s (horário de Brasília). O PID 250 e as projeções permaneceram separados por revisão nos testes de validação.
- Os sete horizontes de 50 km da prévia no intervalo pós-desvio apresentaram diferença de 1,81% a 3,18% entre a distância cartográfica e a referência do hodômetro. A diferença de escala entre o comprimento HERE e a soma dos segmentos da geometria foi de 0,364% em módulo. A origem física da diferença no hodômetro continua em investigação. A cobertura GPS de 57,67% a 81,57% deixou esses resultados abaixo do limiar de reprocessamento. Os registros originais foram preservados. No teste controlado com cobertura comprovada, o validador usou PID 250, recuperou a avaliação com 71,64 L previstos e 72,12 L medidos e arquivou o resultado anterior.
- Quatro horizontes de 50 km iniciados entre 09h04 e 09h36 de Brasília foram reprocessados no Supabase com cobertura GPS de 100% e PID 250 contínuo. As previsões excederam o consumo observado em 4,61%, 9,82%, 15,82% e 16,12%. As quatro janelas são da mesma viagem e contam como uma viagem independente para a confiança.
- Na verificação inicial em produção, o monitor completou 31 execuções com zero falhas e zero requisições adicionais à HERE. O serviço de rotas respondeu ao teste de saúde, e os endpoints rejeitaram acessos sem credencial. A revisão automática de execução bloqueou o teste autenticado do worker em produção por ele poder abrir uma tentativa de recálculo. A prova completa em campo depende da ativação autorizada.

## Rollback

1. Desative `automatic_enabled` por caminhão. Para pausar também a detecção, desative `monitor_enabled` e pause o agendamento `truckbox-route-monitor-v2`. As rotas publicadas e o histórico continuam consultáveis.
2. Na central, selecione **Traçado simplificado** em **Configurações → Tela e aparência → Cartografia** para voltar ao desenho local.
3. Para reverter o código Android mantendo os dados, use o código do APK 0.2.6 com um `versionCode` superior ao instalado e assine com o mesmo certificado. Instale por cima em homologação e confirme a retenção das credenciais e da fila.
4. Para reverter o backend, use o roteiro em `backend-proposal/v1/supabase/rollback/README.md`. Preserve a migração `truckbox_tank_refuel_stationary_telemetry_gap` e as tabelas de auditoria.
