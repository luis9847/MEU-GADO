# Preparação da restauração controlada — 30/12/2026

## Decisão de segurança

Pré-validação aprovada: execução [52735430125](https://github.com/luis9847/MEU-GADO/actions/runs/52735430125). Backup 52510342520, válido até 28/01/2027. O ambiente hospedado meu-gado-testes (aclnxiopmlaolvnwqjce) permanece vazio. Não importar dados reais nele enquanto exposição, permissões e integrações não forem isoladas e revisadas.

## Etapa atual (sem importação)

Inventariar o dump criptografado em runner efêmero usando apenas o segredo de criptografia. Verificar SHA-256, estrutura tar e reconhecer grupos de COPY e indicadores nas definições SQL. Nenhuma conexão ao Supabase e nenhum SQL executado nesta etapa. Não exibir nomes de tabelas, contagens de clientes, comandos, valores ou segredos em logs; não publicar artefatos descriptografados. Os indicadores são heurísticos, não um analisador SQL completo. Não autorizar importação automática mesmo se todos os indicadores estiverem ausentes.

## Etapa de restauração real — exige autorização separada

1. Preparar uma instância Supabase/PostgreSQL 17 descartável usando imagem oficial e versão/digest compatíveis, com as estruturas gerenciadas de Auth e Storage inicializadas; validar primeiro com dados sintéticos. Não fornecer credenciais de nenhum projeto hospedado. Pré-carregar imagens antes de desconectar a rede. A execução com o dump real deve ocorrer em ambiente efêmero sem portas publicadas, sem rede de saída, sem socket Docker exposto aos processos SQL, sem volumes de host sensíveis, sem serviços Auth/Storage/Edge Functions/SMTP/webhooks ativos. Definir limite de tempo e de recursos.
2. Revisar roles.sql, schema.sql e data.sql em ambiente restrito; analisar extensões, roles, privilégios, comandos psql, funções, triggers, cron, referências externas e objetos gerenciados. Não aplicar roles ou extensões indiscriminadamente: resolver conflitos com a configuração inicial de Supabase. Nenhum comando que conecte a outro banco deve ser permitido. A ausência de rede é proteção adicional, não substituto da revisão.
3. Validar a integridade novamente imediatamente antes da importação. Importar na ordem compatível com documentação oficial e a revisão, com psql ON_ERROR_STOP e transação quando possível; abortar ao primeiro erro e descartar a instância. Nunca usar SUPABASE_DB_URL ou RESTORE_TEST_DB_URL. Não desabilitar segurança do ambiente hospedado.
4. Comparar contagens por tabela calculadas do dump (sem publicar números de clientes) com o banco restaurado, verificar constraints, índices, sequências, RLS, relacionamentos, e testes de acesso com dados sintéticos; registrar apenas totais técnicos, divergências e tempo de execução. Não publicar logs brutos de psql nem dados.
5. Descartar o ambiente, volumes e arquivos temporários. Não apontar Vercel ou aplicativo ao banco de recuperação. Manter meu-gado-testes vazio até haver uma estratégia de dados sanitizados.
6. Verificar separadamente escopo do backup: objetos binários do Storage, funções Edge, configurações e segredos de Auth e integrações, políticas/triggers personalizados dos schemas gerenciados, cron e tabelas excluídas. O fluxo atual usa três dumps separados, não garante snapshot único; revisar consistência conjunta. O comando atual usa supabase@latest; a versão CLI e as opções precisam ser auditadas e fixadas antes de mexer no fluxo diário. Não declarar recuperação integral apenas por conseguir importar SQL.

Referências oficiais:
- https://supabase.com/docs/guides/self-hosting/restore-from-platform
- https://supabase.com/docs/guides/platform/ssl-enforcement

Nenhuma alteração ao banco oficial, ao banco de testes, à main ou ao backup diário nesta etapa.

## Resultado da inspeção em 30/12/2026

Execução [52736098359](https://github.com/luis9847/MEU-GADO/actions/runs/52736098359) aprovada. Três testes fictícios aprovados. Blocos COPY com linhas em public, auth e outros schemas; storage apresentou blocos vazios; vault não identificado. Indicadores de extensões, funções/triggers, RLS, roles/privilégios e possíveis referências externas presentes. Nenhum indicador de programa/foreign ou metacomando psql inesperado detectado; isso não prova ausência. Nenhum dado, SQL ou contagem individual de clientes divulgado. Próxima ação: preparar e verificar a instância descartável com dados sintéticos antes de autorizar importação real.

## Simulação sintética — 30/12/2026

[Execução 52736741412](https://github.com/luis9847/MEU-GADO/actions/runs/52736741412) aprovada. Dois containers PostgreSQL 17.12 Debian, imagem oficial postgres@sha256:00bac32e99d4924150fa2a55aa5ae7ef0cea493b04f9484af55219ca20152a57, sem rede, sem portas, sem bind mounts e com dados em tmpfs. Gerados dumps sintéticos de schema/data e roles fictícios; checksum, importação transacional, contagens/conteúdo, índices, FK, sequência, RLS, acesso indevido entre fazendas, rollback em falha e descarte confirmados. Nenhum segredo de projeto e nenhum dado real utilizados. Este ensaio usa PostgreSQL oficial genérico e não testa schemas gerenciados nem extensões específicas do Supabase. A próxima etapa deve preparar e validar a base Supabase compatível e revisar o SQL real antes de autorizar a restauração offline; manter os bancos hospedados intactos. Para repetibilidade, usar o digest registrado após confirmar a imagem.

## Compatibilidade da instância Supabase — 30/12/2026

Consulta exclusivamente ao catálogo oficial confirmou Postgres 17.6.1.166 e oito extensões (sem dados de clientes). Execução [52738637791](https://github.com/luis9847/MEU-GADO/actions/runs/52738637791) aprovada depois de duas tentativas de bootstrap sem prontidão; corrigidos socket local e teste de prontidão efetiva. Imagem oficial supabase/postgres:17.6.1.166, digest supabase/postgres@sha256:b3bfedb107413abb3b8cb0d0874b0414a1dceb3d55bc0c778de6ad22d1f7dc86. Rede none, sem portas e dados em tmpfs, cron.launch_active_jobs off. As oito versões das extensões estão disponíveis; btree_gist foi instalado apenas no ambiente descartável; pg_cron e pg_net não instalados/ativados. Teste de auth.uid e RLS fictício aprovado; descarte confirmado. Comparação de nomes e tipos de colunas: Auth 27 esperadas, 5 presentes, 2 iguais, 22 ausentes e 3 divergentes; Storage 10 esperadas, nenhuma presente; Realtime 3 esperadas, nenhuma presente. A imagem do banco é utilizável, mas as migrações dos serviços gerenciados ainda não foram executadas. Próximo passo: preparar migrações oficiais de Auth/Storage/Realtime em ambiente sem rede externa, verificar compatibilidade com a estrutura efetiva do dump antes de qualquer importação real. Nenhum backup real importado. Não declarar recuperação integral nem autorizar restauração até resolver divergências. Referência: https://supabase.com/docs/guides/self-hosting/restore-from-platform
