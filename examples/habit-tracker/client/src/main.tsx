import { createActionClient } from "@spacestead/app-sdk/client";
import { StrictMode, useCallback, useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import type { HabitTrackerActions } from "../../server/actions";

const api = createActionClient<HabitTrackerActions>();
type Dashboard = Awaited<ReturnType<typeof api.getDashboard>>;
type RollResult = Awaited<ReturnType<typeof api.rollDay>>;

/** Local calendar day as YYYY-MM-DD, so "today" matches the user's wall clock. */
function localToday(): string {
  const d = new Date();
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

const ICONS = ["✓", "🏃", "📚", "🧘", "💧", "🎸", "✍️", "🥗", "💪", "🌱"];

function App() {
  const [data, setData] = useState<Dashboard | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busyId, setBusyId] = useState<number | "add" | "roll" | null>(null);
  const [roll, setRoll] = useState<RollResult | null>(null);
  const [name, setName] = useState("");
  const [icon, setIcon] = useState("✓");
  const [goal, setGoal] = useState(7);
  const today = localToday();

  const load = useCallback(async () => {
    try {
      setData(await api.getDashboard({ today: localToday() }));
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Failed to load");
    }
  }, []);

  useEffect(() => { void load(); }, [load]);

  async function run<T>(key: typeof busyId, fn: () => Promise<T>, after: (r: T) => void) {
    setBusyId(key);
    setError(null);
    try {
      after(await fn());
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Something went wrong");
    } finally {
      setBusyId(null);
    }
  }

  const toggle = (habitId: number) =>
    run(habitId, () => api.toggleCheckin({ habitId, today }), setData);

  const addHabit = () => {
    if (!name.trim()) return;
    void run("add", () => api.addHabit({ name: name.trim(), icon, goalPerWeek: goal, today }),
      (d) => { setData(d); setName(""); });
  };

  const rollDay = () =>
    run("roll", () => api.rollDay({ date: today }), (r) => { setRoll(r); void load(); });

  const weekdayLabels = data
    ? data.heatmap.slice(0, 7).map((d) =>
        new Date(`${d.date}T00:00:00`).toLocaleDateString(undefined, { weekday: "narrow" }))
    : [];

  return (
    <main>
      <header>
        <p className="eyebrow">Spacestead showcase · scheduling</p>
        <h1>Habit Tracker</h1>
        <p className="sub">
          {new Date(`${today}T00:00:00`).toLocaleDateString(undefined,
            { weekday: "long", month: "long", day: "numeric" })}
          {data ? ` — ${data.doneToday} of ${data.totalHabits} done today` : ""}
        </p>
      </header>

      {error ? <p className="error" role="alert">{error}</p> : null}
      {!data && !error ? <p className="sub">Loading your streaks…</p> : null}

      {data ? (
        <>
          <section className="stats" aria-label="Summary">
            <div className="stat"><strong>{data.todayPct}%</strong><span>today</span></div>
            <div className="stat"><strong>{data.weeklyPct}%</strong><span>this week</span></div>
            <div className="stat"><strong>{data.longestCurrentStreak}🔥</strong><span>longest streak</span></div>
            <div className="stat"><strong>{data.totalCheckins}</strong><span>check-ins</span></div>
          </section>

          <div className="progress" aria-hidden="true">
            <div style={{ width: `${data.todayPct}%` }} />
          </div>

          <section className="habits" aria-label="Habits">
            {data.habits.map((habit) => (
              <article key={habit.id} className={habit.doneToday ? "habit done" : "habit"}>
                <button
                  type="button"
                  className="check"
                  aria-pressed={habit.doneToday}
                  aria-label={`${habit.doneToday ? "Un-check" : "Check in"} ${habit.name} for today`}
                  disabled={busyId !== null}
                  onClick={() => void toggle(habit.id)}
                >
                  {habit.doneToday ? "✓" : habit.icon}
                </button>
                <div className="habit-body">
                  <h2>{habit.name}</h2>
                  {habit.cue ? <p className="cue">{habit.cue}</p> : null}
                  <p className="meta">
                    <span className="streak">{habit.currentStreak} day streak</span>
                    {" · best "}{habit.bestStreak}
                    {" · "}{habit.weeklyPct}% of {habit.goalPerWeek}×/wk goal
                  </p>
                  <div className="dots" aria-label="Last 7 days">
                    {habit.last7.map((done, i) => (
                      <span key={i} className={done ? "dot on" : "dot"} />
                    ))}
                  </div>
                </div>
              </article>
            ))}
          </section>

          <section className="card" aria-label="Last 12 weeks">
            <div className="card-head">
              <h2>Last 12 weeks</h2>
              <span className="legend">Less
                {[0, 1, 2, 3, 4].map((l) => <i key={l} className={`cell l${l}`} />)}
              More</span>
            </div>
            <div className="heatmap-wrap">
              <div className="weekdays" aria-hidden="true">
                {weekdayLabels.map((w, i) => <span key={i}>{i % 2 === 0 ? w : ""}</span>)}
              </div>
              <div className="heatmap">
                {data.heatmap.map((day) => (
                  <i
                    key={day.date}
                    className={`cell l${day.level}${day.date === today ? " today" : ""}`}
                    title={`${day.date}: ${day.count} of ${data.totalHabits} habits`}
                  />
                ))}
              </div>
            </div>
          </section>

          <section className="card schedule" aria-label="Daily schedule">
            <h2>Daily roll-up <span className="badge">scheduled</span></h2>
            <p>
              A Spacestead schedule fires <code>rollDay</code> once a day to snapshot
              completion and streaks. It is idempotent per date, so a retried run
              never double-counts.{" "}
              {data.lastSnapshot
                ? <>Last snapshot: <strong>{data.lastSnapshot.date}</strong> —{" "}
                    {data.lastSnapshot.completed}/{data.lastSnapshot.total} done
                    ({data.lastSnapshot.pct}%), longest streak {data.lastSnapshot.longestStreak}.</>
                : "No snapshot yet — the first scheduled run will create one."}
            </p>
            <button type="button" className="ghost" disabled={busyId !== null}
              onClick={() => void rollDay()}>
              {busyId === "roll" ? "Rolling…" : "Run rollDay now"}
            </button>
            {roll ? (
              <p className="roll-result" role="status">
                {roll.alreadyRolled
                  ? `Already rolled for ${roll.date} — snapshot unchanged (${roll.completed}/${roll.total}, ${roll.pct}%).`
                  : `Snapshot saved for ${roll.date}: ${roll.completed}/${roll.total} done (${roll.pct}%), longest streak ${roll.longestStreak}.`}
              </p>
            ) : null}
          </section>

          <section className="card" aria-label="Add a habit">
            <h2>New habit</h2>
            <div className="add-row">
              <select aria-label="Icon" value={icon} onChange={(e) => setIcon(e.target.value)}>
                {ICONS.map((i) => <option key={i} value={i}>{i}</option>)}
              </select>
              <input
                value={name}
                onChange={(e) => setName(e.target.value)}
                onKeyDown={(e) => { if (e.key === "Enter") addHabit(); }}
                placeholder="e.g. No sugar after 8pm"
                maxLength={40}
                aria-label="Habit name"
              />
              <select aria-label="Goal per week" value={goal}
                onChange={(e) => setGoal(Number(e.target.value))}>
                {[7, 6, 5, 4, 3, 2, 1].map((n) => (
                  <option key={n} value={n}>{n}×/wk</option>
                ))}
              </select>
              <button type="button" className="primary"
                disabled={busyId !== null || !name.trim()} onClick={addHabit}>
                {busyId === "add" ? "Adding…" : "Add"}
              </button>
            </div>
          </section>
        </>
      ) : null}
    </main>
  );
}

createRoot(document.getElementById("root")!).render(
  <StrictMode><App /></StrictMode>,
);
