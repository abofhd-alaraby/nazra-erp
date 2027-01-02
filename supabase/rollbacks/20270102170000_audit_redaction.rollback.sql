-- rollback: 20270102170000_audit_redaction
drop trigger if exists activity_logs_redact on public.activity_logs;
drop trigger if exists audit_trail_redact on public.audit_trail;

drop function if exists public.activity_logs_redact();
drop function if exists public.audit_trail_redact();
drop function if exists public.activity_logs_redact_row(jsonb);
drop function if exists public.activity_logs_identifying_keys();
drop function if exists public.activity_logs_sensitive_keys();
drop function if exists public.activity_logs_secret_keys();
drop function if exists public.audit_redact_row(jsonb);
drop function if exists public.audit_sensitive_keys();
drop function if exists public.audit_masked_keys();
