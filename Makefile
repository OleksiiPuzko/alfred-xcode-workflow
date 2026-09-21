WORKFLOW_DIR := $(HOME)/Library/Application Support/Alfred/Alfred.alfredpreferences/workflows/user.workflow.XCODECLEAN

.PHONY: test lint link unlink package clean

test:
	@bash tests/run.sh

lint:
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck scripts/*.sh scripts/lib/*.sh tests/run.sh; \
	else \
		echo "shellcheck not installed - skipping"; \
	fi

clean:
	@rm -rf build
