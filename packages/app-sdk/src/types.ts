import type { Database } from "bun:sqlite";
import type { z } from "zod";

/**
 * Context injected by the Spacestead runner for every action invocation.
 *
 * `db()` returns the per-app SQLite database owned by the runner process.
 * App code must not assume it can open arbitrary databases or files: the
 * runner is process isolation for trusted/generated app code, not a security
 * sandbox.
 */
export interface ActionContext {
  db(): Database;
  appId?: string;
  requestId: string;
  signal: AbortSignal;
}

export interface ActionDefinition<
  InputSchema extends z.ZodType = z.ZodType,
  OutputSchema extends z.ZodType = z.ZodType,
> {
  readonly kind: "spacestead.action";
  readonly description?: string;
  readonly input: InputSchema;
  readonly output: OutputSchema;
  readonly handler: (
    args: z.output<InputSchema>,
    ctx: ActionContext,
  ) => Promise<z.input<OutputSchema>> | z.input<OutputSchema>;
}

export type AnyActionDefinition = ActionDefinition<z.ZodType, z.ZodType>;

export type ActionMap = Record<string, AnyActionDefinition>;

export type ActionInput<TAction> =
  TAction extends ActionDefinition<infer InputSchema, z.ZodType>
    ? z.input<InputSchema>
    : never;

export type ActionOutput<TAction> =
  TAction extends ActionDefinition<z.ZodType, infer OutputSchema>
    ? z.output<OutputSchema>
    : never;
