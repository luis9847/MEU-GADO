# Roteiro de restauração isolada — autorização obrigatória

Este roteiro prepara uma recuperação de banco PostgreSQL/Supabase em instância descartável. Não é uma autorização para importar dados reais. A produção, a main, o ambiente hospedado de testes e as rotinas de backup não devem ser alterados.

## Gates anteriores à importação real

- Autorização explícita e específica para o artefato selecionado, destino efêmero e tratamento temporário de dados.
- Conferir origem, validade, checksum e estrutura do backup; confirmar a comparação estática com os schemas gerenciados.
- Usar imagens oficiais previamente verificadas, fixadas por digest, e inicializar Auth/Storage/Realtime antes de fornecer qualquer material real. Encerrar os serviços e verificar que nenhum ficou ativo.
- Ambiente descartável sem rede externa, sem portas publicadas, sem volumes de host sensíveis, sem Docker socket dentro dos containers; dados e arquivos descriptografados em tmpfs. Credenciais fictícias e limites de CPU, memória, processos e duração. Nunca fornecer URL ou chave de produção/testes.
- Bloquear cron, pg_net e integrações. O perfil sem preload de pg_net pode impedir a instalação. O perfil alternativo em ensaio mantém a rede bloqueada e direciona o worker pg_net exclusivamente a um banco fictício vazio, separado do destino; verificar identidade do worker antes e depois de instalar a extensão. Se uma extensão necessária não puder ser instalada com execução externa bloqueada, interromper e revisar o perfil de isolamento; não reativar automaticamente.
- Revisar comandos que alteram privilégios, configurações de sessão, funções SECURITY DEFINER, triggers e possíveis comunicações externas. Ausência de um indicador sintático não prova ausência de risco.

## Sequência proposta (após autorização)

1. Verificar isolamento e identidade do destino antes de executar qualquer SQL. Preparar extensões e estruturas gerenciadas compatíveis sem ativar serviços externos. Reavaliar segurança se houver mudança de imagem.
2. Revisar roles.sql, schema.sql e data.sql sem imprimir dados, SQL ou segredos. Resetar privilégios padrão amplos do ambiente de destino de acordo com a documentação oficial antes de aplicar o dump.
3. Restaurar dentro de transação única, com ON_ERROR_STOP, usando socket local. Caso seja necessário session_replication_role=replica para evitar efeitos de triggers na carga, limitar à importação e retornar imediatamente a origin. A configuração também suspende checagens de FK; por isso convalidated isoladamente não basta.
4. Comparar contagens por tabela internamente (sem publicar contagens de registros), relacionamentos por consultas anti-join (inclusive FKs compostas e semântica de NULL), índices, constraints, sequências, RLS, permissões, triggers e funções. Se houver divergência ou erro, interromper, não disponibilizar o destino e descartá-lo.
5. Validar acesso por identidades e dados sintéticos, sem iniciar Auth, Storage, Realtime, SMTP, Edge Functions, webhooks ou aplicação contra dados reais.
6. Descartar containers/volumes e arquivos temporários. Não publicar artefatos descriptografados, logs SQL ou detalhes identificadores. Registrar apenas resultado agregado e pendências.
7. Avaliar em separado objetos binários Storage, configuração Auth, configurações e segredos externos, funções Edge, backup de vetores e consistência entre dumps. O ensaio de SQL não é uma certificação de recuperação integral.

## Ensaio deste roteiro

O script scripts/recovery_restore_guard.sh usa somente material fictício e rejeita argumentos, URLs e credenciais. A versão real não está habilitada. O objetivo do ensaio é verificar default privileges, supressão de trigger, detecção de órfão após replica, retomada de trigger, RLS e rollback. A validação de todas as FKs reais e a execução semântica do dump ainda precisam de autorização e implementação específica.

Referências: https://supabase.com/docs/guides/self-hosting/restore-from-platform ; https://www.postgresql.org/docs/17/runtime-config-client.html

## Resultado do ensaio fictício

O perfil sem preload de pg_net não permitiu criar a extensão. A tentativa de direcionar o worker a um banco criado depois da inicialização não confirmou a sua identidade e foi bloqueada. O perfil final usa o banco template1 exclusivamente como quarentena no container descartável, com catálogo net ausente, rede none, sem serviços de aplicação iniciados durante a carga e cron.launch_active_jobs off. A identidade do worker foi verificada antes e após criar pg_net e pg_cron em transações revertidas. Não enviar solicitações nem agendar tarefas. Os testes de privilégios, replica/origin, órfãos, FK, índices, sequências, RLS e rollback com dados fictícios passaram; descarte confirmado. Repetir todos os gates antes de qualquer importação real. A implementação de inspeção de todas as FKs, de efeitos de funções e de verificação semântica do backup real permanece pendente de autorização específica; este resultado não certifica a recuperação integral.
