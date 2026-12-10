-- Run as postgres (or a role with rights to alter postgres's default privileges).
-- Otherwise ALTER DEFAULT PRIVILEGES FOR ROLE postgres fails on permission.
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  GRANT USAGE, SELECT ON SEQUENCES TO authenticated, service_role;
