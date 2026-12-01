# Planos e testes gratuitos

Acesso comercial por fazenda, administrado manualmente em `/admin` → Planos.

- Essencial: R$90/mês, R$900/ano, até 150 animais ativos.
- Completo: R$130/mês, R$1380/ano; também pode ser escolhido por fazendas menores.
- Teste gratuito: plano selecionado, com validade opcional. Não gera cobrança nem conversão automática.
- Situações: aguardando liberação, assinatura liberada, teste gratuito, suspenso.
- Validade: até o fim do dia escolhido no fuso do navegador administrativo; armazenada como instante UTC.
- Assinaturas pagas (`active`) têm 48 horas de tolerância após o vencimento. Depois, o uso é bloqueado, mantendo renovação e dados preservados. Testes gratuitos continuam encerrando na data configurada.
- Mercado Pago confirma pagamentos no servidor; Pix é pagamento único e cartão permite renovação automática. A data paga não é alterada pela tolerância.

## Transição

A migração preserva as fazendas existentes com acesso Completo anterior (`legacy`). O administrador deve configurar cada uma. Essa situação de transição não pode ser concedida pela interface ou RPC. Fazendas novas começam automaticamente com 30 dias grátis do plano Completo, contados da criação da fazenda no servidor, sem cartão e sem aprovação do admin. A migração não altera fazendas existentes, inclusive pagas, suspensas e testes anteriores. Ao vencer, o teste impede novos registros; dados ficam preservados para contratação. O teste não gera contrato ou cobrança.

## Proteção

A tabela de assinatura é somente leitura para clientes. Apenas RPC administrativa com verificação de administrador e de MFA (quando cadastrado) muda acesso, exige revisão atual e grava auditoria. Não se usa user_metadata para autorização. Funções privilegiadas ficam no schema privado, com verificações de identidade, privilégios explícitos e search_path vazio.

Triggers verificam liberação e vencimento em cada alteração, inclusive replay offline e RPCs existentes. O limite de animais é serializado por lock da assinatura antes da contagem e inclui cadastro, reativação e restauração da lixeira. Gastos e tabelas de planejamento recebem política restritiva adicional. As políticas de isolamento e papéis existentes são preservadas.

Desempenho e exportações gerados no navegador são controles de produto na interface; os dados básicos de pesagem continuam pertencendo ao cliente e não são confidenciais perante ele. O histórico já armazenado num aparelho offline não pode ser apagado remotamente; permissões novas são revalidadas no servidor na sincronização. Entradas rejeitadas ficam na fila com erro para revisão.

O registro de alimentação não cria mais uma despesa automaticamente; a compra deve ser registrada em Gastos, conforme a regra comercial já definida.

## Verificação

- `TZ=America/Sao_Paulo node --test tests/plans.test.cjs tests/weight-metrics.test.cjs tests/feeding-planner.test.cjs`
- `tests/plans-rls.sql` no banco de destino, com todos os dados de teste revertidos. Usa identidades/fazendas temporárias e o administrador existente para simular papéis com JWT local à transação, sem criar sessões de login.
- `CHROMIUM_PATH=/caminho/chromium node tests/plans-browser.cjs`: interface real com transporte simulado, desktop e celular. Cobre salvar teste datado/sem data, suspender, Essencial anual, filtros, bloqueio de páginas premium, expiração e preservação de fila (suite Node).
- Fluxo real autenticado no navegador com a conta do proprietário não foi executado; autorização no banco e interface no navegador foram verificados separadamente.

Migração: `supabase/migrations/20261103170000_farm_plans.sql`. Implantar a migração antes dos arquivos de frontend. Para reverter a interface, restaurar o commit anterior; para reverter regras comerciais, remover apenas os triggers `mg_plan_write_guard` e as políticas `mg_complete_guard` adicionados por esta migração, preservando os registros de assinatura e auditoria. Não remover políticas de isolamento anteriores.

## Exclusão de fazendas

Admin → Clientes e fazendas → Detalhes → Excluir fazenda. Exige nome exato e validação administrativa com MFA, quando configurada. Exclui registros operacionais e mantém a conta do usuário e outras fazendas. Fazendas com qualquer histórico de contratação devem ser arquivadas, preservando cobranças e pagamentos. Toda exclusão é auditada com o nome da fazenda.

Verificação adicional: `tests/admin-delete-grace-rls.sql` (rollback) e `tests/plans.test.cjs`.
