const clean = value => value.replace(/^[\s\u200B-\u200D\uFEFF]+|[\s\u200B-\u200D\uFEFF]+$/gu, '');

function csvFields(line) {
  const fields = [];
  let quoted = false;
  let field = '';
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (c === '"' && quoted) {
      if (line[i+1] === '"') { field += '"'; i++; }
      else quoted = false;
    } else if (c === '"' && !field.trim()) quoted = true;
    else if (c === ',' && !quoted) {
      fields.push(clean(field)); field = '';
    } else field += c;
  }
  if (quoted) return [];
  fields.push(clean(field));
  return fields.filter(Boolean);
}

export function parseCatalogFile(kind, text) {
  if (kind === 'snippets') {
    let content;
    try { content = JSON.parse(text.replace(/^\uFEFF/, '')); }
    catch { throw new Error('Could not parse the JSON file.'); }
    if (!Array.isArray(content)) throw new Error('Expected a JSON array of snippets.');
    return content.flatMap(row => {
      if (typeof row?.name !== 'string' || typeof row?.text !== 'string') return [];
      const trigger = clean(row.name), expansion = row.text.trim();
      return trigger && expansion && trigger.length <= 60 && expansion.length <= 4000
        ? [{trigger, expansion}] : [];
    });
  }
  return text.split(/\r\n|[\r\n]/u).flatMap(line => {
    const fields = csvFields(line);
    if (!fields.length || fields.length > 2 || fields[0].length > 60 || fields[1]?.length > 4000) return [];
    return fields.length === 1 ? [{word: fields[0], from: ''}] : [{word: fields[1], from: fields[0]}];
  });
}

export function availableImports(items, state) {
  const key = row => clean(row.trigger ?? (row.from || row.word)).toLowerCase();
  const existing = new Set([...state.dictionary,...state.snippets].map(key));
  const seen = new Set();
  let duplicates = 0;
  const rows = [];
  for (const row of items) {
    const trigger = key(row);
    if (seen.has(trigger)) continue;
    seen.add(trigger);
    if (existing.has(trigger)) duplicates++;
    else rows.push(row);
  }
  if (rows.length > 1000) throw new Error('Choose a file with at most 1,000 new entries.');
  return {rows, duplicates};
}
