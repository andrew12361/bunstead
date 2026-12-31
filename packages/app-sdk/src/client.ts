import type {
  ActionInput,
  ActionMap,
  ActionOutput,
} from "./types";

export type FetchFn = (
  input: string | URL | Request,
  init?: RequestInit,
) => Promise<Response>;

export interface ActionClientOptions {
  /** Defaults to `./actions`, matching the Muse-space-like relative route. */
  endpoint?: string;
  fetchFn?: FetchFn;
  headers?:
    | Record<string, string>
    | (() => Record<string, string> | Promise<Record<string, string>>);
}

export type ActionClient<TActions extends ActionMap> = {
  [Name in keyof TActions]: (
    args: ActionInput<TActions[Name]>,
  ) => Promise<ActionOutput<TActions[Name]>>;
};

export class ActionClientError extends Error {
  readonly code: string;
  readonly status: number;
  readonly requestId?: string;
  readonly details?: unknown;

  constructor(options: {
    code: string;
    message: string;
    status: number;
    requestId?: string;
    details?: unknown;
  }) {
    super(options.message);
    this.name = "ActionClientError";
    this.code = options.code;
    this.status = options.status;
    this.requestId = options.requestId;
    this.details = options.details;
  }
}

interface ErrorEnvelope {
  error?: {
    code?: unknown;
    message?: unknown;
    requestId?: unknown;
    details?: unknown;
  };
}

/**
 * Create a typed proxy client. Calls POST `{ action, args }` as JSON and
 * resolve with the action's validated output value (not an envelope).
 */
export function createActionClient<TActions extends ActionMap>(
  options: ActionClientOptions = {},
): ActionClient<TActions> {
  const endpoint = options.endpoint ?? "./actions";
  const fetchFn = options.fetchFn ?? globalThis.fetch.bind(globalThis);

  return new Proxy(
    {},
    {
      get(_target, property) {
        if (typeof property !== "string") return undefined;

        return async (args: unknown = {}) => {
          const extraHeaders =
            typeof options.headers === "function"
              ? await options.headers()
              : options.headers;

          const response = await fetchFn(endpoint, {
            method: "POST",
            headers: {
              "content-type": "application/json",
              ...extraHeaders,
            },
            body: JSON.stringify({ action: property, args }),
          });

          const text = await response.text();
          let payload: unknown;
          if (text) {
            try {
              payload = JSON.parse(text);
            } catch {
              if (response.ok) {
                throw new ActionClientError({
                  code: "invalid_response",
                  message: "Action endpoint returned invalid JSON",
                  status: response.status,
                });
              }
            }
          }

          if (!response.ok) {
            const envelope = (payload ?? {}) as ErrorEnvelope;
            throw new ActionClientError({
              code:
                typeof envelope.error?.code === "string"
                  ? envelope.error.code
                  : "action_request_failed",
              message:
                typeof envelope.error?.message === "string"
                  ? envelope.error.message
                  : `Action request failed with HTTP ${response.status}`,
              status: response.status,
              requestId:
                typeof envelope.error?.requestId === "string"
                  ? envelope.error.requestId
                  : response.headers.get("x-request-id") ?? undefined,
              details: envelope.error?.details,
            });
          }

          return payload;
        };
      },
    },
  ) as ActionClient<TActions>;
}
