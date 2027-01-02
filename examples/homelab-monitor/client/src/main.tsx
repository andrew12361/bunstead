import { createActionClient } from "@spacestead/app-sdk/client";
import { StrictMode, useCallback, useEffect, useState, type FormEvent } from "react";
import { createRoot } from "react-dom/client";
import type { HomelabMonitorActions } from "../../server/actions";

const api = createActionClient<HomelabMonitorActions>();

type Status = Awaited<ReturnType<typeof api.getStatus>>;
type Service = Status["services"][number];

function relativeTime(iso: string | null): string {
  if (!iso) return "never";
  const diffMs = Date.now() - new Date(iso).getTime();
  const minutes = Math.round(diffMs / 60_000);
  if (minutes < 1) return "just now";
  if (minutes < 60) return `${minutes}m ago`;
  const hours = Math.round(minutes / 60);
  if (hours < 24) return `${hours}h ago`;
  return `${Math.round(hours / 24)}d ago`;
}

function SparkBars({ service }: { service: Service }) {
  const max = Math.max(
    50,
    ...service.history.map((point) => point.latencyMs ?? 0),
  );
  return (
    <div
      className="bars"
      role="img"
      aria-label={`Latency history for ${service.name}: last ${service.history.length} checks`}
    >
      {service.history.map((point, index) => (
        <span
          key={`${point.checkedAt}-${index}`}
          className={`bar bar-${point.status}`}
          style={{
            height:
              point.latencyMs === null
                ? "100%"
                : `${Math.max(12, Math.round((point.latencyMs / max) * 100))}%`,
          }}
          title={`${new Date(point.checkedAt).toLocaleString()} — ${point.status}${
            point.latencyMs === null ? "" : `, ${point.latencyMs} ms`
          }`}
        />
      ))}
    </div>
  );
}

function ServiceCard({
  service,
  busy,
  onSaveUrl,
}: {
  service: Service;
  busy: boolean;
  onSaveUrl: (serviceId: number, url: string) => Promise<void>;
}) {
  const [url, setUrl] = useState(service.url ?? "");
  const [editing, setEditing] = useState(false);

  useEffect(() => setUrl(service.url ?? ""), [service.url]);

  async function submit(event: FormEvent) {
    event.preventDefault();
    await onSaveUrl(service.id, url.trim());
    setEditing(false);
  }

  return (
    <article className={`card status-${service.status}`}>
      <header className="card-head">
        <div>
          <h3>{service.name}</h3>
          <p className="muted">{service.description || "Monitored service"}</p>
        </div>
        <span className={`pill pill-${service.status}`}>
          <span className="dot" aria-hidden="true" />
          {service.status}
        </span>
      </header>

      <div className="metrics">
        <div>
          <strong>{service.latencyMs === null ? "—" : `${service.latencyMs} ms`}</strong>
          <span>latency</span>
        </div>
        <div>
          <strong>{service.uptimePct.toFixed(1)}%</strong>
          <span>uptime · 24 checks</span>
        </div>
        <div>
          <strong>{relativeTime(service.lastCheckedAt)}</strong>
          <span>last check</span>
        </div>
      </div>

      <SparkBars service={service} />
      <p className="message">{service.message}</p>
      <p className="endpoint">
        {service.simulated ? (
          <span className="tag">Simulated demo data</span>
        ) : (
          <span className="tag tag-live">Live check</span>
        )}{" "}
        <span className="muted">{service.url ?? "No URL configured"}</span>
      </p>

      {editing ? (
        <form className="url-form" onSubmit={submit}>
          <label>
            Check URL
            <input
              type="url"
              inputMode="url"
              placeholder="https://service.lan/health — blank = simulated"
              value={url}
              onChange={(event) => setUrl(event.target.value)}
            />
          </label>
          <div className="row">
            <button type="submit" disabled={busy}>
              Save URL
            </button>
            <button type="button" className="ghost" onClick={() => setEditing(false)}>
              Cancel
            </button>
          </div>
        </form>
      ) : (
        <button type="button" className="ghost small" onClick={() => setEditing(true)}>
          {service.url ? "Edit check URL" : "Set a real check URL"}
        </button>
      )}
    </article>
  );
}

