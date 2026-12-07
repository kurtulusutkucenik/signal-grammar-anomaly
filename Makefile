# signal-grammar-anomaly — GNU Octave build/verification entry points.
#
# Phase 1+2+3 targets:
#   make test   run Phase 1 physics/telemetry + Phase 2 ECCM + Phase 3 grammar tests
#   make clean  remove generated artefacts (results/, workspaces, temp files)

SHELL := /bin/bash
OCTAVE ?= octave
OCTAVE_FLAGS ?= --no-gui --quiet
ROOT := $(CURDIR)
RESULTS_DIR := $(ROOT)/results
TEST_CMD := addpath(fullfile('$(ROOT)','config')); addpath(fullfile('$(ROOT)','lib')); addpath(fullfile('$(ROOT)','tests')); test_all();

.PHONY: all test clean help
.DEFAULT_GOAL := all

all: test

test:
	@mkdir -p "$(RESULTS_DIR)"
	@echo "==> Phase 1+2+3 tests ($(OCTAVE))"
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "$(TEST_CMD)"

clean:
	@echo "==> Cleaning generated artefacts"
	@rm -rf "$(RESULTS_DIR)"
	@rm -f "$(ROOT)/octave-workspace" "$(ROOT)/octave-workspace~"
	@find "$(ROOT)" -name '*.asv' -delete
	@find "$(ROOT)" -name '*.tmp' -delete
	@find "$(ROOT)" -name '*.mat' -not -path '*/.git/*' -delete
	@echo "==> Clean."

help:
	@echo "Targets:"
	@echo "  test   Run the Phase 1+2+3 Octave test suite (default)"
	@echo "  clean  Remove results/, octave-workspace and temporary files"
	@echo "  help   Show this message"
