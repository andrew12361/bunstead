import { Database } from "bun:sqlite";
import { describe, expect, test } from "bun:test";
import { dispatchAction } from "@spacestead/app-sdk";
import { actions } from "../server/actions";

function ctx() {
  const db = new Database(":memory:");
  return {
    db: () => db,
    appId: "kanban-board",
    requestId: "example-test",
    signal: new AbortController().signal,
  };
}

type Board = {
  cards: Array<{
    id: number;
    title: string;
    tag: string;
    priority: string;
    due: string | null;
    column: string;
  }>;
  counts: { todo: number; doing: number; done: number; total: number };
  tags: string[];
};

async function board(context: ReturnType<typeof ctx>): Promise<Board> {
  return (await dispatchAction(actions, "getBoard", {}, context)) as Board;
}

describe("kanban-board actions", () => {
  test("getBoard seeds demo cards once, idempotently", async () => {
    const context = ctx();
    const first = await board(context);
    expect(first.counts).toEqual({ todo: 4, doing: 3, done: 3, total: 10 });
    expect(first.tags).toContain("Engineering");
    expect(first.cards[0]).toMatchObject({ title: expect.any(String) });

    const second = await board(context);
    expect(second.counts.total).toBe(10);
    expect(second.cards.map((c) => c.id)).toEqual(first.cards.map((c) => c.id));
  });

  test("createCard, moveCard, and deleteCard mutate the board", async () => {
    const context = ctx();
    const created = (await dispatchAction(
      actions,
      "createCard",
      { title: "Prepare sprint demo", tag: "Product", priority: "high", due: "2027-01-10" },
      context,
    )) as Board;
    expect(created.counts).toMatchObject({ todo: 5, total: 11 });
    const card = created.cards.find((c) => c.title === "Prepare sprint demo")!;
    expect(card).toMatchObject({ column: "todo", priority: "high", due: "2027-01-10" });

    const moved = (await dispatchAction(
      actions,
      "moveCard",
      { id: card.id, column: "doing" },
      context,
    )) as Board;
    expect(moved.counts).toMatchObject({ todo: 4, doing: 4 });
    expect(moved.cards.find((c) => c.id === card.id)?.column).toBe("doing");

    const deleted = (await dispatchAction(
      actions,
      "deleteCard",
      { id: card.id },
      context,
    )) as Board;
    expect(deleted.counts.total).toBe(10);
    expect(deleted.cards.some((c) => c.id === card.id)).toBe(false);
  });

  test("deleting every card does not re-seed", async () => {
    const context = ctx();
    for (const card of (await board(context)).cards) {
      await dispatchAction(actions, "deleteCard", { id: card.id }, context);
    }
    expect((await board(context)).counts.total).toBe(0);
  });

  test("validates input and reports missing cards", async () => {
    const context = ctx();
    await expect(
      dispatchAction(actions, "createCard", { title: "  " }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(actions, "createCard", { title: "X", due: "10/01/2027" }, context),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(
      dispatchAction(actions, "moveCard", { id: 9999, column: "done" }, context),
    ).rejects.toMatchObject({ code: "not_found", status: 404 });
    await expect(
      dispatchAction(actions, "deleteCard", { id: 9999 }, context),
    ).rejects.toMatchObject({ code: "not_found", status: 404 });
  });
});