function App() {
  const [status, setStatus] = useState<Status | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [monitorUrl, setMonitorUrl] = useState("");
  const [newName, setNewName] = useState("");
  const [newUrl, setNewUrl] = useState("");

  const load = useCallback(async () => {
    setError(null);
    try {
      const next = await api.getStatus({});
      setStatus(next);
      setMonitorUrl(next.monitorUrl);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Failed to load status");
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function run(action: () => Promise<Status>, done: string) {
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      const next = await action();
      setStatus(next);
      setMonitorUrl(next.monitorUrl);
      setNotice(done);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Something went wrong");
    } finally {
      setBusy(false);
    }
  }

  async function refresh() {
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      const next = await api.refreshChecks({});
      setStatus(next);
      setMonitorUrl(next.monitorUrl);
      setNotice(
        `Checked ${next.checked} services (${next.realChecks} live, ${next.simulatedChecks} simulated).`,
      );
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Refresh failed");
    } finally {
      setBusy(false);
    }
  }

  const summary = status?.summary;

  return (
    <main>
      <header className="hero">
        <div>
          <p className="eyebrow">Spacestead showcase · secrets + refresh</p>
          <h1>Homelab Monitor</h1>
          <p className="lede">
            Service health for your server closet — status cards, latency
            history, and an incident log, refreshed on demand.
          </p>
          <div className="badges">
            {status?.simulatedDemo ? (
              <span className="badge badge-sim">Simulated demo data</span>
            ) : (
              <span className="badge badge-live">All services live-checked</span>
            )}
            <span className="badge">
              {status?.secretConfigured
                ? "Monitor token configured"
                : "Monitor token not configured"}
            </span>
          </div>
        </div>
        <div className="hero-actions">
          <button type="button" className="primary" onClick={refresh} disabled={busy || !status}>
            {busy ? "Checking…" : "↻ Refresh checks"}
          </button>
          <p className="muted small-text">
            {status
              ? `Updated ${relativeTime(status.generatedAt)}`
              : "Loading status…"}
          </p>
        </div>
      </header>

      {error ? (
        <p className="alert" role="alert">
          {error}
        </p>
      ) : null}
      {notice ? (
        <p className="notice" role="status">
          {notice}
        </p>
      ) : null}

      <section className="summary" aria-label="Summary">
        <div>
          <strong>
            {summary ? `${summary.up}/${summary.total}` : "—"}
          </strong>
          <span>services up</span>
        </div>
        <div>
          <strong>
            {summary?.avgLatencyMs == null ? "—" : `${summary.avgLatencyMs} ms`}
          </strong>
          <span>avg latency</span>
        </div>
        <div>
          <strong>{summary ? `${summary.overallUptimePct.toFixed(1)}%` : "—"}</strong>
          <span>uptime · 24 checks</span>
        </div>
        <div>
          <strong>{summary ? summary.degraded + summary.down : "—"}</strong>
          <span>need attention</span>
        </div>
      </section>

      <section className="grid" aria-label="Services">
        {status?.services.map((service) => (
          <ServiceCard
            key={service.id}
            service={service}
            busy={busy}
            onSaveUrl={(serviceId, url) =>
              run(
                () => api.updateServiceUrl({ serviceId, url }),
                url
                  ? "URL saved — Refresh checks will now fetch it live."
                  : "URL cleared — service is back to simulated mode.",
              )
            }
          />
        ))}
        {!status && !error ? <p className="muted">Loading services…</p> : null}
      </section>

      <div className="columns">
        <section className="panel" aria-label="Incident and event log">
          <h2>Incident / event log</h2>
          {status?.events.length ? (
            <ul className="events">
              {status.events.map((event) => (
                <li key={event.id}>
                  <span className={`level level-${event.level}`}>{event.level}</span>
                  <div>
                    <p>
                      <strong>{event.serviceName}</strong> — {event.message}
                    </p>
                    <p className="muted small-text">
                      {relativeTime(event.createdAt)} ·{" "}
                      {new Date(event.createdAt).toLocaleString()}
                    </p>
                  </div>
                </li>
              ))}
            </ul>
          ) : (
            <p className="muted">No events yet. Refresh checks to record one.</p>
          )}
        </section>

        <section className="panel" aria-label="Settings">
          <h2>Settings</h2>
          <form
            onSubmit={(event) => {
              event.preventDefault();
              void run(
                () => api.updateSettings({ monitorUrl: monitorUrl.trim() }),
                "Monitor URL saved.",
              );
            }}
          >
            <label>
              Monitor URL
              <input
                type="url"
                inputMode="url"
                placeholder="https://status.example.com or a webhook endpoint"
                value={monitorUrl}
                onChange={(event) => setMonitorUrl(event.target.value)}
              />
            </label>
            <p className="muted small-text">
              Your status page / webhook endpoint, kept with this app's settings.
            </p>
            <button type="submit" disabled={busy || !status}>
              Save settings
            </button>
          </form>

          <div className="secret-box">
            <h3>Per-app secret</h3>
            <p>
              <code>SPACESTEAD_SECRET_MONITOR_TOKEN</code>:{" "}
              <strong>
                {status?.secretConfigured ? "configured" : "not configured"}
              </strong>
            </p>
            <p className="muted small-text">
              Set it in this app's secrets. When present it is sent as an{" "}
              <code>Authorization: Bearer</code> header on live checks. The
              value itself is never sent to the browser — only whether it is
              configured.
            </p>
          </div>

          <form
            onSubmit={(event) => {
              event.preventDefault();
              const name = newName.trim();
              if (!name) return;
              void run(
                () => api.addService({ name, description: "", url: newUrl.trim() }),
                `Added ${name}.`,
              ).then(() => {
                setNewName("");
                setNewUrl("");
              });
            }}
          >
            <h3>Add a service</h3>
            <label>
              Name
              <input
                placeholder="e.g. Vaultwarden"
                value={newName}
                maxLength={60}
                onChange={(event) => setNewName(event.target.value)}
                required
              />
            </label>
            <label>
              Check URL <span className="muted">(optional)</span>
              <input
                type="url"
                inputMode="url"
                placeholder="Blank = simulated demo data"
                value={newUrl}
                onChange={(event) => setNewUrl(event.target.value)}
              />
            </label>
            <button type="submit" disabled={busy || !status}>
              Add service
            </button>
          </form>
        </section>
      </div>

      <footer className="muted small-text">
        Seeded services run simulated so the demo works offline. Give any
        service a real URL and Refresh checks fetches it with a 2.5 s timeout.
      </footer>
    </main>
  );
}

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
