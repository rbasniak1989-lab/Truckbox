# Rollback do roteamento TruckBox

No projeto da TruckBox, execute `truckbox_routing_and_forecast.sql` para pausar o monitor, suspender a vinculação automática e restaurar os leitores e o avaliador anteriores. O script mantém as associações de rota atuais, os registros de GPS, as revisões, as previsões, as avaliações e a função de tanque. Confira a saúde da Edge e a consulta à viagem ativa após a execução.

Se o problema estiver na função Edge, use a origem do deploy anterior no commit `97f058b`. O ponto de entrada é `backend-proposal/v1/supabase/functions/truckbox-trip-v1/index.ts` e os arquivos relativos são `cloud/driver-trip.ts`, `cloud/truck-route.ts` e `cloud/security.ts` sob `backend-proposal/v1`. Publique somente `truckbox-trip-v1` no projeto correto, mantendo o modo de autenticação anterior. Confirme o endpoint `/health` e a rejeição de uma consulta sem credenciais. As outras funções Edge continuam com seus próprios ciclos de publicação.

Para voltar à versão do Android anterior preservando os dados, compile o código da 0.2.6, incremente o `versionCode` acima do instalado e use o keystore original. A preferência **Traçado simplificado** permite suspender a cartografia na 0.2.7 sem trocar o APK.
