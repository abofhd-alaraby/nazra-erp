-- target_identity.sql — الاستعلام التعريفي الوحيد اللي بوابة الوجهة بتقراه.
-- قراءة بس: الاتصال اللي بيشغّله بيبدأ بـdefault_transaction_read_only=on،
-- فحتى لو حد زوّد سطر هنا، مفيش كتابة ممكنة على الاتصال ده.
--
-- المخرج: سطر واحد، ستة حقول مفصولة بـ|:
--   project_ref | environment | host_marker | server_addr | server_port | database
-- project_ref = UNREGISTERED معناها القاعدة ما قالتش هي مين (لسه ما اتسجلتش).
-- server_addr/server_port من السيرفر نفسه (inet_server_addr/inet_server_port)،
-- مش من PGHOST اللي المتصل كتبه. host() مش ::text: نص الـinet بيطبع القناع
-- (127.0.0.1/32) والقناع مش جزء من الهوية.
\pset tuples_only on
\pset format unaligned
\pset fieldsep '|'
select (to_regclass('public.deployment_identity') is not null) as has_ident \gset
\if :has_ident
-- صف موجود ومش مقروء (RLS أو project_ref فاضي) ≠ «مش مسجّلة»: دي حالة «مش قابلة للتحقق».
select coalesce((select project_ref from public.deployment_identity),
                case when exists (select 1 from public.deployment_identity) then 'UNREADABLE' else 'UNREGISTERED' end)
       || '|' || coalesce((select environment from public.deployment_identity), 'copy')
       || '|' || coalesce((select host_marker from public.deployment_identity), '-')
       || '|' || coalesce(host(inet_server_addr()), 'local')
       || '|' || coalesce(inet_server_port()::text, '-')
       || '|' || current_database();
\else
-- جدول مش موجود = «مش قادر أتحقق» (6)، مش «مش مسجّلة» (4). الاتنين مش حالة واحدة.
select 'NO_IDENTITY_TABLE' || '|' || 'copy' || '|' || '-'
       || '|' || coalesce(host(inet_server_addr()), 'local')
       || '|' || coalesce(inet_server_port()::text, '-')
       || '|' || current_database();
\endif
