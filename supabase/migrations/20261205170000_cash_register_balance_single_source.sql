-- 20261205170000_cash_register_balance_single_source
-- Makes the database the only writer of cash_registers.current_balance.
-- Before this change the client computed the new balance in JS from a value it had read
-- earlier and wrote it back after inserting the movement (treasuryRepository), so two
-- concurrent movements could overwrite each other.
-- Rollback: /downloads/nazra-review/dec05/20261205170000_rollback.sql

-- ---------------------------------------------------------------------------
-- 1. opening balance (everything that is not represented by a movement row)
-- ---------------------------------------------------------------------------
alter table public.cash_registers
  add column if not exists opening_balance numeric not null default 0;

do $$
declare
  v_unknown text;
begin
  select string_agg(distinct transaction_type, ', ') into v_unknown
    from public.cash_transactions
   where transaction_type not in ('income', 'expense', 'transfer_in', 'transfer_out');
  if v_unknown is not null then
    raise exception 'UNKNOWN_CASH_TRANSACTION_TYPE' using errcode = 'P0001',
      hint = format('أنواع حركات غير معروفة في cash_transactions: %s. عرّف إشارتها قبل تشغيل الميجريشن.', v_unknown);
  end if;
end $$;

update public.cash_registers r
   set opening_balance = coalesce(r.current_balance, 0)
     - coalesce((
         select sum(case
                      when t.transaction_type in ('income', 'transfer_in') then t.amount
                      when t.transaction_type in ('expense', 'transfer_out') then -t.amount
                      else 0
                    end)
           from public.cash_transactions t
          where t.register_id = r.id
       ), 0);

-- ---------------------------------------------------------------------------
-- 2. recompute one register from its movements (caller must already hold the row lock
--    when it needs serialisation; the function locks it itself as well)
-- ---------------------------------------------------------------------------
create or replace function public.recompute_register_balance(p_register_id uuid)
returns numeric
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_opening numeric;
  v_sum numeric;
  v_new numeric;
begin
  select r.opening_balance into v_opening
    from public.cash_registers r
   where r.id = p_register_id
   for update;
  if not found then
    raise exception 'CASH_REGISTER_NOT_FOUND' using errcode = 'P0002',
      hint = 'الصندوق غير موجود.';
  end if;

  select coalesce(sum(case
                        when t.transaction_type in ('income', 'transfer_in') then t.amount
                        when t.transaction_type in ('expense', 'transfer_out') then -t.amount
                        else 0
                      end), 0)
    into v_sum
    from public.cash_transactions t
   where t.register_id = p_register_id;

  v_new := round(coalesce(v_opening, 0) + v_sum, 2);

  update public.cash_registers
     set current_balance = v_new, updated_at = now()
   where id = p_register_id;

  return v_new;
end
$function$;

-- ---------------------------------------------------------------------------
-- 3. BEFORE INSERT: lock the register FIRST, then compute balance_after.
--    balance_after is written here and nowhere else; whatever the client sent is ignored.
-- ---------------------------------------------------------------------------
create or replace function public.cash_transaction_set_balance_after()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_opening numeric;
  v_sum numeric;
  v_current numeric;
  v_signed numeric;
  v_new numeric;
begin
  -- lock the register row before reading anything that feeds the sum
  select r.opening_balance into v_opening
    from public.cash_registers r
   where r.id = new.register_id
   for update;
  if not found then
    raise exception 'CASH_REGISTER_NOT_FOUND' using errcode = 'P0002',
      hint = 'الصندوق غير موجود، مفيش حركة اتسجلت.';
  end if;

  if new.transaction_type in ('income', 'transfer_in') then
    v_signed := coalesce(new.amount, 0);
  elsif new.transaction_type in ('expense', 'transfer_out') then
    v_signed := -coalesce(new.amount, 0);
  else
    raise exception 'UNKNOWN_CASH_TRANSACTION_TYPE' using errcode = 'P0001',
      hint = format('نوع الحركة "%s" غير معروف، لازم يكون income أو expense أو transfer_in أو transfer_out.',
                    coalesce(new.transaction_type, 'NULL'));
  end if;

  select coalesce(sum(case
                        when t.transaction_type in ('income', 'transfer_in') then t.amount
                        when t.transaction_type in ('expense', 'transfer_out') then -t.amount
                        else 0
                      end), 0)
    into v_sum
    from public.cash_transactions t
   where t.register_id = new.register_id;

  v_current := round(coalesce(v_opening, 0) + v_sum, 2);
  v_new := round(v_current + v_signed, 2);

  if v_signed < 0 and v_new < 0 then
    raise exception 'INSUFFICIENT_FUNDS' using errcode = 'P0001',
      hint = format('الرصيد غير كافي: المطلوب %s والمتاح %s.', round(abs(v_signed), 2), v_current);
  end if;

  new.balance_after := v_new;
  return new;
end
$function$;

-- ---------------------------------------------------------------------------
-- 4. AFTER: keep the register row in sync for every movement change
-- ---------------------------------------------------------------------------
create or replace function public.cash_transaction_sync_register()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  if tg_op = 'DELETE' then
    perform public.recompute_register_balance(old.register_id);
    return old;
  elsif tg_op = 'UPDATE' then
    perform public.recompute_register_balance(old.register_id);
    if new.register_id is distinct from old.register_id then
      perform public.recompute_register_balance(new.register_id);
    end if;
    return new;
  else
    perform public.recompute_register_balance(new.register_id);
    return new;
  end if;
end
$function$;

drop trigger if exists zzz_cash_balance_before on public.cash_transactions;
create trigger zzz_cash_balance_before
  before insert on public.cash_transactions
  for each row execute function public.cash_transaction_set_balance_after();

drop trigger if exists zzz_recompute_cash_balance on public.cash_transactions;
create trigger zzz_recompute_cash_balance
  after insert or update or delete on public.cash_transactions
  for each row execute function public.cash_transaction_sync_register();

revoke all on function public.recompute_register_balance(uuid) from public;
revoke all on function public.recompute_register_balance(uuid) from anon;
revoke all on function public.cash_transaction_set_balance_after() from public;
revoke all on function public.cash_transaction_sync_register() from public;
