#!/usr/bin/env python3
"""Generate the baseline migration from the live catalog snapshot.

Reads /home/sandbox/baseline/live/*.jsonl (produced by dump_live.sql against the
published database, read-only) and emits idempotent SQL.
"""
import json, sys, os, hashlib

LIVE = '/home/sandbox/baseline/live'
OUT_MAIN = '/home/sandbox/nazra/supabase/migrations/20261211000000_baseline_from_live.sql'
OUT_PAID = '/home/sandbox/nazra/supabase/baseline-optional/paid_amount_from_live.sql'

PAID_FN = {'guard_invoice_paid_amount_writer','recompute_invoice_paid_amount',
           'sync_invoice_paid_amount_from_credit_notes','sync_invoice_paid_amount_from_payments',
           'sync_invoice_paid_amount_from_total'}
PAID_TRG = {'zzz_guard_invoice_paid_amount','trg_sync_invoice_paid_amount_on_total',
            'trg_sync_invoice_paid_amount','trg_sync_invoice_paid_amount_credit_notes'}
PAID_BODIES = {'cancel_credit_note','confirm_credit_note','reverse_payment_on_delete',
               'save_invoice_with_items','state_log_trg'}

def load(name):
    with open(os.path.join(LIVE, name)) as f:
        return [json.loads(l) for l in f if l.strip()]

def q(s):
    return "'" + s.replace("'", "''") + "'"

live_fn = load('functions.jsonl')
live_trg = load('triggers.jsonl')
live_idx = load('indexes.jsonl')
live_con = load('constraints.jsonl')
live_rel = load('relflags.jsonl')
live_seq = load('sequences.jsonl')
live_tg = load('table_grants.jsonl')
live_rg = load('routine_grants.jsonl')
live_cols = load('columns.jsonl')
local_fn = load('../local_base/functions.jsonl')
local_idx = load('../local_base/indexes.jsonl')
local_tg = load('../local_base/table_grants.jsonl')
local_rg = load('../local_base/routine_grants.jsonl')

def key_fn(r): return (r['schema'], r['name'], r['args'])
lfn = {key_fn(r): r for r in live_fn}
ofn = {key_fn(r): r for r in local_fn}
missing_fn = [r for k, r in lfn.items() if k not in ofn]
changed_fn = [r for k, r in lfn.items() if k in ofn and lfn[k]['body_md5'] != ofn[k]['body_md5']]

def acl_roles(acl):
    """parse '{postgres=X/postgres,service_role=X/postgres}' -> [service_role]"""
    if not acl:
        return []
    body = acl.strip('{}')
    out = []
    for part in body.split(','):
        if '=' not in part:
            continue
        grantee, rest = part.split('=', 1)
        privs = rest.split('/')[0]
        if 'X' in privs and grantee not in ('postgres',):
            out.append(grantee)
    return sorted(set(out))


def seq_acl(acl):
    """'{postgres=rwU/postgres,anon=rU/postgres}' -> {'anon': 'select, usage', ...}"""
    out = {}
    m = {'r': 'select', 'w': 'update', 'U': 'usage'}
    for part in acl.strip('{}').split(','):
        if '=' not in part:
            continue
        grantee, rest = part.split('=', 1)
        if grantee == 'postgres':
            continue
        privs = rest.split('/')[0].replace('*','')
        words = [m[c] for c in privs if c in m]
        if words:
            out[grantee] = ', '.join(words)
    return out

out_main, out_paid = [], []
W = out_main.append
WP = out_paid.append

hdr = """-- 20261211000000_baseline_from_live.sql
-- ===========================================================================
-- Baseline generated from the published database's catalog, not written by hand.
-- Source: read-only catalog queries (pg_proc, pg_trigger, pg_index, pg_constraint,
-- pg_class, pg_attribute, information_schema grants) taken 2026-12-11.
-- Generator: baseline/generate.py, snapshot digest {digest}
--
-- Closes the gaps a build from supabase/migrations alone leaves against live:
--   * 5 functions that exist only on live (create_journal_for_delivery_note,
--     create_journal_for_goods_receipt, is_period_closed, migration_log_stamp,
--     migration_log_append_only)
--   * 8 functions whose body differs from live
--   * 4 triggers (migration_log guard + stamp)
--   * 2 relations (migration_log + its sequence, _backfill_20261205_sales_role)
--   * 4 indexes, 7 constraints
--   * table, routine, sequence and default-privilege grants
--
-- NOT included on purpose (each is a decision, listed in the report):
--   * the paid_amount cluster  -> supabase/baseline-optional/paid_amount_from_live.sql
--   * tenant_id NOT NULL / DEFAULT relaxations (live is looser than the migrations)
--
-- Idempotent: safe to run twice. Wrapped in one transaction.
-- ===========================================================================
begin;

"""
digest = hashlib.sha256(b''.join(open(os.path.join(LIVE, f),'rb').read() for f in sorted(os.listdir(LIVE)))).hexdigest()[:16]
W(hdr.replace('{digest}', digest))

