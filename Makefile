WORKFLOW_DIR := $(HOME)/Library/Application Support/Alfred/Alfred.alfredpreferences/workflows/user.workflow.XCODECLEAN
BUNDLE := build/Xcode-Cleanup.alfredworkflow

.PHONY: test lint link unlink icon package clean

test:
	@bash tests/run.sh

lint:
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck -x scripts/*.sh scripts/lib/*.sh tests/run.sh; \
	else \
		echo "shellcheck not installed - skipping"; \
	fi

link:
	@mkdir -p "$(dir $(WORKFLOW_DIR))"
	@ln -sfn "$(CURDIR)" "$(WORKFLOW_DIR)"
	@echo "linked -> $(WORKFLOW_DIR)"

unlink:
	@if [ -L "$(WORKFLOW_DIR)" ]; then rm "$(WORKFLOW_DIR)"; echo "unlinked"; \
	else echo "not linked"; fi

icon:
	@swift tools/make-icon.swift icon.png

package: clean
	@mkdir -p build
	@zip -q -r "$(BUNDLE)" info.plist icon.png scripts -x '*.DS_Store'
	@echo "built $(BUNDLE)"

clean:
	@rm -rf build
