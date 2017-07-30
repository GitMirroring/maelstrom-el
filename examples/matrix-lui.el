;;; matrix-lui.el --- Implementation using LUI -*- lexical-binding: t; -*-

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
(require 'matrix-log)

(defvar lui-prompt-string "> ")

(define-derived-mode matrix-lui-mode lui-mode "Matrix Room"
  "Major mode for Matrix client buffers using LUI.

\\{matrix-client-lui-mode-map}"
  ;; Fix any issues with remote files
  (setq-local default-directory (expand-file-name (concat (or (getenv "HOME") "~") "/")))
  (lui-set-prompt lui-prompt-string)
  (setq lui-input-function 'matrix-send-to-current-room))

(defclass matrix-lui-room (matrix-room)
  ())

(cl-defmethod matrix-room-make-buffer ((room matrix-lui-room))
  (let ((buf (get-buffer-create (matrix-room-buffer-name room))))
    (with-current-buffer buf
      (matrix-lui-mode))
    buf))

(cl-defmethod matrix-lui-room-handle-message ((room matrix-lui-room) message)
  ;; Have to use map-let, since pcase-let won't work with the timestamp
  (map-let (sender ('origin\_server\_ts ts) content) message
    (let ((lui-time-stamp-time (seconds-to-time (/ ts 1000.0))))
      (pcase (map-elt content 'msgtype)
        ('"m.text"
         (matrix--log-info "Got Text message")
         (lui-insert-with-text-properties
          (concat (matrix-room-fontify-sender room sender) "\n"
                  (map-elt content 'body)
                  "\n")
          'not-tracked-p nil))
        ('"m.emote")
        ('"m.notice")
        ('"m.image")
        ('"m.file")
        ('"m.location")
        ('"m.video")
        ('"m.audio")))))

(cl-defmethod matrix-room-handle-events ((room matrix-lui-room) data)
  (with-current-buffer (oref room :buffer)
    (seq-do
     (lambda (event)
       (map-let (type content sender) event
         (matrix--log-info "Type: %s" type)
         (pcase type
           ('"m.room.message"
            (matrix-lui-room-handle-message room event))
           ('"m.room.name")
           ('"m.room.topic")
           ('"m.room.avatar"))))
     data)))

(cl-defmethod matrix-room-handle-ephemeral-events ((room matrix-lui-room) data)
  (with-current-buffer (oref room :buffer)
    (seq-do
     (lambda (event)
       (map-let (type content sender) event
         (matrix--log-info "Ephemeral Event Type: %s" type)
         (pcase type
           ('"m.typing"
            ;; TODO Handle typing notifications
            )))))))

(provide 'matrix-lui)

;;; matrix-lui.el ends here