# ---------------- sequences ----------------
W("-- ---- sequences -----------------------------------------------------------")
for s in live_seq:
    name = s['name']
    W(f"create sequence if not exists {name} as {s['type']} increment by {s['inc']} "
      f"minvalue {s['min']} maxvalue {s['max']} start with {s['start']} cache {s['cache']} "
      f"{'cycle' if s['cycle'] else 'no cycle'};")
    if s.get('acl'):
        W(f"revoke all on sequence {name} from public, anon, authenticated, service_role;")
        for role, privs in seq_acl(s['acl']).items():
            W(f"grant {privs} on sequence {name} to {role};")
W("")

# ---------------- missing tables ----------------
NEW_TABLES = ['migration_log', '_backfill_20261205_sales_role']
W("-- ---- tables that exist only on live --------------------------------------")
for t in NEW_TABLES:
    cols = [c for c in live_cols if c['table'] == t]
    defs = []
    for c in sorted(cols, key=lambda r: r['attnum']):
        d = f"  {c['name']} {c['type']}"
        if c['default'] is not None:
            d += f" default {c['default']}"
        if c['notnull']:
            d += " not null"
        defs.append(d)
    W(f"create table if not exists public.{t} (")
    W(",\n".join(defs))
    W(");")
    W(f"revoke all on table public.{t} from public, anon, authenticated, service_role;")
W("")

# ---------------- constraints ----------------
W("-- ---- constraints that exist only on live ---------------------------------")
live_con_keys = {(c['table'], c['name']) for c in live_con}
local_con = load('../local_base/constraints.jsonl')
local_con_keys = {(c['table'], c['name']) for c in local_con}
for c in live_con:
    if (c['table'], c['name']) in local_con_keys:
        continue
    tbl = c['table'] if '.' in c['table'] else 'public.' + c['table']
    if c['type'] == 'p':
        # primary keys are created by the table DDL above only if declared; add guarded
        pass
    W("do $do$ begin")
    W(f"  if not exists (select 1 from pg_constraint where conname = {q(c['name'])} and conrelid = {q(tbl)}::regclass) then")
    W(f"    alter table {tbl} add constraint {c['name']} {c['def']};")
    W("  end if;")
    W("end $do$;")
W("")

# ---------------- indexes ----------------
W("-- ---- indexes -------------------------------------------------------------")
local_idx_keys = {(i['table'], i['name']) for i in local_idx}
for i in live_idx:
    if (i['table'], i['name']) in local_idx_keys:
        continue
    d = i['def'].replace('CREATE INDEX ', 'CREATE INDEX IF NOT EXISTS ').replace('CREATE UNIQUE INDEX ', 'CREATE UNIQUE INDEX IF NOT EXISTS ')
    W(d + ";")
# indexes the migrations create that live does not have
live_idx_keys = {(i['table'], i['name']) for i in live_idx}
for i in local_idx:
    if (i['table'], i['name']) not in live_idx_keys:
        W(f"drop index if exists public.{i['name']};")
W("")

# ---------------- functions ----------------
def emit_fn(rec, bucket):
    W2 = bucket.append
    W2(f"-- {rec['schema']}.{rec['name']}({rec['args']})  {'missing on repo build' if rec['body_md5'] else ''}")
    W2(rec['def'].rstrip().rstrip(';') + ";")
    sig = f"{rec['schema']}.{rec['name']}({rec['args']})"
    W2(f"revoke all on function {sig} from public, anon, authenticated, service_role;")
    for r in acl_roles(rec['acl']):
        W2(f"grant execute on function {sig} to {r};")
    W2("")

W("-- ---- function definitions from live --------------------------------------")
paid_fns = []
for rec in missing_fn + changed_fn:
    if rec['name'] in PAID_FN or rec['name'] in PAID_BODIES:
        paid_fns.append(rec)
        continue
    emit_fn(rec, out_main)
W("")

# ---------------- triggers ----------------
W("-- ---- triggers that exist only on live ------------------------------------")
local_trg = load('../local_base/triggers.jsonl')
local_trg_keys = {(t['table'], t['name']) for t in local_trg}
paid_trg = []
for t in live_trg:
    if (t['table'], t['name']) in local_trg_keys:
        continue
    if t['name'] in PAID_TRG:
        paid_trg.append(t); continue
    W(f"drop trigger if exists {t['name']} on public.{t['table']};")
    W(t['def'].rstrip().rstrip(';') + ";")
    if t['enabled'] != 'O':
        W(f"alter table public.{t['table']} disable trigger {t['name']};")
