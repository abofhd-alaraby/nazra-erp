import { useEffect, useRef, useCallback } from "react";
import { notificationsRepository } from "@/lib/repositories";
import { useAlertSettings } from "./useAlertSettings";
import { logErrorSafely } from "@/lib/errorHandler";
import type { CustomerAlert } from "./useCustomerAlerts";

const SEEN_KEY = "customer-alerts-seen-keys";

function getSeenKeys(): Set<string> {
  try {
    const raw = localStorage.getItem(SEEN_KEY);
    return raw ? new Set(JSON.parse(raw)) : new Set();
  } catch {
    return new Set();
  }
}

function saveSeenKeys(keys: Set<string>) {
  localStorage.setItem(SEEN_KEY, JSON.stringify([...keys]));
}

/**
 * Play a subtle notification beep using HTML5 Audio fallback.
 * Uses AudioContext with resume() to handle browser autoplay policy.
 */
function playNotificationSound() {
  try {
    const ctx = new AudioContext();
    // Resume in case suspended (autoplay policy)
    const play = () => {
      const osc = ctx.createOscillator();
      const gain = ctx.createGain();
      osc.connect(gain);
      gain.connect(ctx.destination);
      osc.frequency.value = 800;
      gain.gain.value = 0.04;
      osc.start();
      osc.stop(ctx.currentTime + 0.12);
      setTimeout(() => ctx.close(), 300);
    };
    if (ctx.state === "suspended") {
      ctx
        .resume()
        .then(play)
        .catch(() => ctx.close());
    } else {
      play();
    }
  } catch {
    /* ignore unsupported browsers */
  }
}

/**
 * Watches for new alerts and:
 * 1. Inserts a notification row into the notifications table (with dedup)
 * 2. Plays a subtle sound if enabled
 */
export function useAlertNotifier(alerts: CustomerAlert[], userId?: string) {
  const { settings } = useAlertSettings();
  const prevKeysRef = useRef<Set<string>>(getSeenKeys());

  // Stable reference for sound setting
  const soundEnabledRef = useRef(settings.soundEnabled);
  soundEnabledRef.current = settings.soundEnabled;

  const processAlerts = useCallback(
    async (newAlerts: CustomerAlert[], uid: string) => {
      // Play sound once
      if (soundEnabledRef.current && newAlerts.length > 0) {
        playNotificationSound();
      }

      // Tenant is derived server-side by the RPC — never supplied by the client.
      const toInsert = newAlerts.slice(0, 10).map((a) => ({
        user_id: uid,
        title: getNotificationTitle(a.type),
        message: a.message,
        type:
          a.severity === "error"
            ? "alert"
            : a.severity === "warning"
              ? "warning"
              : "info",
        link: `/customers/${a.customerId}`,
      }));

      if (toInsert.length > 0) {
        try {
          const links = toInsert.map((n) => n.link);
          const existingSet = await notificationsRepository.existingTodayKeys(
            uid,
            links,
          );
          const filtered = toInsert.filter(
            (n) => !existingSet.has(`${n.title}|${n.link}`),
          );
          if (filtered.length > 0) {
            await notificationsRepository.createMany(filtered);
          }
        } catch (err) {
          logErrorSafely("useAlertNotifier:process", err);
        }
      }
    },
    [],
  );

  useEffect(() => {
    if (!alerts.length || !userId) return;

    const currentKeys = new Set(alerts.map((a) => `${a.type}-${a.customerId}`));
    const seenKeys = prevKeysRef.current;
    const newKeys: string[] = [];

    currentKeys.forEach((key) => {
      if (!seenKeys.has(key)) newKeys.push(key);
    });

    if (newKeys.length === 0) {
      prevKeysRef.current = currentKeys;
      saveSeenKeys(currentKeys);
      return;
    }

    const newAlerts = alerts.filter((a) =>
      newKeys.includes(`${a.type}-${a.customerId}`),
    );
    processAlerts(newAlerts, userId);

    prevKeysRef.current = currentKeys;
    saveSeenKeys(currentKeys);
  }, [alerts, userId, processAlerts]);
}

function getNotificationTitle(type: string): string {
  const titles: Record<string, string> = {
    credit_exceeded: "تنبيه: تجاوز حد ائتمان",
    overdue_payment: "تنبيه: فاتورة متأخرة",
    credit_approaching: "تنبيه: اقتراب من حد الائتمان",
    upcoming_due: "تنبيه: دفعة مستحقة قريباً",
    vip_no_contact: "تنبيه: عميل VIP بدون تواصل",
    sales_decline: "تنبيه: انخفاض مبيعات",
    inactive: "تنبيه: عميل خامل",
    new_customer: "تنبيه: عميل جديد",
  };
  return titles[type] || "تنبيه عملاء";
}
