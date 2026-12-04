// One place that turns an error from a user-scoped permission RPC (has_role, check_section_permission,
// check_financial_limit, get_current_tenant) into an HTTP answer.
//  - ACCOUNT_INACTIVE (message text, raised by get_current_tenant for a suspended user) -> 403.
//  - Any other error (including SQLSTATE 42501, which can also mean a wrong REVOKE or a call without a JWT) -> 503 and a retry hint.
// Suspending a user does NOT invalidate an already issued JWT: this check only stops the data path, not the session.

export type RpcError = { message?: string; code?: string } | null | undefined;

export function isAccountInactive(err: RpcError): boolean {
  return String(err?.message ?? '').includes('ACCOUNT_INACTIVE');
}

export function permissionFailureResponse(
  err: RpcError,
  headers: Record<string, string>,
  extra: Record<string, unknown> = {},
): Response {
  if (isAccountInactive(err)) {
    return new Response(
      JSON.stringify({ success: false, error: 'Account inactive', code: 'ACCOUNT_INACTIVE', ...extra }),
      { status: 403, headers },
    );
  }
  return new Response(
    JSON.stringify({ success: false, error: 'Permission check unavailable', code: 'PERMISSION_CHECK_UNAVAILABLE', ...extra }),
    { status: 503, headers: { ...headers, 'Retry-After': '30' } },
  );
}
