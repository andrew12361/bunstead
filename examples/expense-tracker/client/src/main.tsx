import { createActionClient } from "@spacestead/app-sdk/client";
import { StrictMode, useCallback, useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import type { ExpenseTrackerActions } from "../../server/actions";

const api = createActionClient<ExpenseTrackerActions>();

type Dashboard = Awaited<ReturnType<typeof api.getDashboard>>;
type Category = Dashboard["categories"][number];

const CATEGORY_COLORS: Record<string, string> = {
  Housing: "#7c3aed",
  Groceries: "#059669",
  Dining: "#f59e0b",
  Transport: "#0284c7",
  Utilities: "#db2777",
  Entertainment: "#9333ea",
  Health: "#0d9488",
  Shopping: "#ea580c",
  Other: "#64748b",
};

function money(cents: number): string {
  return (cents / 100).toLocaleString("en-US", {
    style: "currency",
    currency: "USD",
  });
}

function moneyShort(cents: number): string {
  return `$${Math.round(cents / 100).toLocaleString("en-US")}`;
}

function prettyDate(key: string): string {
  const [y, m, d] = key.split("-").map(Number) as [number, number, number];
  return new Date(y, m - 1, d).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
  });
}

function todayKey(): string {
  const now = new Date();
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
}

function MonthlyChart({ dashboard }: { dashboard: Dashboard }) {
  const months = dashboard.monthly;
  const max = Math.max(...months.map((m) => m.totalCents), 1);
  const width = 340;
  const height = 190;
  const chartTop = 26;
  const chartBottom = height - 34;
  const slot = width / months.length;
  const barWidth = Math.min(52, slot - 22);

  return (
    <svg
      className="chart"
      viewBox={`0 0 ${width} ${height}`}
      role="img"
      aria-label={`Monthly spending: ${months
        .map((m) => `${m.label} ${money(m.totalCents)}`)
        .join(", ")}`}
    >
      {[0.25, 0.5, 0.75, 1].map((f) => {
        const y = chartBottom - (chartBottom - chartTop) * f;
        return (
          <line key={f} x1="0" x2={width} y1={y} y2={y} className="chart-grid" />
        );
      })}
      {months.map((month, i) => {
        const h = Math.max(3, ((chartBottom - chartTop) * month.totalCents) / max);
        const x = slot * i + (slot - barWidth) / 2;
        const y = chartBottom - h;
        return (
          <g key={month.month}>
            <rect
              x={x}
              y={y}
              width={barWidth}
              height={h}
              rx="6"
              className={month.isCurrent ? "chart-bar current" : "chart-bar"}
            />
            <text x={x + barWidth / 2} y={y - 7} className="chart-value">
              {moneyShort(month.totalCents)}
            </text>
            <text x={x + barWidth / 2} y={chartBottom + 18} className="chart-label">
              {month.label}
              {month.isCurrent ? " ·" : ""}
            </text>
          </g>
        );
      })}
    </svg>
  );
}

