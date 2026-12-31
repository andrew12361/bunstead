import {
  configFromEnvAndArgs,
  loadAppActions,
  startRunner,
} from "./index";

const config = configFromEnvAndArgs(process.env, process.argv.slice(2));
const actions = await loadAppActions(config.appModule);
const runner = startRunner({ ...config, actions });

console.log(
  JSON.stringify({
    event: "runner_started",
    appId: config.appId ?? null,
    appModule: config.appModule,
    dbPath: config.dbPath,
    url: runner.url,
    actions: Object.keys(actions),
  }),
);

let stopping = false;
function shutdown(signal: string) {
  if (stopping) return;
  stopping = true;
  console.log(JSON.stringify({ event: "runner_stopping", signal }));
  runner.stop();
  process.exit(0);
}

process.on("SIGINT", () => shutdown("SIGINT"));
process.on("SIGTERM", () => shutdown("SIGTERM"));
