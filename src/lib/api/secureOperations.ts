/**
 * Centralized Secure Operations Layer
 * Q1 Enterprise Transformation - Foundation & Governance
 * 
 * This module provides server-validated operations for sensitive data.
 * All operations go through Edge Functions for permission and limit validation.
 */

import { supabase } from '@/integrations/supabase/client';
import { logErrorSafely, getSafeErrorMessage } from '@/lib/errorHandler';

// ============================================
// Types
// ============================================

export interface ValidationResult {
  valid: boolean;
  message?: string;
  error?: string;
  code?: string;
  details?: Record<string, unknown>;
}

export interface OperationResult<T> {
  success: boolean;
  data?: T;
  error?: string;
  code?: string;
  details?: Record<string, unknown>;
}

export interface InvoiceValidationData {
  customer_id: string;
  total_amount: number;
  payment_method?: string;
  items?: Array<{
    product_id: string;
    quantity: number;
    unit_price: number;
  }>;
}

export interface PaymentData {
  customer_id: string;
  invoice_id?: string;
  amount: number;
  /**
   * قيم enum القاعدة الفعلية هي: cash · bank_transfer · credit · advance_payment · installment.
   * 'credit_card' و'check' مابقوش موجودين في الـenum — سايبينهم هنا للتوافق مع نداءات قديمة،
   * وأي نداء بيهم بيترفض من القاعدة. القيم الصحيحة هي الخمسة الأولى.
   */
  payment_method: 'cash' | 'bank_transfer' | 'credit' | 'advance_payment' | 'installment' | 'credit_card' | 'check';
  // Generated server-side by the trg_generate_payment_number BEFORE INSERT trigger.
  payment_number?: string;
  reference_number?: string;
  notes?: string;
  /** صندوق النقدية — إلزامي للدفعة النقدية (الEdge بيرفض من غيره بـREGISTER_REQUIRED) */
  cash_register_id?: string;
}

export interface ExpenseApprovalData {
  expense_id: string;
  action: 'approve' | 'reject';
  rejection_reason?: string;
}

export interface StockMovementData {
  product_id: string;
  variant_id?: string;
  movement_type: 'in' | 'out' | 'transfer' | 'adjustment';
  quantity: number;
  from_warehouse_id?: string;
  to_warehouse_id?: string;
  reference_type?: string;
  reference_id?: string;
  notes?: string;
}

// ============================================
// Validation Functions
// ============================================

/**
 * Validate invoice data before creation
 * Checks: permissions, financial limits, customer credit limit, product availability
 */
export async function validateInvoice(
  invoiceData: InvoiceValidationData
): Promise<ValidationResult> {
  try {
    const { data, error } = await supabase.functions.invoke('validate-invoice', {
      body: { invoice_data: invoiceData }
    });

    if (error) {
      logErrorSafely('secureOperations.validateInvoice', error);
      // Non-2xx responses carry { code, error } in the body, not in `data`.
      const body = await readFunctionErrorBody(error);
      if (body) {
        return {
          valid: false,
          code: body.code || 'VALIDATION_ERROR',
          error: getErrorMessage(body.code || '', body.error || `فشل التحقق من الفاتورة (HTTP ${body.status})`),
          ...(body.details ? { details: body.details } : {}),
        };
      }
      return {
        valid: false,
        error: getSafeErrorMessage(error) || 'فشل التحقق من الفاتورة',
        code: 'VALIDATION_ERROR'
      };
    }

    return data as ValidationResult;
  } catch (err) {
    logErrorSafely('secureOperations.validateInvoice.unexpected', err);
    return {
      valid: false,
      error: err instanceof Error && err.message ? `تعذر التحقق من الفاتورة: ${err.message}` : 'خطأ غير متوقع أثناء التحقق',
      code: 'UNEXPECTED_ERROR'
    };
  }
}

/**
 * Process payment with server-side validation
 * Handles: permission check, invoice validation, balance updates
 */
