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

export emakedir = $(CURDIR)/mk

include $(emakedir)/psettings.mk

SOURCE=matrix-logger.el matrix-transport.el matrix-api.el matrix-notifier.el matrix-client.el matrix-room.el matrix-user.el matrix.el
SUBS=transports notifiers rooms

include $(emakedir)/base.mk

matrix-logger.elc:
matrix-api.elc: matrix-logger.elc
matrix-client.elc: matrix-logger.elc matrix-api.elc
matrix-room.elc: matrix-logger.elc matrix-client.elc
matrix-user.elc: matrix-logger.elc matrix-room.elc
matrix.elc: matrix-logger.elc matrix-client.elc matrix-room.elc
matrix-notifier.elc: matrix-logger.elc
matrix-transport.elc: matrix-logger.elc

include $(emakedir)/ptargets.mk
