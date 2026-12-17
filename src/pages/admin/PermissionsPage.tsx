import { useEffect, useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { adminRepository } from '@/application/queries/admin';
import { toast } from 'sonner';
import { getSafeErrorMessage, logErrorSafely } from '@/lib/errorHandler';
import PageHeader from '@/components/navigation/PageHeader';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle, CardDescription } from '@/components/ui/card';
import { Badge } from '@/components/ui/badge';
import { Checkbox } from '@/components/ui/checkbox';
import { Switch } from '@/components/ui/switch';
import { ScrollArea } from '@/components/ui/scroll-area';
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select';
import {
  Accordion,
  AccordionContent,
  AccordionItem,
  AccordionTrigger,
} from '@/components/ui/accordion';
import { Shield, Save, Loader2, Users, Package, Receipt, FileText, Truck, Warehouse, CreditCard, BarChart3, Settings, ShieldCheck, Paperclip, Banknote, UserCog, Copy } from '@/ui/icons';

const sections = [
  { id: 'customers', name: 'العملاء', icon: Users, color: 'text-blue-600' },
  { id: 'products', name: 'المنتجات', icon: Package, color: 'text-emerald-600' },
  { id: 'categories', name: 'التصنيفات', icon: Package, color: 'text-emerald-600' },
  { id: 'inventory', name: 'المخزون', icon: Warehouse, color: 'text-emerald-600' },
  { id: 'suppliers', name: 'الموردين', icon: Truck, color: 'text-emerald-600' },
  { id: 'supplier_payments', name: 'مدفوعات الموردين', icon: Banknote, color: 'text-emerald-600' },
  { id: 'purchase_orders', name: 'أوامر الشراء', icon: FileText, color: 'text-emerald-600' },
  { id: 'quotations', name: 'عروض الأسعار', icon: FileText, color: 'text-blue-600' },
  { id: 'sales_orders', name: 'أوامر البيع', icon: FileText, color: 'text-blue-600' },
  { id: 'invoices', name: 'الفواتير', icon: Receipt, color: 'text-blue-600' },
  { id: 'payments', name: 'التحصيل', icon: CreditCard, color: 'text-blue-600' },
  { id: 'expenses', name: 'المصروفات', icon: Banknote, color: 'text-red-600' },
  { id: 'employees', name: 'الموظفين', icon: Users, color: 'text-purple-600' },
  { id: 'treasury', name: 'الخزينة', icon: CreditCard, color: 'text-amber-600' },
  { id: 'accounting', name: 'المحاسبة', icon: BarChart3, color: 'text-slate-600' },
  { id: 'reports', name: 'التقارير', icon: BarChart3, color: 'text-slate-600' },
  { id: 'attachments', name: 'المرفقات', icon: Paperclip, color: 'text-slate-600' },
  { id: 'settings', name: 'الإعدادات', icon: Settings, color: 'text-slate-600' },
  { id: 'admin', name: 'لوحة المدير', icon: ShieldCheck, color: 'text-red-600' },
];

/**
 * The fields the money gate reads. Keep this list and the RPC's whitelist in step:
 * a field added here with no reader is a switch that changes nothing.
 */
const moneyFields = [
  {
    section: 'invoices',
    field: 'money',
    label: 'مبالغ الفواتير (المفتاح الرئيسي)',
    hint: 'يقفل كل أرقام الفواتير: الإجمالي والمدفوع والمتبقي وشريط الأعمار',
  },
  {
    section: 'invoices',
    field: 'total_amount',
    label: 'إجمالي الفاتورة',
    hint: 'عمود total_amount — عمود حقيقي في جدول الفواتير',
  },
  {
    section: 'invoices',
    field: 'paid_amount',
    label: 'المدفوع',
    hint: 'عمود paid_amount — عمود حقيقي في جدول الفواتير',
  },
  {
    section: 'customers',
    field: 'money',
    label: 'مبالغ العملاء (المفتاح الرئيسي)',
    hint: 'يقفل الرصيد وحد الائتمان وكشف الحساب في شاشة العميل',
  },
];

/**
 * Where the switch is the section, not a field. The dashboard's money keys
 * (`today_revenue`, `outstanding_ar`, …) have no field row the app reads, so the
 * screen says so instead of offering a switch that would change nothing.
 */
