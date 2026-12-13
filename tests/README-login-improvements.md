# Login e Google

Formulários nativos com campos username/current-password e envio único pelo submit.
Nenhuma senha é gravada pelo aplicativo: o gerenciador do aparelho decide se oferece salvamento.
A sessão do Supabase mantém a escolha existente (persistente ou apenas na sessão).

Google ainda depende da configuração externa; o botão só aparece se /auth/v1/settings retornar external.google=true.
Antes de ativar em produção:
- No Google Auth Platform configurar marca, público, escopos básicos openid/email/profile e cliente OAuth Web.
- Origem autorizada: https://www.sistemameugado.com.br
- Callback Google: https://eghqluvfvawiynzobaza.supabase.co/auth/v1/callback
- Inserir Client ID e Client Secret no provedor Google do Supabase (nunca no repositório ou frontend).
- Autorizar retorno https://www.sistemameugado.com.br/ no Supabase.
- Validar conta existente do mesmo e-mail, manutenção do vínculo à fazenda, MFA, conta nova e consentimento/cadastro, retorno no app Android, cancelamento e logout.

Testes locais: node --test tests/login-persistence.test.cjs; tests/auth-feedback-browser.cjs e tests/google-login-browser.cjs com Playwright/Chromium.
Os testes de Google usam doubles; não houve autenticação real com Google nem alteração do provedor.
