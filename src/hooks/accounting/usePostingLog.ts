/**
 * usePostingLog — read-only feed of automated journal postings.
 */
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import {
  postingLogRepository,
  EnsureAccountsError,
} from "@/lib/repositories/postingLogRepository";
import { queryPresets } from "@/lib/queryConfig";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";

export function usePostingLog(limit = 200) {
  return useQuery({
    queryKey: ["document-posting-log", limit],
    queryFn: () => postingLogRepository.listRecent(limit),
    ...queryPresets.operational,
  });
}

/**
 * A failure the screen keeps after the toast is gone.
 *
 * The toast is transient, and the reference is the only thing support can use
 * to read the restricted failure log. So the failure stays here — with the
 * reference — until the user dismisses it or the next run succeeds.
 */
export interface EnsureAccountsFailure {
  /** General text plus the failing keys — no raw database text. */
  message: string;
  ref?: string;
  keys: string[];
  /** The call was undone in full: nothing was created or linked. */
  rolledBack: boolean;
}

export function useEnsureLogisticsAccounts() {
  const qc = useQueryClient();
  const [failure, setFailure] = useState<EnsureAccountsFailure | null>(null);

  const mutation = useMutation({
    mutationFn: () => postingLogRepository.ensureLogisticsAccounts(),
    onSuccess: (res) => {
      const c = res.created?.length ?? 0;
      const l = res.linked?.length ?? 0;
      setFailure(null);
      toast.success(`تم الإعداد — ${c} حساب جديد، ${l} ربط جديد`);
      qc.invalidateQueries({ queryKey: ["document-posting-log"] });
      qc.invalidateQueries({ queryKey: ["chart-of-accounts"] });
    },
    onError: (err) => {
      logErrorSafely("useEnsureLogisticsAccounts", err);
      if (err instanceof EnsureAccountsError) {
        setFailure({
          message: err.base,
          ref: err.ref,
          keys: err.keys,
          rolledBack: err.rolledBack,
        });
      } else {
        setFailure({
          message: getSafeErrorMessage(err),
          keys: [],
          rolledBack: false,
        });
      }
      toast.error(getSafeErrorMessage(err));
    },
  });

  return {
    ...mutation,
    failure,
    clearFailure: () => setFailure(null),
  };
}
