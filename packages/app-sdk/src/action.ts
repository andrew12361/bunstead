import { z } from "zod";
import type {
  ActionContext,
  ActionDefinition,
  ActionMap,
  AnyActionDefinition,
} from "./types";

export class ActionError extends Error {
  readonly code: string;
  readonly status: number;
  readonly details?: unknown;

  constructor(
    code: string,
    message: string,
    options: { status?: number; details?: unknown; cause?: unknown } = {},
  ) {
    super(message, { cause: options.cause });
    this.name = "ActionError";
    this.code = code;
    this.status = options.status ?? 500;
    this.details = options.details;
  }
}

export function defineAction<
  InputSchema extends z.ZodType,
  OutputSchema extends z.ZodType,
>(definition: {
  description?: string;
  input: InputSchema;
  output: OutputSchema;
  handler: ActionDefinition<InputSchema, OutputSchema>["handler"];
}): ActionDefinition<InputSchema, OutputSchema> {
  return {
    kind: "spacestead.action",
    ...definition,
  };
}

/** Identity helper that preserves the concrete action map type. */
export function defineActions<TActions extends ActionMap>(
  actions: TActions,
): TActions {
  return actions;
}

export function isActionDefinition(
  value: unknown,
): value is AnyActionDefinition {
  if (!value || typeof value !== "object") return false;
  const candidate = value as Partial<AnyActionDefinition>;
  return (
    candidate.kind === "spacestead.action" &&
    typeof candidate.handler === "function" &&
    !!candidate.input &&
    typeof candidate.input.safeParseAsync === "function" &&
    !!candidate.output &&
    typeof candidate.output.safeParseAsync === "function"
  );
}

function validationError(
  phase: "input" | "output",
  error: z.ZodError,
): ActionError {
  return new ActionError(
    phase === "input" ? "validation_error" : "output_validation_error",
    phase === "input"
      ? "Action arguments failed validation"
      : "Action result failed validation",
    {
      status: phase === "input" ? 422 : 500,
      details: { issues: error.issues },
      cause: error,
    },
  );
}

/**
 * Validate and dispatch one action. The runner uses this same function so
 * direct tests and HTTP calls share identical contract behavior.
 */
export async function dispatchAction(
  actions: ActionMap,
  name: string,
  args: unknown,
  ctx: ActionContext,
): Promise<unknown> {
  const action = actions[name];
  if (!action) {
    throw new ActionError("unknown_action", `Unknown action: ${name}`, {
      status: 404,
    });
  }

  const parsedInput = await action.input.safeParseAsync(args ?? {});
  if (!parsedInput.success) {
    throw validationError("input", parsedInput.error);
  }

  let result: unknown;
  try {
    result = await action.handler(parsedInput.data, ctx);
  } catch (error) {
    if (error instanceof ActionError) throw error;
    throw new ActionError("action_error", "Action failed", {
      status: 500,
      cause: error,
    });
  }

  const parsedOutput = await action.output.safeParseAsync(result);
  if (!parsedOutput.success) {
    throw validationError("output", parsedOutput.error);
  }

  return parsedOutput.data;
}
