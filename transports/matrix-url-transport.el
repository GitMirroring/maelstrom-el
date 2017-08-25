;;; matrix-url-transport.el --- Transport using url-retrieve -*- lexical-binding: t; -*-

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
(require 'url)
(require 'json)
(require 'subr-x)
(require 'eww) ;; for eww-parse-headers

(defclass matrix-url-transport (matrix-transport)
  ((buffers :initarg :buffers
            :type list
            :initform nil)))

(defun matrix--url-retrieve-callback (_status tport callback)
  (cl-delete (current-buffer) (oref tport buffers))
  (let ((resp (matrix-url-transport-parse-response tport)))
    (funcall callback resp)))

(cl-defmethod matrix-url-transport-parse-response ((tport matrix-url-transport))
  ;; Parses the response buffer and returns the json-decoded version of it
  (let ((headers (eww-parse-headers)))
    (matrix-log-debug tport "Headers: %s" headers)
    ;; TODO Check headers for errors
    (json-read)))

(defun matrix--url-encode-param (param-cons)
  (format "%s=%s"
          (url-hexify-string (format "%s" (car param-cons)))
          (url-hexify-string (format "%s" (cdr param-cons)))))

(cl-defmethod matrix-transport-send ((tport matrix-url-transport) method path
                                     &key query-params content headers
                                     callback)
  (let* ((url-request-extra-headers headers)
         (url-request-data content)
         (url-request-method (upcase method))
         (param-string (mapconcat #'matrix--url-encode-param query-params "&"))
         (url (concat path "?" param-string))
         (sync (not callback)))
    (if (not sync)
        (when-let ((buf (url-retrieve url 'matrix--url-retrieve-callback
                                      (list tport callback))))
          (push buf (oref tport buffers)))
      (when-let ((buf (url-retrieve-synchronously url t nil (oref tport timeout))))
        (with-current-buffer buf
          (matrix-url-transport-parse-response tport))))))

(cl-defmethod matrix-transport-cancel ((tport matrix-url-transport))
  (dolist (buf (oref tport buffers))
    (when-let ((proc (and (buffer-live-p buf)
                          (get-buffer-process buf))))
      (delete-process proc)))
  (oset tport buffers nil))

(provide 'matrix-url-transport)

;;; matrix-url-transport.el ends here
