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
include ../defaults.mk

# Load local definitions
include ../local.mk

ALLSRC=matrix-request-transport.el matrix-url-transport.el
SOURCE=$(ALLSRC)
TARGET=$(patsubst %.el,%.elc,$(SOURCE))

.PHONY: clean

all: $(TARGET)

compile: $(TARGET)

%.elc: %.el
	@$(EMACS) \
	-L "." -L "../" \
	-f batch-byte-compile $<

clean:
	-rm -f *.elc
