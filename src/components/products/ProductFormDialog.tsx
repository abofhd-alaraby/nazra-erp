import { CURRENCY_SUFFIX, formatMoney, formatPercent } from "@/lib/format";
import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { useMutation, useQueryClient, useQuery } from "@tanstack/react-query";
import { productRepository } from "@/application/queries/products";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { Switch } from "@/components/ui/switch";
import { useToast } from "@/hooks/use-toast";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";
import { productSchema, type ProductFormData } from "@/lib/validations";
import { StandardFormDialog } from "@/components/ui-kit";
import { useFormWizard } from "@/hooks/useFormWizard";
import { useFormDraft } from "@/hooks/useFormDraft";
import type { Database } from "@/integrations/supabase/types";

type Product = Database["public"]["Tables"]["products"]["Row"];
type ProductInsert = Database["public"]["Tables"]["products"]["Insert"];
type ProductCategory =
  Database["public"]["Tables"]["product_categories"]["Row"];

interface ProductFormDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  product?: Product | null;
}

const ProductFormDialog = ({
  open,
  onOpenChange,
  product,
}: ProductFormDialogProps) => {
  const { toast } = useToast();
  const queryClient = useQueryClient();
  const isEditing = !!product;

  const { data: categories = [] } = useQuery({
    queryKey: ["product-categories"],
    queryFn: () =>
      productRepository.findCategories() as Promise<ProductCategory[]>,
  });

  const {
    register,
    handleSubmit,
    reset,
    setValue,
    watch,
    formState: { errors },
  } = useForm<ProductFormData>({
    resolver: zodResolver(productSchema),
    defaultValues: {
      name: "",
      sku: "",
      description: "",
      category_id: "",
      cost_price: 0,
      selling_price: 0,
      min_stock: 0,
      image_url: "",
      weight_kg: 0,
      length_cm: 0,
      width_cm: 0,
      height_cm: 0,
      is_active: true,
    },
  });

  const wizard = useFormWizard({ totalSteps: 3 });
  const formData = watch();
  const { hasDraft, restoreDraft, clearDraft } = useFormDraft({
    key: `product_${product?.id || "new"}`,
    data: formData,
    enabled: !isEditing,
  });

  useEffect(() => {
    if (hasDraft && !isEditing && open) {
      const draft = restoreDraft();
      if (draft) {
        toast({
          title: "تم استعادة المسودة",
          description: "تم استرجاع بيانات المنتج المحفوظة",
        });
        reset(draft);
      }
    }
  }, [hasDraft, isEditing, open]);

  useEffect(() => {
    if (product) {
      reset({
        name: product.name,
        sku: product.sku || "",
        description: product.description || "",
        category_id: product.category_id || "",
        cost_price: Number(product.cost_price) || 0,
        selling_price: Number(product.selling_price) || 0,
        min_stock: product.min_stock || 0,
        image_url: product.image_url || "",
        weight_kg: Number(product.weight_kg) || 0,
        length_cm: Number(product.length_cm) || 0,
        width_cm: Number(product.width_cm) || 0,
        height_cm: Number(product.height_cm) || 0,
        is_active: product.is_active ?? true,
      });
    } else {
      reset({
        name: "",
        sku: "",
        description: "",
        category_id: "",
        cost_price: 0,
        selling_price: 0,
        min_stock: 0,
        image_url: "",
        weight_kg: 0,
        length_cm: 0,
        width_cm: 0,
        height_cm: 0,
        is_active: true,
      });
    }
    wizard.reset();
  }, [product, reset]);

  const mutation = useMutation({
    mutationFn: async (data: ProductFormData) => {
      const payload: ProductInsert = {
        name: data.name.trim(),
        sku: data.sku?.trim() || null,
        description: data.description?.trim() || null,
        category_id: data.category_id || null,
        cost_price: data.cost_price,
        selling_price: data.selling_price,
        min_stock: data.min_stock,
        image_url: data.image_url?.trim() || null,
        weight_kg: data.weight_kg || null,
        length_cm: data.length_cm || null,
        width_cm: data.width_cm || null,
        height_cm: data.height_cm || null,
        is_active: data.is_active,
      };
      if (isEditing) {
        await productRepository.update(product.id, payload);
      } else {
        await productRepository.create(payload);
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["products"] });
      clearDraft();
      toast({
        title: isEditing ? "تم تحديث المنتج بنجاح" : "تم إضافة المنتج بنجاح",
      });
      onOpenChange(false);
    },
    onError: (error) => {
      logErrorSafely("ProductFormDialog", error);
      toast({
        title: "حدث خطأ",
        description: getSafeErrorMessage(error),
        variant: "destructive",
      });
    },
  });

  const onSubmit = (data: ProductFormData) => mutation.mutate(data);
  const profitMargin = watch("selling_price") - watch("cost_price");
  const profitPercent =
    watch("cost_price") > 0
      ? formatPercent(profitMargin / watch("cost_price"), 1)
      : "0%";

  const Step1Basic = (
    <div className="space-y-4">
      <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
        <div className="md:col-span-2">
          <Label htmlFor="name">اسم المنتج *</Label>
          <Input
            id="name"
            {...register("name")}
            placeholder="أدخل اسم المنتج"
          />
          {errors.name && (
            <p className="text-sm text-destructive-text mt-1">
              {errors.name.message}
            </p>
          )}
        </div>
        <div>
          <Label htmlFor="sku">كود المنتج (SKU)</Label>
          <Input id="sku" {...register("sku")} placeholder="مثال: PRD-001" />
        </div>
        <div>
          <Label>التصنيف</Label>
          <Select
            value={watch("category_id")}
            onValueChange={(v) => setValue("category_id", v)}
          >
            <SelectTrigger>
              <SelectValue placeholder="اختر التصنيف" />
            </SelectTrigger>
            <SelectContent>
              {categories.map((c) => (
                <SelectItem key={c.id} value={c.id}>
                  {c.name}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>
        <div className="md:col-span-2">
          <Label htmlFor="description">الوصف</Label>
          <Textarea
            id="description"
            {...register("description")}
            placeholder="وصف المنتج..."
            rows={3}
          />
        </div>
        <div className="md:col-span-2">
          <Label htmlFor="image_url">رابط الصورة</Label>
          <Input
            id="image_url"
            {...register("image_url")}
            placeholder="https://..."
          />
        </div>
        <div className="md:col-span-2 flex items-center gap-3">
          <Switch
            id="is_active"
            checked={watch("is_active")}
            onCheckedChange={(c) => setValue("is_active", c)}
          />
          <Label htmlFor="is_active">منتج نشط</Label>
        </div>
      </div>
    </div>
  );

  const Step2Pricing = (
    <div className="space-y-4">
      <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
        <div>
          <Label htmlFor="cost_price">سعر التكلفة ({CURRENCY_SUFFIX})</Label>
          <Input
            id="cost_price"
            type="number"
            step="0.01"
            {...register("cost_price", { valueAsNumber: true })}
            placeholder="0"
          />
        </div>
        <div>
          <Label htmlFor="selling_price">سعر البيع ({CURRENCY_SUFFIX})</Label>
          <Input
            id="selling_price"
            type="number"
            step="0.01"
            {...register("selling_price", { valueAsNumber: true })}
            placeholder="0"
          />
        </div>
        <div className="md:col-span-2 p-4 bg-muted rounded-lg">
          <div className="flex justify-between items-center">
            <span>هامش الربح:</span>
            <span
              className={`font-bold ${profitMargin >= 0 ? "text-success-text" : "text-destructive-text"}`}
            >
              {formatMoney(profitMargin)} ({profitPercent}%)
            </span>
          </div>
        </div>
        <div>
          <Label htmlFor="min_stock">الحد الأدنى للمخزون</Label>
          <Input
            id="min_stock"
            type="number"
            {...register("min_stock", { valueAsNumber: true })}
            placeholder="0"
          />
        </div>
      </div>
    </div>
  );

  const Step3Dimensions = (
    <div className="space-y-4">
      <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
        <div>
          <Label htmlFor="weight_kg">الوزن (كجم)</Label>
          <Input
            id="weight_kg"
            type="number"
            step="0.01"
            {...register("weight_kg", { valueAsNumber: true })}
            placeholder="0"
          />
        </div>
        <div>
          <Label htmlFor="length_cm">الطول (سم)</Label>
          <Input
            id="length_cm"
            type="number"
            step="0.01"
            {...register("length_cm", { valueAsNumber: true })}
            placeholder="0"
          />
        </div>
        <div>
          <Label htmlFor="width_cm">العرض (سم)</Label>
          <Input
            id="width_cm"
            type="number"
            step="0.01"
            {...register("width_cm", { valueAsNumber: true })}
            placeholder="0"
          />
        </div>
        <div>
          <Label htmlFor="height_cm">الارتفاع (سم)</Label>
          <Input
            id="height_cm"
            type="number"
            step="0.01"
            {...register("height_cm", { valueAsNumber: true })}
            placeholder="0"
          />
        </div>
      </div>
    </div>
  );

  const wizardSteps = [
    { title: "البيانات الأساسية", content: Step1Basic },
    { title: "الأسعار والمخزون", content: Step2Pricing },
    { title: "الأبعاد", content: Step3Dimensions },
  ];

  return (
    <StandardFormDialog
      open={open}
      onOpenChange={onOpenChange}
      title={isEditing ? "تعديل المنتج" : "إضافة منتج جديد"}
      steps={wizardSteps}
      activeStep={wizard.currentStep}
      onNext={wizard.nextStep}
      onPrev={wizard.prevStep}
      onSubmit={handleSubmit(onSubmit)}
      progress={wizard.progress}
      isSubmitting={mutation.isPending}
      submitLabel={isEditing ? "تحديث" : "إضافة"}
      maxWidth="3xl"
    />
  );
};

export default ProductFormDialog;
