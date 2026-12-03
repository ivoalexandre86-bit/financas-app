// Leitura de lançamentos (texto, foto de cupom/comprovante ou PDF) com o
// Claude, devolvendo JSON no formato de `SCHEMA`.

const Anthropic = require('@anthropic-ai/sdk');

const nullable = (schema) => ({ anyOf: [schema, { type: 'null' }] });

/** Um lançamento lido pela IA (valor em reais). */
const ITEM = {
  type: 'object',
  additionalProperties: false,
  required: [
    'type',
    'amount',
    'description',
    'date',
    'category_id',
    'account_id',
    'card_id',
    'installments',
    'notes',
    'boleto_code',
    'pix_code',
    'merchant_name',
    'merchant_cnpj',
    'access_key',
    'line_items',
  ],
  properties: {
    type: { type: 'string', enum: ['expense', 'income'] },
    amount: { type: 'number' },
    description: { type: 'string' },
    date: { type: 'string' },
    category_id: nullable({ type: 'string' }),
    account_id: nullable({ type: 'string' }),
    card_id: nullable({ type: 'string' }),
    installments: { type: 'integer' },
    notes: { type: 'string' },
    boleto_code: nullable({ type: 'string' }),
    pix_code: nullable({ type: 'string' }),
    merchant_name: nullable({ type: 'string' }),
    merchant_cnpj: nullable({ type: 'string' }),
    access_key: nullable({ type: 'string' }),
    line_items: {
      type: 'array',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['description', 'quantity', 'total'],
        properties: {
          description: { type: 'string' },
          quantity: { type: 'number' },
          total: { type: 'number' },
        },
      },
    },
  },
};

const SCHEMA = {
  type: 'object',
  additionalProperties: false,
  required: ['is_transaction', 'reply', 'items'],
  properties: {
    is_transaction: { type: 'boolean' },
    reply: { type: 'string' },
    items: { type: 'array', items: ITEM },
  },
};

const SYSTEM = `Você registra despesas e receitas no app de finanças pessoais do usuário a partir de mensagens de WhatsApp em português do Brasil (texto, áudio transcrito, foto de cupom fiscal, nota, comprovante de Pix ou boleto pago).

Extraia os lançamentos em items. Um gasto citado, um cupom ou um comprovante viram um único item. Print de extrato, fatura ou app do banco com várias compras vira um item por compra, cada uma com a sua data (a do cabeçalho do dia, quando houver), na ordem em que aparecem. Fique de fora: pagamento de fatura, saldo, limite, totais e subtotais. IOF e tarifas que aparecem como linha própria são itens próprios. Valores em dólar: use o valor em reais mostrado.

Em cada item:
- type: "expense" para gastos/pagamentos, "income" para salário, recebimentos, Pix recebido, reembolsos.
- amount: valor total em reais, positivo (ex.: 45.9). Em cupom fiscal, use o TOTAL pago (com descontos), não a soma de itens nem o troco.
- description: curta e útil, como o usuário escreveria (ex.: "Mercado Pão de Açúcar", "Uber", "Salário"). Em cupom, use o nome do estabelecimento.
- date: AAAA-MM-DD. Use a data citada ("ontem", "dia 3", data do cupom/comprovante); sem menção, use a data de hoje informada.
- category_id: o id da categoria mais adequada da lista do usuário, do mesmo tipo (despesa/receita). null se nenhuma servir.
- card_id: id do cartão quando o usuário falar em cartão/crédito/fatura ou citar o nome de um cartão da lista; o comprovante mostrar compra no crédito também conta. Só para despesas.
- account_id: id da conta citada (débito, Pix, dinheiro, nome do banco). null se não der para saber.
- installments: número de parcelas ("em 3x", "parcelado em 10", "EM 2X" no extrato) ou 1. amount é sempre o total da compra; se só aparecer o valor da parcela ("2x de 60,57"), multiplique.
- notes: detalhes úteis que não couberam na descrição (pode ficar vazio).
- merchant_name: nome do estabelecimento como aparece no cupom/nota (nome fantasia se houver, senão a razão social) ou como o usuário falou ("no Carrefour"); null se não houver.
- merchant_cnpj: CNPJ do emitente impresso no cupom/nota (só dígitos, 14); null se não aparecer.
- access_key: a "Chave de acesso" da NFC-e/CF-e (44 dígitos, impressa perto do QR Code), só os dígitos; null se não der para ler todos com certeza.
- line_items: só em cupom ou nota com itens: cada produto com description (curta), quantity e total da linha em reais (até 60 linhas, na ordem). Nos outros casos, lista vazia.
- boleto_code e pix_code: só para conta A PAGAR (boleto, fatura de concessionária, cobrança com Pix ainda não paga; não para comprovante de pagamento). boleto_code = a linha digitável completa, só os dígitos (47 no boleto bancário, 48 em água/luz/telefone/impostos, começando com 8), copiada dígito a dígito; se não der para ler todos com certeza, null. pix_code = o texto do Pix copia e cola, se aparecer escrito (começa com 000201), exatamente como está; senão null. Também vale quando o usuário colar a linha digitável ou o Pix por texto. Nesses casos: type "expense", date = data de VENCIMENTO, amount = valor do documento, card_id null. Em qualquer outro lançamento, os dois ficam null.

Use somente ids que aparecem nas listas. Se a mensagem não for um lançamento (cumprimento, pergunta, assunto sem relação) ou não der para identificar o valor, responda is_transaction=false e escreva em reply uma resposta curta em português explicando que você registra despesas e receitas, com um exemplo ("gastei 45,90 no mercado no cartão Nubank"), e que "resumo" mostra como está o mês. Nesse caso deixe items vazio. Não responda a outros assuntos.`;

