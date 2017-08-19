# This is part of matrix-el
#
#  Copyright (C) 2017 Ian Dunn.
#
#  This program is free software: you can redistribute it and/or modify
#  it under the terms of the GNU General Public License as published by
#  the Free Software Foundation, either version 3 of the License, or
#  (at your option) any later version.
#
#  This program is distributed in the hope that it will be useful,
#  but WITHOUT ANY WARRANTY; without even the implied warranty of
#  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#  GNU General Public License for more details.
#
#  You should have received a copy of the GNU General Public License
#  along with this program.  If not, see <http://www.gnu.org/licenses/>.

# Load defaults
include defaults.mk

# Load local definitions
include local.mk

ALLSRC=matrix-logger.el matrix-transport.el matrix-api.el matrix-notifier.el matrix-client.el matrix-room.el matrix-user.el matrix.el
SOURCE=$(ALLSRC)
TARGET=$(patsubst %.el,%.elc,$(SOURCE))
SUBS=transports notifiers rooms

.PHONY: clean local.mk help

all: $(TARGET) $(SUBS)

compile: $(TARGET) $(SUBS)

transports:
	make -C transports

notifiers:
	make -C notifiers

rooms:
	$(MAKE) -C rooms

%.elc: %.el
	@$(EMACS) \
	-L "." \
	-f batch-byte-compile $<

matrix-logger.elc:
matrix-api.elc: matrix-logger.elc
matrix-client.elc: matrix-logger.elc matrix-api.elc
matrix-room.elc: matrix-logger.elc matrix-client.elc
matrix-user.elc: matrix-logger.elc matrix-room.elc
matrix.elc: matrix-logger.elc matrix-client.elc matrix-room.elc
matrix-notifier.elc: matrix-logger.elc
matrix-transport.elc: matrix-logger.elc

autoloads: matrix-autoloads.el

# Intentionally don't check subdirs for autoloads, because none of them should
# be generating any.
matrix-autoloads.el:
	@$(EMACS) \
	--eval "(require 'package)" \
	--eval "(setq inhibit-message t)" \
	--eval "(package-generate-autoloads \"matrix\" \"$$(pwd)\")"

clean:
	-rm -f *.elc
	$(foreach dir, $(SUBS), $(MAKE) -C $(dir) clean;)

check: compile
	@$(EMACS) \
	-L "." \
	--load "ert" \
	--load "matrix-tests.el" \
	-f ert-run-tests-batch-and-exit

local.mk:
	@cp -n defaults.mk local.mk

help:
	$(info )
	$(info make all       - Default)
	$(info make compile   - Compile Emacs Lisp Files)
	$(info make autoloads - Generate Autoloads)
	$(info make clean     - Remove generated .elc files)
	$(info make check     - Run Tests)
	@echo ""
