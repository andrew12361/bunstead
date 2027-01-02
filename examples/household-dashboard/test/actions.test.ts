import { Database } from "bun:sqlite";
import { describe, expect, test } from "bun:test";
import { dispatchAction } from "@spacestead/app-sdk";
import { actions } from "../server/actions";

function ctx() {
  const db = new Database(":memory:");
  return {
    db: () => db,
    appId: "household-dashboard",
    requestId: "example-test",
    signal: new AbortController().signal,
  };
}

type Dashboard = {
  stats: {
    choresDoneThisWeek: number;
    choresPending: number;
    groceriesLow: number;
    upcomingEvents: number;
    homeTempF: number;
    energyKwhToday: number;
  };
  weeklyActivity: Array<{ date: string; label: string; count: number }>;
  pendingChores: Array<{ id: number; title: string }>;
  lowStock: Array<{ id: number; name: string; quantity: number }>;
  upcomingEvents: Array<{ id: number; title: string }>;
  recentActivity: Array<{ id: number; kind: string; label: string; actor: string }>;
};

async function getDashboard(context: ReturnType<typeof ctx>): Promise<Dashboard> {
  return (await dispatchAction(actions, "getDashboard", {}, context)) as Dashboard;
}

describe("household-dashboard actions", () => {
  test("getDashboard seeds realistic demo data on first run", async () => {
    const dashboard = await getDashboard(ctx());

    expect(dashboard.stats.choresDoneThisWeek).toBe(14);
    expect(dashboard.stats.choresPending).toBe(5);
    expect(dashboard.stats.groceriesLow).toBe(4);
    expect(dashboard.stats.upcomingEvents).toBe(5);
    expect(dashboard.stats.homeTempF).toBeGreaterThan(60);
    expect(dashboard.stats.energyKwhToday).toBeGreaterThan(0);

    expect(dashboard.weeklyActivity).toHaveLength(7);
    expect(dashboard.weeklyActivity[6]?.label).toBeTruthy();
    const total = dashboard.weeklyActivity.reduce((sum, d) => sum + d.count, 0);
    expect(total).toBe(20); // 14 chore completions + 6 extra activity entries
    expect(dashboard.weeklyActivity.every((d) => d.count > 0)).toBe(true);

    expect(dashboard.pendingChores.map((c) => c.title)).toContain("Take bins to the curb");
    expect(dashboard.lowStock.map((i) => i.name)).toEqual(
      expect.arrayContaining(["Milk", "Eggs", "Coffee beans", "Paper towels"]),
    );
    expect(dashboard.upcomingEvents).toHaveLength(5);
    expect(dashboard.recentActivity.length).toBeGreaterThan(0);
  });

  test("seeding is idempotent — a second read does not duplicate data", async () => {
    const context = ctx();
    const first = await getDashboard(context);
    const second = await getDashboard(context);
    expect(second.stats).toEqual(first.stats);
    expect(second.pendingChores).toHaveLength(first.pendingChores.length);
    expect(second.recentActivity.map((a) => a.id)).toEqual(
      first.recentActivity.map((a) => a.id),
    );
  });

  test("completeChore moves a chore to done, logs activity, updates stats", async () => {
    const context = ctx();
    const before = await getDashboard(context);
    const chore = before.pendingChores[0]!;

    const after = (await dispatchAction(
      actions,
      "completeChore",
      { id: chore.id },
      context,
    )) as Dashboard;

    expect(after.stats.choresPending).toBe(before.stats.choresPending - 1);
    expect(after.stats.choresDoneThisWeek).toBe(before.stats.choresDoneThisWeek + 1);
    expect(after.pendingChores.map((c) => c.id)).not.toContain(chore.id);
    expect(after.recentActivity[0]?.label).toContain(chore.title);
    expect(after.recentActivity[0]?.kind).toBe("chore");

    // Completing again is a no-op, not an error or a duplicate log entry.
    const again = (await dispatchAction(
      actions,
      "completeChore",
      { id: chore.id },
      context,
    )) as Dashboard;
    expect(again.stats).toEqual(after.stats);
    expect(again.recentActivity[0]?.id).toBe(after.recentActivity[0]?.id);
  });

  test("restockItem raises quantity above the low threshold and logs activity", async () => {
    const context = ctx();
    const before = await getDashboard(context);
    const milk = before.lowStock.find((i) => i.name === "Milk")!;

    const after = (await dispatchAction(
      actions,
      "restockItem",
      { id: milk.id },
      context,
    )) as Dashboard;

    expect(after.stats.groceriesLow).toBe(before.stats.groceriesLow - 1);
    expect(after.lowStock.map((i) => i.id)).not.toContain(milk.id);
    expect(after.recentActivity[0]?.label).toContain("Restocked Milk");
    expect(after.recentActivity[0]?.kind).toBe("grocery");
  });

  test("addActivity prepends to the feed and bumps today's chart bar", async () => {
    const context = ctx();
    const before = await getDashboard(context);

    const after = (await dispatchAction(
      actions,
      "addActivity",
      { label: "Changed the porch light" },
      context,
    )) as Dashboard;

    expect(after.recentActivity[0]?.label).toBe("Changed the porch light");
    expect(after.recentActivity[0]?.actor).toBe("You");
    expect(after.weeklyActivity[6]?.count).toBe((before.weeklyActivity[6]?.count ?? 0) + 1);
  });

  test("mutations validate input and report unknown ids", async () => {
    const context = ctx();
    await expect(
      dispatchAction(actions, "addActivity", { label: "   " }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(actions, "completeChore", { id: -1 }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(actions, "completeChore", { id: 99999 }, context),
    ).rejects.toMatchObject({ code: "not_found", status: 404 });
    await expect(
      dispatchAction(actions, "restockItem", { id: 99999 }, context),
    ).rejects.toMatchObject({ code: "not_found", status: 404 });
  });
});
