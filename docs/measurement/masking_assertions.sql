-- H19 · 7.7ب — تأكيدات التقنيع على قيم اصطناعية.
-- آمن تمامًا: temp table فقط. لا يلمس أي كائن حقيقي ولا أي صف، وينفع يتشغّل على القاعدة المنشورة.
-- الغرض: إثبات إن القيمة الأصلية مش بتظهر كاملة في أي حالة، وإن الإصلاح بيقفل الثقب اللي كان في التقنيع القديم.
\set ON_ERROR_STOP on

create temp table _mask_probe(seq int primary key, label text, v text);
insert into _mask_probe values
 (1,'len1','A'), (2,'len2','AB'), (3,'len3','ABC'), (4,'len4','ABCD'),
 (5,'len5','ABCDE'), (6,'len12','ABCDEFGHIJKL'), (7,'empty',''), (8,'null',NULL);

create temp view _mask_out as
select seq, label, v,
  -- التقنيع القديم (قبل الحزمة)
  case when v is null then null
       else repeat('*', greatest(length(v) - 4, 0)) || right(v, 4) end as old_masked,
  -- التقنيع الجديد (بعد الحزمة) — نفس تعبير الـview حرفيًا
  case when v is null then null
       when length(v) <= 4 then repeat('*', 4)
       else repeat('*', greatest(length(v) - 4, 1)) || right(v, 4) end as new_masked
from _mask_probe;

select seq, label,
       coalesce(v, '<NULL>')          as raw,
       coalesce(old_masked, '<NULL>') as old_masked,
       coalesce(new_masked, '<NULL>') as new_masked,
       case when v is null or v = '' then 'n/a'
            when position(v in old_masked) > 0 then 'OLD LEAKS' else 'ok' end as old_verdict,
       case when v is null or v = '' then 'n/a'
            when position(v in new_masked) > 0 then 'NEW LEAKS' else 'ok' end as new_verdict
from _mask_out order by seq;

do $a$
declare bad int; keep int;
begin
  select count(*) into bad from _mask_out
   where v is not null and v <> '' and position(v in new_masked) > 0;
  if bad > 0 then raise exception 'ASSERT: % synthetic value(s) still appear in full after masking', bad; end if;
  select count(*) into bad from _mask_out where v is not null and length(new_masked) < 4;
  if bad > 0 then raise exception 'ASSERT: % masked value(s) shorter than 4 characters', bad; end if;
  select count(*) into bad from _mask_out
   where v is not null and v <> '' and length(v) > 4 and right(new_masked, 4) <> right(v, 4);
  if bad > 0 then raise exception 'ASSERT: % long value(s) lost their last-4 suffix', bad; end if;
  select count(*) into keep from _mask_out where v is not null and v <> '' and position(v in old_masked) > 0;
  if keep = 0 then raise exception 'ASSERT: the old expression leaked nothing - the probe values are wrong'; end if;
  raise notice 'ASSERTIONS PASSED: no full value visible after masking; old expression leaked % of the short values', keep;
end $a$;
