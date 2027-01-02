-- rollback: 20270102120000_auth_schema_usage_grants
revoke usage on schema auth from anon, authenticated, service_role;