export async function processPayment(
  paymentData: PaymentData,
  options: { idempotencyKey?: string; correlationId?: string } = {},
): Promise<OperationResult<{ payment_id: string }>> {
  try {
    const { buildRequestHeaders, newIdempotencyKey } = await import('@/lib/requestHeaders');
    const headers = buildRequestHeaders({
      idempotencyKey: options.idempotencyKey || newIdempotencyKey(),
      correlationId: options.correlationId,
    });
    const { data, error } = await supabase.functions.invoke('process-payment', {
      body: { payment_data: paymentData },
      headers,
    });

    if (error) {
      logErrorSafely('secureOperations.processPayment', error);
      const body = await readFunctionErrorBody(error);
      if (body?.error) {
        return { success: false, error: body.error, code: body.code || 'PAYMENT_ERROR' };
      }
      return {
        success: false,
        error: getSafeErrorMessage(error) || 'فشل معالجة الدفعة',
        code: 'PAYMENT_ERROR'
      };
    }

    if (!data.success) {
      return {
        success: false,
        error: data.error,
        code: data.code,
        details: data.details
      };
    }

    return {
      success: true,
      data: { payment_id: data.payment_id },
      details: data.details
    };
  } catch (err) {
    logErrorSafely('secureOperations.processPayment.unexpected', err);
    return {
      success: false,
      error: 'خطأ غير متوقع أثناء معالجة الدفعة',
      code: 'UNEXPECTED_ERROR'
    };
  }
}

/**
 * Approve or reject expense with workflow validation
 * Ensures: proper role, not self-approval, status validation
 */
export async function approveExpense(
  approvalData: ExpenseApprovalData
): Promise<OperationResult<void>> {
  try {
    const { data, error } = await supabase.functions.invoke('approve-expense', {
      body: approvalData
    });

    if (error) {
      // Non-2xx responses carry the workflow code in the response body,
      // not in `data`. Preserve expected denials instead of losing them.
      const context: unknown = typeof error === 'object' && error !== null && 'context' in error
        ? error.context : undefined;
      if (context instanceof Response) {
        let body: unknown;
        try { body = await context.clone().json(); } catch { /* non-JSON response */ }
        const code = typeof body === 'object' && body !== null && 'code' in body && typeof body.code === 'string'
          ? body.code : context.status === 403 ? 'NO_PERMISSION' : context.status === 401 ? 'UNAUTHORIZED' : undefined;
        if (code) return { success: false, code, error: getErrorMessage(code) };
      }
      logErrorSafely('secureOperations.approveExpense', error);
      return {
        success: false,
        error: getSafeErrorMessage(error) || 'فشل معالجة المصروف',
        code: 'APPROVAL_ERROR'
      };
    }

    if (!data.success) {
      return {
        success: false,
        error: data.error,
        code: data.code,
        details: data.details
      };
    }

    return {
      success: true,
      details: data.details
    };
  } catch (err) {
    logErrorSafely('secureOperations.approveExpense.unexpected', err);
    return {
      success: false,
      error: 'خطأ غير متوقع أثناء معالجة المصروف',
      code: 'UNEXPECTED_ERROR'
    };
  }
}

/**
 * Process stock movement with inventory validation
 * Validates: permissions, stock availability, warehouse existence
 */
export async function processStockMovement(
  movementData: StockMovementData
): Promise<OperationResult<{ movement_id: string }>> {
  try {
    const { data, error } = await supabase.functions.invoke('stock-movement', {
      body: { movement_data: movementData }
    });

    if (error) {
      logErrorSafely('secureOperations.processStockMovement', error);
      return {
        success: false,
        error: getSafeErrorMessage(error) || 'فشل تنفيذ حركة المخزون',
        code: 'MOVEMENT_ERROR'
      };
    }

    if (!data.success) {
      return {
        success: false,
        error: data.error,
        code: data.code,
        details: data.details
      };
    }

    return {
      success: true,
      data: { movement_id: data.movement_id },
      details: data.details
    };
  } catch (err) {
    logErrorSafely('secureOperations.processStockMovement.unexpected', err);
    return {
      success: false,
      error: 'خطأ غير متوقع أثناء تنفيذ حركة المخزون',
      code: 'UNEXPECTED_ERROR'
    };
  }
}

// ============================================
// Permission Verification (Server-Side)
// ============================================

/**
 * Verify permission on server using database function
 * This is the authoritative check - frontend checks are UI hints only
 */
export async function verifyPermissionOnServer(
  section: string,
  action: 'view' | 'create' | 'edit' | 'delete'
): Promise<boolean> {
  try {
    const { data: { user } } = await supabase.auth.getUser();
    if (!user?.id) return false;

    const { data, error } = await supabase.rpc('check_section_permission', {
      _user_id: user.id,
      _section: section,
      _action: action
    });

    if (error) {
      logErrorSafely('secureOperations.verifyPermissionOnServer', error);
      return false;
    }

    return data === true;
  } catch (err) {
    logErrorSafely('secureOperations.verifyPermissionOnServer.unexpected', err);
    return false;
  }
}

