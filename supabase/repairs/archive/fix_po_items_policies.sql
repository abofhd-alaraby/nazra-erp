CREATE POLICY poi_insert ON public.purchase_order_items FOR INSERT TO authenticated
  WITH CHECK (tenant_id = get_current_tenant() AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role)));
CREATE POLICY poi_update ON public.purchase_order_items FOR UPDATE TO authenticated
  USING (tenant_id = get_current_tenant() AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role)))
  WITH CHECK (tenant_id = get_current_tenant() AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role)));
CREATE POLICY poi_delete ON public.purchase_order_items FOR DELETE TO authenticated
  USING (tenant_id = get_current_tenant() AND (has_role(auth.uid(), 'admin'::app_role) OR has_role(auth.uid(), 'warehouse'::app_role)));