W("")

# ---------------- grants ----------------
W("-- ---- table grants --------------------------------------------------------")
ltg = {(g['table'], g['grantee'], g['privilege']) for g in local_tg}
for g in live_tg:
    k = (g['table'], g['grantee'], g['privilege'])
    if k in ltg:
        continue
    W(f"grant {g['privilege']} on table {g['table']} to {g['grantee']};")
W("")
W("-- grants the migrations add that live does not have")
for g in local_tg:
    k = (g['table'], g['grantee'], g['privilege'])
    if k in {(x['table'], x['grantee'], x['privilege']) for x in live_tg}:
        continue
    W(f"revoke {g['privilege']} on table {g['table']} from {g['grantee']};")
W("")

W("-- ---- routine grants ------------------------------------------------------")
lrg = {(g['routine'], g['grantee'], g['privilege']) for g in local_rg}
for g in live_rg:
    k = (g['routine'], g['grantee'], g['privilege'])
    if k in lrg:
        continue
    if any(p in g['routine'] for p in PAID_FN):
        continue
    W(f"grant {g['privilege']} on function {g['routine']} to {g['grantee']};")
W("")
for g in local_rg:
    k = (g['routine'], g['grantee'], g['privilege'])
    if k in {(x['routine'], x['grantee'], x['privilege']) for x in live_rg}:
        continue
    W(f"revoke {g['privilege']} on function {g['routine']} from {g['grantee']};")
W("")

W("-- ---- default privileges, as measured on live -----------------------------")
W("alter default privileges for role postgres in schema public revoke all on tables from public, anon;")
W("alter default privileges for role postgres in schema public grant all on tables to authenticated, service_role;")
W("alter default privileges for role postgres in schema public revoke all on functions from public, anon;")
W("alter default privileges for role postgres in schema public grant execute on functions to authenticated, service_role;")
W("alter default privileges for role postgres in schema public revoke all on sequences from public, anon;")
W("alter default privileges for role postgres in schema public grant usage, select on sequences to anon, authenticated, service_role;")
W("")
W("commit;")
W("")

# ---------------- paid_amount side file ----------------
WP("""-- paid_amount_from_live.sql
-- ===========================================================================
-- The paid_amount cluster as it exists on the published database, split out of
-- 20261211000000_baseline_from_live.sql because a standing instruction says not
-- to touch invoices.paid_amount / invoices.payment_status.
-- Generated from live by baseline/generate.py. Not part of supabase/migrations:
-- apply only if the decision is to bring this feature into the baseline.
-- ===========================================================================
begin;
""")
for rec in paid_fns:
    emit_fn(rec, out_paid)
for t in paid_trg:
    WP(f"drop trigger if exists {t['name']} on public.{t['table']};")
    WP(t['def'].rstrip().rstrip(';') + ";")
    WP("")
for g in live_rg:
    if any(p in g['routine'] for p in PAID_FN):
        WP(f"grant {g['privilege']} on function {g['routine']} to {g['grantee']};")
WP("commit;")

# ---------------- tenant_id relaxation side file ----------------
OUT_TEN = '/home/sandbox/nazra/supabase/baseline-optional/tenant_id_match_live.sql'
ten = ["""-- tenant_id_match_live.sql
-- ===========================================================================
-- Makes tenant_id columns match the published database exactly: live has no
-- DEFAULT and no NOT NULL on these, while the migrations declare
-- `tenant_id uuid not null default public.get_current_tenant()`.
-- Split out of the baseline because matching live here means GIVING UP the
-- stricter definition the migrations chose. Generated from live.
-- ===========================================================================
begin;"""]
live_cols_map = {(c['table'], c['name']): c for c in live_cols}
local_cols_map = {(c['table'], c['name']): c for c in load('../local_base/columns.jsonl')}
for k, a in sorted(live_cols_map.items()):
    b = local_cols_map.get(k)
    if not b or a['name'] != 'tenant_id':
        continue
    if b.get('default') and not a.get('default'):
        ten.append(f"alter table public.{k[0]} alter column tenant_id drop default;")
    if b.get('notnull') and not a.get('notnull'):
        ten.append(f"alter table public.{k[0]} alter column tenant_id drop not null;")
ten.append("commit;")
open(OUT_TEN, 'w').write("\n".join(ten))

os.makedirs(os.path.dirname(OUT_PAID), exist_ok=True)
open(OUT_MAIN,'w').write("\n".join(out_main))
open(OUT_PAID,'w').write("\n".join(out_paid))
print('main lines', len(out_main), 'paid lines', len(out_paid))
print('missing_fn', len(missing_fn), 'changed_fn', len(changed_fn), 'paid fn/body moved', len(paid_fns), 'paid triggers', len(paid_trg))
