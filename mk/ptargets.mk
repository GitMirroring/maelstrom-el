# Project Targets

.PHONY: help

help:
	$(info )
	$(info make all       - Default)
	$(info make compile   - Compile Emacs Lisp Files)
	$(info make autoloads - Generate Autoloads)
	$(info make clean     - Remove generated .elc files)
	$(info make check     - Run Tests)
	@echo ""

$(emakedir)/local.mk:
	$(call generate_local)

autoloads: $(PROJECT)-autoloads.el

$(PROJECT)-autoloads.el:
	@$(EMACS) \
	--eval "(require 'package)" \
	--eval "(setq inhibit-message t)" \
	--eval "(package-generate-autoloads \"$(PROJECT)\" \"$(CURDIR)\")"

check: compile
	@$(EMACS) \
	--load "ert" \
	--load "$(PROJECT)-tests.el" \
	-f ert-run-tests-batch-and-exit
