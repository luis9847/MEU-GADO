# Primeiros passos e revisão de acesso — 29/12/2026

## Implementado

- Guia no início do painel: propriedade, lote, animal e pesagem, usando os dados carregados pelos fluxos existentes.
- Progresso por fazenda; minimizar/retomar por usuário e fazenda. Nenhum cadastro é criado automaticamente. Lotes continuam opcionais.
- Guia disponível a proprietário/gerente com escrita liberada. Não interfere nas permissões do banco.
- Diagnóstico local em Ajuda: últimos 20 códigos desta sessão, com áreas e categorias permitidas. Não armazena mensagens, parâmetros, identificadores, formulários, senhas ou dados dos animais no relatório. Não há envio automático nem monitoramento centralizado.
- Cache do painel atualizado para v58.

## Verificação

- `first-steps-browser.cjs`: página real com transporte fictício, carregadores reais, navegação para lote/animal/pesagem, progresso, minimizar/retomar, segunda fazenda, permissões, quatro larguras e diagnóstico limitado/redigido.
- `support-diagnostics.test.cjs`: resposta e erros originais preservados, fila offline, fallback do cache e bloqueio pelo plano.
- `customer-readiness-rls.sql`: executado no projeto eghqluvfvawiynzobaza; duas fazendas e usuários descartáveis; leitura/escrita próprias, leitura e atualização cruzadas negadas, criação e transferência cruzadas negadas, arquivamento administrativo negado a cliente. Transação revertida com ROLLBACK.
- Consulta de catálogo: 32 tabelas públicas com RLS ativado; view dairy_daily_summary com security_invoker=true. Guardas de arquivamento/plano/inadimplência são restritivas.

## Pendência concreta: backups

A rotina `.github/workflows/supabase-backup.yml` está agendada, mas os últimos resultados públicos observados estão com falha (27, 28 e 29/12). A execução #117 não gerou artefato. O resumo mostra falha na etapa de gerar backup e, depois, ausência de arquivos para upload.

Execução observada: https://github.com/luis9847/MEU-GADO/actions/runs/52510342520

Os logs detalhados exigem uma sessão GitHub autenticada. Não foi identificada a causa raiz, alterada a configuração de segredos, nem executada uma restauração. Não tratar agendamento ou validação do arquivo como prova de backup/restauração operacional. Corrigir a etapa com seu erro real, obter uma execução bem-sucedida e testar recuperação em destino isolado antes de declarar a recuperação comprovada.

O advisor também sinaliza funções SECURITY DEFINER chamáveis por autenticados e proteção de senhas vazadas desativada. As funções has_farm_role/is_farm_member e as duas rotinas administrativas examinadas verificam identidade/permissão e usam search_path vazio. Este trabalho não equivale a uma auditoria exaustiva de todas as funções, perfis ou fluxos de pagamento.
