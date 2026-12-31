import { Database } from "bun:sqlite";
import { describe, expect, test } from "bun:test";
import { z } from "zod";
import {
  ActionClientError,
  createActionClient,
  defineAction,
  defineActions,
  dispatchAction,
} from "../src";

const actions = defineActions({
  greet: defineAction({
    input: z.object({ name: z.string().default("world") }),
    output: z.object({ message: z.string() }),
    handler: ({ name }) => ({ message: `hello ${name}` }),
  }),
});

function ctx() {
  const db = new Database(":memory:");
  return {
    db: () => db,
    requestId: "test-request",
    signal: new AbortController().signal,
  };
}

describe("app-sdk", () => {
  test("dispatch validates defaults and output", async () => {
    await expect(dispatchAction(actions, "greet", {}, ctx())).resolves.toEqual({
      message: "hello world",
    });
  });

  test("dispatch rejects invalid input and unknown actions", async () => {
    await expect(
      dispatchAction(actions, "greet", { name: 42 }, ctx()),
    ).rejects.toMatchObject({ code: "validation_error", status: 422 });
    await expect(dispatchAction(actions, "missing", {}, ctx())).rejects.toMatchObject({
      code: "unknown_action",
      status: 404,
    });
  });

  test("typed client posts the action envelope", async () => {
    let seenBody: unknown;
    const client = createActionClient<typeof actions>({
      endpoint: "http://runner/actions",
      fetchFn: async (_input, init) => {
        seenBody = JSON.parse(String(init?.body));
        return Response.json({ message: "hello Andrew" });
      },
    });

    await expect(client.greet({ name: "Andrew" })).resolves.toEqual({
      message: "hello Andrew",
    });
    expect(seenBody).toEqual({ action: "greet", args: { name: "Andrew" } });
  });

  test("typed client surfaces structured errors", async () => {
    const client = createActionClient<typeof actions>({
      fetchFn: async () =>
        Response.json(
          {
            error: {
              code: "validation_error",
              message: "bad args",
              requestId: "req-1",
            },
          },
          { status: 422, headers: { "x-request-id": "req-1" } },
        ),
    });

    const error = await client.greet({}).catch((caught) => caught);
    expect(error).toBeInstanceOf(ActionClientError);
    expect(error).toMatchObject({
      code: "validation_error",
      status: 422,
      requestId: "req-1",
    });
  });
});
