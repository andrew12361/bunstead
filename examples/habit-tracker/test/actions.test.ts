import { Database } from "bun:sqlite";
import { describe, expect, test } from "bun:test";
import { dispatchAction } from "@spacestead/app-sdk";
import { actions, type HabitTrackerActions } from "../server/actions";
import type { ActionOutput } from "@spacestead/app-sdk";

type Dashboard = ActionOutput<HabitTrackerActions["getDashboard"]>;
type Roll = ActionOutput<HabitTrackerActions["rollDay"]>;

const TODAY = "2027-01-02";

function ctx() {
  const db = new Database(":memory:");
  return {
    db: () => db,
    appId: "habit-tracker",
    requestId: "example-test",
    signal: new AbortController().signal,
  };
}

async function dashboard(context: ReturnType<typeof ctx>): Promise<Dashboard> {
  return (await dispatchAction(actions, "getDashboard", { today: TODAY }, context)) as Dashboard;
}

describe("habit-tracker actions", () => {
  test("seeds demo habits idempotently with alive streaks and heatmap", async () => {
    const context = ctx();
    const first = await dashboard(context);
    const second = await dashboard(context);

    expect(first.habits.map((h) => h.name)).toEqual([
      "Morning run", "Read 20 pages", "Meditate 10 min",
      "Drink 2L of water", "Practice guitar",
    ]);
    expect(first.habits.map((h) => h.currentStreak)).toEqual([6, 12, 4, 9, 2]);
    expect(first.habits.map((h) => h.bestStreak)).toEqual([14, 12, 21, 9, 8]);
    expect(first.doneToday).toBe(2);
    expect(first.todayPct).toBe(40);
    expect(first.longestCurrentStreak).toBe(12);
    expect(first.weeklyPct).toBeGreaterThan(50);
    expect(first.heatmap).toHaveLength(84);
    expect(first.heatmap[83]).toMatchObject({ date: TODAY, count: 2 });
    expect(first.heatmap.filter((d) => d.count > 0).length).toBeGreaterThan(70);
    // Idempotent seed: a second read changes nothing.
    expect(second.totalCheckins).toBe(first.totalCheckins);
    expect(second.habits).toHaveLength(5);
    expect(first.lastSnapshot).toBeNull();
  });

  test("toggleCheckin flips today and extends / restores the streak", async () => {
    const context = ctx();
    const before = await dashboard(context);
    const run = before.habits[0]!;
    expect(run.doneToday).toBe(false);

    const checked = (await dispatchAction(
      actions, "toggleCheckin", { habitId: run.id, today: TODAY }, context,
    )) as Dashboard;
    expect(checked.doneToday).toBe(3);
    expect(checked.habits[0]).toMatchObject({ doneToday: true, currentStreak: 7 });

    const unchecked = (await dispatchAction(
      actions, "toggleCheckin", { habitId: run.id, today: TODAY }, context,
    )) as Dashboard;
    expect(unchecked.doneToday).toBe(2);
    // Streak survives an unchecked today (it ends yesterday).
    expect(unchecked.habits[0]).toMatchObject({ doneToday: false, currentStreak: 6 });

    await expect(
      dispatchAction(actions, "toggleCheckin", { habitId: 9999, today: TODAY }, context),
    ).rejects.toMatchObject({ code: "habit_not_found", status: 404 });
  });

  test("streak math: gaps break runs, pending today does not", async () => {
    const context = ctx();
    await dashboard(context);
    const added = (await dispatchAction(
      actions, "addHabit",
      { name: "Stretch", icon: "🤸", goalPerWeek: 3, today: TODAY }, context,
    )) as Dashboard;
    const stretch = added.habits.at(-1)!;
    expect(stretch).toMatchObject({ currentStreak: 0, bestStreak: 0, doneToday: false });

    // 28th alone, then 30th–1st: best run 3, current 3 (ends yesterday).
    for (const date of ["2026-12-28", "2026-12-30", "2026-12-31", "2027-01-01"]) {
      await dispatchAction(
        actions, "toggleCheckin",
        { habitId: stretch.id, date, today: TODAY }, context,
      );
    }
    let now = await dashboard(context);
    expect(now.habits.at(-1)).toMatchObject({ currentStreak: 3, bestStreak: 3 });

    // Checking in today extends the current run to 4, a new best.
    now = (await dispatchAction(
      actions, "toggleCheckin", { habitId: stretch.id, today: TODAY }, context,
    )) as Dashboard;
    expect(now.habits.at(-1)).toMatchObject({ currentStreak: 4, bestStreak: 4 });

    await expect(
      dispatchAction(actions, "addHabit", { name: "  " }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
  });

  test("rollDay snapshots once per date and is idempotent on re-run", async () => {
    const context = ctx();
    await dashboard(context);

    const first = (await dispatchAction(
      actions, "rollDay", { date: TODAY }, context,
    )) as Roll;
    expect(first).toMatchObject({
      date: TODAY, completed: 2, total: 5, pct: 40,
      longestStreak: 12, alreadyRolled: false,
    });
    expect(first.streaks.map((s) => s.currentStreak)).toEqual([6, 12, 4, 9, 2]);

    // A late check-in after the roll does not rewrite the snapshot…
    const habits = (await dashboard(context)).habits;
    await dispatchAction(
      actions, "toggleCheckin", { habitId: habits[0]!.id, today: TODAY }, context,
    );
    const rerun = (await dispatchAction(
      actions, "rollDay", { date: TODAY }, context,
    )) as Roll;
    expect(rerun).toMatchObject({ alreadyRolled: true, completed: 2, pct: 40 });
    expect(rerun.createdAt).toBe(first.createdAt);

    // …but the next day rolls fresh, and today-flags start unchecked.
    const next = (await dispatchAction(
      actions, "rollDay", { date: "2027-01-03" }, context,
    )) as Roll;
    expect(next).toMatchObject({ alreadyRolled: false, completed: 0, total: 5, pct: 0 });
    // Reading streak still counts through yesterday (the 2nd).
    expect(next.streaks.find((s) => s.name === "Read 20 pages")?.currentStreak).toBe(12);

    const after = await dashboard(context);
    expect(after.lastSnapshot).toMatchObject({ date: "2027-01-03", completed: 0 });
  });
});
