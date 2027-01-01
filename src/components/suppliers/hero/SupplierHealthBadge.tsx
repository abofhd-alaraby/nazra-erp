import { useQuery } from "@tanstack/react-query";
import { supplierRepository } from "@/application/queries/suppliers";
import { Badge } from "@/components/ui/badge";
import {
  Tooltip,
  TooltipContent,
  TooltipProvider,
  TooltipTrigger,
} from "@/components/ui/tooltip";
import { HeartPulse } from "@/ui/icons";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

interface SupplierHealthBadgeProps {
  supplierId: string;
}

const gradeConfig: Record<
  string,
  { label: string; color: string; bg: string }
> = {
  excellent: {
    label: "ممتاز",
    color: SURFACE_TONE_CLASS.success.text,
    bg: "bg-success/10 border-success/20",
  },
  good: {
    label: "جيد",
    color: SURFACE_TONE_CLASS.primary.text,
    bg: "bg-primary/10 border-primary/20",
  },
  warning: {
    label: "تحذير",
    color: SURFACE_TONE_CLASS.warning.text,
    bg: "bg-warning/10 border-warning/20",
  },
  critical: {
    label: "حرج",
    color: SURFACE_TONE_CLASS.destructive.text,
    bg: "bg-destructive/10 border-destructive/20",
  },
};

const SupplierHealthBadge = ({ supplierId }: SupplierHealthBadgeProps) => {
  const { data: health } = useQuery({
    queryKey: ["supplier-health", supplierId],
    queryFn: () => supplierRepository.getHealthScore(supplierId),
    staleTime: 120000,
  });

  if (!health || health.score === undefined) return null;

  const config = gradeConfig[health.grade] || gradeConfig.good;
  const recommendations = (health.recommendations || []) as string[];

  return (
    <TooltipProvider>
      <Tooltip>
        <TooltipTrigger asChild>
          <Badge
            variant="outline"
            className={`${config.bg} ${config.color} gap-1 cursor-help`}
          >
            <HeartPulse className="h-3 w-3" />
            {config.label} ({health.score}%)
          </Badge>
        </TooltipTrigger>
        <TooltipContent side="bottom" className="max-w-xs text-start" dir="rtl">
          <p className="font-bold mb-1">تقييم صحة المورد: {health.score}%</p>
          {recommendations.length > 0 && (
            <ul className="text-xs space-y-0.5">
              {recommendations.map((r: string, i: number) => (
                <li key={i}>• {r}</li>
              ))}
            </ul>
          )}
        </TooltipContent>
      </Tooltip>
    </TooltipProvider>
  );
};

export default SupplierHealthBadge;
