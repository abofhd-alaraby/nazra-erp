-- =============================================
-- Tenant appearance: one draft, publish, and a version history
--
-- `tenant_appearance` stays the single source of truth for the look of the
-- company (theme, colours, font, sizes, shape). This migration adds only what
-- the editor needs around it:
--
--   * `draft` — the pending, unpublished edit. At most one per tenant. The live
--     columns keep serving every screen until someone publishes.
--   * `tenant_appearance_versions` — one row per publish, holding the full
--     snapshot that was published. Restoring a version copies it back into the
--     draft; it does not touch the live columns until it is published again.
--
-- There is no second appearance table and no approval workflow.
--
-- NOT APPLIED to the published database. It lives in the repo so the change can
-- be reviewed and run deliberately.
-- =============================================

ALTER TABLE public.tenant_appearance
  ADD COLUMN IF NOT EXISTS draft JSONB,
  ADD COLUMN IF NOT EXISTS draft_updated_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS draft_updated_by UUID REFERENCES auth.users(id) ON DELETE SET NULL;

COMMENT ON COLUMN public.tenant_appearance.draft IS
  'Pending appearance edit, same shape as the live columns. NULL means nothing is waiting to be published.';

CREATE TABLE IF NOT EXISTS public.tenant_appearance_versions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
  version_no INTEGER NOT NULL,
  snapshot JSONB NOT NULL,
  published_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  published_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  CONSTRAINT tenant_appearance_versions_no_check CHECK (version_no > 0),
  CONSTRAINT tenant_appearance_versions_unique UNIQUE (tenant_id, version_no)
);

CREATE INDEX IF NOT EXISTS tenant_appearance_versions_tenant_idx
  ON public.tenant_appearance_versions (tenant_id, version_no DESC);

ALTER TABLE public.tenant_appearance_versions ENABLE ROW LEVEL SECURITY;

-- Everyone in the company can read the history: the screens do not need it, but
-- the settings screen shows it and it holds nothing a member cannot already see.
CREATE POLICY "Members can view their tenant appearance versions"
  ON public.tenant_appearance_versions FOR SELECT TO authenticated
  USING (tenant_id = get_current_tenant());

-- Only an admin of that company may add a version. Rows are written by the
-- publish function below, never by hand.
CREATE POLICY "Admins can insert their tenant appearance versions"
  ON public.tenant_appearance_versions FOR INSERT TO authenticated
  WITH CHECK (
    tenant_id = get_current_tenant()
    AND EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
    )
  );

-- No UPDATE or DELETE policy: the history is append-only.

-- ---------------------------------------------------------------
-- The editable columns, in one place so publish and restore agree.
-- ---------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tenant_appearance_snapshot(ta public.tenant_appearance)
RETURNS JSONB
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT jsonb_build_object(
    'palette_id', ta.palette_id,
    'primary_color', ta.primary_color,
    'accent_color', ta.accent_color,
    'font_family', ta.font_family,
    'base_font_size', ta.base_font_size,
    'heading_weight', ta.heading_weight,
    'role_sizes', ta.role_sizes,
    'line_height', ta.line_height,
    'radius', ta.radius,
    'radius_roles', ta.radius_roles,
    'spacing_unit', ta.spacing_unit,
    'card_padding', ta.card_padding,
    'table_padding', ta.table_padding,
    'gap', ta.gap,
    'density', ta.density,
    'header_height', ta.header_height,
    'row_height', ta.row_height,
    'max_width', ta.max_width,
    'icon_size', ta.icon_size,
    'print_scale', ta.print_scale,
    'sidebar_compact', ta.sidebar_compact
  );
$$;

COMMENT ON FUNCTION public.tenant_appearance_snapshot(public.tenant_appearance) IS
  'The appearance columns as a JSONB snapshot. The draft, every version row and the publish step all use this shape.';