function App() {
  const [dashboard, setDashboard] = useState<Dashboard | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [deletingId, setDeletingId] = useState<number | null>(null);
  const [exporting, setExporting] = useState(false);

  const [description, setDescription] = useState("");
  const [amount, setAmount] = useState("");
  const [category, setCategory] = useState<Category>("Groceries");
  const [spentOn, setSpentOn] = useState(todayKey());
  const [note, setNote] = useState("");

  const load = useCallback(async () => {
    setError(null);
    try {
      setDashboard(await api.getDashboard({}));
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Failed to load");
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function addExpense(event: React.FormEvent) {
    event.preventDefault();
    const dollars = Number.parseFloat(amount);
    if (!description.trim()) {
      setError("Give the expense a description.");
      return;
    }
    if (!Number.isFinite(dollars) || dollars <= 0) {
      setError("Enter an amount greater than $0.");
      return;
    }
    setBusy(true);
    setError(null);
    try {
      setDashboard(
        await api.addExpense({
          description: description.trim(),
          category,
          amountCents: Math.round(dollars * 100),
          spentOn,
          note: note.trim() || undefined,
        }),
      );
      setDescription("");
      setAmount("");
      setNote("");
      setSpentOn(todayKey());
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Failed to add expense");
    } finally {
      setBusy(false);
    }
  }

  async function deleteExpense(id: number) {
    setDeletingId(id);
    setError(null);
    try {
      setDashboard(await api.deleteExpense({ id }));
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Failed to delete expense");
    } finally {
      setDeletingId(null);
    }
  }

  async function exportCsv() {
    setExporting(true);
    setError(null);
    try {
      const { filename, csv } = await api.exportCsv({});
      const url = URL.createObjectURL(new Blob([csv], { type: "text/csv" }));
      const link = document.createElement("a");
      link.href = url;
      link.download = filename;
      link.click();
      URL.revokeObjectURL(url);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Failed to export CSV");
    } finally {
      setExporting(false);
    }
  }

  const overBudget = dashboard !== null && dashboard.remainingCents < 0;
  const progressPct = dashboard
    ? Math.min(100, dashboard.budgetUsedPct)
    : 0;
  const progressClass =
    dashboard && dashboard.budgetUsedPct >= 100
      ? "progress-fill over"
      : dashboard && dashboard.budgetUsedPct >= 85
        ? "progress-fill warn"
        : "progress-fill";
  const maxCategory = dashboard
    ? Math.max(...dashboard.categoryBreakdown.map((c) => c.totalCents), 1)
    : 1;
  const topCategory = dashboard?.categoryBreakdown[0];

  return (
    <main>
      <header className="hero">
        <div className="hero-top">
          <div>
            <p className="eyebrow">Spacestead showcase</p>
            <h1>Expense Tracker</h1>
            <p className="hero-sub">
              {dashboard ? `${dashboard.monthLabel} budget` : "Loading your budget…"}
            </p>
          </div>
          <button
            type="button"
            className="export-btn"
            onClick={exportCsv}
            disabled={!dashboard || exporting}
          >
            {exporting ? "Exporting…" : "⬇ Export CSV"}
          </button>
        </div>

        <div className="hero-figures">
          <div>
            <p className="hero-label">Spent this month</p>
            <p className="hero-amount">
              {dashboard ? money(dashboard.monthTotalCents) : "—"}
            </p>
          </div>
          <div className="hero-side">
            <p className="hero-label">{overBudget ? "Over budget by" : "Left to spend"}</p>
            <p className="hero-remaining">
              {dashboard ? money(Math.abs(dashboard.remainingCents)) : "—"}
            </p>
            <p className="hero-of">
              {dashboard
                ? `of ${money(dashboard.budgetCents)} · ${dashboard.budgetUsedPct}% used`
                : ""}
            </p>
          </div>
        </div>

        <div
          className="progress"
          role="progressbar"
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={Math.round(progressPct)}
          aria-label="Budget used"
        >
          <div className={progressClass} style={{ width: `${progressPct}%` }} />
        </div>
      </header>

      {error ? (
        <p className="error" role="alert">
          {error}
        </p>
      ) : null}

      {!dashboard && !error ? <p className="loading">Loading…</p> : null}

      {dashboard ? (
        <>
          <section className="stats" aria-label="Summary">
            <div className="stat">
              <p className="stat-label">Last 30 days</p>
              <p className="stat-value">{money(dashboard.last30TotalCents)}</p>
            </div>
            <div className="stat">
              <p className="stat-label">Avg per day</p>
              <p className="stat-value">{money(dashboard.avgDailyCents)}</p>
            </div>
            <div className="stat">
              <p className="stat-label">Top category</p>
              <p className="stat-value small">
                {topCategory ? topCategory.category : "—"}
              </p>
              <p className="stat-note">
                {topCategory ? `${money(topCategory.totalCents)} · 30 days` : ""}
              </p>
            </div>
            <div className="stat">
              <p className="stat-label">Entries this month</p>
              <p className="stat-value">{dashboard.monthCount}</p>
            </div>
          </section>

          <div className="grid">
            <section className="card" aria-label="Category breakdown">
              <h2>Where it went</h2>
              <p className="card-sub">Last 30 days by category</p>
              {dashboard.categoryBreakdown.length === 0 ? (
                <p className="empty">No spending in the last 30 days.</p>
              ) : (
                <ul className="bars">
                  {dashboard.categoryBreakdown.map((row) => (
                    <li key={row.category}>
                      <div className="bar-head">
                        <span className="bar-name">
                          <span
                            className="dot"
                            style={{
                              background: CATEGORY_COLORS[row.category] ?? "#7c3aed",
                            }}
                          />
                          {row.category}
                          <span className="bar-count">
                            {row.count} {row.count === 1 ? "entry" : "entries"}
                          </span>
                        </span>
                        <span className="bar-amount">
                          {money(row.totalCents)}
                          <span className="bar-share">{row.sharePct}%</span>
                        </span>
                      </div>
                      <div className="bar-track">
                        <div
                          className="bar-fill"
                          style={{
                            width: `${Math.max(2, (row.totalCents / maxCategory) * 100)}%`,
                            background: CATEGORY_COLORS[row.category] ?? "#7c3aed",
                          }}
                        />
                      </div>
                    </li>
                  ))}
                </ul>
              )}
            </section>

            <section className="card" aria-label="Monthly totals">
              <h2>Monthly totals</h2>
              <p className="card-sub">Last four months · current month so far</p>
              <MonthlyChart dashboard={dashboard} />
              <p className="chart-note">
                Budget line: {money(dashboard.budgetCents)} / month
              </p>
            </section>
          </div>

          <div className="grid">
            <section className="card" aria-label="Add expense">
              <h2>Add expense</h2>
              <p className="card-sub">Recorded instantly against this month's budget</p>
              <form onSubmit={addExpense}>
                <label>
                  Description
                  <input
                    value={description}
                    onChange={(e) => setDescription(e.target.value)}
                    placeholder="e.g. Weekly groceries"
                    maxLength={80}
                    required
                  />
                </label>
                <div className="form-row">
                  <label>
                    Amount ($)
                    <input
                      value={amount}
                      onChange={(e) => setAmount(e.target.value)}
                      placeholder="0.00"
                      inputMode="decimal"
                      type="number"
                      min="0.01"
                      step="0.01"
                      required
                    />
                  </label>
                  <label>
                    Date
                    <input
                      value={spentOn}
                      onChange={(e) => setSpentOn(e.target.value)}
                      type="date"
                      max={todayKey()}
                      required
                    />
                  </label>
                </div>
                <label>
                  Category
                  <select
                    value={category}
                    onChange={(e) => setCategory(e.target.value as Category)}
                  >
                    {dashboard.categories.map((c) => (
                      <option key={c} value={c}>
                        {c}
                      </option>
                    ))}
                  </select>
                </label>
                <label>
                  Note <span className="optional">(optional)</span>
                  <input
                    value={note}
                    onChange={(e) => setNote(e.target.value)}
                    placeholder="Anything worth remembering"
                    maxLength={200}
                  />
                </label>
                <button type="submit" className="primary" disabled={busy}>
                  {busy ? "Adding…" : "Add expense"}
                </button>
              </form>
            </section>

            <section className="card" aria-label="Recent entries">
              <h2>Recent entries</h2>
              <p className="card-sub">Newest first · tap × to delete</p>
              {dashboard.recent.length === 0 ? (
                <p className="empty">No expenses yet — add your first one.</p>
              ) : (
                <div className="table-wrap">
                  <table>
                    <thead>
                      <tr>
                        <th scope="col">Expense</th>
                        <th scope="col" className="col-category">Category</th>
                        <th scope="col" className="col-date">Date</th>
                        <th scope="col" className="num">Amount</th>
                        <th scope="col">
                          <span className="sr-only">Delete</span>
                        </th>
                      </tr>
                    </thead>
                    <tbody>
                      {dashboard.recent.map((expense) => (
                        <tr key={expense.id}>
                          <td>
                            <span className="exp-desc">{expense.description}</span>
                            <span className="exp-meta">
                              {expense.category} · {prettyDate(expense.spentOn)}
                              {expense.note ? ` · ${expense.note}` : ""}
                            </span>
                          </td>
                          <td className="col-category">
                            <span
                              className="chip"
                              style={{
                                color: CATEGORY_COLORS[expense.category] ?? "#7c3aed",
                                background: `${CATEGORY_COLORS[expense.category] ?? "#7c3aed"}1a`,
                              }}
                            >
                              {expense.category}
                            </span>
                          </td>
                          <td className="col-date">{prettyDate(expense.spentOn)}</td>
                          <td className="num exp-amount">
                            {money(expense.amountCents)}
                          </td>
                          <td className="num">
                            <button
                              type="button"
                              className="delete-btn"
                              aria-label={`Delete ${expense.description}`}
                              onClick={() => deleteExpense(expense.id)}
                              disabled={deletingId === expense.id}
                            >
                              {deletingId === expense.id ? "…" : "×"}
                            </button>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          </div>

          <footer>
            Demo data is seeded once (~3 months of household spending) and stored
            in this app's own SQLite database. Amounts are kept in cents.
          </footer>
        </>
      ) : null}
    </main>
  );
}

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
