import { Database } from "bun:sqlite";
import { describe, expect, test } from "bun:test";
import { dispatchAction } from "@spacestead/app-sdk";
import { actions } from "../server/actions";

function ctx() {
  const db = new Database(":memory:");
  return {
    db: () => db,
    appId: "homelab-monitor",
    requestId: "example-test",
    signal: new AbortController().signal,
  };
}

interface StatusPayload {
  simulatedDemo: boolean;
  secretConfigured: boolean;
  monitorUrl: string;
  summary: { total: number; up: number; degraded: number; down: number };
  services: Array<{
    id: number;
    name: string;
    url: string | null;
    simulated: boolean;
    status: string;
    latencyMs: number | null;
    uptimePct: number;
    history: unknown[];
  }>;
  events: unknown[];
}

async function getStatus(context: ReturnType<typeof ctx>): Promise<StatusPayload> {
  return (await dispatchAction(actions, "getStatus", {}, context)) as StatusPayload;
}

describe("homelab-monitor actions", () => {
  test("getStatus seeds simulated demo services idempotently", async () => {
    const context = ctx();
    const first = await getStatus(context);
    const second = await getStatus(context);

    expect(first.simulatedDemo).toBe(true);
    expect(typeof first.secretConfigured).toBe("boolean");
    expect(first.summary).toMatchObject({ total: 6, up: 4, degraded: 1, down: 1 });
    expect(second.summary.total).toBe(6);
    expect(first.services.every((s) => s.simulated && s.url === null)).toBe(true);
    expect(first.services.every((s) => s.history.length === 24)).toBe(true);
    expect(first.services.every((s) => s.uptimePct > 80 && s.uptimePct <= 100)).toBe(true);
    expect(first.events.length).toBeGreaterThanOrEqual(6);
    // The secret value must never be part of the payload.
    expect(JSON.stringify(first)).not.toContain("Bearer");
  });

  test("refreshChecks records simulated checks without network", async () => {
    const context = ctx();
    await getStatus(context);

    const refreshed = (await dispatchAction(
      actions,
      "refreshChecks",
      { forceSimulated: true },
      context,
    )) as StatusPayload & { checked: number; realChecks: number; simulatedChecks: number };

    expect(refreshed.checked).toBe(6);
    expect(refreshed.realChecks).toBe(0);
    expect(refreshed.simulatedChecks).toBe(6);
    expect(refreshed.summary).toMatchObject({ total: 6, up: 4, degraded: 1, down: 1 });
    expect(refreshed.services.every((s) => s.history.length === 24)).toBe(true);
  });

  test("addService, updateServiceUrl and updateSettings round-trip", async () => {
    const context = ctx();
    await getStatus(context);

    const added = (await dispatchAction(
      actions,
      "addService",
      { name: "Vaultwarden", description: "Passwords", url: "" },
      context,
    )) as StatusPayload;
    expect(added.summary.total).toBe(7);
    const vault = added.services.find((s) => s.name === "Vaultwarden");
    expect(vault?.simulated).toBe(true);

    await expect(
      dispatchAction(actions, "addService", { name: "Vaultwarden" }, context),
    ).rejects.toMatchObject({ code: "conflict", status: 409 });

    const live = (await dispatchAction(
      actions,
      "updateServiceUrl",
      { serviceId: vault!.id, url: "https://vault.example.com/health" },
      context,
    )) as StatusPayload;
    expect(live.services.find((s) => s.id === vault!.id)).toMatchObject({
      url: "https://vault.example.com/health",
      simulated: false,
    });

    // forceSimulated keeps this test off the network even with a URL set.
    const refreshed = (await dispatchAction(
      actions,
      "refreshChecks",
      { forceSimulated: true },
      context,
    )) as { realChecks: number; simulatedChecks: number };
    expect(refreshed.realChecks).toBe(0);
    expect(refreshed.simulatedChecks).toBe(7);

    const cleared = (await dispatchAction(
      actions,
      "updateServiceUrl",
      { serviceId: vault!.id, url: "" },
      context,
    )) as StatusPayload;
    expect(cleared.services.find((s) => s.id === vault!.id)).toMatchObject({
      url: null,
      simulated: true,
    });

    const settings = (await dispatchAction(
      actions,
      "updateSettings",
      { monitorUrl: "https://status.example.com" },
      context,
    )) as StatusPayload;
    expect(settings.monitorUrl).toBe("https://status.example.com");
  });

  test("validates names and URLs", async () => {
    const context = ctx();
    await expect(
      dispatchAction(actions, "addService", { name: "  " }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(
        actions,
        "addService",
        { name: "Bad", url: "ftp://example.com" },
        context,
      ),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(actions, "updateSettings", { monitorUrl: "not a url" }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(
        actions,
        "updateServiceUrl",
        { serviceId: 9999, url: "" },
        context,
      ),
    ).rejects.toMatchObject({ code: "not_found", status: 404 });
  });
});
