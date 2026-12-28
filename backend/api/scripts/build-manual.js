// Gera ivo_manual.json (o que o assistente Ivo sabe sobre o app) a partir
// de web/manual.html. O Render só publica a pasta backend/api, por isso o
// manual vai junto como cópia. Rode depois de mudar o manual:
//   npm run manual
// O teste ivo.test.js falha se a cópia estiver desatualizada.

const fs = require('node:fs');
const path = require('node:path');

const SOURCE = path.join(__dirname, '..', '..', '..', 'web', 'manual.html');
const TARGET = path.join(__dirname, '..', 'ivo_manual.json');

const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', nbsp: ' ', apos: "'" };
const decode = (s) =>
  s
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
    .replace(/&([a-z]+);/gi, (m, n) => ENTITIES[n.toLowerCase()] ?? m);

function toText(html) {
  return decode(
    html
      .replace(/<!--[\s\S]*?-->/g, '')
      .replace(/\s+/g, ' ')
      .replace(/<li[^>]*>/gi, '\n- ')
      .replace(/<\/t[dh]>\s*<t[dh][^>]*>/gi, ' | ')
      .replace(/<(p|div|tr|table|figure|figcaption|ol|ul|br)\b[^>]*>/gi, '\n')
      .replace(/<[^>]+>/g, ''),
  )
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l && l !== '-')
    .join('\n');
}

/** Seções do manual: [{ id, anchor, title, text }]. */
function parseManual(html) {
  const body = html.slice(html.indexOf('</nav>'));
  const heads = [...body.matchAll(/<h([23])([^>]*)>([\s\S]*?)<\/h\1>/gi)];
  const out = [];
  let parent = null;
  let n = 0;
  heads.forEach((h, i) => {
    const own = /\bid="([^"]+)"/.exec(h[2])?.[1] ?? null;
    const title = toText(h[3]);
    if (h[1] === '2') {
      parent = { id: own, title };
      n = 0;
    } else {
      n += 1;
    }
    const start = h.index + h[0].length;
    out.push({
      id: own ?? `${parent.id}-${n}`,
      anchor: own ?? parent.id,
      title: h[1] === '2' ? title : `${parent.title} › ${title}`,
      text: toText(body.slice(start, heads[i + 1]?.index ?? body.length)),
    });
  });
  return out;
}

const build = () =>
  `${JSON.stringify(parseManual(fs.readFileSync(SOURCE, 'utf8')), null, 1)}\n`;

if (require.main === module) {
  fs.writeFileSync(TARGET, build());
  console.log(`Manual do Ivo gravado em ${TARGET}`);
}

module.exports = { parseManual, build, TARGET };