-- ---------------------------------------------------------------
-- Publish: draft -> live columns, and keep the snapshot.
-- ---------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.publish_tenant_appearance()
RETURNS public.tenant_appearance_versions
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant UUID := get_current_tenant();
  v_row public.tenant_appearance;
  v_draft JSONB;
  v_version INTEGER;
  v_saved public.tenant_appearance_versions;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'no tenant in scope';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
  ) THEN
    RAISE EXCEPTION 'only an admin publishes the company look';
  END IF;

  SELECT * INTO v_row FROM public.tenant_appearance WHERE tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'this company has no appearance row yet';
  END IF;

  v_draft := v_row.draft;
  IF v_draft IS NULL THEN
    RAISE EXCEPTION 'nothing is waiting to be published';
  END IF;

  UPDATE public.tenant_appearance SET
    palette_id = COALESCE(v_draft->>'palette_id', palette_id),
    primary_color = COALESCE(v_draft->>'primary_color', primary_color),
    accent_color = COALESCE(v_draft->>'accent_color', accent_color),
    font_family = COALESCE(v_draft->>'font_family', font_family),
    base_font_size = COALESCE((v_draft->>'base_font_size')::INTEGER, base_font_size),
    heading_weight = COALESCE((v_draft->>'heading_weight')::INTEGER, heading_weight),
    role_sizes = COALESCE(v_draft->'role_sizes', role_sizes),
    line_height = COALESCE((v_draft->>'line_height')::NUMERIC, line_height),
    radius = COALESCE((v_draft->>'radius')::INTEGER, radius),
    radius_roles = COALESCE(v_draft->'radius_roles', radius_roles),
    spacing_unit = COALESCE((v_draft->>'spacing_unit')::INTEGER, spacing_unit),
    card_padding = COALESCE((v_draft->>'card_padding')::INTEGER, card_padding),
    table_padding = COALESCE((v_draft->>'table_padding')::INTEGER, table_padding),
    gap = COALESCE((v_draft->>'gap')::INTEGER, gap),
    density = COALESCE(v_draft->>'density', density),
    header_height = COALESCE((v_draft->>'header_height')::INTEGER, header_height),
    row_height = COALESCE((v_draft->>'row_height')::INTEGER, row_height),
    max_width = COALESCE((v_draft->>'max_width')::INTEGER, max_width),
    icon_size = COALESCE((v_draft->>'icon_size')::INTEGER, icon_size),
    print_scale = COALESCE((v_draft->>'print_scale')::INTEGER, print_scale),
    sidebar_compact = COALESCE((v_draft->>'sidebar_compact')::BOOLEAN, sidebar_compact),
    draft = NULL,
    draft_updated_at = NULL,
    draft_updated_by = NULL,
    updated_at = now(),
    updated_by = auth.uid()
  WHERE tenant_id = v_tenant
  RETURNING * INTO v_row;

  SELECT COALESCE(MAX(version_no), 0) + 1 INTO v_version
  FROM public.tenant_appearance_versions WHERE tenant_id = v_tenant;

  INSERT INTO public.tenant_appearance_versions (tenant_id, version_no, snapshot, published_by)
  VALUES (v_tenant, v_version, public.tenant_appearance_snapshot(v_row), auth.uid())
  RETURNING * INTO v_saved;

  RETURN v_saved;
END;
$$;

COMMENT ON FUNCTION public.publish_tenant_appearance() IS
  'Publishes the draft: copies it onto the live columns, writes the snapshot as a new version and clears the draft. Admin only.';

-- ---------------------------------------------------------------
-- Restore: a version goes back into the draft, not straight to the screens.
-- ---------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.restore_tenant_appearance_version(p_version_no INTEGER)
RETURNS public.tenant_appearance
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tenant UUID := get_current_tenant();
  v_snapshot JSONB;
  v_row public.tenant_appearance;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'no tenant in scope';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid() AND ur.role = 'admin'
  ) THEN
    RAISE EXCEPTION 'only an admin restores a version';
  END IF;

  SELECT snapshot INTO v_snapshot
  FROM public.tenant_appearance_versions
  WHERE tenant_id = v_tenant AND version_no = p_version_no;

  IF v_snapshot IS NULL THEN
    RAISE EXCEPTION 'no version % for this company', p_version_no;
  END IF;

  UPDATE public.tenant_appearance SET
    draft = v_snapshot,
    draft_updated_at = now(),
    draft_updated_by = auth.uid()
  WHERE tenant_id = v_tenant
  RETURNING * INTO v_row;

  RETURN v_row;
END;
$$;

COMMENT ON FUNCTION public.restore_tenant_appearance_version(INTEGER) IS
  'Puts a published version back into the draft. Nothing reaches the screens until it is published again.';
