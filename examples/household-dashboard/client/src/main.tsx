import { createActionClient } from "@spacestead/app-sdk/client";
import { StrictMode, useCallback, useEffect, useState, type FormEvent } from "react";
import { createRoot } from "react-dom/client";
import type { HouseholdDashboardActions } from "../../server/actions";

const api = createActionClient<HouseholdDashboardActions>();
type Dashboard = Awaited<ReturnType<typeof api.getDashboard>>;

const KIND_ICON: Record<string, string> = {
  chore: "✓",
  grocery: "🛒",
  event: "◷",
  home: "⌂",
  note: "✎",
};

function relativeTime(iso: string): string {
  const diffMs = Date.now() - new Date(iso).getTime();
  const minutes = Math.round(diffMs / 60000);
  if (minutes < 1) return "just now";
  if (minutes < 60) return `${minutes}m ago`;
  const hours = Math.round(minutes / 60);
  if (hours < 24) return `${hours}h ago`;
  const days = Math.round(hours / 24);
  return days === 1 ? "yesterday" : `${days}d ago`;
}

function dueLabel(iso: string, overdue: boolean): string {
  const d = new Date(iso);
  const today = new Date();
  const sameDay = d.toDateString() === today.toDateString();
  const tomorrow = new Date(today);
  tomorrow.setDate(today.getDate() + 1);
  const day = sameDay
    ? "Today"
    : d.toDateString() === tomorrow.toDateString()
      ? "Tomorrow"
      : d.toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric" });
  const time = d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
  return `${overdue ? "Overdue · " : ""}${day} ${time}`;
}

