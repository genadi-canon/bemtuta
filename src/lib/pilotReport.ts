import type { Lang } from "@/lib/i18n";
import type { PilotWeek } from "@/lib/types";

// Pilot targets from the plan: ~150 completed jobs by the end of week 12, >70% of requests get an offer within 24h.
export const PILOT_TARGET_COMPLETED = 150;
export const PILOT_TARGET_OFFER_24H = 70;

export function fmtMinutes(min: number | null) {
  if (min === null) return "—";
  if (min < 60) return `${min}m`;
  const h = Math.floor(min / 60);
  return `${h}h${min % 60 ? ` ${min % 60}m` : ""}`;
}

export function fmtWeek(isoDate: string, lang: Lang) {
  return new Intl.DateTimeFormat(lang === "he" ? "he-IL" : "ru-RU", { day: "numeric", month: "numeric", timeZone: "UTC" }).format(
    new Date(`${isoDate}T00:00:00Z`),
  );
}

const labels: Record<Lang, Record<string, string>> = {
  he: {
    head: "דוח שבועי, שבוע שמתחיל ב-",
    created: "משימות שפורסמו",
    offer24h: "קיבלו הצעה תוך 24 שעות",
    median: "זמן חציוני להצעה ראשונה",
    noOffer: "בלי הצעה בכלל",
    completed: "עבודות שהושלמו",
    total: "סה״כ מתחילת הפיילוט",
    revenue: "מחזור",
    reviews: "ביקורות",
    customers: "לקוחות חדשים / חוזרים",
    providers: "נותני שירות: נרשמו / שלחו הצעות / מאושרים",
  },
  ru: {
    head: "Недельный отчёт, неделя с ",
    created: "Опубликовано заданий",
    offer24h: "Предложение за 24 часа",
    median: "Медиана до первого предложения",
    noOffer: "Без предложений",
    completed: "Выполнено работ",
    total: "Всего с начала пилота",
    revenue: "Оборот",
    reviews: "Отзывы",
    customers: "Новые / повторные заказчики",
    providers: "Исполнители: новые / с предложениями / одобрены",
  },
};

// Plain-text summary of one week, sent to admins over WhatsApp/SMS.
export function weeklyReportText(w: PilotWeek, lang: Lang) {
  const l = labels[lang];
  const pct = w.offer_24h_pct === null ? "—" : `${w.offer_24h_pct}% (${lang === "he" ? "יעד" : "цель"} ${PILOT_TARGET_OFFER_24H}%)`;
  return [
    `📊 ${l.head}${fmtWeek(w.week_start, lang)}`,
    `${l.created}: ${w.tasks_created}`,
    `${l.offer24h}: ${pct}`,
    `${l.median}: ${fmtMinutes(w.median_first_offer_min)}`,
    `${l.noOffer}: ${w.tasks_no_offer}`,
    `${l.completed}: ${w.completed} (${l.total}: ${w.completed_total}/${PILOT_TARGET_COMPLETED})`,
    `${l.revenue}: ₪${w.revenue_nis.toLocaleString("he-IL")}`,
    `${l.reviews}: ${w.reviews}${w.avg_stars !== null ? ` · ★${Number(w.avg_stars).toFixed(1)}` : ""}`,
    `${l.customers}: ${w.new_customers} / ${w.returning_customers}`,
    `${l.providers}: ${w.new_providers} / ${w.active_providers} / ${w.approved_providers}`,
  ].join("\n");
}

// Pilot gates by pilot week. Week 1 starts on PILOT_START, a Sunday like every metrics week. The plan counts weeks
// Monday to Sunday from Dec 14, so each gate here closes one day before its date in the plan (week 2: Dec 26, week 12: Mar 6).
export const PILOT_START = process.env.PILOT_START ?? "2026-12-13";

type Gate = { approvedProviders?: number; completedTotal?: number; offer24hPct?: number };
export const PILOT_GATES: Record<number, Gate> = {
  2: { approvedProviders: 20 },
  6: { completedTotal: 40, offer24hPct: PILOT_TARGET_OFFER_24H },
  9: { completedTotal: 90 },
  12: { completedTotal: PILOT_TARGET_COMPLETED },
};

// 1-based pilot week for a week_start date, or null before the pilot.
export function pilotWeek(weekStart: string) {
  const days = (Date.parse(`${weekStart}T00:00:00Z`) - Date.parse(`${PILOT_START}T00:00:00Z`)) / 86_400_000;
  return days < 0 ? null : Math.floor(days / 7) + 1;
}

// Whether a week met its gate: true / false, or null when the week has no gate.
// "Approved providers" is today's count (no history is kept), so it is only exact for the current week.
export function gateMet(w: PilotWeek) {
  const n = pilotWeek(w.week_start);
  const g = n === null ? undefined : PILOT_GATES[n];
  if (!g) return null;
  if (g.approvedProviders !== undefined && w.approved_providers < g.approvedProviders) return false;
  if (g.completedTotal !== undefined && w.completed_total < g.completedTotal) return false;
  if (g.offer24hPct !== undefined && (w.offer_24h_pct ?? 0) < g.offer24hPct) return false;
  return true;
}
