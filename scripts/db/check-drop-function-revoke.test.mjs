import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const SCRIPT = join(dirname(fileURLToPath(import.meta.url)), 'check-drop-function-revoke.mjs');

function run(sql) {
  const dir = mkdtempSync(join(tmpdir(), 'dropgate-'));
  writeFileSync(join(dir, '20260101000000_case.sql'), sql);
  try {
    execFileSync(process.execPath, [SCRIPT], {
      env: { ...process.env, MIGRATIONS_DIR: dir },
      stdio: 'pipe',
    });
    return 0;
  } catch (e) {
    return e.status ?? 1;
  }
}

test('drop + create without revoke fails', () => {
  assert.equal(run(`drop function if exists public.f();
create or replace function public.f() returns int language sql as $$ select 1 $$;`), 1);
});

test('drop + create + revoke from public, anon, authenticated passes', () => {
  assert.equal(run(`drop function if exists public.f();
create or replace function public.f() returns int language sql as $$ select 1 $$;
revoke execute on function public.f() from public, anon, authenticated;`), 0);
});

test('create or replace alone passes', () => {
  assert.equal(run(`create or replace function public.f() returns int language sql as $$ select 1 $$;`), 0);
});

test('drop + create + grant to service_role only fails', () => {
  assert.equal(run(`drop function if exists public.f();
create or replace function public.f() returns int language sql as $$ select 1 $$;
grant execute on function public.f() to service_role;`), 1);
});
