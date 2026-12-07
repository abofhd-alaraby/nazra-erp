-- Undo 20261207120000: drop the pinned search_path from save_user_permission_changes.
alter function public.save_user_permission_changes(uuid, jsonb, jsonb)
  reset search_path;
