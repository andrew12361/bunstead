import { createActionClient } from "@spacestead/app-sdk/client";
import { StrictMode, useCallback, useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import type { HelloDashboardActions } from "../../server/actions";

const api = createActionClient<HelloDashboardActions>();

type Dashboard = Awaited<ReturnType<typeof api.getDashboard>>;

function App() {
  const [dashboard, setDashboard] = useState<Dashboard | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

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

  async function increment() {
    setBusy(true);
    setError(null);
    try {
      setDashboard(await api.increment({ by: 1 }));
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Failed to increment");
    } finally {
      setBusy(false);
    }
  }

  return (
    <main>
      <p className="eyebrow">Spacestead example</p>
      <h1>{dashboard?.title ?? "Hello dashboard"}</h1>
      <p className="count">{dashboard?.count ?? "—"}</p>
      <p>
        {dashboard?.updatedAt
          ? `Last updated ${new Date(dashboard.updatedAt).toLocaleString()}`
          : "The counter has not been incremented yet."}
      </p>
      {error ? <p role="alert">{error}</p> : null}
      <button type="button" onClick={increment} disabled={busy || !dashboard}>
        {busy ? "Incrementing…" : "Increment"}
      </button>
    </main>
  );
}

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
