# Isolamento de fazendas — candidato para revisão

Auditoria somente leitura em 30/12/2026. A produção e o projeto de testes não recebem esta proposta.
O SQL não pertence à pasta de migrações automática. Aprovação e ensaio sobre o esquema integral são necessários antes da aplicação.

## Achados
- Todas as 32 tabelas públicas têm RLS; 101 políticas consultadas, com uma view security_invoker.
- A edição direta de farms permite UPDATE de owner_id; o teste reproduz a troca do proprietário por um gerente fictício com as regras atuais selecionadas.
- farm_archive_access pode ser invocada por usuário autenticado e retornar o estado não arquivado de fazenda sem vínculo. O candidato exige vínculo ativo (ou proprietário canônico / administração com verificação existente).
- feeding_plans e farm_management_tasks possuíam FK simples de lot_id. Os agregados de inconsistências e de titularidade retornaram zero. O candidato usa FKs compostas e conserva a ação de exclusão (NO ACTION / SET NULL lot_id).
- O frontend envia campos explícitos do perfil na interface, mas o adaptador usa update(data); a proteção decisiva deve estar no servidor.
- 12 funções públicas SECURITY DEFINER são sinalizadas pelo Advisor. Não revogar todas indiscriminadamente: analisar autorização e teste de cada RPC, convites, exclusão, papéis e chamadas legítimas. A função de arquivamento foi abordada neste pacote.

## Escopo de validação
Fixture com dois clientes fictícios e papéis simulados, regras e funções selecionadas a partir do catálogo, em PostgreSQL 17 descartável sem credenciais dos bancos hospedados. Não é réplica integral do Supabase: Auth HTTP, Storage, planos, rotinas de pagamento, sincronização offline, outras RPCs e concorrência ainda precisam de testes próprios. A mudança impede transferência de proprietário diretamente por usuários autenticados; transferência futura deve ser processo explícito auditado. A mudança de acesso pode impedir leitura do próprio vínculo inativo pelo usuário removido; validar experiência do aplicativo antes de aprovar. O SQL usa transação e timeout, mas adicionar/validar chaves estrangeiras exige planejamento de janela e novo diagnóstico de inconsistências.
