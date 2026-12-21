const { Pool } = require('pg');
const { createApp, migrate } = require('./app');
const { createPluggy } = require('./pluggy');
const { createMetaClient, createSignup } = require('./whatsapp/meta');
const { createExtractor } = require('./whatsapp/extract');
const { createAi } = require('./ai');
const { createTranscriber } = require('./whatsapp/transcribe');
const { createRevenueCat } = require('./billing');
const { transportFromEnv } = require('./email/transport');

const databaseUrl = process.env.DATABASE_URL;
if (!databaseUrl) {
  console.error('DATABASE_URL não definido');
  process.exit(1);
}

const pool = new Pool({
  connectionString: databaseUrl,
  // Conexão interna do Render não usa SSL; a externa exige.
  ssl: process.env.DATABASE_SSL === 'true' ? { rejectUnauthorized: false } : false,
});

const allowedOrigins = (process.env.ALLOWED_ORIGINS ??
  'https://ivoalexandre86-bit.github.io')
  .split(',')
  .map((s) => s.trim())
  .filter(Boolean);

/// Lançamentos pelo WhatsApp: precisa do segredo do app da Meta, do token de
/// verificação do webhook e da chave do Claude. O número do bot vem do
/// Cadastro incorporado (salvo no banco) ou de WHATSAPP_TOKEN +
/// WHATSAPP_PHONE_NUMBER_ID. A chave da OpenAI é opcional (habilita áudio).
function whatsAppFromEnv(env) {
  const config = {
    verifyToken: env.WHATSAPP_VERIFY_TOKEN,
    appSecret: env.WHATSAPP_APP_SECRET,
    botNumber: env.WHATSAPP_BOT_NUMBER,
  };
  if (!config.verifyToken || !config.appSecret || !env.ANTHROPIC_API_KEY) {
    return { config };
  }
  const fromEnv = env.WHATSAPP_TOKEN && env.WHATSAPP_PHONE_NUMBER_ID;
  if (fromEnv) console.log('WhatsApp ativo' + (env.OPENAI_API_KEY ? ' (com áudio)' : ''));
  return {
    config,
    createMeta: createMetaClient,
    signup: createSignup({
      appId: env.WHATSAPP_APP_ID || '1624966215848250',
      appSecret: config.appSecret,
    }),
    meta: fromEnv
      ? createMetaClient({
          token: env.WHATSAPP_TOKEN,
          phoneNumberId: env.WHATSAPP_PHONE_NUMBER_ID,
          wabaId: env.WHATSAPP_WABA_ID || undefined,
        })
      : undefined,
    extract: createExtractor({
      apiKey: env.ANTHROPIC_API_KEY,
      model: env.ANTHROPIC_MODEL || undefined,
      mediaModel: env.ANTHROPIC_MEDIA_MODEL || undefined,
    }),
    // Lembretes diários: fora da janela de 24h a Meta exige um modelo
    // aprovado (nome em WHATSAPP_REMINDER_TEMPLATE, um parâmetro no corpo).
    startReminders: env.WHATSAPP_REMINDERS !== 'false',
    reminderTemplate: env.WHATSAPP_REMINDER_TEMPLATE || undefined,
    // Lembrete de boleto com botões Pagar agora / Já paguei (modelo com 3
    // parâmetros: descrição, valor, vencimento; 2 botões de resposta rápida).
    boletoTemplate: env.WHATSAPP_BOLETO_TEMPLATE || undefined,
    inviteTemplate: env.WHATSAPP_INVITE_TEMPLATE || undefined,
    appUrl: env.APP_URL || undefined,
    // Página de pagamento e retorno do Open Finance.
    publicUrl: env.PUBLIC_API_URL || env.RENDER_EXTERNAL_URL || undefined,
    // Pagamento do Pix do boleto pelo Open Finance: precisa que a Pluggy
    // libere a iniciação de pagamentos para o cliente.
    payments: {
      enabled: env.PLUGGY_PAYMENTS === 'true',
      sandbox: env.PLUGGY_PAYMENTS_SANDBOX === 'true',
    },
    monthlyLimit: Number(env.WHATSAPP_MONTHLY_LIMIT) || undefined,
    freeMonthlyLimit: Number(env.WHATSAPP_FREE_MONTHLY_LIMIT) || undefined,
    transcribe: env.OPENAI_API_KEY
      ? createTranscriber({ apiKey: env.OPENAI_API_KEY })
      : undefined,
  };
}

