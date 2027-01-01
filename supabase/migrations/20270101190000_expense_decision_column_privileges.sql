-- 20270101190000_expense_decision_column_privileges.sql
--
-- The marker in 20270101180000 is a convention, not a control. set_config is executable by
-- PUBLIC, nothing in this repository revokes UPDATE at the column level, and the RLS policies
-- on public.expenses are FOR ALL — so a session that can reach SQL could set the marker and
-- decide an expense while the guard looks satisfied. The durable control is a privilege: the
-- decision columns are not writable by the API roles at all, and decide_expense() writes them
-- as the function owner. Then a direct write fails on privilege, whatever it sets.
--
-- Also here: app.import is gone. Nothing in the repository ever set it, so the import path was
-- a door with no handle and the test that exercised it set the marker itself. A decided INSERT
-- is allowed instead from a connection that is provably not a client: the API's own role claim
-- (service_role) or a direct administrative connection with no request context.
--
-- Checked before writing this: no client code in src/ writes status, approved_by,
-- rejection_reason or the decision columns on expenses (expenseRepository deliberately exposes
-- no status mutation; the screen goes through the approve-expense edge function on the service
-- role). The revoke therefore breaks no application path.
--
-- Not applied to any database.

BEGIN;

REVOKE UPDATE (
  status,
  approved_by,
  rejection_reason,
  decision_by,
  decision_at,
  original_decision_by,
  decision_attempt_id
) ON public.expenses FROM anon, authenticated;

COMMENT ON TABLE public.expenses IS
  'Decision columns are not writable by anon/authenticated: the decision is public.decide_expense().';

CREATE OR REPLACE FUNCTION public.expense_decision_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_actor uuid;
  v_is_decision boolean;
  v_claims text;
  v_importing boolean;
  v_path text;
BEGIN
  v_actor := private.audit_actor();

  IF TG_OP = 'INSERT' THEN
    IF NEW.status = 'pending'
       AND NEW.approved_by IS NULL
       AND NEW.rejection_reason IS NULL
       AND NEW.decision_by IS NULL
       AND NEW.decision_at IS NULL
       AND NEW.original_decision_by IS NULL THEN
      RETURN NEW;
    END IF;

    -- A decided row may be loaded only from a connection that is provably not a client.
    v_claims := coalesce(current_setting('request.jwt.claims', true), '');
    IF v_claims <> '' THEN
      v_importing := coalesce((v_claims::jsonb)->>'role', '') = 'service_role';
    ELSE
      v_importing := session_user NOT IN ('anon', 'authenticated', 'authenticator');
    END IF;

    IF NOT v_importing THEN
      RAISE EXCEPTION 'INVALID_STATUS: المصروف بيتنشأ pending وبلا قرار — القرار من مسار القرار، وتحميل صفوف معتمدة للسيرفر أو اتصال إداري بس'
        USING ERRCODE = '23514';
    END IF;
    IF v_actor IS NULL THEN
      RAISE EXCEPTION 'NO_ACTOR: تحميل مصروف بقرار بلا فاعل موثّق' USING ERRCODE = '42501';
    END IF;
    IF NEW.status NOT IN ('approved', 'rejected') THEN
      RAISE EXCEPTION 'INVALID_STATUS: تحميل مصروف بحالة % — المسموح pending/approved/rejected', NEW.status
        USING ERRCODE = '23514';
    END IF;

    NEW.approved_by := v_actor;
    NEW.decision_by := v_actor;
    NEW.decision_at := now();
    NEW.decision_attempt_id := gen_random_uuid();
    NEW.original_decision_by := NULL;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.status IS DISTINCT FROM 'pending' THEN
      RAISE EXCEPTION 'INVALID_STATUS: مصروف متخذ فيه قرار (%) مايتحذفش — رفضه أو اعتماده جزء من سجله', OLD.status
        USING ERRCODE = '23514';
    END IF;
    RETURN OLD;
  END IF;

  v_is_decision := NEW.status IS DISTINCT FROM OLD.status
                OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
                OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason;

  IF NOT v_is_decision THEN
    IF NEW.decision_by IS DISTINCT FROM OLD.decision_by
       OR NEW.decision_at IS DISTINCT FROM OLD.decision_at
       OR NEW.original_decision_by IS DISTINCT FROM OLD.original_decision_by
       OR NEW.decision_attempt_id IS DISTINCT FROM OLD.decision_attempt_id THEN
      RAISE EXCEPTION 'DECISION_FIELDS_READ_ONLY: حقول القرار مش بتتغيّر في تعديل مش قرار — القرار ليه مساره'
        USING ERRCODE = '42501';
    END IF;
    NEW.status := OLD.status;
    NEW.approved_by := OLD.approved_by;
    NEW.rejection_reason := OLD.rejection_reason;
    RETURN NEW;
  END IF;

  v_path := coalesce(current_setting('app.decision_path', true), '');
  IF v_path <> 'decide_expense' THEN
    RAISE EXCEPTION 'DECISION_PATH_REQUIRED: القرار بيتاخد من مسار القرار الرسمي بس — التعديل المباشر مايقررش'
      USING ERRCODE = '42501';
  END IF;

  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'NO_ACTOR: تعديل حالة المصروف بلا فاعل موثّق'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.expense_decision_permitted(v_actor, NEW.tenant_id) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد المصروف أو رفضه يحتاج صلاحية مدير أو محاسب'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.expense_self_decision_allowed(v_actor, NEW.created_by, NEW.tenant_id) THEN
    RAISE EXCEPTION 'SELF_DECISION: مينفعش تقرر مصروف أنت اللي أنشأته — لا اعتماد ولا رفض من المُنشئ'
      USING ERRCODE = '42501';
  END IF;

  IF NEW.status = 'approved' AND OLD.status IS DISTINCT FROM 'approved'
     AND NEW.payment_method = 'cash' AND NEW.register_id IS NULL THEN
    RAISE EXCEPTION 'CASH_MOVEMENT_REQUIRED: اعتماد مصروف نقدي لازم يكون له صندوق — اختار الصندوق الأول'
      USING ERRCODE = '23514';
  END IF;

  NEW.decision_by := v_actor;
  NEW.decision_at := now();
  NEW.decision_attempt_id := gen_random_uuid();
  IF OLD.status = 'pending' THEN
    NEW.original_decision_by := v_actor;
  ELSE
    NEW.original_decision_by := OLD.original_decision_by;
  END IF;

  PERFORM set_config('app.attempt_id', NEW.decision_attempt_id::text, true);
  PERFORM set_config('app.decision_path', '', true);

  RETURN NEW;
END;
$function$;

COMMIT;