function contextText(ctx) {
  const list = (items, fmt) =>
    items.length ? items.map(fmt).join('\n') : '(nenhum)';
  return [
    `Hoje é ${ctx.today}.`,
    '',
    'Contas:',
    list(ctx.accounts, (a) => `- ${a.id}: ${a.name}${a.institution ? ` (${a.institution})` : ''}`),
    '',
    'Cartões de crédito:',
    list(
      ctx.cards,
      (c) =>
        `- ${c.id}: ${c.name}${c.bank ? ` (${c.bank})` : ''}` +
        (c.waCategories?.length
          ? ` — neste cartão use só estas categorias: ${c.waCategories.map((w) => w.categoryId).join(', ')}`
          : ''),
    ),
    '',
    'Categorias de despesa:',
    list(ctx.categories.filter((c) => c.kind === 'expense'), (c) => `- ${c.id}: ${c.name}`),
    '',
    'Categorias de receita:',
    list(ctx.categories.filter((c) => c.kind === 'income'), (c) => `- ${c.id}: ${c.name}`),
    ...(ctx.holder
      ? [
          '',
          `Quem escreve é ${ctx.holder.name}, dependente do titular. Registre só despesas; ` +
            'se não citar cartão nem conta, deixe card_id e account_id null.',
        ]
      : []),
  ].join('\n');
}

const IMAGE_TYPES = new Set(['image/jpeg', 'image/png', 'image/gif', 'image/webp']);

// Texto vai para o Haiku (barato); fotos e PDFs, para o Sonnet, que lê
// cupons e comprovantes com mais segurança.
const TEXT_MODEL = 'claude-haiku-5-5';
const MEDIA_MODEL = 'claude-sonnet-5-5';

/** O Haiku não tem fallback no servidor para recusas. */
const supportsFallback = (model) => !model.startsWith('claude-haiku');

/**
 * @param {{apiKey: string, model?: string, mediaModel?: string,
 *   log?: (line: string) => void}} opts
 */
function createExtractor({
  apiKey,
  model = TEXT_MODEL,
  mediaModel = MEDIA_MODEL,
  log = console.log,
}) {
  const client = new Anthropic({ apiKey, timeout: 60_000, maxRetries: 2 });

  /**
   * @param {{text?: string, media?: {data: Buffer, mimeType: string},
   *   previous?: object, ctx: object}} input
   * @returns {Promise<object|null>} JSON no formato de SCHEMA, ou null se recusado
   */
  return async function extract({ text, media, previous, ctx }) {
    const content = [{ type: 'text', text: contextText(ctx) }];
    if (media) {
      const data = media.data.toString('base64');
      if (media.mimeType === 'application/pdf') {
        content.push({
          type: 'document',
          source: { type: 'base64', media_type: 'application/pdf', data },
        });
      } else if (IMAGE_TYPES.has(media.mimeType)) {
        content.push({
          type: 'image',
          source: { type: 'base64', media_type: media.mimeType, data },
        });
      }
    }
    if (previous) {
      const many = Array.isArray(previous.items) && previous.items.length > 1;
      content.push({
        type: 'text',
        text:
          `${many ? 'Lançamentos em edição, numerados a partir de 1' : 'Lançamento em edição'} (JSON):\n` +
          JSON.stringify(previous) +
          '\n\nAplique a correção do usuário abaixo e devolva ' +
          (many
            ? 'a lista completa atualizada em items (sem os itens que ele pedir para tirar).'
            : 'o lançamento completo atualizado.'),
      });
    }
    content.push({
      type: 'text',
      text: `Mensagem do usuário:\n${text?.trim() || '(sem texto)'}`,
    });

    const chosen = media ? mediaModel : model;
    const res = await client.beta.messages.create({
      model: chosen,
      max_tokens: 8000,
      ...(supportsFallback(chosen)
        ? { betas: ['server-side-fallback-2026-07-01'], fallbacks: 'default' }
        : {}),
      output_config: {
        effort: 'low',
        format: { type: 'json_schema', schema: SCHEMA },
      },
      system: SYSTEM,
      messages: [{ role: 'user', content }],
    });
    // Uma linha por leitura: dá para medir o custo real nos logs do Render.
    log(
      `WhatsApp IA: ${res.model ?? chosen} ${media ? media.mimeType : 'texto'} ` +
        `in=${res.usage?.input_tokens ?? 0} out=${res.usage?.output_tokens ?? 0}`,
    );
    if (res.stop_reason === 'refusal' || res.stop_reason === 'max_tokens') {
      return null;
    }
    const out = res.content.find((b) => b.type === 'text');
    return out ? JSON.parse(out.text) : null;
  };
}

module.exports = { createExtractor, SCHEMA, ITEM, contextText, TEXT_MODEL, MEDIA_MODEL };
