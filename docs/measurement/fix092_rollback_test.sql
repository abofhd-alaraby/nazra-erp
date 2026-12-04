\set ECHO queries
\pset null '(null)'
begin;
-- role: postgres (session owner). Applies the FIX-092 file, then creates a fixture row for the hr test user.
\i /tmp/gitwork/supabase/pending/FIX-092_user_2fa_lockdown.sql
insert into user_2fa_settings(user_id,secret_key,backup_codes,is_enabled) values ('b0af4b0d-46f7-471b-9be1-54083efd707e','ZZCTRLSECRET',array['ZZ1'],true);
-- role: authenticated, JWT sub = the signed-in user who owns the row (NOT the table owner)
select set_config('request.jwt.claims','{"sub":"b0af4b0d-46f7-471b-9be1-54083efd707e","role":"authenticated"}',true) is not null as jwt_set;
set local role authenticated;
savepoint a; select is_enabled from user_2fa_settings; rollback to a;
savepoint b; select secret_key from user_2fa_settings; rollback to b;
savepoint c; update user_2fa_settings set is_enabled=false; rollback to c;
savepoint d; delete from user_2fa_settings; rollback to d;
savepoint e; insert into user_2fa_settings(user_id) values ('b0af4b0d-46f7-471b-9be1-54083efd707e'); rollback to e;
savepoint f; select public.decrypt_totp_secret('b0af4b0d-46f7-471b-9be1-54083efd707e'); rollback to f;
savepoint g; select public.totp_check_lock('b0af4b0d-46f7-471b-9be1-54083efd707e'); rollback to g;
reset role;
-- role: service_role (positive control: still works)
set local role service_role;
select 'service_role select incl new cols', user_id, is_enabled, pending_secret_key, pending_backup_codes, secret_key from user_2fa_settings where user_id='b0af4b0d-46f7-471b-9be1-54083efd707e';
insert into user_2fa_settings(user_id,pending_secret_key,pending_backup_codes) values ('b0af4b0d-46f7-471b-9be1-54083efd707e','ZZPENDING',array['P1']) on conflict (user_id) do update set pending_secret_key=excluded.pending_secret_key, pending_backup_codes=excluded.pending_backup_codes;
select 'service_role after upsert', is_enabled, secret_key, pending_secret_key, pending_backup_codes from user_2fa_settings where user_id='b0af4b0d-46f7-471b-9be1-54083efd707e';
update user_2fa_settings set secret_key=pending_secret_key, pending_secret_key=null, is_enabled=true where user_id='b0af4b0d-46f7-471b-9be1-54083efd707e';
select 'service_role promote', secret_key, pending_secret_key from user_2fa_settings where user_id='b0af4b0d-46f7-471b-9be1-54083efd707e';
select 'check_lock raw (expect null)', public.totp_check_lock('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'f1', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'f2', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'f3', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'f4', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'f5 returns lock time', public.totp_register_failure('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'check_lock raw (expect a timestamp)', public.totp_check_lock('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'clear', public.totp_clear_failures('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'check_lock raw after clear (expect null)', public.totp_check_lock('b0af4b0d-46f7-471b-9be1-54083efd707e');
select 'state row after clear', failed_count, locked_until from user_2fa_state where user_id='b0af4b0d-46f7-471b-9be1-54083efd707e';
select 'consume 100', public.totp_consume_counter('b0af4b0d-46f7-471b-9be1-54083efd707e',100);
select 'consume 100 again (expect f)', public.totp_consume_counter('b0af4b0d-46f7-471b-9be1-54083efd707e',100);
select 'consume 99 (expect f)', public.totp_consume_counter('b0af4b0d-46f7-471b-9be1-54083efd707e',99);
select 'consume 101', public.totp_consume_counter('b0af4b0d-46f7-471b-9be1-54083efd707e',101);
select 'decrypt_totp_secret as service_role (auth.uid null, not admin: expect PERMISSION_DENIED)';
savepoint h; select public.decrypt_totp_secret('b0af4b0d-46f7-471b-9be1-54083efd707e'); rollback to h;
reset role;
rollback;
select 'left rows', count(*) from user_2fa_settings where user_id='b0af4b0d-46f7-471b-9be1-54083efd707e';
