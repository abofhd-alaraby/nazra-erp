DROP TRIGGER IF EXISTS audit_expenses ON public.expenses;
CREATE TRIGGER audit_expenses AFTER INSERT OR UPDATE OR DELETE ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.log_activity();
DROP TRIGGER IF EXISTS audit_track_changes ON public.expenses;
CREATE TRIGGER audit_track_changes AFTER INSERT OR UPDATE OR DELETE ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.track_changes();
DROP TRIGGER IF EXISTS audit_track_changes_journals ON public.journals;
CREATE TRIGGER audit_track_changes_journals AFTER INSERT OR UPDATE OR DELETE ON public.journals
  FOR EACH ROW EXECUTE FUNCTION public.track_changes();
