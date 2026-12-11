import { timingSafeEqual } from "node:crypto";
import { createAdminClient } from "@/lib/supabase/admin";
import { PILOT_TARGET_COMPLETED, PILOT_TARGET_OFFER_24H } from "@/lib/pilotReport";
import type { PilotWeek } from "@/lib/types";

// Weekly pilot metrics as CSV, for a Google Sheet:
//   =IMPORTDATA("https://<site>/api/metrics?key=<METRICS_KEY>")
// Aggregates only, no personal data. Without METRICS_KEY set, the route is off.
export const dynamic = "force-dynamic";

const columns: [keyof PilotWeek | "target_total" | "target_24h", string][] = [
  ["week_start", "שבוע (מיום ראשון)"],
  ["tasks_created", "משימות שפורסמו"],
  ["offer_24h_pct", "% עם הצעה תוך 24 שעות"],
  ["target_24h", "יעד 24 שעות %"],
  ["median_first_offer_min", "חציון דקות להצעה ראשונה"],
  ["tasks_no_offer", "בלי הצעה"],
  ["tasks_assigned", "נבחר נותן שירות"],
  ["tasks_cancelled", "בוטלו"],
  ["tasks_expired", "פג תוקף"],
  ["completed", "הושלמו בשבוע"],
  ["completed_total", "הושלמו מצטבר"],
  ["target_total", "יעד מצטבר"],
  ["revenue_nis", "מחזור ₪"],
  ["reviews", "ביקורות"],
  ["avg_stars", "דירוג ממוצע"],
  ["new_customers", "לקוחות חדשים"],
  ["returning_customers", "לקוחות חוזרים"],
  ["new_providers", "נותני שירות שנרשמו"],
  ["active_providers", "נותני שירות ששלחו הצעות"],
  ["approved_providers", "נותני שירות מאושרים (היום)"],
];

function sameKey(a: string, b: string) {
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
}

function cell(v: unknown) {
  if (v === null || v === undefined) return "";
  const s = String(v);
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

export async function GET(request: Request) {
  const expected = process.env.METRICS_KEY;
  const key = new URL(request.url).searchParams.get("key") ?? "";
  if (!expected || !sameKey(key, expected)) return new Response("unauthorized", { status: 401 });

  const weeks = Math.min(Math.max(Number(new URL(request.url).searchParams.get("weeks")) || 26, 1), 104);
  const { data, error } = await createAdminClient().rpc("pilot_weekly_metrics", { p_weeks: weeks });
  if (error) return new Response(error.message, { status: 500 });

  const rows = ((data ?? []) as PilotWeek[])
    .slice()
    .reverse() // oldest first, so new weeks append at the bottom of the sheet
    .map((w) =>
      columns
        .map(([k]) => (k === "target_total" ? PILOT_TARGET_COMPLETED : k === "target_24h" ? PILOT_TARGET_OFFER_24H : w[k]))
        .map(cell)
        .join(","),
    );
  const csv = [columns.map(([, h]) => cell(h)).join(","), ...rows].join("\n") + "\n";
  return new Response(csv, { headers: { "Content-Type": "text/csv; charset=utf-8", "Cache-Control": "no-store" } });
}