// Aviso opcional ao dono (WhatsApp) quando há clientes em versão desatualizada.
// Liga definindo VERSION_WATCH_WHATSAPP com o número que recebe o resumo. Sem
// ele, a rotina só registra em log e expõe /admin/stale-clients.
function versionNotify(env) {
  const to = env.VERSION_WATCH_WHATSAPP;
  if (!to || !env.WHATSAPP_TOKEN || !env.WHATSAPP_PHONE_NUMBER_ID) {
    return undefined;
  }
  const meta = createMetaClient({
    token: env.WHATSAPP_TOKEN,
    phoneNumberId: env.WHATSAPP_PHONE_NUMBER_ID,
    wabaId: env.WHATSAPP_WABA_ID || undefined,
  });
  return (current, stale) => {
    const lines = stale
      .slice(0, 20)
      .map((s) => `• ${s.name} — ${s.platform} ${s.build_id}`)
      .join('\n');
    const extra = stale.length > 20 ? `\n… e mais ${stale.length - 20}` : '';
    return meta.sendText(
      to,
      `Finanças: ${stale.length} usuário(s) em versão desatualizada ` +
        `(atual ${current}):\n${lines}${extra}`,
    );
  };
}

migrate(pool)
  .then(() => {
    const app = createApp({
      pool,
      jwtSecret: process.env.JWT_SECRET,
      allowedOrigins,
      // Open Finance: ativo quando as credenciais da Pluggy estão definidas.
      pluggy:
        process.env.PLUGGY_CLIENT_ID && process.env.PLUGGY_CLIENT_SECRET
          ? createPluggy({
              clientId: process.env.PLUGGY_CLIENT_ID,
              clientSecret: process.env.PLUGGY_CLIENT_SECRET,
            })
          : null,
      whatsapp: whatsAppFromEnv(process.env),
      // Webhook da Pluggy e varredura periódica das conexões (sincronização
      // automática). O Render define RENDER_EXTERNAL_URL sozinho.
      publicUrl: process.env.PUBLIC_API_URL || process.env.RENDER_EXTERNAL_URL || undefined,
      startOpenFinanceSync: process.env.OPENFINANCE_AUTO_SYNC !== 'false',
      // Cadastro aberto para o app nas lojas; OPEN_SIGNUP=false fecha.
      openSignup: process.env.OPEN_SIGNUP !== 'false',
      // Assinaturas das lojas pelo RevenueCat (chave secreta da API v1 e o
      // valor do cabeçalho Authorization configurado no webhook).
      revenuecat: process.env.REVENUECAT_SECRET_KEY
        ? createRevenueCat({ secretKey: process.env.REVENUECAT_SECRET_KEY })
        : null,
      revenuecatWebhookAuth: process.env.REVENUECAT_WEBHOOK_AUTH,
      // Preço mensal de cada plano (centavos), para o MRR do painel.
      prices: {
        basico: Number(process.env.PRICE_BASICO_CENTS) || 999,
        premium: Number(process.env.PRICE_PREMIUM_CENTS) || 1999,
      },
      // IA no app (comprovante por foto e assistente): mesma chave do
      // WhatsApp.
      ai: process.env.ANTHROPIC_API_KEY
        ? createAi({
            apiKey: process.env.ANTHROPIC_API_KEY,
            model: process.env.ANTHROPIC_ASSISTANT_MODEL || undefined,
            extract: createExtractor({
              apiKey: process.env.ANTHROPIC_API_KEY,
              model: process.env.ANTHROPIC_MODEL || undefined,
              mediaModel: process.env.ANTHROPIC_MEDIA_MODEL || undefined,
            }),
            // Lançar por áudio no app: mesma transcrição do WhatsApp.
            transcribe: process.env.OPENAI_API_KEY
              ? createTranscriber({ apiKey: process.env.OPENAI_API_KEY })
              : undefined,
          })
        : null,
      // Lembretes de fatura por e-mail (EMAIL_TRANSPORT, ver email/transport.js).
      email: {
        transport: transportFromEnv(process.env),
        appUrl: process.env.APP_URL || undefined,
        publicUrl: process.env.PUBLIC_API_URL || process.env.RENDER_EXTERNAL_URL || undefined,
        startJob: process.env.EMAIL_REMINDERS !== 'false',
      },
      // Rotina de versão: registra o BUILD_ID de cada cliente e lista quem
      // está desatualizado (ver version_watch.js e /admin/stale-clients).
      version: {
        buildUrl:
          process.env.VERSION_BUILD_URL ||
          'https://ivoalexandre86-bit.github.io/financas-app/build-id.txt',
        startJob: process.env.VERSION_WATCH !== 'false',
        notify: versionNotify(process.env),
      },
    });
    app.set('trust proxy', 1);
    const port = Number(process.env.PORT ?? 3000);
    app.listen(port, () => console.log(`API ouvindo na porta ${port}`));
  })
  .catch((e) => {
    console.error('Falha ao iniciar:', e);
    process.exit(1);
  });
