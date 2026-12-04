CREATE TABLE IF NOT EXISTS public.approval_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entity_id uuid NOT NULL,
  request_type text NOT NULL DEFAULT 'invoice',
  reason text NOT NULL DEFAULT '',
  requested_by uuid NOT NULL REFERENCES auth.users(id),
  status text NOT NULL DEFAULT 'pending',
  resolved_by uuid REFERENCES auth.users(id),
  resolved_at timestamptz,
  resolution_reason text,
  consumed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  tenant_id uuid REFERENCES public.tenants(id)
);
CREATE INDEX IF NOT EXISTS approval_requests_tenant_status_idx ON public.approval_requests(tenant_id, status);
ALTER TABLE public.approval_requests ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS approval_requests_tenant_all ON public.approval_requests;
CREATE POLICY approval_requests_tenant_all ON public.approval_requests
  FOR ALL TO authenticated
  USING (tenant_id = public.get_current_tenant())
  WITH CHECK (tenant_id = public.get_current_tenant());
GRANT SELECT, INSERT, UPDATE, DELETE ON public.approval_requests TO authenticated;
NOTIFY pgrst, 'reload schema';