/**
 * Verify financial limit on server
 */
export async function verifyFinancialLimit(
  limitType: 'discount' | 'credit' | 'invoice',
  value: number
): Promise<boolean> {
  try {
    const { data: { user } } = await supabase.auth.getUser();
    if (!user?.id) return false;

    const { data, error } = await supabase.rpc('check_financial_limit', {
      _user_id: user.id,
      _limit_type: limitType,
      _value: value
    });

    if (error) {
      logErrorSafely('secureOperations.verifyFinancialLimit', error);
      return false;
    }

    return data === true;
  } catch (err) {
    logErrorSafely('secureOperations.verifyFinancialLimit.unexpected', err);
    return false;
  }
}

// ============================================
// Error Message Helpers
// ============================================

/**
 * Get user-friendly error message based on error code
 */
/**
 * Read the JSON body of a non-2xx edge-function response ({ code, error, details }).
 * Returns null when the error has no HTTP response (e.g. network failure).
 */
export async function readFunctionErrorBody(
  error: unknown,
): Promise<{ status: number; code?: string; error?: string; details?: Record<string, unknown> } | null> {
  const context: unknown = typeof error === 'object' && error !== null && 'context' in error
    ? (error as { context: unknown }).context : undefined;
  if (!(context instanceof Response)) return null;
  let body: Record<string, unknown> = {};
  try { body = (await context.clone().json()) as Record<string, unknown>; } catch { /* non-JSON */ }
  const code = typeof body.code === 'string' ? body.code
    : context.status === 401 ? 'UNAUTHORIZED' : context.status === 403 ? 'NO_PERMISSION' : undefined;
  return {
    status: context.status,
    ...(code ? { code } : {}),
    ...(typeof body.error === 'string' ? { error: body.error } : {}),
    ...(typeof body.details === 'object' && body.details ? { details: body.details as Record<string, unknown> } : {}),
  };
}

export function getErrorMessage(code: string, fallback?: string): string {
  const messages: Record<string, string> = {
    'UNAUTHORIZED': 'يجب تسجيل الدخول للقيام بهذا الإجراء',
    'INVALID_TOKEN': 'انتهت صلاحية الجلسة، يرجى تسجيل الدخول مجدداً',
    'NO_PERMISSION': 'ليس لديك صلاحية للقيام بهذا الإجراء',
    'LIMIT_EXCEEDED': 'المبلغ يتجاوز الحد المسموح لك',
    'CREDIT_LIMIT_EXCEEDED': 'تم تجاوز الحد الائتماني للعميل',
    'CUSTOMER_NOT_FOUND': 'العميل غير موجود',
    'INVOICE_NOT_FOUND': 'الفاتورة غير موجودة',
    'PRODUCT_NOT_FOUND': 'المنتج غير موجود',
    'INSUFFICIENT_STOCK': 'الكمية المطلوبة غير متوفرة في المخزون',
    'AMOUNT_EXCEEDS_BALANCE': 'المبلغ يتجاوز رصيد الفاتورة المتبقي',
    'INACTIVE_PRODUCTS': 'بعض المنتجات غير نشطة',
    'SELF_APPROVAL': 'لا يمكنك الموافقة على مصروفاتك الخاصة',
    'INVALID_STATUS': 'حالة العنصر لا تسمح بهذا الإجراء',
    'MISSING_DATA': 'بيانات ناقصة',
    'MISSING_REASON': 'يجب إدخال سبب الرفض',
    'MISSING_WAREHOUSE': 'يجب تحديد المستودع',
    'INTERNAL_ERROR': 'حدث خطأ داخلي، يرجى المحاولة لاحقاً',
    'RATE_LIMITED': 'تم تجاوز حد الطلبات المسموح، حاول لاحقاً',
    'NO_TENANT': 'حسابك غير مرتبط بشركة',
    'PRODUCTS_NOT_FOUND': 'بعض المنتجات غير موجودة في شركتك',
    'PERMISSION_ERROR': 'تعذر التحقق من الصلاحيات',
    'LIMIT_ERROR': 'تعذر التحقق من الحد المالي',
    'PRODUCTS_ERROR': 'تعذر التحقق من المنتجات',
  };

  return messages[code] || fallback || 'حدث خطأ غير متوقع';
}

