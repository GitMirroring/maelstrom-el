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

emacs = $(shell which emacs)

PREFIX = /usr/share

REQUEST_PATH = $(PREFIX)/emacs/site-lisp/request

LOG4E_PATH = $(PREFIX)/emacs/site-lisp/log4e

ALERT_PATH = $(PREFIX)/emacs/site-lisp/alert

LUI_PATH = $(PREFIX)/emacs/site-lisp/circe

INFO_DIR = $(PREFIX)/info

LISP_DIR = $(PREFIX)/emacs/site-lisp/

EMACS = $(emacs) --batch \
	-L $(REQUEST_PATH) \
	-L $(LOG4E_PATH) \
	-L $(ALERT_PATH) \
	-L $(LUI_PATH)
