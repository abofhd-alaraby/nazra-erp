-- target_assert.sql — الحاجز جوه معاملة التنفيذ نفسها.
--
-- القالب ده بيلزق كأول جملة في نفس المعاملة اللي الحزمة بتتنفذ فيها (الرانر بيحط
-- __EXPECTED__). يعني اللي اتأكدنا منه هو بالظبط اللي بيتكتب عليه: نفس الاتصال،
-- نفس المعاملة، وقبل أي DML. الاتصال المنفصل في target_guard.sh بقى رفض مبكر
-- (بيوفر لمسة على قاعدة غلط)، والحكم النهائي هنا.
--
-- الاعتماد الوحيد المقبول هو ref. المضيف والمنفذ مش اعتماد: الاتنين بيتكتبوا في
-- رسالة الرفض كنشخيص، مش كدليل.
--
-- أي حالة مش قادر أحدد فيها الهوية = رفض (exception → ON_ERROR_STOP +
-- --single-transaction = مفيش أثر).
do $target_assert$
declare
  _expected text := '__EXPECTED__';
  _ref      text;
  _env      text;
  _addr     text;
  _port     text;
  _marker   text;
begin
  if to_regclass('public.deployment_identity') is null then
    raise exception 'TARGET_UNVERIFIABLE: مفيش جدول deployment_identity — الهوية مش قابلة للتحقق، ومفيش تنفيذ.';
  end if;

  select coalesce(project_ref, case when exists (select 1 from public.deployment_identity) then 'UNREADABLE' else 'UNREGISTERED' end),
         coalesce(environment, 'copy'),
         coalesce(host(inet_server_addr()), 'local'),
         coalesce(inet_server_port()::text, '-'),
         coalesce(host_marker, '-')
    into _ref, _env, _addr, _port, _marker
    from public.deployment_identity;

  -- مفيش صف = «مش مسجّلة» (حالة معروفة)، مش «مش قابلة للتحقق». الصف الموجود
  -- وغير المقروء بيتحول لـUNREADABLE جوه الاستعلام فوق.
  if not found then
    _ref := 'UNREGISTERED';
    _marker := '-';
  end if;
  if _ref is null then
    raise exception 'TARGET_UNVERIFIABLE: صف الهوية مش مقروء — رفض.';
  end if;

  if _expected not like 'ref:%' or length(_expected) < 5 then
    raise exception 'TARGET_UNDECLARED: الاعتماد المقبول هو ref:<project_ref> بس. القيمة: %', _expected;
  end if;

  if _ref = 'UNREADABLE' then
    raise exception 'TARGET_UNVERIFIABLE: صف الهوية موجود ومش مقروء (RLS أو مرجع فاضي) — مش «مش مسجّلة».';
  end if;

  if _ref = 'UNREGISTERED' then
    raise exception 'TARGET_UNREGISTERED: القاعدة (%) مش مسجّلة بهوية — سجّلها الأول بـregister_target.sh', _addr || ':' || _port;
  end if;

  if _ref <> substr(_expected, 5) then
    raise exception 'TARGET_MISMATCH: المقصود % · اللي متصل بيه فعلاً % (environment=%, %:%)',
      _expected, _ref, _env, _addr, _port;
  end if;

  -- علامة ناقصة معناها إني مش قادر أتحقق من القدم: رفض، مش تخطي.
  if _marker = '-' then
    raise exception 'TARGET_MARKER_MISSING: صف الهوية مش فيه علامة عنوان — التحقق من القدم مش ممكن. أعد التسجيل بـregister_target.sh.';
  end if;

  -- الوجهة المعتمدة بتتثبت في المعاملة نفسها: أي سطر سجل بيتكتب بعد كده لازم يطابقها،
  -- والقاعدة بترفض غيره (migration_log_stamp). تثبيت is_local = بيموت مع المعاملة.
  perform set_config('nazra.tx_started_at', now()::text, true);
  perform set_config('nazra.tx_id', txid_current()::text, true);
  perform set_config('nazra.asserted_target_ref', _ref, true);
  perform set_config('nazra.asserted_target_host', _addr || ':' || _port, true);

  -- مؤشر قدم مش اعتماد: لو العنوان اللي اتسجلت عليه الهوية اتغيّر، القاعدة اتحركت
  -- (استعادة على كلستر تاني أو مثيل جديد) — الهوية محتاجة تتسجل من جديد.
  if _marker <> '-' and _marker <> (_addr || ':' || _port) then
    raise exception 'TARGET_MOVED: الهوية اتسجلت على % والقاعدة دلوقتي على % — أعد التسجيل بعد التأكد.',
      _marker, _addr || ':' || _port;
  end if;
end
$target_assert$;
