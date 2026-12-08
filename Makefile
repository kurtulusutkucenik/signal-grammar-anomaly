# signal-grammar-anomaly — GNU Octave build/verification entry points.
#
# Phase 1+2+3+4+5 targets:
#   make test     run physics/telemetry, ECCM, grammar and CLI regression tests
#   make verify   run all six scenarios end to end and write JSONL telemetry
#   make demo     generate sample JSONL + docs/images/eccm_report.png
#   make analysis run the Monte Carlo benchmark + docs/images/monte-carlo-eccm.png
#   make clean    remove generated artefacts (results/, workspaces, temp files)

SHELL := /bin/bash
OCTAVE ?= octave
OCTAVE_FLAGS ?= --no-gui --quiet
ROOT := $(CURDIR)
RESULTS_DIR := $(ROOT)/results
DOCS_IMAGE := $(ROOT)/docs/images/eccm_report.png
ANALYSIS_IMAGE := $(ROOT)/docs/images/monte-carlo-eccm.png
SEED ?= 1337
TEST_CMD := addpath(fullfile('$(ROOT)','config')); addpath(fullfile('$(ROOT)','lib')); addpath(fullfile('$(ROOT)','tests')); addpath(fullfile('$(ROOT)','tools')); test_all();
CLI_PREFIX := addpath(fullfile('$(ROOT)','config')); addpath(fullfile('$(ROOT)','lib')); addpath(fullfile('$(ROOT)','tools'));

.PHONY: all test verify demo analysis clean help
.DEFAULT_GOAL := all

all: test

test:
	@mkdir -p "$(RESULTS_DIR)"
	@echo "==> Phase 1+2+3+4 tests ($(OCTAVE))"
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "$(TEST_CMD)"

verify:
	@mkdir -p "$(RESULTS_DIR)"
	@echo "==> Verifying all 6 scenarios through the CLI JSONL bridge"
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "$(CLI_PREFIX) cli_eccm('verify', '--seed', '$(SEED)', '--out', '$(RESULTS_DIR)/verify_summary.jsonl');"

demo:
	@mkdir -p "$(RESULTS_DIR)" "$(ROOT)/docs/images"
	@echo "==> Building JSONL demo artefacts and four-panel PNG"
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "$(CLI_PREFIX) cli_eccm('demo', '--seed', '$(SEED)', '--out-dir', '$(RESULTS_DIR)', '--plot', '$(DOCS_IMAGE)');"

analysis:
	@mkdir -p "$(RESULTS_DIR)" "$(ROOT)/docs/images"
	@echo "==> Running Monte Carlo ECCM + spoof/replay analysis"
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('config','lib','analysis'); run_analysis();"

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
	@echo "  test      Run the Phase 1+2+3+4 Octave test suite (default)"
	@echo "  verify    Run all six scenarios through the JSONL CLI and validate detections"
	@echo "  demo      Generate sample JSONL outputs and docs/images/eccm_report.png"
	@echo "  analysis  Run the Monte Carlo benchmark and write docs/images/monte-carlo-eccm.png"
	@echo "  clean     Remove results/, octave-workspace and temporary files"
	@echo "  help    Show this message"
