// What ui-audit accepts as a page, and what it scrubs from everything it reports: a page can
// print a token into its console or a link.
export class UsageError extends Error {}

export function webOrigin(url) {
  let u;
  try { u = new URL(url); } catch { throw new UsageError('not a valid URL'); }
  // file:, data: and the like could put local files on a screenshot.
  if (u.protocol !== 'http:' && u.protocol !== 'https:') throw new UsageError('only http and https URLs');
  if (u.username || u.password) throw new UsageError('URLs with credentials in them are refused');
  return u.origin;
}

const PATTERNS = [
  /\beyJ[\w-]{5,}\.[\w-]{5,}\.[\w-]*/g, // JWT
  /\b(bearer|basic)\s+[\w.~+/=-]{8,}/gi,
  /\b(token|secret|password|passwd|api[_-]?key|session[_-]?id|code)(["']?\s*[=:]\s*["']?)[^\s"'&,;]{4,}/gi,
  /\b(?=[\w+=-]*\d)(?=[\w+=-]*[A-Za-z])[\w+=-]{32,}/g, // long opaque strings
];

// Each value as a page could print it: raw, URL-encoded, JSON-escaped and as CSS.escape
// writes it in a finding's selector (CSSOM "serialize an identifier").
function cssEscape(v) {
  let out = '';
  for (let i = 0; i < v.length; i++) {
    const c = v.charCodeAt(i);
    const hex = () => `\\${c.toString(16)} `;
    if (c === 0) out += '\uFFFD';
    else if ((c >= 1 && c <= 0x1f) || c === 0x7f || (c >= 0x30 && c <= 0x39 && (i === 0 || (i === 1 && v[0] === '-')))) out += hex();
    else if (i === 0 && v.length === 1 && v[0] === '-') out += '\\-';
    else if (c >= 0x80 || /[\w-]/.test(v[i])) out += v[i];
    else out += `\\${v[i]}`;
  }
  return out;
}
const tryForm = (f) => { try { return f(); } catch { return null; } }; // a lone surrogate cannot be URL-encoded
const forms = (v) => [...new Set([v, tryForm(() => encodeURIComponent(v)), JSON.stringify(v).slice(1, -1), cssEscape(v)].filter(Boolean))];
// A short value is removed only as a whole word, so "en" does not eat "length".
const isWord = (c) => c !== undefined && /[A-Za-z0-9]/.test(c);
function cut(text, f) {
  let out = '';
  let i = 0;
  for (let j = text.indexOf(f); j !== -1; j = text.indexOf(f, i)) {
    const whole = f.length >= 8 || (!isWord(text[j - 1]) && !isWord(text[j + f.length]));
    out += text.slice(i, j) + (whole ? '[redacted]' : f);
    i = j + f.length;
  }
  return out + text.slice(i);
}

export function scrubText(text, secrets = []) {
  let s = String(text);
  for (const v of [...secrets].sort((a, b) => b.length - a.length)) for (const f of forms(v)) s = cut(s, f);
  // Query strings and fragments carry tokens and are never needed to find a finding.
  s = s.replace(/\b(https?:\/\/[^\s"'?#]+)[?#][^\s"')]*/g, '$1');
  s = s.replace(PATTERNS[0], '[redacted]').replace(PATTERNS[1], '$1 [redacted]');
  return s.replace(PATTERNS[2], '$1$2[redacted]').replace(PATTERNS[3], '[redacted]');
}

export function scrub(node, secrets = []) {
  if (typeof node === 'string') return scrubText(node, secrets);
  if (Array.isArray(node)) return node.map((n) => scrub(n, secrets));
  if (node && typeof node === 'object') return Object.fromEntries(Object.entries(node).map(([k, v]) => [k, scrub(v, secrets)]));
  return node;
}
