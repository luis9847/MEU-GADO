# Recuperação segura — Meu Gado

## Estado desta proposta

A rotina diária de backup continua com agendamento e geração originais. Esta branch remove a opção antiga de importação acoplada ao backup e adiciona um fluxo manual de **pré-validação**. Não é uma restauração e não importa SQL. Nenhuma execução foi solicitada.

- Produção (nunca destino): `eghqluvfvawiynzobaza`.
- Destino exclusivo: `aclnxiopmlaolvnwqjce` (meu-gado-testes).
- Segredo de destino: `RESTORE_TEST_DB_URL`, Session pooler, porta 5432.
- Backup conhecido: execução 52510342520 (29/12/2026), com artefato criptografado.
- Nunca registrar URIs, credenciais, SQL de backup ou dados de clientes nos logs.

## Próxima etapa após revisão e autorização

O fluxo `supabase-restore-preflight.yml` valida a origem de um backup oficial bem-sucedido da main, SHA-256, descriptografia, estrutura do tar (sem extração), destino exato, TLS com verificação de certificado e conexão somente leitura a um PostgreSQL 17 vazio, sem usuários, arquivos de Storage ou extensões de chamadas externas. Se o certificado do pooler não for verificável pelo CA do runner, a operação falha; não desabilitar TLS para contornar.

Para permitir execução manual de um novo workflow no GitHub, ele deverá estar disponível na branch padrão; isso exige aprovação separada. O fluxo não recebe `SUPABASE_DB_URL` e não pode executar uma restauração. O arquivo temporário descriptografado é removido pelo contexto temporário; o artefato criptografado é removido no encerramento do job.

## Requisitos para uma futura restauração real (não implementada nesta branch)

1. Inspecionar a estrutura e os scripts do dump em ambiente descartável de acesso restrito, sem rede de saída. Não copiar credenciais, sessões, tokens, dados de clientes ou registros de faturamento para um ambiente publicamente acessível. Avaliar a estratégia de cópia sanitizada ou teste offline completo.
2. Demonstrar que cron, pg_net, webhooks, integrações, e-mails e pagamentos reais permanecem inativos, inclusive durante a importação. Não ligar chaves de produção.
3. Revisar roles.sql, schema.sql e data.sql, extensões, permissões, comandos externos, privilégios padrão e compatibilidade; decidir a ordem e escopo da importação, sem assumir que contagem de tabelas prova recuperação.
4. Autorizar separadamente uma execução controlada no destino confirmado. Comparar estrutura, contagens com o momento do backup, RLS, relacionamentos, integridade e fluxos sintéticos. Verificar separadamente Storage, Auth, funções de backend e configuração.
5. Registrar resultado e tempo de recuperação, usando apenas totais e indicadores técnicos, e definir descarte seguro do ambiente e dos dados temporários.

Referência: https://supabase.com/docs/guides/self-hosting/restore-from-platform
