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
(require 'matrix-log)

(defclass matrix-request-transport (matrix-transport)
  ())

(cl-defun matrix-transport--request-callback (callback &key data &allow-other-keys)
  (when callback
    (funcall callback data)))

(defun matrix-request-error-handler (&key error-thrown &allow-other-keys)
  (matrix--log-error (error-message-string error-thrown)))

(cl-defmethod matrix-transport-send ((tport matrix-request-transport) method path
                                     &key query-params content headers callback)
  (ignore tport)
  (let ((resp (request
               path
               :type (upcase method)
               :params query-params
               :sync (not callback)
               :parser 'json-read
               :data content
               :headers headers
               ;; :error #'matrix-request-error-handler
               :success (apply-partially #'matrix-transport--request-callback callback))))
    ;; Don't process resp if a callback was specified
    (if callback
        resp
      (request-response-data resp))))

(provide 'matrix-request-transport)

;;; matrix-request-transport.el ends here