const sectionLevelMoney = [
  {
    section: 'dashboard',
    label: 'مبالغ لوحة التحكم',
    hint: 'بتتحكم بمستوى القسم (المحاسبة/التقارير) — مفيش تحكم حقل بحقل للوحة',
  },
];

/**
 * Item permissions the database enforces. A missing row is a DENY here (the opposite of
 * the money fields above): public.effective_permission_item returns false when the role
 * has no row, so a new role posts nothing until this switch is turned on.
 */
const postingItems = [
  {
    key: 'accounting.post_documents',
    label: 'ترحيل المستندات المالية',
    hint: 'يفتح الاعتماد والترحيل والإلغاء والتحويل ومدفوعات الموردين ودمج العملاء — ١٧ دالة. المقفول هو الافتراضي.',
  },
  {
    key: 'accounting.reopen_fiscal_period',
    label: 'فتح فترة مالية مقفولة',
    hint: 'البت في طلبات فتح فترة مالية. إجراء رقابي منفصل عن الترحيل — الافتراضي للمدير والمحاسب.',
  },
];

const actions = [
  { id: 'can_view', name: 'عرض' },
  { id: 'can_create', name: 'إنشاء' },
  { id: 'can_edit', name: 'تعديل' },
  { id: 'can_delete', name: 'حذف' },
];

