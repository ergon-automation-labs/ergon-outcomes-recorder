SCRIPTS_DIRECTORY ?= $(abspath $(CURDIR)/../scripts)
# Toolchain locations are machine-specific, so they are resolved per machine by
# the versioned resolver in the shared scripts dir (scripts/bot-helpers/portable.mk).
SCRIPTS_DIRECTORY ?= $(abspath $(CURDIR)/../scripts)
PORTABLE_MK := $(SCRIPTS_DIRECTORY)/portable.mk
ifneq ($(wildcard $(PORTABLE_MK)),)
include $(PORTABLE_MK)
else ifeq ($(strip $(MIX)),)
HELP_TITLE := BotArmyOutcomesRecorder - Outcomes Measurement System
$(error mix: no portable resolver at $(PORTABLE_MK) and no MIX set — run `make install-helpers` in the elixir_bots monorepo, or pass MIX=/path/to/mix)
else
$(warning no portable resolver at $(PORTABLE_MK) — using MIX=$(MIX) as-is; run `make install-helpers` for portable resolution)
endif

.PHONY: help setup deps test test-stores test-integration test-full credo dialyzer coverage check format clean release publish-release setup-hooks setup-db reset-db logs push-and-publish bump-version


##@ Setup commands
setup: init deps setup-hooks setup-db ## Set up project (deps.get + install git hooks + setup database)
	@echo "✓ Setup complete!"
	@echo ""
	@echo "Next steps:"
	@echo "  1. Run: make test"
	@echo "  2. Start developing!"
	@echo ""

setup-hooks: ## Install git hooks for pre-push validation
	@git config core.hooksPath git-hooks
	@echo "✓ Git hooks installed (core.hooksPath = git-hooks)"

setup-db: ## Create and migrate test database
	@echo "Setting up test database..."
	@MIX_ENV=test $(MIX) ecto.create || true
	@MIX_ENV=test $(MIX) ecto.migrate
	@echo "✓ Test database created and migrations applied"

reset-db: ## Drop and recreate test database
	@echo "⚠️  Resetting test database (dropping and recreating)..."
	@MIX_ENV=test $(MIX) ecto.drop || true
	@MIX_ENV=test $(MIX) ecto.create
	@MIX_ENV=test $(MIX) ecto.migrate
	@echo "✓ Test database reset complete"

init:
	@if [ ! -d .git ]; then git init; echo "Git initialized."; else echo "Git already initialized."; fi

deps:
	$(MIX) deps.get

compile:
	@LOG_FILE="/tmp/compile-recorder-$$(date +%s).log"; \
	echo "Compiling recorder and logging to $$LOG_FILE..."; \
	set -o pipefail; \
	$(MIX) compile 2>&1 | tee "$$LOG_FILE"; \
	rc=$$?; \
	echo "✓ Compilation log: $$LOG_FILE"; \
	exit $$rc

_compile-impl:
	$(MIX) compile

##@ Development commands
test: ## Run all tests (unit + stores)
	$(MIX) test

test-stores: ## Run storage/aggregator tests
	MIX_ENV=test $(MIX) test --only stores --trace

test-integration: ## Run integration tests (requires PostgreSQL)
	$(MIX) test --include integration --trace

test-full: ## Run all tests including integration
	$(MIX) test --include integration --trace

credo: ## Run linter
	$(MIX) credo --only warning

dialyzer: deps ## Run static analysis
	$(MIX) dialyzer

coverage: ## Run tests with coverage
	$(MIX) coveralls

check: test credo ## Run all checks (test, credo, dialyzer)
	@echo "All checks passed!"

format: ## Format Elixir code
	$(MIX) format

clean: ## Clean build artifacts
	$(MIX) clean
	rm -rf _build cover

##@ Release commands
release: test ## Build OTP release
	@echo "==============================================="
	@echo "Building OTP release"
	@echo "==============================================="
	rm -rf _build/prod/rel/bot_army_outcomes_recorder
	MIX_ENV=prod $(MIX) release
	@echo ""
	@echo "✓ Release built successfully"
	@echo "Location: _build/prod/rel/bot_army_outcomes_recorder/"
	@echo ""

publish-release: release ## Build, package, and publish to GitHub
	@echo "==============================================="
	@echo "Publishing release to GitHub"
	@echo "==============================================="
	@echo ""
	@set -e; \
	VERSION=$$(sed -n 's/^[[:space:]]*version:[[:space:]]*"\([^"]*\)".*/\1/p' mix.exs | head -n 1); \
	if [ -z "$$VERSION" ]; then \
		echo "Failed to resolve version from mix.exs"; \
		exit 1; \
	fi; \
	TARBALL=bot_army_outcomes_recorder-$$VERSION.tar.gz; \
	echo "Version: $$VERSION"; \
	echo "Creating release tarball..."; \
	tar -czf "$$TARBALL" -C _build/prod/rel bot_army_outcomes_recorder/; \
	echo "✓ Tarball created: $$TARBALL"; \
	echo ""; \
	echo "Creating GitHub release v$$VERSION..."; \
	if gh release view "v$$VERSION" >/dev/null 2>&1; then \
		gh release upload "v$$VERSION" "$$TARBALL" --clobber; \
	else \
		gh release create "v$$VERSION" "$$TARBALL" \
			--title "Release v$$VERSION" \
			--notes "Outcomes Recorder Bot Elixir release v$$VERSION." \
			--draft=false; \
	fi

	@$(MAKE) publish-deploy-event TARGET=mini
##@ Normal workflow
push-and-publish: ## Push then publish release
	@git push && $(MAKE) publish-release

##@ Operations
logs: ## Tail outcomes_recorder log
	@$(SCRIPTS_DIRECTORY)/tail_bot_log.sh bot_army_outcomes_recorder

.DEFAULT_GOAL := help

bump-version:
	@if [ -z "$(BUMP)" ]; then echo "Usage: make bump-version BUMP=major|minor|patch"; exit 1; fi
	@OLD=$$(grep 'version:' mix.exs | head -1 | sed -E 's/.*version: "([^"]+)".*/\1/'); \
	bash $(SCRIPTS_DIRECTORY)/bump_version.sh mix.exs $(BUMP) > /dev/null; \
	NEW=$$(grep 'version:' mix.exs | head -1 | sed -E 's/.*version: "([^"]+)".*/\1/'); \
	echo "✓ Bumped: $$OLD → $$NEW"

git-push:
	@LOG="/tmp/git-push-$$(date +%s).log"; if git push origin main > "$$LOG" 2>&1; then tail -3 "$$LOG"; else cat "$$LOG"; echo "✗ Push failed — log: $$LOG"; exit 1; fi

# Shared targets (push, credo, pre-push-cleanup, bump-version, git-push).
# Defined once in bot_army_infra so they cannot drift per repo.
BOT_ARMY_COMMON_MK := $(abspath $(CURDIR)/../bot_army_infra/make/common.mk)
ifeq ($(wildcard $(BOT_ARMY_COMMON_MK)),)
$(warning bot_army_infra not found at $(BOT_ARMY_COMMON_MK) - shared targets unavailable)
else
include $(BOT_ARMY_COMMON_MK)
endif
