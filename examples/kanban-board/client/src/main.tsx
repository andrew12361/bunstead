import { createActionClient } from "@spacestead/app-sdk/client";
import { StrictMode, useCallback, useEffect, useMemo, useState } from "react";
import { createRoot } from "react-dom/client";
import type { KanbanBoardActions } from "../../server/actions";

const api = createActionClient<KanbanBoardActions>();

type Board = Awaited<ReturnType<typeof api.getBoard>>;
type Card = Board["cards"][number];
type ColumnId = Card["column"];
type Priority = Card["priority"];

const COLUMNS: Array<{ id: ColumnId; label: string; hint: string }> = [
  { id: "todo", label: "To do", hint: "Queued up" },
  { id: "doing", label: "Doing", hint: "In progress" },
  { id: "done", label: "Done", hint: "Shipped" },
];

function formatDue(due: string): string {
  const date = new Date(`${due}T00:00:00`);
  return date.toLocaleDateString(undefined, { month: "short", day: "numeric" });
}

function isOverdue(card: Card): boolean {
  if (!card.due || card.column === "done") return false;
  return card.due < new Date().toISOString().slice(0, 10);
}

function App() {
  const [board, setBoard] = useState<Board | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [search, setSearch] = useState("");
  const [tagFilter, setTagFilter] = useState("all");
  const [dragId, setDragId] = useState<number | null>(null);
  const [dropColumn, setDropColumn] = useState<ColumnId | null>(null);

  // Add-card form
  const [title, setTitle] = useState("");
  const [tag, setTag] = useState("General");
  const [priority, setPriority] = useState<Priority>("medium");
  const [due, setDue] = useState("");
  const [column, setColumn] = useState<ColumnId>("todo");

  const load = useCallback(async () => {
    setError(null);
    try {
      setBoard(await api.getBoard({}));
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Failed to load board");
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function mutate(run: () => Promise<Board>) {
    setBusy(true);
    setError(null);
    try {
      setBoard(await run());
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Something went wrong");
    } finally {
      setBusy(false);
    }
  }

  async function addCard(event: React.FormEvent) {
    event.preventDefault();
    if (!title.trim()) return;
    await mutate(() =>
      api.createCard({
        title: title.trim(),
        tag: tag.trim() || "General",
        priority,
        due: due || null,
        column,
      }),
    );
    setTitle("");
    setDue("");
  }

  const visible = useMemo(() => {
    const query = search.trim().toLowerCase();
    return (board?.cards ?? []).filter(
      (card) =>
        (tagFilter === "all" || card.tag === tagFilter) &&
        (!query ||
          card.title.toLowerCase().includes(query) ||
          card.tag.toLowerCase().includes(query)),
    );
  }, [board, search, tagFilter]);

  const filtering = search.trim() !== "" || tagFilter !== "all";

  return (
    <main className="shell">
      <header className="hero">
        <div>
          <p className="eyebrow">Spacestead example · CRUD + forms</p>
          <h1>Kanban Board</h1>
          <p className="lede">
            Drag cards between columns, or use the arrows. Every change is a
            typed server action persisted in this app&rsquo;s SQLite database.
          </p>
        </div>
        <div className="stats" aria-label="Board totals">
          <div><strong>{board?.counts.total ?? "—"}</strong><span>cards</span></div>
          <div><strong>{board?.counts.doing ?? "—"}</strong><span>in progress</span></div>
          <div>
            <strong>
              {board && board.counts.total
                ? `${Math.round((board.counts.done / board.counts.total) * 100)}%`
                : "—"}
            </strong>
            <span>done</span>
          </div>
        </div>
      </header>

      {error ? (
        <p className="alert" role="alert">
          {error} <button type="button" onClick={() => void load()}>Retry</button>
        </p>
      ) : null}

      <section className="toolbar" aria-label="Filter cards">
        <label className="search">
          <span className="sr-only">Search cards</span>
          <input
            type="search"
            placeholder="Search title or tag…"
            value={search}
            onChange={(event) => setSearch(event.target.value)}
          />
        </label>
        <div className="chips" role="group" aria-label="Filter by tag">
          {["all", ...(board?.tags ?? [])].map((tagName) => (
            <button
              key={tagName}
              type="button"
              className={tagFilter === tagName ? "chip active" : "chip"}
              aria-pressed={tagFilter === tagName}
              onClick={() => setTagFilter(tagName)}
            >
              {tagName === "all" ? "All tags" : tagName}
            </button>
          ))}
        </div>
      </section>

      <form className="add-form" onSubmit={(event) => void addCard(event)}>
        <label className="grow">
          New card
          <input
            value={title}
            maxLength={140}
            placeholder="e.g. Prepare sprint demo"
            onChange={(event) => setTitle(event.target.value)}
            required
          />
        </label>
        <label>
          Tag
          <input
            value={tag}
            maxLength={32}
            list="kanban-tags"
            onChange={(event) => setTag(event.target.value)}
          />
          <datalist id="kanban-tags">
            {(board?.tags ?? []).map((tagName) => (
              <option key={tagName} value={tagName} />
            ))}
          </datalist>
        </label>
        <label>
          Priority
          <select
            value={priority}
            onChange={(event) => setPriority(event.target.value as Priority)}
          >
            <option value="low">Low</option>
            <option value="medium">Medium</option>
            <option value="high">High</option>
          </select>
        </label>
        <label>
          Due
          <input
            type="date"
            value={due}
            onChange={(event) => setDue(event.target.value)}
          />
        </label>
        <label>
          Column
          <select
            value={column}
            onChange={(event) => setColumn(event.target.value as ColumnId)}
          >
            {COLUMNS.map((col) => (
              <option key={col.id} value={col.id}>{col.label}</option>
            ))}
          </select>
        </label>
        <button className="primary" type="submit" disabled={busy || !title.trim()}>
          {busy ? "Working…" : "Add card"}
        </button>
      </form>

      {!board && !error ? <p className="loading">Loading board…</p> : null}

      <section className="board" aria-label="Kanban columns">
        {COLUMNS.map((col, colIndex) => {
          const cards = visible.filter((card) => card.column === col.id);
          const total = board?.counts[col.id] ?? 0;
          return (
            <div
              key={col.id}
              className={`column column-${col.id}${dropColumn === col.id ? " drop-target" : ""}`}
              onDragOver={(event) => {
                event.preventDefault();
                setDropColumn(col.id);
              }}
              onDragLeave={() => setDropColumn(null)}
              onDrop={(event) => {
                event.preventDefault();
                setDropColumn(null);
                const id = dragId ?? Number(event.dataTransfer.getData("text/plain"));
                setDragId(null);
                if (id) void mutate(() => api.moveCard({ id, column: col.id }));
              }}
            >
              <header className="column-head">
                <div>
                  <h2>{col.label}</h2>
                  <p>{col.hint}</p>
                </div>
                <span className="count" aria-label={`${total} cards`}>
                  {filtering ? `${cards.length}/${total}` : total}
                </span>
              </header>

              <ul className="cards">
                {cards.map((card) => (
                  <li
                    key={card.id}
                    className={`card${dragId === card.id ? " dragging" : ""}`}
                    draggable
                    onDragStart={(event) => {
                      setDragId(card.id);
                      event.dataTransfer.setData("text/plain", String(card.id));
                      event.dataTransfer.effectAllowed = "move";
                    }}
                    onDragEnd={() => {
                      setDragId(null);
                      setDropColumn(null);
                    }}
                  >
                    <div className="card-top">
                      <span className="tag">{card.tag}</span>
                      <span className={`priority priority-${card.priority}`}>
                        {card.priority}
                      </span>
                    </div>
                    <p className="card-title">{card.title}</p>
                    <div className="card-foot">
                      <span className={isOverdue(card) ? "due overdue" : "due"}>
                        {card.due
                          ? `${isOverdue(card) ? "Overdue · " : "Due "}${formatDue(card.due)}`
                          : "No due date"}
                      </span>
                      <span className="card-actions">
                        <button
                          type="button"
                          aria-label={`Move "${card.title}" to previous column`}
                          disabled={busy || colIndex === 0}
                          onClick={() =>
                            void mutate(() =>
                              api.moveCard({ id: card.id, column: COLUMNS[colIndex - 1]!.id }),
                            )
                          }
                        >←</button>
                        <button
                          type="button"
                          aria-label={`Move "${card.title}" to next column`}
                          disabled={busy || colIndex === COLUMNS.length - 1}
                          onClick={() =>
                            void mutate(() =>
                              api.moveCard({ id: card.id, column: COLUMNS[colIndex + 1]!.id }),
                            )
                          }
                        >→</button>
                        <button
                          type="button"
                          className="delete"
                          aria-label={`Delete "${card.title}"`}
                          disabled={busy}
                          onClick={() => void mutate(() => api.deleteCard({ id: card.id }))}
                        >×</button>
                      </span>
                    </div>
                  </li>
                ))}
              </ul>
              {board && cards.length === 0 ? (
                <p className="empty">
                  {filtering ? "No cards match the filter." : "Drop cards here."}
                </p>
              ) : null}
            </div>
          );
        })}
      </section>
    </main>
  );
}

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
