;;; matrix-logger.el --- Logging -*- lexical-binding: t; -*-

;; Copyright (C) 2017 Ian Dunn

;; Author: Ian Dunn <dunni@gnu.org>
;; Maintainer: Ian Dunn <dunni@gnu.org>
;; Keywords: application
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

(require 'eieio-base)
(require 'seq)
(require 'cl-lib)
(require 'format-spec)

(defgroup matrix-logging ()
  "Settings for error and debug logging."
  :prefix 'matrix-logging
  :group 'matrix)

(defcustom matrix-default-logged-levels '(info error debug)
  "Default levels to log."
  :type 'list
  :group 'matrix-logging)

(defcustom matrix-log-buffer-prefix " *Matrix Log*"
  "Prefix to the matrix log buffer.

Log buffers will be named `matrix-log-buffer-prefix' - CLIENT-NAME."
  :type 'string
  :group 'matrix-logging)

(defclass matrix-logger ()
  ((logged-levels :initarg :logged-levels
                  :type list)
   (log-buffer-name :initarg :log-buffer-name
                    :initform ""
                    :type string)
   (log-format :initarg :log-format
               :initform "%t [%l] %m"
               :type string
               :documentation "Format to use when printing a message in the log buffer.

  This is a format string as follows:

      %l for level
      %m for message
      %t for time
  ")
   (time-format :initarg :time-format
                :initform "%H:%M:%S"
                :type string
                :documentation "Format to use when printing time.

  This is passed straight to `format-time-string'.")))

(cl-defmethod matrix-logger-log ((logger matrix-logger) level msg &rest msgargs)
  (when (matrix-logger-logging-level-p logger level)
    (let* ((string (apply 'format msg msgargs))
           (time-string (format-time-string (oref logger time-format)))
           (log-spec (format-spec-make ?l (upcase (symbol-name level))
                                       ?t time-string
                                       ?m string))
           (final-string (format-spec (oref logger log-format) log-spec)))
      (with-current-buffer (matrix-logger-buffer logger)
        (save-excursion
          (let ((inhibit-read-only t))
            (goto-char (point-max))
            (insert final-string "\n")))))))

(cl-defmethod matrix-logger-buffer ((logger matrix-logger))
  (with-slots (log-buffer-name) logger
    (unless (get-buffer log-buffer-name)
      (with-current-buffer (get-buffer-create log-buffer-name)
        (view-mode)))
    (get-buffer-create log-buffer-name)))

(cl-defmethod matrix-logger-logging-level-p ((logger matrix-logger) level)
  (seq-contains (oref logger logged-levels) level))

(cl-defmethod matrix-logger-add-logged-level ((logger matrix-logger) level)
  (cl-pushnew level (oref logger logged-levels)))

(cl-defmethod matrix-logger-add-logged-level ((logger matrix-logger) level)
  (cl-delete level (oref logger logged-levels)))

;; Everything should inherit from this class

(defclass matrix-logged ()
  ((logger :initarg :logger
           :type matrix-logger)))

(cl-defmethod matrix-log ((obj matrix-logged) level msg &rest msgargs)
  (apply 'matrix-logger-log (oref obj logger) level msg msgargs))

;; A few built-in levels

(cl-defmethod matrix-log-debug ((obj matrix-logged) msg &rest msgargs)
  (apply 'matrix-log obj 'debug msg msgargs))

(cl-defmethod matrix-log-info ((obj matrix-logged) msg &rest msgargs)
  (apply 'matrix-log obj 'info msg msgargs))

(cl-defmethod matrix-log-error ((obj matrix-logged) msg &rest msgargs)
  (apply 'matrix-log obj 'error msg msgargs))

(provide 'matrix-logger)

;;; matrix-logger.el ends here
