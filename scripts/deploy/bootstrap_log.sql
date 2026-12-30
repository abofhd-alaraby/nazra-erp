-- bootstrap_log.sql — يُنفَّذ قبل أول ملف.
--
-- السجل لازم يكون موجود قبل أول ملف، وإلا أول ملف ما ينفعش يتسجل. الميجريشنز
-- اللي بتنشئ الجدولين بتستخدم if not exists، فتشغيلهم بعد كده ما بيعملش حاجة.
-- التريجرات (append-only) بتتنصب مع الميجريشن، مش هنا: البوابة على الكتابة
-- بتتفعّل مع المخطط نفسه.

create table if not exists public.migration_log (
  id              bigserial primary key,
  filename        text        not null,
  file_sha256     text        not null,
  file_lines      integer     not null,
  environment     text        not null,
  applied_at      timestamptz not null default now(),
  applied_by      text        not null default session_user,
  touched_objects text[]      not null default '{}'::text[],
  note            text,
  constraint migration_log_filename_sha_key unique (filename, file_sha256),
  constraint migration_log_environment_chk check (environment in ('published','copy'))
);

create table if not exists public.migration_apply_phase (
  id          bigserial primary key,
  filename    text        not null,
  file_sha256 text        not null,
  phase       text        not null,
  environment text        not null,
  applied_at  timestamptz not null default now(),
  applied_by  text        not null default session_user,
  note        text,
  constraint migration_apply_phase_phase_chk check (phase in ('before','after')),
  constraint migration_apply_phase_env_chk   check (environment in ('published','copy'))
);

create table if not exists public.migration_log_corrections (
  id                   bigserial primary key,
  filename             text        not null,
  recorded_environment text        not null,
  actual_environment   text        not null,
  reason               text        not null,
  corrected_at         timestamptz not null default now(),
  corrected_by         text        not null default session_user
);

create index if not exists migration_apply_phase_file_idx
  on public.migration_apply_phase (filename, phase);

-- ليه السحب ده مش احتياط زيادة:
-- env.sql بيحط pg_default_acl بيمنح أي كائن جديد صلاحيات authenticated (وكمان
-- service_role) تلقائيًا. الجداول دي بتتنشئ قبل أي ميجريشن، فهي بتاخد المنح ده
-- قبل ما ميجريشن السحب 20261210400000_revoke_anon_on_public_sequences يشتغل —
-- والميجريشن بيسقط بـEXTRA_SEQ_WITH_ANON. حصل فعلًا في أول تجربة.
-- يعني السطرين دول تصحيح لمنح افتراضي في البيئة، مش تحصين مضاف.
-- متشيلهمش: من غيرهم أي مسار دفع بيقع عند الملف ده.
revoke all on public.migration_log, public.migration_apply_phase, public.migration_log_corrections from anon, authenticated;
revoke all on sequence public.migration_log_id_seq, public.migration_apply_phase_id_seq, public.migration_log_corrections_id_seq from anon, authenticated;
