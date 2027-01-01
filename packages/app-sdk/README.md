# @spacestead/app-sdk

The Stage 1 contract for Spacestead generated dashboards/apps, modeled on the
Muse-space shape:

- React + TypeScript frontend
- TypeScript backend actions running on Bun
- Zod-validated action inputs and outputs
- one SQLite database per app, injected as `ctx.db()`
- browser calls POST JSON `{ "action": "...", "args": { ... } }`

```ts
import { defineAction, defineActions } from "@spacestead/app-sdk";
import { z } from "zod";

export const actions = defineActions({
  getDashboard: defineAction({
    input: z.object({}),
    output: z.object({ count: z.number() }),
    handler: (_args, ctx) => {
      const row = ctx.db().query("SELECT count(*) AS count FROM items").get() as {
        count: number;
      };
      return { count: row.count };
    },
  }),
});
```

Browser code imports the typed client from `@spacestead/app-sdk/client` and
passes the server action map type only:

```ts
import { createActionClient } from "@spacestead/app-sdk/client";
import type { actions } from "../server/actions";

const api = createActionClient<typeof actions>();
const dashboard = await api.getDashboard({});
```

## Security boundary

This SDK does not sandbox app code. The runner provides process isolation,
request validation, timeouts, and a per-app database handle, but generated
TypeScript running in Bun can still use Bun/Node APIs available to that
process unless the deployment adds stronger OS/container isolation and
network/filesystem policy. Treat Stage 1 apps as trusted code.