function WeeklyChart({ data }: { data: Dashboard["weeklyActivity"] }) {
  const max = Math.max(1, ...data.map((d) => d.count));
  const width = 560;
  const height = 190;
  const padTop = 26;
  const padBottom = 30;
  const chartH = height - padTop - padBottom;
  const slot = width / data.length;
  const barW = Math.min(44, slot * 0.58);
  return (
    <svg
      className="chart"
      viewBox={`0 0 ${width} ${height}`}
      role="img"
      aria-label={`Activity per day this week: ${data.map((d) => `${d.label} ${d.count}`).join(", ")}`}
    >
      {[0.25, 0.5, 0.75, 1].map((f) => (
        <line
          key={f}
          x1={0}
          x2={width}
          y1={padTop + chartH * (1 - f)}
          y2={padTop + chartH * (1 - f)}
          className="chart-grid"
        />
      ))}
      {data.map((d, i) => {
        const h = Math.max(4, (d.count / max) * chartH);
        const x = i * slot + (slot - barW) / 2;
        const y = padTop + chartH - h;
        const isToday = i === data.length - 1;
        return (
          <g key={d.date}>
            <rect x={x} y={y} width={barW} height={h} rx={7} className={isToday ? "bar bar-today" : "bar"} />
            <text x={x + barW / 2} y={y - 8} textAnchor="middle" className="chart-value">
              {d.count}
            </text>
            <text x={x + barW / 2} y={height - 8} textAnchor="middle" className="chart-label">
              {isToday ? "Today" : d.label}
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
  const [busy, setBusy] = useState<string | null>(null);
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

  async function run(key: string, fn: () => Promise<Dashboard>) {
    setBusy(key);
    setError(null);
    try {
      setDashboard(await fn());
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Something went wrong");
    } finally {
      setBusy(null);
    }
  }

  async function submitNote(event: FormEvent) {
    event.preventDefault();
    const label = note.trim();
    if (!label) return;
    await run("note", () => api.addActivity({ label }));
    setNote("");
  }

  const stats = dashboard?.stats;
  const statCards = stats
    ? [
        { label: "Chores done this week", value: String(stats.choresDoneThisWeek), sub: `${stats.choresPending} still pending`, icon: "✓" },
        { label: "Groceries running low", value: String(stats.groceriesLow), sub: stats.groceriesLow ? "Restock soon" : "All stocked up", icon: "🛒" },
        { label: "Upcoming events", value: String(stats.upcomingEvents), sub: "Next 7 days", icon: "◷" },
        { label: "Home right now", value: `${stats.homeTempF.toFixed(1)}°F`, sub: `${stats.humidityPct}% humidity · ${stats.energyKwhToday.toFixed(1)} kWh today`, icon: "⌂" },
      ]
    : [];

  return (
    <div className="page">
      <header className="header">
        <div>
          <p className="eyebrow">Spacestead showcase</p>
          <h1>Household Dashboard</h1>
          <p className="subtitle">
            {dashboard
              ? `Everything at home, at a glance · updated ${relativeTime(dashboard.generatedAt)}`
              : "Loading your household…"}
          </p>
        </div>
        <button type="button" className="btn btn-ghost" onClick={() => void load()} disabled={busy !== null}>
          Refresh
        </button>
      </header>

      {error ? (
        <p className="alert" role="alert">
          {error}
        </p>
      ) : null}

      {!dashboard ? (
        <p className="loading">Loading…</p>
      ) : (
        <>
          <section className="stats" aria-label="Household stats">
            {statCards.map((card) => (
              <article className="stat-card" key={card.label}>
                <span className="stat-icon" aria-hidden="true">{card.icon}</span>
                <p className="stat-value">{card.value}</p>
                <p className="stat-label">{card.label}</p>
                <p className="stat-sub">{card.sub}</p>
              </article>
            ))}
          </section>

          <div className="layout">
            <div className="column">
              <section className="card">
                <div className="card-head">
                  <h2>Weekly activity</h2>
                  <span className="pill">
                    {dashboard.weeklyActivity.reduce((sum, d) => sum + d.count, 0)} actions
                  </span>
                </div>
                <WeeklyChart data={dashboard.weeklyActivity} />
              </section>

              <section className="card">
                <div className="card-head">
                  <h2>Recent activity</h2>
                </div>
                <form className="quick-add" onSubmit={submitNote}>
                  <input
                    value={note}
                    onChange={(e) => setNote(e.target.value)}
                    placeholder="Log something — e.g. “Changed the porch light”"
                    maxLength={140}
                    aria-label="New activity"
                  />
                  <button type="submit" className="btn btn-primary" disabled={busy !== null || !note.trim()}>
                    {busy === "note" ? "Adding…" : "Add"}
                  </button>
                </form>
                <ul className="feed">
                  {dashboard.recentActivity.map((item) => (
                    <li key={item.id}>
                      <span className={`feed-icon kind-${item.kind}`} aria-hidden="true">
                        {KIND_ICON[item.kind] ?? "•"}
                      </span>
                      <span className="feed-body">
                        <span className="feed-label">{item.label}</span>
                        <span className="feed-meta">
                          {item.actor} · {relativeTime(item.createdAt)}
                        </span>
                      </span>
                    </li>
                  ))}
                </ul>
              </section>
            </div>

            <div className="column">
              <section className="card">
                <div className="card-head">
                  <h2>Chores to do</h2>
                  <span className="pill">{dashboard.stats.choresPending} pending</span>
                </div>
                {dashboard.pendingChores.length === 0 ? (
                  <p className="empty">All caught up. Nice work.</p>
                ) : (
                  <ul className="rows">
                    {dashboard.pendingChores.map((chore) => (
                      <li key={chore.id}>
                        <span className="row-body">
                          <span className="row-title">{chore.title}</span>
                          <span className={chore.overdue ? "row-meta overdue" : "row-meta"}>
                            {chore.assignee} · {dueLabel(chore.dueAt, chore.overdue)}
                          </span>
                        </span>
                        <button
                          type="button"
                          className="btn btn-primary btn-small"
                          disabled={busy !== null}
                          onClick={() => void run(`chore-${chore.id}`, () => api.completeChore({ id: chore.id }))}
                        >
                          {busy === `chore-${chore.id}` ? "…" : "Done"}
                        </button>
                      </li>
                    ))}
                  </ul>
                )}
              </section>

              <section className="card">
                <div className="card-head">
                  <h2>Running low</h2>
                  <span className="pill pill-warn">{dashboard.lowStock.length} items</span>
                </div>
                {dashboard.lowStock.length === 0 ? (
                  <p className="empty">Pantry is fully stocked.</p>
                ) : (
                  <ul className="rows">
                    {dashboard.lowStock.map((item) => (
                      <li key={item.id}>
                        <span className="row-body">
                          <span className="row-title">{item.name}</span>
                          <span className="row-meta">
                            {item.quantity} {item.unit} left · restock at {item.threshold}
                          </span>
                        </span>
                        <button
                          type="button"
                          className="btn btn-outline btn-small"
                          disabled={busy !== null}
                          onClick={() => void run(`restock-${item.id}`, () => api.restockItem({ id: item.id }))}
                        >
                          {busy === `restock-${item.id}` ? "…" : "Restock"}
                        </button>
                      </li>
                    ))}
                  </ul>
                )}
              </section>

              <section className="card">
                <div className="card-head">
                  <h2>Coming up</h2>
                </div>
                {dashboard.upcomingEvents.length === 0 ? (
                  <p className="empty">Nothing on the calendar.</p>
                ) : (
                  <ul className="rows">
                    {dashboard.upcomingEvents.map((event) => {
                      const d = new Date(event.startsAt);
                      return (
                        <li key={event.id}>
                          <span className="date-badge" aria-hidden="true">
                            <span className="date-day">{d.getDate()}</span>
                            <span className="date-month">
                              {d.toLocaleDateString("en-US", { month: "short" })}
                            </span>
                          </span>
                          <span className="row-body">
                            <span className="row-title">{event.title}</span>
                            <span className="row-meta">
                              {d.toLocaleDateString("en-US", { weekday: "short" })}{" "}
                              {d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" })}
                              {event.location ? ` · ${event.location}` : ""}
                            </span>
                          </span>
                        </li>
                      );
                    })}
                  </ul>
                )}
              </section>
            </div>
          </div>
        </>
      )}
    </div>
  );
}

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
