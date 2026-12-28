-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: 6bf662ea23b23adb4e97b2a1c1f3e03082e615aa51a91e8208a37b8da1044994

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

-- 500 was a weight an earlier build of the editor could store. The design uses
-- 400/600/700 (600 is the column default), so the publish gate refuses 500 and
-- a company carrying it would be blocked by a value nobody touched in the
-- session. The migration is the only place that knows 500 was a product
-- artefact rather than a choice, so it normalises it here. On a table with no
-- such rows this statement changes nothing.
UPDATE public.tenant_appearance
   SET heading_weight = 600
 WHERE heading_weight NOT IN (400, 600, 700);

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
      WHERE ur.user_id = auth.uid()
        AND ur.role = 'admin'
        AND ur.tenant_id = get_current_tenant()
    )
  );

-- No UPDATE or DELETE policy: the history is append-only. A missing policy is
-- not enough on its own — TRUNCATE and the rest bypass RLS — so the grant is
-- taken away as well.
REVOKE TRUNCATE, TRIGGER, REFERENCES, UPDATE, DELETE
  ON public.tenant_appearance_versions FROM authenticated, anon;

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
-- The measurement, in the database.
--
-- D-432 says a theme only becomes available once it clears the contrast
-- measurement, and a check that lives in the editor is skipped by every other
-- writer. This one lives in the database and runs at publish, so no writer
-- reaches the screens without passing it. The same arithmetic is repeated in
-- the editor's colorMath.ts, so the suggestion offered there is the shade this
-- function will accept.
-- ---------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.nazra_hex_luminance(p_hex TEXT)
RETURNS NUMERIC
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  r NUMERIC;
  g NUMERIC;
  b NUMERIC;
BEGIN
  IF p_hex !~* '^#[0-9a-f]{6}$' THEN
    RAISE EXCEPTION 'اللون لازم يكون بصيغة #rrggbb — القيمة: %', p_hex;
  END IF;
  r := ('x' || substr(p_hex, 2, 2))::bit(8)::INT / 255.0;
  g := ('x' || substr(p_hex, 4, 2))::bit(8)::INT / 255.0;
  b := ('x' || substr(p_hex, 6, 2))::bit(8)::INT / 255.0;
  r := CASE WHEN r <= 0.03928 THEN r / 12.92 ELSE power((r + 0.055) / 1.055, 2.4) END;
  g := CASE WHEN g <= 0.03928 THEN g / 12.92 ELSE power((g + 0.055) / 1.055, 2.4) END;
  b := CASE WHEN b <= 0.03928 THEN b / 12.92 ELSE power((b + 0.055) / 1.055, 2.4) END;
  RETURN 0.2126 * r + 0.7152 * g + 0.0722 * b;
END;
$$;

CREATE OR REPLACE FUNCTION public.nazra_contrast(p_foreground TEXT, p_background TEXT)
RETURNS NUMERIC
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT (greatest(a, b) + 0.05) / (least(a, b) + 0.05)
  FROM (SELECT public.nazra_hex_luminance(p_foreground) AS a,
               public.nazra_hex_luminance(p_background) AS b) AS pair;
$$;

COMMENT ON FUNCTION public.nazra_contrast(TEXT, TEXT) IS
  'WCAG 2.1 contrast ratio between two #rrggbb colours. Used to gate publishing, not to advise.';

