;;; matrix-request-transport.el --- Transport using request -*- lexical-binding: t; -*-

;; Copyright (C) 2017 Ian Dunn

;; Author: Ian Dunn <dunni@gnu.org>
;; Maintainer: Ian Dunn <dunni@gnu.org>
;; Keywords: application
;; Package-Requires: ((emacs "25.1") (request "0.1"))
;; Version: 0.1

;; This file is NOT part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify it under
;; the terms of the GNU General Public License as published by the Free Software
;; Foundation; either version 3, or (at your option) any later version.

;; This program is distributed in the hope that it will be useful, but WITHOUT
;; ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
;; FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more
;; details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <http://www.gnu.org/licenses/>.

;;; Commentary:

;;; Code:

(require 'matrix-transport)
(require 'request)
(require 'json)

(defclass matrix-request-transport (matrix-transport)
  ())

(cl-defun matrix-transport--request-callback (tport callback &key data error-thrown &allow-other-keys)
  (when error-thrown
    ;; TODO Can we clean up after this?
    (matrix-log-error tport (error-message-string error-thrown)))
  (when callback
    (funcall callback data)))

(cl-defmethod matrix-transport-send ((tport matrix-request-transport) method path
                                     &key query-params content headers
                                     callback)
  (let ((resp (request
               path
               :type (upcase method)
               :params query-params
               :sync (not callback)
               :parser 'json-read
               :data content
               :headers headers
               :timeout (oref tport timeout)
               :complete (apply-partially #'matrix-transport--request-callback
                                          tport callback))))
    ;; Don't process resp if a callback was specified
    (if callback
        resp
      (request-response-data resp))))

(provide 'matrix-request-transport)

;;; matrix-request-transport.el ends here
