-- =============================================
-- Tenant appearance settings
--
-- The appearance editor saves the look of the whole company (theme, radius,
-- density, line height, zoom) once, for every screen and every member. This
-- table is that record: one row per tenant.
--
-- NOT APPLIED to the published database. It lives in the repo so the change
-- can be reviewed and run deliberately.
-- =============================================

CREATE TABLE IF NOT EXISTS public.tenant_appearance (
    tenant_id UUID PRIMARY KEY REFERENCES public.tenants(id) ON DELETE CASCADE,
    palette_id TEXT NOT NULL DEFAULT 'nazra',
    primary_color TEXT NOT NULL DEFAULT '#2362EC',
    accent_color TEXT NOT NULL DEFAULT '#2362EC',
    font_family TEXT NOT NULL DEFAULT 'Cairo',
    base_font_size INTEGER NOT NULL DEFAULT 14,
    heading_weight INTEGER NOT NULL DEFAULT 600,
    role_sizes JSONB NOT NULL DEFAULT '{}'::jsonb,
    line_height NUMERIC(3,2) NOT NULL DEFAULT 1.75,
    radius INTEGER NOT NULL DEFAULT 12,
    radius_roles JSONB NOT NULL DEFAULT '{"table":4,"button":6,"card":8,"dialog":12}'::jsonb,
    spacing_unit INTEGER NOT NULL DEFAULT 4,
    card_padding INTEGER NOT NULL DEFAULT 16,
    table_padding INTEGER NOT NULL DEFAULT 12,
    gap INTEGER NOT NULL DEFAULT 12,
    density TEXT NOT NULL DEFAULT 'comfortable',
    header_height INTEGER NOT NULL DEFAULT 56,
    row_height INTEGER NOT NULL DEFAULT 40,
    max_width INTEGER NOT NULL DEFAULT 1440,
    icon_size INTEGER NOT NULL DEFAULT 18,
    print_scale INTEGER NOT NULL DEFAULT 100,
    sidebar_compact BOOLEAN NOT NULL DEFAULT false,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    CONSTRAINT tenant_appearance_density_check CHECK (density IN ('compact', 'comfortable', 'wide')),
    CONSTRAINT tenant_appearance_radius_check CHECK (radius BETWEEN 0 AND 24),
    CONSTRAINT tenant_appearance_line_height_check CHECK (line_height BETWEEN 1.2 AND 2.2),
    CONSTRAINT tenant_appearance_print_scale_check CHECK (print_scale BETWEEN 50 AND 200),
    CONSTRAINT tenant_appearance_max_width_check CHECK (max_width IN (1280, 1440, 1600))
);

ALTER TABLE public.tenant_appearance ENABLE ROW LEVEL SECURITY;

-- Everyone in the company reads the company look.
CREATE POLICY "Members can view their tenant appearance"
  ON public.tenant_appearance FOR SELECT TO authenticated
  USING (tenant_id = get_current_tenant());

-- Only an admin of that company changes it.
CREATE POLICY "Admins can insert their tenant appearance"
  ON public.tenant_appearance FOR INSERT TO authenticated
  WITH CHECK (
    tenant_id = get_current_tenant()
    AND EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
    )
  );

CREATE POLICY "Admins can update their tenant appearance"
  ON public.tenant_appearance FOR UPDATE TO authenticated
  USING (
    tenant_id = get_current_tenant()
    AND EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
    )
  )
  WITH CHECK (tenant_id = get_current_tenant());

-- Touch updated_at on every write.
CREATE OR REPLACE FUNCTION public.touch_tenant_appearance()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = now();
  NEW.updated_by = auth.uid();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tenant_appearance_touch ON public.tenant_appearance;
CREATE TRIGGER tenant_appearance_touch
  BEFORE UPDATE ON public.tenant_appearance
  FOR EACH ROW EXECUTE FUNCTION public.touch_tenant_appearance();
