import { Database } from "bun:sqlite";
import { describe, expect, test } from "bun:test";
import { dispatchAction } from "@spacestead/app-sdk";
import { actions } from "../server/actions";

function ctx() {
  const db = new Database(":memory:");
  return {
    db: () => db,
    appId: "hello-dashboard",
    requestId: "example-test",
    signal: new AbortController().signal,
  };
}

describe("hello-dashboard actions", () => {
  test("getDashboard initializes SQLite state and increment persists it", async () => {
    const context = ctx();

    await expect(
      dispatchAction(actions, "getDashboard", {}, context),
    ).resolves.toEqual({
      title: "Hello dashboard",
      count: 0,
      updatedAt: null,
    });

    const incremented = (await dispatchAction(
      actions,
      "increment",
      {},
      context,
    )) as { count: number; updatedAt: string | null };
    expect(incremented.count).toBe(1);
    expect(incremented.updatedAt).toBeTruthy();

    await expect(
      dispatchAction(actions, "increment", { by: 4 }, context),
    ).resolves.toMatchObject({ count: 5 });
  });

  test("increment validates its input", async () => {
    await expect(
      dispatchAction(actions, "increment", { by: 0 }, ctx()),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
  });
});
