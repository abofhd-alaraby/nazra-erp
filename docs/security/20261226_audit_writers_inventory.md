# جرد الكتّاب على جدولي التدقيق — مقيس من pg_proc
# 2026-12-26 · بناء محلي · PostgreSQL 16

## activity_logs (٦ دوال، كلها SECURITY DEFINER، المالك postgres)
- admin_set_user_active(_user_id uuid, _active boolean) · definer=true · owner=postgres
- guard_invoice_self_approval() · definer=true · owner=postgres
- log_activity() · definer=true · owner=postgres
- log_bulk_operation(_action text, _entity_type text, _entity_ids uuid[], _details jsonb) · definer=true · owner=postgres
- save_role_section_permissions(_role_id uuid, _changes jsonb) · definer=true · owner=postgres
- save_user_permissions(_user_id uuid, _changes jsonb) · definer=true · owner=postgres

## audit_trail (٥ دوال، كلها SECURITY DEFINER، المالك postgres)
- save_role_field_permissions(_role_id uuid, _changes jsonb) · definer=true · owner=postgres
- save_user_limits(_user_id uuid, _limits jsonb) · definer=true · owner=postgres
- save_user_permission_changes(_user_id uuid, _sections jsonb, _items jsonb) · definer=true · owner=postgres
- set_user_active(_user_id uuid, _active boolean) · definer=true · owner=postgres
- track_changes() · definer=true · owner=postgres