export default function PermissionsPage() {
  const queryClient = useQueryClient();
  const [selectedRoleId, setSelectedRoleId] = useState<string>('');
  const [permissions, setPermissions] = useState<Record<string, Record<string, boolean>>>({});
  const [copyFromRoleId, setCopyFromRoleId] = useState<string>('');
  const { data: roles } = useQuery({
    queryKey: ['custom-roles'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('custom_roles')
        .select('*')
        .eq('is_active', true)
        .order('name');
      
      if (error) throw error;
      return data;
    },
  });

  const { data: existingPermissions, isLoading } = useQuery({
    queryKey: ['role-permissions', selectedRoleId],
    queryFn: async () => {
      if (!selectedRoleId) return [];
      
      const { data, error } = await supabase
        .from('role_section_permissions')
        .select('*')
        .eq('role_id', selectedRoleId);
      
      if (error) throw error;
      
      // Convert to state format
      const permMap: Record<string, Record<string, boolean>> = {};
      data?.forEach(p => {
        permMap[p.section] = {
          can_view: p.can_view ?? false,
          can_create: p.can_create ?? false,
          can_edit: p.can_edit ?? false,
          can_delete: p.can_delete ?? false,
        };
      });
      setPermissions(permMap);
      
      return data;
    },
    enabled: !!selectedRoleId,
  });

  const { data: existingMoneyFields } = useQuery({
    queryKey: ['role-money-fields', selectedRoleId],
    queryFn: async () => {
      if (!selectedRoleId) return [];
      const { data, error } = await supabase
        .from('role_field_permissions')
        .select('section, field_name, can_view')
        .eq('role_id', selectedRoleId);
      if (error) throw error;
      return data ?? [];
    },
    enabled: !!selectedRoleId,
  });

  // A missing row means visible (that is how the gate reads it), so start every
  // switch on and let the saved rows turn the ones this role must not see off.
  const [moneyVisibility, setMoneyVisibility] = useState<Record<string, boolean>>({});
  useEffect(() => {
    const next: Record<string, boolean> = {};
    for (const f of moneyFields) next[`${f.section}.${f.field}`] = true;
    for (const row of existingMoneyFields ?? []) {
      const key = `${row.section}.${row.field_name}`;
      if (key in next) next[key] = row.can_view !== false;
    }
    setMoneyVisibility(next);
  }, [existingMoneyFields, selectedRoleId]);

  const saveMoneyMutation = useMutation({
    mutationFn: async () => {
      if (!selectedRoleId) throw new Error('اختر الدور أولاً');
      const changes: Record<string, Record<string, boolean>> = {};
      for (const f of moneyFields) {
        changes[f.section] = changes[f.section] || {};
        changes[f.section][f.field] = moneyVisibility[`${f.section}.${f.field}`] !== false;
      }
      const { error } = await supabase.rpc('save_role_field_permissions', {
        _role_id: selectedRoleId,
        _changes: changes,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['role-money-fields'] });
      queryClient.invalidateQueries({ queryKey: ['field-permissions'] });
      toast.success('تم حفظ حقول المبالغ');
    },
    onError: (error: unknown) => {
      logErrorSafely('PermissionsPage.saveMoneyMutation', error);
      const message = error instanceof Error ? error.message : String((error as { message?: string })?.message ?? '');
      // The screen ships before the migration that adds the writer: say which one.
      if (message.includes('save_role_field_permissions') || message.includes('Could not find the function')) {
        toast.error('حفظ حقول المبالغ محتاج تطبيق الميجريشن 20261216090000 على قاعدة البيانات');
        return;
      }
      toast.error(getSafeErrorMessage(error));
    },
  });

  const { data: existingPostingItems } = useQuery({
    queryKey: ['role-permission-items', selectedRoleId],
    queryFn: async () => {
      if (!selectedRoleId) return [];
      const { data, error } = await supabase
        .from('role_permission_items')
        .select('item_key, allowed')
        .eq('role_id', selectedRoleId);
      if (error) throw error;
      return data ?? [];
    },
    enabled: !!selectedRoleId,
  });

  // Deny by default: only a saved row with allowed = true opens the switch.
  const [postingPerms, setPostingPerms] = useState<Record<string, boolean>>({});
  useEffect(() => {
    const next: Record<string, boolean> = {};
    for (const item of postingItems) next[item.key] = false;
    for (const row of existingPostingItems ?? []) {
      if (row.item_key in next) next[row.item_key] = row.allowed === true;
    }
    setPostingPerms(next);
  }, [existingPostingItems, selectedRoleId]);

  const savePostingMutation = useMutation({
    mutationFn: async () => {
      if (!selectedRoleId) throw new Error('اختر الدور أولاً');
      const { error } = await supabase.rpc('save_role_permission_items', {
        _role_id: selectedRoleId,
        _items: postingPerms,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['role-permission-items'] });
      toast.success('تم حفظ صلاحية الترحيل');
    },
    onError: (error: unknown) => {
      logErrorSafely('PermissionsPage.savePostingMutation', error);
      const message = error instanceof Error ? error.message : String((error as { message?: string })?.message ?? '');
      if (message.includes('save_role_permission_items') || message.includes('Could not find the function')) {
        toast.error('حفظ صلاحية الترحيل محتاج تطبيق الميجريشن 20261217180100 على قاعدة البيانات');
        return;
      }
      toast.error(getSafeErrorMessage(error));
    },
  });

  const saveMutation = useMutation({
    mutationFn: async () => {
      if (!selectedRoleId) throw new Error('اختر الدور أولاً');

      // One atomic call: it never deletes, always writes the tenant, verifies the role
      // belongs to this company and logs before/after. The old delete-then-insert lost
      // any row the page could not read and wrote rows without a tenant.
      const payload: Record<string, Record<string, boolean>> = {};
      Object.entries(permissions).forEach(([section, perms]) => {
        payload[section] = {
          view: perms.can_view || false,
          create: perms.can_create || false,
          edit: perms.can_edit || false,
          delete: perms.can_delete || false,
        };
      });

      const { error } = await supabase.rpc('save_role_section_permissions', {
        _role_id: selectedRoleId,
        _changes: payload,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['role-permissions'] });
      toast.success('تم حفظ الصلاحيات بنجاح');
    },
    onError: (error: unknown) => {
      logErrorSafely('PermissionsPage.saveMutation', error);
      toast.error(getSafeErrorMessage(error));
    },
  });

  const togglePermission = (section: string, action: string) => {
    setPermissions(prev => ({
      ...prev,
      [section]: { ...prev[section], [action]: !(prev[section]?.[action] || false) },
    }));
  };

  const toggleAllForSection = (section: string, value: boolean) => {
    setPermissions(prev => ({
      ...prev,
      [section]: { can_view: value, can_create: value, can_edit: value, can_delete: value },
    }));
  };

  const copyPermissionsFrom = async (sourceRoleId: string) => {
    if (!sourceRoleId) return;
    try {
      const data = await adminRepository.listRolePermissions(sourceRoleId);
      const permMap: Record<string, Record<string, boolean>> = {};
      data.forEach(p => {
        permMap[p.section] = { can_view: p.can_view ?? false, can_create: p.can_create ?? false, can_edit: p.can_edit ?? false, can_delete: p.can_delete ?? false };
      });
      setPermissions(permMap);
      toast.success('تم نسخ الصلاحيات - اضغط حفظ لتطبيقها');
    } catch {
      toast.error('خطأ في نسخ الصلاحيات');
    }
  };

  const selectedRole = roles?.find(r => r.id === selectedRoleId);

  return (
    <div>
      <PageHeader
        title="إدارة الصلاحيات"
        description="تحديد صلاحيات كل دور على الأقسام المختلفة"
        showBack
        actions={
          selectedRoleId && (
            <Button onClick={() => saveMutation.mutate()} disabled={saveMutation.isPending}>
              {saveMutation.isPending ? (
                <Loader2 className="h-4 w-4 ms-2 animate-spin" />
              ) : (
                <Save className="h-4 w-4 ms-2" />
              )}
              حفظ الصلاحيات
            </Button>
          )
        }
      />

      <div className="space-y-6">
        {/* Role Selector */}
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <Shield className="h-5 w-5" />
              اختر الدور
            </CardTitle>
          </CardHeader>
          <CardContent>
            <Select value={selectedRoleId} onValueChange={setSelectedRoleId}>
              <SelectTrigger className="w-full max-w-sm">
                <SelectValue placeholder="اختر دوراً لتعديل صلاحياته" />
              </SelectTrigger>
              <SelectContent>
                {roles?.map((role) => (
                  <SelectItem key={role.id} value={role.id}>
                    <div className="flex items-center gap-2">
                      <div
                        className="h-3 w-3 rounded-full"
                        style={{ backgroundColor: role.color ?? undefined }}
                      />
                      {role.name}
                    </div>
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </CardContent>
        </Card>

        {/* Permissions Grid */}
        {selectedRoleId && (
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                صلاحيات {selectedRole?.name}
                {selectedRole?.is_system && (
                  <Badge variant="secondary">نظامي</Badge>
                )}
              </CardTitle>
              <CardDescription>
                حدد الصلاحيات المتاحة لهذا الدور على كل قسم
              </CardDescription>
            </CardHeader>
            <CardContent>
              {isLoading ? (
                <div className="flex items-center justify-center py-8">
                  <Loader2 className="h-6 w-6 animate-spin" />
                </div>
              ) : (
                <ScrollArea className="h-[500px] pe-4">
                  <Accordion
                    type="multiple"
                    className="space-y-2"
                    defaultValue={sections
                      .filter((s) => actions.some((a) => permissions[s.id]?.[a.id]))
                      .map((s) => s.id)}
                  >
                    {sections.map((section) => {
                      const Icon = section.icon;
                      const sectionPerms = permissions[section.id] || {};
                      const allChecked = actions.every(a => sectionPerms[a.id]);
                      const someChecked = actions.some(a => sectionPerms[a.id]);
                      
                      return (
                        <AccordionItem
                          key={section.id}
                          value={section.id}
                          className="border rounded-lg px-4"
                        >
                          <AccordionTrigger className="hover:no-underline">
                            <div className="flex items-center gap-3">
                              <Checkbox
                                checked={allChecked ? true : someChecked ? 'indeterminate' : false}
                                onCheckedChange={(checked) => {
                                  toggleAllForSection(section.id, checked === true);
                                }}
                                onClick={(e) => e.stopPropagation()}
                                aria-label={`${section.name}: ${allChecked ? 'كل الصلاحيات' : someChecked ? 'بعض الصلاحيات' : 'بدون صلاحيات'}`}
                              />
                              <Icon className={`h-5 w-5 ${section.color}`} />
                              <span className="font-medium">{section.name}</span>
                              {someChecked && !allChecked && (
                                <Badge variant="outline" className="text-xs">
                                  بعض الصلاحيات
                                </Badge>
                              )}
                              {allChecked && (
                                <Badge className="text-xs bg-success">
                                  كل الصلاحيات
                                </Badge>
                              )}
                            </div>
                          </AccordionTrigger>
                          <AccordionContent>
                            <div className="grid grid-cols-2 md:grid-cols-4 gap-4 py-4">
                              {actions.map((action) => (
                                <label
                                  key={action.id}
                                  className="flex items-center gap-2 cursor-pointer"
                                >
                                  <Checkbox
                                    checked={sectionPerms[action.id] || false}
                                    onCheckedChange={() => togglePermission(section.id, action.id)}
                                  />
                                  <span>{action.name}</span>
                                </label>
                              ))}
                            </div>
                          </AccordionContent>
                        </AccordionItem>
                      );
                    })}
                  </Accordion>
                </ScrollArea>
              )}
            </CardContent>
          </Card>
        )}

        {/* Money fields: the switch the money gate actually reads */}
        {selectedRoleId && (
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <Banknote className="h-5 w-5 text-amber-600" />
                حقول المبالغ
              </CardTitle>
              <CardDescription>
                اللي الدور ده يشوفه من المبالغ. إقفال الحقل يخفي الرقم من الشاشات والتقارير، والأعداد والحالات تفضل ظاهرة.
              </CardDescription>
            </CardHeader>
            <CardContent className="space-y-4">
              {moneyFields.map((f) => {
                const key = `${f.section}.${f.field}`;
                return (
                  <div key={key} className="flex items-start justify-between gap-4 rounded-lg border border-border p-3">
                    <div className="min-w-0">
                      <p className="font-medium">{f.label}</p>
                      <p className="text-xs text-muted-foreground">{f.hint}</p>
                    </div>
                    <Switch
                      checked={moneyVisibility[key] !== false}
                      onCheckedChange={(checked) =>
                        setMoneyVisibility((prev) => ({ ...prev, [key]: checked }))
                      }
                      aria-label={f.label}
                    />
                  </div>
                );
              })}
              {sectionLevelMoney.map((s) => (
                <div key={s.section} className="rounded-lg border border-dashed border-border bg-muted/30 p-3">
                  <div className="flex items-center justify-between gap-3">
                    <div className="min-w-0">
                      <p className="font-medium">{s.label}</p>
                      <p className="text-xs text-muted-foreground">{s.hint}</p>
                    </div>
                    <Badge variant="outline" className="shrink-0">بمستوى القسم</Badge>
                  </div>
                </div>
              ))}
              <div className="flex items-center justify-between gap-2 border-t border-border pt-4">
                <p className="text-xs text-muted-foreground">
                  الحقل المفتوح هو الافتراضي لما مفيش صف محفوظ.
                </p>
                <Button
                  onClick={() => saveMoneyMutation.mutate()}
                  disabled={saveMoneyMutation.isPending}
                >
                  {saveMoneyMutation.isPending ? (
                    <Loader2 className="h-4 w-4 ms-2 animate-spin" />
                  ) : (
                    <Save className="h-4 w-4 ms-2" />
                  )}
                  حفظ حقول المبالغ
                </Button>
              </div>
            </CardContent>
          </Card>
        )}

        {/* Item permissions the database enforces: posting financial documents */}
        {selectedRoleId && (
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <ShieldCheck className="h-5 w-5 text-amber-600" />
                صلاحيات الترحيل
              </CardTitle>
              <CardDescription>
                مين يرحّل مستند مالي. المقفول هو الافتراضي: الدور الجديد ما بيرحّلش غير لما تتفتح له من هنا، والقاعدة هي اللي بتنفذ.
              </CardDescription>
            </CardHeader>
            <CardContent className="space-y-4">
              {postingItems.map((item) => (
                <div key={item.key} className="flex items-start justify-between gap-4 rounded-lg border border-border p-3">
                  <div className="min-w-0">
                    <p className="font-medium">{item.label}</p>
                    <p className="text-xs text-muted-foreground">{item.hint}</p>
                  </div>
                  <Switch
                    checked={postingPerms[item.key] === true}
                    onCheckedChange={(checked) =>
                      setPostingPerms((prev) => ({ ...prev, [item.key]: checked }))
                    }
                    aria-label={item.label}
                  />
                </div>
              ))}
              <div className="flex items-center justify-between gap-2 border-t border-border pt-4">
                <p className="text-xs text-muted-foreground">
                  المقفول هو الافتراضي لما مفيش صف محفوظ.
                </p>
                <Button
                  onClick={() => savePostingMutation.mutate()}
                  disabled={savePostingMutation.isPending}
                >
                  {savePostingMutation.isPending ? (
                    <Loader2 className="h-4 w-4 ms-2 animate-spin" />
                  ) : (
                    <Save className="h-4 w-4 ms-2" />
                  )}
                  حفظ صلاحية الترحيل
                </Button>
              </div>
            </CardContent>
          </Card>
        )}
      </div>
    </div>
  );
}
