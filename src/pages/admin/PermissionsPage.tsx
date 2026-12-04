import { useState } from 'react';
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
import { Shield, Save, Loader2, Users, Package, Receipt, FileText, Truck, Warehouse, CreditCard, BarChart3, Settings, ShieldCheck, Paperclip, Banknote, UserCog, Copy } from 'lucide-react';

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
      </div>
    </div>
  );
}
