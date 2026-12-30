-- 20261229163000_activity_audit_triggers_from_live
--
-- الحُرّاس اللي بيحوّلوا دوال activity_logs/audit_trail من «موجودة» لـ«شغالة».
--
-- قبل الملف ده، على أي بناء جديد: DELETE و TRUNCATE على الجدولين بينجحوا.
-- TRUNCATE بالأخص مش بيمر على تريجرات الحذف أصلًا — محتاج تريجر truncate
-- مخصوص، وده اللي كان ناقص. سطر واحد كان بيمسح سجل التدقيق كله.
--
-- التعريفات من pg_get_triggerdef على الشغّالة بالحرف. تريجر
-- set_tenant_id_default موجود عندنا خلاص فمش منقول هنا.

CREATE TRIGGER activity_logs_no_delete
  BEFORE DELETE ON public.activity_logs
  FOR EACH ROW EXECUTE FUNCTION activity_logs_append_only();

CREATE TRIGGER activity_logs_no_truncate
  BEFORE TRUNCATE ON public.activity_logs
  FOR EACH STATEMENT EXECUTE FUNCTION activity_logs_append_only();

CREATE TRIGGER activity_logs_no_update
  BEFORE UPDATE ON public.activity_logs
  FOR EACH ROW EXECUTE FUNCTION activity_logs_append_only();

CREATE TRIGGER activity_logs_redact
  BEFORE INSERT ON public.activity_logs
  FOR EACH ROW EXECUTE FUNCTION activity_logs_redact();

CREATE TRIGGER audit_trail_no_delete
  BEFORE DELETE ON public.audit_trail
  FOR EACH ROW EXECUTE FUNCTION audit_trail_append_only();

CREATE TRIGGER audit_trail_no_truncate
  BEFORE TRUNCATE ON public.audit_trail
  FOR EACH STATEMENT EXECUTE FUNCTION audit_trail_append_only();

CREATE TRIGGER audit_trail_no_update
  BEFORE UPDATE ON public.audit_trail
  FOR EACH ROW EXECUTE FUNCTION audit_trail_append_only();

CREATE TRIGGER audit_trail_redact
  BEFORE INSERT ON public.audit_trail
  FOR EACH ROW EXECUTE FUNCTION audit_trail_redact();
