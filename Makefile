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

transports = matrix-request-transport.el matrix-url-transport.el
notifiers = matrix-alert-notifier.el matrix-notify-notifier.el
rooms = matrix-lui-room.el

SOURCE=matrix-logger.el matrix-transport.el matrix-api.el \
	matrix-notifier.el matrix-client.el matrix-room.el \
	matrix-user.el matrix.el \
	$(transports) $(rooms) $(notifiers)

include $(emakedir)/base.mk

matrix-logger.elc:
matrix-api.elc: matrix-logger.elc
matrix-client.elc: matrix-logger.elc matrix-api.elc
matrix-room.elc: matrix-logger.elc matrix-client.elc
matrix-user.elc: matrix-logger.elc matrix-room.elc
matrix.elc: matrix-logger.elc matrix-client.elc matrix-room.elc
matrix-notifier.elc: matrix-logger.elc
matrix-transport.elc: matrix-logger.elc

matrix-request-transport.elc matrix-url-transport.elc: matrix-transport.elc
matrix-alert-notifier.elc matrix-notify-notifier.elc: matrix-notifier.elc
matrix-lui-room.elc: matrix-room.elc

include $(emakedir)/ptargets.mk
