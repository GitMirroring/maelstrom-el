;;; matrix-lui-room.el --- Implementation using LUI -*- lexical-binding: t; -*-

;; Copyright (C) 2017 Ian Dunn

;; Author: Ian Dunn <dunni@gnu.org>
;; Maintainer: Ian Dunn <dunni@gnu.org>
;; Keywords: application
;; Package-Requires: ((emacs "25.1") (request "0.1") (circe "1.0"))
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

(require 'lui)
(require 'matrix-room)

(defvar lui-prompt-string "> ")

(define-derived-mode matrix-lui-mode lui-mode "Matrix Room"
  "Major mode for Matrix client buffers using LUI.

\\{matrix-client-lui-mode-map}"
  ;; Fix any issues with remote files
  (setq-local default-directory (expand-file-name (concat (or (getenv "HOME") "~") "/")))
  (lui-set-prompt lui-prompt-string)
  (setq lui-input-function 'matrix-send-to-current-room))

(defclass matrix-lui-room (matrix-room)
  ((old-marker :initarg :old-marker
               :type marker)))

(cl-defmethod matrix-room-make-buffer ((room matrix-lui-room))
  (let ((buf (get-buffer-create (matrix-room-buffer-name room))))
    (with-current-buffer buf
      (matrix-lui-mode)
      ;; TODO Slack and Circe don't need to do this, but we do?
      (font-lock-mode -1))
    buf))

(cl-defmethod matrix-lui-room-handle-basic-message ((room matrix-lui-room) sender timestamp-ms content)
  (let ((lui-time-stamp-time (seconds-to-time (/ timestamp-ms 1000.0))))
    (lui-insert-with-text-properties
     (concat (matrix-room-fontify-sender room sender) "\n"
             (map-elt content 'body)
             "\n")
     'not-tracked-p nil)))

(cl-defmethod matrix-room-handle-text-message :after ((room matrix-lui-room) sender timestamp-ms content)
  (matrix-lui-room-handle-basic-message room sender timestamp-ms content))

(cl-defmethod matrix-room-handle-notice-message :after ((room matrix-lui-room) sender timestamp-ms content)
  (matrix-lui-room-handle-basic-message room sender timestamp-ms content))

(cl-defmethod matrix-room-pre-handle-events ((room matrix-lui-room) manual)
  (when manual
    (oset room :old-marker lui-output-marker)
    (set-marker lui-output-marker (point-min))))

(cl-defmethod matrix-room-post-handle-events ((room matrix-lui-room) manual)
  (when manual
    (matrix-log-debug room "Setting output marker back to %s"
                      (oref room old-marker))
    (setq lui-output-marker (oref room old-marker))))

(provide 'matrix-lui-room)

;;; matrix-lui-room.el ends here
