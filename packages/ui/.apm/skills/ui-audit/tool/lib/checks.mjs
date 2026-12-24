// The automated part of the rubric in skills/ui-audit/SKILL.md. `inPage` runs inside the
// audited page, so it must stay self-contained. Rule numbers are the rubric's.
export function inPage({ mobile, wide, mustNotShow, primaryAction, tokens }) {
  const out = [];
  const add = (rule, check, severity, selector, detail, expected) => out.push({ rule, check, severity, selector, detail, expected });
  const vw = document.documentElement.clientWidth;
  const esc = (s) => CSS.escape(s);
  const path = (el) => {
    if (el.id) return `#${esc(el.id)}`;
    const parts = [];
    for (let e = el; e && e !== document.body && parts.length < 4; e = e.parentElement) {
      if (e.id) { parts.unshift(`#${esc(e.id)}`); break; }
      let part = e.localName;
      if (e.classList.length) part += `.${esc(e.classList[0])}`;
      const twins = e.parentElement ? [...e.parentElement.children].filter((c) => c.localName === e.localName) : [];
      if (twins.length > 1) part += `:nth-of-type(${twins.indexOf(e) + 1})`;
      parts.unshift(part);
    }
    return parts.join(' > ') || el.localName;
  };
  const shown = (el) => {
    const r = el.getBoundingClientRect();
    return r.width > 1 && r.height > 1 && el.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true });
  };
  const ownText = (el) => [...el.childNodes].some((n) => n.nodeType === 3 && n.textContent.trim());
  const all = [...document.body.querySelectorAll('*')].filter(shown);
  const contained = (el) => {
    for (let e = el.parentElement; e && e !== document.body; e = e.parentElement)
      if (getComputedStyle(e).overflowX !== 'visible') return true;
    return false;
  };

  // 4: layout
  const scrollW = document.documentElement.scrollWidth;
  if (scrollW > vw + 1) {
    const wideOnes = all.filter((el) => el.getBoundingClientRect().right > vw + 1 && !contained(el));
    const roots = wideOnes.filter((el) => !wideOnes.includes(el.parentElement)).slice(0, 5);
    for (const el of roots.length ? roots : [document.body])
      add(4, 'overflow', 'error', path(el), `page scrolls sideways: ${scrollW}px of content in ${vw}px`, 'no horizontal overflow');
  }
  for (const el of all) {
    if (!ownText(el)) continue;
    const s = getComputedStyle(el);
    if (!['hidden', 'clip'].includes(s.overflowX) || el.scrollWidth <= el.clientWidth + 1 || el.clientWidth <= 1) continue;
    if (s.textOverflow === 'ellipsis' && el.title) continue;
    add(4, 'clipped-text', 'error', path(el), 'text is cut off with no way to read all of it', 'wrap, or truncate with the full value available');
  }

  // 6: touch targets
  if (mobile) {
    const controls = 'a[href], button, input:not([type=hidden]), select, textarea, summary, [role=button], [role=link], [role=tab], [role=checkbox], [role=switch]';
    for (const el of all.filter((e) => e.matches(controls))) {
      const s = getComputedStyle(el);
      // A link inside running text is sized by its line (WCAG 2.5.8 exception).
      if (el.localName === 'a' && s.display === 'inline' && el.parentElement && ownText(el.parentElement)) continue;
      let { width, height } = el.getBoundingClientRect();
      for (const label of el.labels ?? []) {
        const l = label.getBoundingClientRect();
        width = Math.max(width, l.width); height = Math.max(height, l.height);
      }
      if (width < 43.5 || height < 43.5)
        add(6, 'touch-target', 'error', path(el), `touch target ${Math.round(width)}x${Math.round(height)}px`, 'at least 44x44px');
    }
  }

  // 1: the primary action
  if (primaryAction) {
    const el = document.querySelector(primaryAction);
    if (!el || !shown(el)) add(1, 'primary-action', 'error', primaryAction, 'primary action is not visible', 'visible and reachable');
    else if (wide && el.getBoundingClientRect().bottom > window.innerHeight)
      add(1, 'primary-action', 'error', primaryAction, 'primary action is below the fold', 'visible without scrolling at 1440');
  }

  // 3: must not show
  for (const item of mustNotShow) {
    if (item.selector) {
      for (const el of [...document.querySelectorAll(item.selector)].filter(shown).slice(0, 3))
        add(3, 'must-not-show', 'error', path(el), `listed element is on screen (${item.selector})`, 'not shown');
    } else if (item.text) {
      const needle = item.text.toLowerCase();
      const hit = all.find((el) => ownText(el) && el.textContent.toLowerCase().includes(needle));
      if (hit) add(3, 'must-not-show', 'error', path(hit), `listed text is on screen ("${item.text}")`, 'not shown');
    }
  }

  // 7: design tokens, given by the config or read from the page's custom properties
  const probe = document.body.appendChild(document.createElement('span'));
  const rgb = (value) => {
    probe.style.color = '';
    probe.style.color = value;
    return probe.style.color ? getComputedStyle(probe).color : null;
  };
  const root = getComputedStyle(document.documentElement);
  const declared = tokens?.colors ?? [...root].filter((n) => n.startsWith('--')).map((n) => root.getPropertyValue(n).trim());
  const palette = new Set(declared.map(rgb).filter(Boolean));
  const tokenSeverity = tokens ? 'error' : 'warn';
  const off = new Map();
  const note = (key, el) => off.set(key, off.get(key) ?? el);
  if (palette.size >= 2) {
    for (const el of all) {
      if (el === probe) continue;
      const s = getComputedStyle(el);
      const used = [];
      if (ownText(el)) used.push(['color', s.color]);
      used.push(['background', s.backgroundColor]);
      if (parseFloat(s.borderTopWidth) > 0 && s.borderTopStyle !== 'none') used.push(['border', s.borderTopColor]);
      for (const [kind, value] of used) if (value !== 'rgba(0, 0, 0, 0)' && !palette.has(value)) note(`${kind} ${value}`, el);
    }
  }
  for (const [kind, prop, list] of [['font-size', 'fontSize', tokens?.fontSizes], ['radius', 'borderTopLeftRadius', tokens?.radii]]) {
    if (!list) continue;
    for (const el of all) {
      if (el === probe || (kind === 'font-size' && !ownText(el))) continue;
      const value = getComputedStyle(el)[prop];
      if (value !== '0px' && !list.includes(value)) note(`${kind} ${value}`, el);
    }
  }
  probe.remove();
  for (const [what, el] of [...off].slice(0, 10)) add(7, 'design-token', tokenSeverity, path(el), `${what} is not a design token`, 'a project token or component');

  // 9: density
  const content = all.filter((el) => ownText(el) || el.matches('img, svg, canvas, video, input, select, textarea, button, table'));
  const boxes = content.map((el) => el.getBoundingClientRect());
  const usedWidth = boxes.length ? Math.min(1, (Math.min(vw, Math.max(...boxes.map((b) => b.right))) - Math.max(0, Math.min(...boxes.map((b) => b.left)))) / vw) : 0;
  const metrics = {
    usedWidth: Math.round(usedWidth * 100) / 100,
    controls: all.filter((el) => el.matches('a[href], button, input, select, textarea')).length,
    pageHeight: document.documentElement.scrollHeight,
    tokenColors: palette.size,
  };
  if (wide && boxes.length && usedWidth < 0.5)
    add(9, 'density', 'warn', 'body', `content uses ${Math.round(usedWidth * 100)}% of the desktop width`, 'no wasted full-width space');
  return { findings: out, metrics };
}

// 6: axe. Colour contrast is one of its serious rules.
export async function axeFindings(page, axeSource) {
  await page.evaluate(axeSource);
  const violations = await page.evaluate(async () =>
    (await window.axe.run(document, { resultTypes: ['violations'] })).violations.map((v) => ({
      id: v.id, impact: v.impact, help: v.help,
      nodes: v.nodes.slice(0, 5).map((n) => ({ target: n.target.join(' '), why: (n.any[0] ?? n.all[0] ?? n.none[0])?.message ?? '' })),
    })));
  return violations.flatMap((v) => v.nodes.map((n) => ({
    rule: 6, check: `axe:${v.id}`, severity: ['serious', 'critical'].includes(v.impact) ? 'error' : 'warn',
    selector: n.target, detail: n.why || v.help, expected: v.help,
  })));
}
