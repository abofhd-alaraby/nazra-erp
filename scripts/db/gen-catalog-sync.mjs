#!/usr/bin/env node
// Catalog sync generator.
//
// Compares the functions a database has (a catalog dump: definitions only, no
// table rows) with the functions the repository creates, and writes one
// migration per missing signature using the production text verbatim.
//
//   node scripts/db/gen-catalog-sync.mjs --prod prod.tsv --repo supabase/migrations --dry-run
//   node scripts/db/gen-catalog-sync.mjs --prod prod.tsv --repo supabase/migrations --write out/ --defs defs/
//
// --dry-run prints the index and writes nothing. --write also needs --defs, a
// directory of pg_get_functiondef output named <schema>.<name>.<argcount>.sql,
// because a migration cannot be written from a fingerprint alone.
import { readdirSync, readFileSync, mkdirSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';

const argv = process.argv.slice(2);
const opt = (n, d) => { const i = argv.indexOf('--' + n); return i >= 0 ? argv[i + 1] : d; };
const flag = (n) => argv.includes('--' + n);

const PROD = opt('prod', 'db/expected/catalog.tsv');
const REPO_FP = opt('repo-fingerprints', 'db/expected/repo-fingerprints.tsv');
const REPO = opt('repo', 'supabase/migrations');
const OUT = opt('write');
const DEFS = opt('defs');
const START = Number(opt('start-version', '20270102000000'));
const ONLY = opt('only', null);
const DRY = flag('dry-run') || !OUT;

if (!PROD) {
  console.error('usage: --prod <catalog.tsv> --repo <migrations dir> [--dry-run | --write <dir> --defs <dir>]');
  process.exit(2);
}

function countArgs(a) {
  a = a.trim();
  if (!a) return 0;
  let d = 0, n = 1;
  for (const ch of a) {
    if (ch === '(' || ch === '[') d++;
    else if (ch === ')' || ch === ']') d--;
    else if (ch === ',' && d === 0) n++;
  }
  return n;
}

const prod = [];
for (const line of readFileSync(PROD, 'utf8').split('\n')) {
  if (!line.trim()) continue;
  const [qual, args, len, md5, secdef] = line.split('\t');
  const [schema, name] = qual.split('.');
  prod.push({ schema, name, args, len: Number(len), md5, secdef: secdef === 't', argcount: countArgs(args) });
}

const repoFp = new Map(); // `${name}(${args})` -> [md5]
if (existsSync(REPO_FP)) {
  for (const line of readFileSync(REPO_FP, 'utf8').split('\n')) {
    if (!line.trim() || line.startsWith('#')) continue;
    const [qual, args, len, md5] = line.split('\t');
    const [schema, name] = qual.split('.');
    repoFp.set(`${schema}.${name}(${args})`, md5);
  }
}

const HEAD = /function\s+(?:[a-z_][a-z0-9_]*\s*\.\s*)?"?([a-z_][a-z0-9_]*)"?\s*\(/gi;
const repo = new Map();
for (const f of readdirSync(REPO).filter((x) => x.endsWith('.sql')).sort()) {
  const src = readFileSync(join(REPO, f), 'utf8');
  HEAD.lastIndex = 0;
  let m;
  while ((m = HEAD.exec(src)) !== null) {
    const name = m[1].toLowerCase();
    let i = m.index + m[0].length, depth = 1, start = i;
    while (i < src.length && depth > 0) {
      if (src[i] === '(') depth++;
      else if (src[i] === ')') depth--;
      i++;
    }
    if (!repo.has(name)) repo.set(name, new Set());
    repo.get(name).add(countArgs(src.slice(start, i - 1)));
  }
}

const missingName = prod.filter((p) => !repo.has(p.name));
const missingSig = prod.filter((p) => repo.has(p.name) && !repo.get(p.name).has(p.argcount));
const missingAll = [...missingName, ...missingSig].sort((a, b) =>
  a.name === b.name ? a.argcount - b.argcount : a.name < b.name ? -1 : 1);
const missing = ONLY ? missingAll.filter((p) => p.name.startsWith(ONLY)) : missingAll;

const rows = missing.map((p) => ({
  kind: repo.has(p.name) ? 'signature' : 'name',
  schema: p.schema, name: p.name, args: p.args, argcount: p.argcount,
  len: p.len, md5: p.md5, secdef: p.secdef,
  signature: `${p.schema}.${p.name}(${p.args})`,
}));

console.log(`production signatures: ${prod.length}`);
console.log(`repository names: ${repo.size}`);
console.log(`missing: ${rows.length} (${missingName.length} names absent, ${missingSig.length} signatures absent)\n`);
console.log('| # | kind | signature | prosrc | md5 | definer |');
console.log('| --- | --- | --- | --- | --- | --- |');
rows.forEach((r, i) => {
  console.log(`| ${i + 1} | ${r.kind} | \`${r.signature}\` | ${r.len} | \`${r.md5.slice(0, 12)}…\` | ${r.secdef ? 'yes' : 'no'} |`);
});

if (DRY) { console.log('\ndry run: no files written'); process.exit(0); }

if (!DEFS) { console.error('\n--write needs --defs <dir> of pg_get_functiondef output'); process.exit(2); }
mkdirSync(OUT, { recursive: true });
mkdirSync(join(OUT, '../rollbacks'), { recursive: true });
let n = 0;
for (const r of rows) {
  const src = join(DEFS, `${r.schema}.${r.name}.${r.argcount}.sql`);
  if (!existsSync(src)) { console.error(`missing definition file: ${src}`); process.exit(1); }
  const def = readFileSync(src, 'utf8').replace(/\s+$/, '');
  const version = String(START + n * 1000);
  const q = r.args.replace(/'/g, "''");
  const knownRepo = repoFp.get(`${r.schema}.${r.name}(${r.args})`);
  const allowedClause = knownRepo && knownRepo !== r.md5 ? ` and _md5 is distinct from '${knownRepo}'` : '';
  const body =
`-- Catalog sync: ${r.signature}
-- production prosrc ${r.len} / ${r.md5}
-- Generated by scripts/db/gen-catalog-sync.mjs. Do not edit by hand.
do $pre$
declare _len int; _md5 text;
begin
  select length(p.prosrc), md5(p.prosrc) into _len, _md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = '${r.schema}' and p.proname = '${r.name}'
     and pg_get_function_identity_arguments(p.oid) = '${q}';
  -- Accepted starting points: absent, the production text, or a known
  -- repository text this migration is meant to replace. Anything else aborts,
  -- because then somebody changed the function and nobody said which text wins.
  if _len is not null and _md5 is distinct from '${r.md5}'${allowedClause} then
    raise exception 'SYNC ABORTED: ${r.name} موجودة بنص تالت (% حرف / %). المقبول: غايبة، أو نص المنشورة، أو نص مستودع معروف. أضف البصمة في db/expected/repo-fingerprints.tsv.', _len, _md5;
  end if;
  raise notice 'SYNC preflight: ${r.name} %', case
    when _len is null then 'هتتنشأ'
    when _md5 = '${r.md5}' then 'مطابقة — no-op'
    else 'نص مستودع معروف — هتستبدل بنص المنشورة' end;
end $pre$;

${def};

do $post$
declare _len int; _md5 text;
begin
  select length(p.prosrc), md5(p.prosrc) into _len, _md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = '${r.schema}' and p.proname = '${r.name}'
     and pg_get_function_identity_arguments(p.oid) = '${q}';
  if _len is distinct from ${r.len} or _md5 is distinct from '${r.md5}' then
    raise exception 'SYNC POST-CHECK FAILED: % حرف / %', _len, _md5;
  end if;
  raise notice 'SYNC post-check: ${r.name} % حرف / %', _len, _md5;
end $post$;
`;
  writeFileSync(join(OUT, `${version}_catalog_sync_${r.name}.sql`), body);

  const rb = `-- Rollback for catalog sync: ${r.signature}
-- Drops the signature this migration created. The repository had no definition
-- for it before, so dropping restores the previous state. On a database where
-- the function is live, dropping it breaks the caller.
do $pre$
declare _len int; _md5 text;
begin
  select length(p.prosrc), md5(p.prosrc) into _len, _md5
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = '${r.schema}' and p.proname = '${r.name}'
     and pg_get_function_identity_arguments(p.oid) = '${q}';
  if _len is null then raise notice 'SYNC rollback: ${r.name} مش موجودة — مفيش تغيير.'; return; end if;
  if _len is distinct from ${r.len} or _md5 is distinct from '${r.md5}' then
    raise exception 'SYNC ROLLBACK ABORTED: ${r.name} بنص مختلف (% / %).', _len, _md5;
  end if;
end $pre$;
drop function if exists ${r.schema}.${r.name}(${r.args});
do $post$ begin raise notice 'SYNC rollback: ${r.signature} اتشالت'; end $post$;
`;
  writeFileSync(join(OUT, `../rollbacks/${version}_catalog_sync_${r.name}.rollback.sql`), rb);
  n++;
}
console.log(`\nwrote ${n} migration(s) to ${OUT}`);
