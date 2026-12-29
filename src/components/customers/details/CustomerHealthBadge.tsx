import { memo } from "react";
import { useQuery } from "@tanstack/react-query";
import {
  customerRepository,
  type CustomerHealthResult,
} from "@/application/queries/customers";
import { Badge } from "@/components/ui/badge";
import {
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from "@/components/ui/tooltip";
import { Shield, ShieldAlert, ShieldCheck, ShieldX } from "@/ui/icons";
import { cn } from "@/lib/utils";

type HealthData = CustomerHealthResult;

const gradeConfig = {
  excellent: {
    label: "ممتاز",
    icon: ShieldCheck,
    className: "bg-success/10 text-success border-success/30",
  },
  good: {
    label: "جيد",
    icon: Shield,
    className: "bg-primary/10 text-primary-text border-primary/30",
  },
  warning: {
    label: "تحذير",
    icon: ShieldAlert,
    className: "bg-warning/10 text-warning border-warning/30",
  },
  critical: {
    label: "حرج",
    icon: ShieldX,
    className: "bg-destructive/10 text-destructive border-destructive/30",
  },
};

export function useCustomerHealthScore(customerId: string | undefined) {
  return useQuery({
    queryKey: ["customer-health-score", customerId],
    queryFn: (): Promise<HealthData> =>
      customerRepository.getHealthScore(customerId!),
    enabled: !!customerId,
    staleTime: 120000,
  });
}

interface CustomerHealthBadgeProps {
  customerId: string;
  compact?: boolean;
}

export const CustomerHealthBadge = memo(function CustomerHealthBadge({
  customerId,
  compact = false,
}: CustomerHealthBadgeProps) {
  const { data: health } = useCustomerHealthScore(customerId);

  if (!health || health.score === undefined) return null;

  const config = gradeConfig[health.grade] || gradeConfig.good;
  const Icon = config.icon;

  if (compact) {
    return (
      <Tooltip>
        <TooltipTrigger asChild>
          <Badge
            variant="outline"
            className={cn("gap-1 text-3xs px-1.5 py-0.5", config.className)}
          >
            <Icon className="h-3 w-3" />
            {health.score}
          </Badge>
        </TooltipTrigger>
        <TooltipContent side="top" className="max-w-[250px]">
          <p className="font-medium mb-1">
            التقييم الائتماني: {config.label} ({health.score}/100)
          </p>
          {health.recommendations?.length > 0 && (
            <ul className="text-xs space-y-0.5 list-disc pe-3">
              {health.recommendations.map((r, i) => (
                <li key={i}>{r}</li>
              ))}
            </ul>
          )}
        </TooltipContent>
      </Tooltip>
    );
  }

  return (
    <div
      className={cn(
        "flex items-center gap-2 px-3 py-2 rounded-lg border text-sm",
        config.className,
      )}
    >
      <Icon className="h-4 w-4 shrink-0" />
      <div className="flex-1 min-w-0">
        <span className="font-medium">{config.label}</span>
        <span className="text-xs me-1">({health.score}/100)</span>
      </div>
    </div>
  );
});
