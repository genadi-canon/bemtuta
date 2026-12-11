import { NextResponse } from "next/server";
import { createAdminClient } from "@/lib/supabase/admin";
import { adminIds, notifyUsers } from "@/lib/notify";
import { weeklyReportText } from "@/lib/pilotReport";
import type { PilotWeek } from "@/lib/types";

// Runs daily at 06:00 UTC (vercel.json; the free Vercel plan allows one run a day): expires stale tasks
// and alerts admins about open tasks from the last day that still have no offer. On Sundays, when
// WEEKLY_REPORT=on, it also sends admins the pilot metrics of the week that just ended.
export async function GET(request: Request) {
  if (request.headers.get("authorization") !== `Bearer ${process.env.CRON_SECRET}`) {
    return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  }
  const admin = createAdminClient();
  const { data: expired } = await admin.rpc("expire_tasks");

  const now = Date.now();
  const { data: stale } = await admin
    .from("tasks")
    .select("id, title, offers(count)")
    .eq("status", "open")
    .lt("created_at", new Date(now - 60 * 60 * 1000).toISOString())
    .gte("created_at", new Date(now - 25 * 60 * 60 * 1000).toISOString());
  const noOffers = ((stale ?? []) as { id: string; title: string; offers: { count: number }[] }[]).filter((t) => (t.offers[0]?.count ?? 0) === 0);
  const admins = await adminIds();
  for (const task of noOffers) await notifyUsers(admins, "noOffers", { title: task.title, taskId: task.id });

  let weeklyReport = false;
  const weekday = new Intl.DateTimeFormat("en-US", { weekday: "short", timeZone: "Asia/Jerusalem" }).format(new Date(now));
  if (process.env.WEEKLY_REPORT === "on" && (weekday === "Sun" || new URL(request.url).searchParams.has("weekly"))) {
    // Row 0 is the week that started today; row 1 is the week that just ended.
    const { data: weeks, error } = await admin.rpc("pilot_weekly_metrics", { p_weeks: 2 });
    const last = (weeks as PilotWeek[] | null)?.[1];
    if (error) console.error(`[cron] weekly metrics: ${error.message}`);
    if (last) {
      await notifyUsers(admins, "weeklyReport", { text: { he: weeklyReportText(last, "he"), ru: weeklyReportText(last, "ru") } });
      weeklyReport = true;
    }
  }

  return NextResponse.json({ expired, alerted: noOffers.length, weeklyReport });
}
