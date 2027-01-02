# Spacestead developer tasks. Toolchain: Elixir 1.20.5 / OTP 29.2.1 / Bun 1.4.4
# (see .tool-versions; `asdf install` or `mise install` if you use them).

CONTROL := apps/control
BUN_PACKAGES := packages/app-sdk packages/runner examples/hello-dashboard examples/household-dashboard examples/kanban-board examples/habit-tracker examples/expense-tracker examples/homelab-monitor
IMAGE ?= spacestead:dev

.PHONY: help setup test test-elixir test-bun format dev dev-runner docker-build docker-run clean

help:
	@echo 'Targets:'
	@echo '  setup         Fetch Elixir deps and install Bun packages'
	@echo '  test          Run Elixir and Bun test suites'
	@echo '  test-elixir   Phoenix control-plane tests only'
	@echo '  test-bun      SDK, runner, and example tests/typecheck/build'
	@echo '  format        mix format + check'
	@echo '  dev           Start the Phoenix control plane (mix phx.server)'
	@echo '  dev-runner    Run the Bun runner against the hello-dashboard example'
	@echo '  docker-build  Build the production image ($(IMAGE))'
	@echo '  docker-run    Run the image with ./data mounted at /data'
	@echo '  clean         Remove build artifacts (keeps ./data)'

setup:
	cd $(CONTROL) && mix deps.get
	@for dir in $(BUN_PACKAGES); do echo "== $$dir"; (cd $$dir && bun install); done

test: test-elixir test-bun

test-elixir:
	cd $(CONTROL) && mix format --check-formatted && mix test

test-bun:
	@for dir in $(BUN_PACKAGES); do \
	  echo "== $$dir"; \
	  (cd $$dir && bun install --frozen-lockfile && bun run typecheck && bun test && bun run build) || exit 1; \
	done

format:
	cd $(CONTROL) && mix format

# Dev hints: the control plane serves on http://localhost:4000.
# First run may need: cd apps/control && mix ecto.setup
dev:
	cd $(CONTROL) && mix phx.server

# Serves the example app's actions on an ephemeral localhost port;
# the startup JSON line prints the bound URL.
dev-runner:
	APP_ID=hello-dashboard \
	APP_MODULE=$(CURDIR)/examples/hello-dashboard/server/actions.ts \
	APP_DB_PATH=$(CURDIR)/data/hello-dashboard.db \
	bun run packages/runner/src/cli.ts

docker-build:
	docker build -t $(IMAGE) .

# Requires SECRET_KEY_BASE in the environment or a .env file (see .env.example).
docker-run:
	mkdir -p data
	docker run --rm -p 4000:4000 \
	  -e SECRET_KEY_BASE=$${SECRET_KEY_BASE:?set SECRET_KEY_BASE first (see .env.example)} \
	  -e PHX_HOST=$${PHX_HOST:-localhost} \
	  -v $(CURDIR)/data:/data \
	  $(IMAGE)

clean:
	rm -rf $(CONTROL)/_build
	@for dir in $(BUN_PACKAGES); do rm -rf $$dir/dist; done
