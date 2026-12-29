import { useState, useCallback } from "react";
import { Upload, X, Image as ImageIcon } from "@/ui/icons";
import { Button } from "@/components/ui/button";
import { supabase } from "@/integrations/supabase/client";
import { extractStoragePath } from "@/lib/storageUrl";
import { useBrandingLogo } from "@/hooks/useBrandingLogo";
import { toast } from "sonner";
import { logErrorSafely } from "@/lib/errorHandler";

interface LogoUploadProps {
  currentLogoUrl?: string | null;
  onUpload: (url: string) => void;
  onRemove?: () => void;
}

const MAX_FILE_SIZE = 5 * 1024 * 1024; // 5MB
const ALLOWED_TYPES = ["image/png", "image/jpeg", "image/jpg"];

export function LogoUpload({
  currentLogoUrl,
  onUpload,
  onRemove,
}: LogoUploadProps) {
  const [uploading, setUploading] = useState(false);
  const [dragActive, setDragActive] = useState(false);
  const [previewUrl, setPreviewUrl] = useState<string | null>(null);
  // المخزن مسار دائم داخل bucket خاص؛ نوقّعه للعرض الحالي فقط
  const { logoUrl: resolvedCurrent } = useBrandingLogo(currentLogoUrl);
  const shownUrl = previewUrl ?? resolvedCurrent;

  const handleDrag = useCallback((e: React.DragEvent) => {
    e.preventDefault();
    e.stopPropagation();
    if (e.type === "dragenter" || e.type === "dragover") {
      setDragActive(true);
    } else if (e.type === "dragleave") {
      setDragActive(false);
    }
  }, []);

  const validateFile = (file: File): string | null => {
    if (!ALLOWED_TYPES.includes(file.type)) {
      return "يجب أن يكون الملف بصيغة PNG أو JPG";
    }
    if (file.size > MAX_FILE_SIZE) {
      return "حجم الملف يجب أن يكون أقل من 5MB";
    }
    return null;
  };

  const uploadFile = async (file: File) => {
    const error = validateFile(file);
    if (error) {
      toast.error(error);
      return;
    }

    setUploading(true);

    try {
      // Create preview
      const objectUrl = URL.createObjectURL(file);
      setPreviewUrl(objectUrl);

      // Generate unique filename under tenant folder (required by storage RLS)
      const { getCurrentTenantId } = await import("@/lib/tenantContext");
      const tenantId = await getCurrentTenantId();
      if (!tenantId) {
        throw new Error("No active tenant");
      }
      const fileExt = file.name.split(".").pop();
      const fileName = `${tenantId}/company-logo-${Date.now()}.${fileExt}`;

      // Upload to storage
      const { error: uploadError } = await supabase.storage
        .from("logos")
        .upload(fileName, file, {
          cacheControl: "3600",
          upsert: true,
        });

      if (uploadError) {
        throw uploadError;
      }

      // Bucket خاص والروابط الموقّعة تنتهي صلاحيتها، لذا يُحفظ المسار الدائم
      // ويُوقَّع عند كل عرض (useBrandingLogo / getStorageUrl).
      onUpload(fileName);
      toast.success("تم رفع الشعار بنجاح");
    } catch (error: unknown) {
      if (import.meta.env.DEV) {
        console.error("Upload error:", error);
      }
      toast.error("فشل رفع الشعار");
      setPreviewUrl(null);
    } finally {
      setUploading(false);
    }
  };

  const handleDrop = useCallback((e: React.DragEvent) => {
    e.preventDefault();
    e.stopPropagation();
    setDragActive(false);

    if (e.dataTransfer.files && e.dataTransfer.files[0]) {
      uploadFile(e.dataTransfer.files[0]);
    }
  }, []);

  const handleChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    if (e.target.files && e.target.files[0]) {
      uploadFile(e.target.files[0]);
    }
  };

  const handleRemove = async () => {
    const storedPath = extractStoragePath(
      currentLogoUrl || previewUrl || "",
      "logos",
    );
    if (storedPath) {
      try {
        await supabase.storage.from("logos").remove([storedPath]);
      } catch (error) {
        logErrorSafely("LogoUpload", error);
      }
    }

    setPreviewUrl(null);
    onRemove?.();
  };

  return (
    <div className="space-y-4">
      <div
        className={`relative border-2 border-dashed rounded-lg p-6 text-center transition-colors ${
          dragActive
            ? "border-primary bg-primary/5"
            : "border-muted-foreground/25 hover:border-muted-foreground/50"
        }`}
        onDragEnter={handleDrag}
        onDragLeave={handleDrag}
        onDragOver={handleDrag}
        onDrop={handleDrop}
      >
        {shownUrl ? (
          <div className="relative">
            <img
              src={shownUrl}
              alt="الشعار"
              className="max-h-32 mx-auto rounded-lg object-contain"
            />
            <Button
              type="button"
              variant="destructive"
              size="icon"
              className="absolute top-0 end-0 h-8 w-8"
              onClick={handleRemove}
            >
              <X className="h-4 w-4" />
            </Button>
          </div>
        ) : (
          <div className="space-y-2">
            <div className="mx-auto w-12 h-12 rounded-full bg-muted flex items-center justify-center">
              <ImageIcon className="h-6 w-6 text-muted-foreground" />
            </div>
            <div>
              <label className="cursor-pointer">
                <span className="text-primary font-medium">اختر ملف</span>
                <span className="text-muted-foreground">
                  {" "}
                  أو اسحب وأفلت هنا
                </span>
                <input
                  type="file"
                  className="hidden"
                  accept=".png,.jpg,.jpeg"
                  onChange={handleChange}
                  disabled={uploading}
                />
              </label>
            </div>
            <p className="text-xs text-muted-foreground">
              PNG أو JPG بحد أقصى 5MB
            </p>
          </div>
        )}

        {uploading && (
          <div className="absolute inset-0 bg-background/80 flex items-center justify-center rounded-lg">
            <div className="flex items-center gap-2">
              <Upload className="h-5 w-5 animate-bounce" />
              <span>جاري الرفع...</span>
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
