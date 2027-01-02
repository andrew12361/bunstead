import { Database } from "bun:sqlite";
import { describe, expect, test } from "bun:test";
import { dispatchAction } from "@spacestead/app-sdk";
import { actions } from "../server/actions";

function ctx() {
  const db = new Database(":memory:");
  return {
    db: () => db,
    appId: "expense-tracker",
    requestId: "example-test",
    signal: new AbortController().signal,
  };
}

type Dashboard = {
  budgetCents: number;
  monthTotalCents: number;
  remainingCents: number;
  last30TotalCents: number;
  categoryBreakdown: Array<{ category: string; totalCents: number }>;
  monthly: Array<{ month: string; totalCents: number; isCurrent: boolean }>;
  recent: Array<{ id: number; description: string; amountCents: number }>;
};

function todayKey(): string {
  const now = new Date();
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
}

describe("expense-tracker actions", () => {
  test("getDashboard seeds ~3 months of demo data, idempotently", async () => {
    const context = ctx();
    const first = (await dispatchAction(
      actions,
      "getDashboard",
      {},
      context,
    )) as Dashboard;
    const second = (await dispatchAction(
      actions,
      "getDashboard",
      {},
      context,
    )) as Dashboard;

    // Seeding twice must not double the data.
    expect(second.last30TotalCents).toBe(first.last30TotalCents);
    expect(second.recent.length).toBe(first.recent.length);

    expect(first.budgetCents).toBe(320_000);
    expect(first.monthTotalCents).toBeGreaterThan(0); // rent lands on the 1st
    expect(first.remainingCents).toBe(first.budgetCents - first.monthTotalCents);
    expect(first.recent.length).toBeGreaterThan(5);

    // Four monthly bars, current month last, prior months fully populated.
    expect(first.monthly).toHaveLength(4);
    expect(first.monthly[3]!.isCurrent).toBe(true);
    for (const month of first.monthly.slice(0, 3)) {
      expect(month.totalCents).toBeGreaterThan(200_000);
      expect(month.totalCents).toBeLessThan(400_000);
    }

    // Category breakdown sums to the last-30-days total.
    const breakdownSum = first.categoryBreakdown.reduce(
      (sum, row) => sum + row.totalCents,
      0,
    );
    expect(breakdownSum).toBe(first.last30TotalCents);
    expect(first.categoryBreakdown[0]!.category).toBe("Housing");
  });

  test("addExpense and deleteExpense update the aggregates", async () => {
    const context = ctx();
    const before = (await dispatchAction(
      actions,
      "getDashboard",
      {},
      context,
    )) as Dashboard;

    const after = (await dispatchAction(
      actions,
      "addExpense",
      {
        description: "Test, \"quoted\" expense",
        category: "Dining",
        amountCents: 1234,
        spentOn: todayKey(),
      },
      context,
    )) as Dashboard;
    expect(after.monthTotalCents).toBe(before.monthTotalCents + 1234);
    expect(after.recent[0]!.description).toBe('Test, "quoted" expense');

    const deleted = (await dispatchAction(
      actions,
      "deleteExpense",
      { id: after.recent[0]!.id },
      context,
    )) as Dashboard;
    expect(deleted.monthTotalCents).toBe(before.monthTotalCents);
  });

  test("deleteExpense rejects unknown ids", async () => {
    const context = ctx();
    await dispatchAction(actions, "getDashboard", {}, context);
    await expect(
      dispatchAction(actions, "deleteExpense", { id: 999_999 }, context),
    ).rejects.toMatchObject({ code: "not_found", status: 404 });
  });

  test("exportCsv returns a header plus one escaped row per expense", async () => {
    const context = ctx();
    await dispatchAction(
      actions,
      "addExpense",
      {
        description: 'Lunch, "fancy" place',
        category: "Dining",
        amountCents: 2500,
        spentOn: todayKey(),
        note: "with Sam",
      },
      context,
    );
    const result = (await dispatchAction(actions, "exportCsv", {}, context)) as {
      filename: string;
      csv: string;
      rowCount: number;
    };
    expect(result.filename).toMatch(/^expenses-\d{4}-\d{2}-\d{2}\.csv$/);
    expect(result.rowCount).toBeGreaterThan(80); // ~28 entries x 3+ months
    const lines = result.csv.trimEnd().split("\n");
    expect(lines[0]).toBe("date,description,category,amount,note");
    expect(lines).toHaveLength(result.rowCount + 1);
    expect(result.csv).toContain('"Lunch, ""fancy"" place",Dining,25.00,with Sam');
  });

  test("addExpense validates its input", async () => {
    const context = ctx();
    const base = {
      description: "Nope",
      category: "Dining",
      amountCents: 100,
      spentOn: todayKey(),
    };
    await expect(
      dispatchAction(actions, "addExpense", { ...base, amountCents: 0 }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(actions, "addExpense", { ...base, category: "Yachts" }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(actions, "addExpense", { ...base, spentOn: "2999-01-01" }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(actions, "addExpense", { ...base, spentOn: "2026-02-30" }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
  });
});