-- The text a surface should carry, white or black, whichever reads better.
--
-- This is a display helper only. It is NOT an acceptance rule and must not be
-- used as one: the best of white and black is never below 4.58, so a gate built
-- on it would accept every colour and refuse nothing. The gate above judges the
-- pair the approved design actually draws — white text on the brand colour.
CREATE OR REPLACE FUNCTION public.nazra_best_text(p_background TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN public.nazra_contrast(p_background, '#FFFFFF') >= public.nazra_contrast(p_background, '#000000')
      THEN '#FFFFFF'
    ELSE '#000000'
  END;
$$;

COMMENT ON FUNCTION public.nazra_best_text(TEXT) IS
  'Display helper for surfaces that do derive their text colour. NOT an acceptance rule: the best of white and black is never below 4.58, so gating on it would accept every colour.';

CREATE OR REPLACE FUNCTION public.nazra_check_appearance(p_values JSONB)
RETURNS VOID
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_colour TEXT;
  v_size NUMERIC;
  v_weight INTEGER;
  v_line NUMERIC;
  v_density TEXT;
  v_role TEXT;
  v_value NUMERIC;
BEGIN
  IF p_values IS NULL THEN
    RETURN;
  END IF;

  -- The brand colour is drawn with white text: buttons, tabs and the active
  -- nav item in the approved screen. So the gate is the pair the design
  -- actually uses, white on the colour — not the best of two texts. Deriving
  -- the best text would make the floor 4.58 and the gate could never refuse
  -- anything, which is a gate in name only.
  v_colour := p_values->>'primary_color';
  IF v_colour IS NOT NULL AND public.nazra_contrast(v_colour, '#FFFFFF') < 4.5 THEN
    RAISE EXCEPTION 'لون الشركة % مش بيعدّي 4.5:1 مع النص الأبيض (النسبة %) — اختار درجة أغمق بنفس الدرجة والصبغة',
      v_colour, round(public.nazra_contrast(v_colour, '#FFFFFF'), 2);
  END IF;

  -- The accent is drawn as text on the page surface, so it is measured that
  -- way: the accent colour against the light page background.
  v_colour := p_values->>'accent_color';
  IF v_colour IS NOT NULL AND public.nazra_contrast(v_colour, '#F8FAFC') < 4.5 THEN
    RAISE EXCEPTION 'لون التمييز % مش بيعدّي 4.5:1 كنص على خلفية الصفحة (النسبة %)',
      v_colour, round(public.nazra_contrast(v_colour, '#F8FAFC'), 2);
  END IF;

  v_size := (p_values->>'base_font_size')::NUMERIC;
  IF v_size IS NOT NULL AND (v_size < 12 OR v_size > 18) THEN
    RAISE EXCEPTION 'حجم النص الأساسي لازم يكون بين 12 و18 — القيمة: %', v_size;
  END IF;

  v_weight := (p_values->>'heading_weight')::INTEGER;
  -- 600 is the column default and the weight the live screens use, so it has
  -- to pass: the guard follows the design, the design does not follow the guard.
  IF v_weight IS NOT NULL AND v_weight NOT IN (400, 600, 700) THEN
    RAISE EXCEPTION 'وزن العناوين لازم يكون 400 أو 600 أو 700 — القيمة: %', v_weight;
  END IF;

  v_line := (p_values->>'line_height')::NUMERIC;
  IF v_line IS NOT NULL AND (v_line < 1.4 OR v_line > 2) THEN
    RAISE EXCEPTION 'ارتفاع السطر لازم يكون بين 1.4 و2 — القيمة: %', v_line;
  END IF;

  v_density := p_values->>'density';
  IF v_density IS NOT NULL AND v_density NOT IN ('compact', 'comfortable', 'wide') THEN
    RAISE EXCEPTION 'الكثافة لازم تكون compact أو comfortable أو wide — القيمة: %', v_density;
  END IF;

  IF p_values ? 'role_sizes' THEN
    FOR v_role, v_value IN SELECT key, (value #>> '{}')::NUMERIC FROM jsonb_each(p_values->'role_sizes')
    LOOP
      IF v_value < 12 OR v_value > 24 THEN
        RAISE EXCEPTION 'مقاس الدور % لازم يكون بين 12 و24 — القيمة: %', v_role, v_value;
      END IF;
    END LOOP;
  END IF;
END;
$$;

COMMENT ON FUNCTION public.nazra_check_appearance(JSONB) IS
  'Rejects an appearance payload that breaks the agreed limits or the contrast gate. Called by publish_tenant_appearance() only: saving a draft is never blocked, publishing is the gate.';

-- Saving is never gated; publishing is.
--
-- The gate used to hang off a trigger on the row, so a company whose stored
-- colour predates the gate could not even save a draft: the write failed and
-- publish then answered "nothing is waiting to be published". A draft is a
-- scratchpad — it may hold a value that is not publishable yet, and the person
-- editing has to be able to put it down and come back. So there is no trigger
-- here: the only place the limits and the contrast gate are enforced is
-- publish_tenant_appearance(), which refuses and names the field.

-- ---------------------------------------------------------------
-- Publish: draft -> live columns, and keep the snapshot.
-- ---------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.publish_tenant_appearance()
RETURNS public.tenant_appearance_versions
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public', 'pg_temp'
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
    WHERE ur.user_id = auth.uid()
      AND ur.role = 'admin'
      AND ur.tenant_id = v_tenant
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

  -- Publishing is where a stored row that predates the gate gets caught: the
  -- draft is judged together with the values it would replace, and the report
  -- names the field that has to be fixed. Saving and restoring stay open.
  BEGIN
    PERFORM public.nazra_check_appearance(public.tenant_appearance_snapshot(v_row) || v_draft);
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'النشر مرفوض — القيمة دي محتاجة تصليح قبل النشر: %', SQLERRM;
  END;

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
SET search_path = 'public', 'pg_temp'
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
    WHERE ur.user_id = auth.uid()
      AND ur.role = 'admin'
      AND ur.tenant_id = v_tenant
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
