;;; maelstrom-ui-room.el --- Native UI room -*- lexical-binding: t; -*-

;; Copyright (c) 2018 Ian Dunn

;; Author: Ian Dunn <dunni@gnu.org>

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

(require 'maelstrom-buffer-room)
(require 'format-spec)
(require 'subr-x) ;; string-join

(defclass maelstrom-ui-room (maelstrom-buffer-room)
  ((timestamp-format :initarg :timestamp-format
                     :initform "%Y-%m-%d %H:%M:%S"
                     :type string
                     :documentation "Format for timestamps.

The format specifiers correspond to `format-time-string'.")
   (display-format :initarg :display-format
                   :type string
                   :initform "%t %u> %s\n"
                   :documentation "Format for displaying messages.
The following specifiers are recognized:

- %t   timestamp, as specified in timestamp-format
- %u   name of the user who sent the message
- %s   contents of the message
- %%   A literal %")
   (old-marker :initarg :old-marker
               :type marker
               :initform (make-marker))
   (input-marker :initarg :output-marker
                 :type marker
                 :initform (make-marker))
   (output-marker :initarg :output-marker
                  :type marker
                  :initform (make-marker))
   (typing-marker :initarg :typing-marker
                  :type marker
                  :initform (make-marker))
   (input-ring-size :initarg :input-ring-size
                    :initform 20
                    :type integer
                    :documentation "Size of the input ring.")
   (input-ring :initarg :input-ring
               :type ring
               :initform (make-ring 20))))

;; TODO Allow extending the input ring

(defvar maelstrom-ui-mode-map
  (let ((map (make-sparse-keymap)))
    ;; TODO Allow traversing the input ring.
    ;; TODO Modify C-a to stop at the prompt.
    (define-key map (kbd "RET") 'maelstrom-ui-send-input)
    map)
  "Key map for Maelstrom's native UI mode.")

(define-derived-mode maelstrom-ui-mode fundamental-mode "Maelstrom Room"
  "Major mode for Maelstrom client buffers using the native UI.

\\{maelstrom-ui-mode-map}"
  ;; Fix any issues with remote files
  (setq-local default-directory (expand-file-name (concat (or (getenv "HOME") "~") "/"))))

(defun maelstrom-ui-send-input ()
  (interactive)
  (let* ((input (oref maelstrom-current-room input-marker))
         (text (delete-and-extract-region (marker-position input) (point-max))))
    ;; (ring-insert (oref room input-ring) text)
    ;; (setq buffer-undo-list nil) ;; Reset the undo list
    (maelstrom-room-send-message maelstrom-current-room text)))

(cl-defmethod maelstrom-room-make-buffer ((room maelstrom-ui-room))
  (let ((buf (get-buffer-create (maelstrom-room-buffer-name room))))
    (with-current-buffer buf
      (maelstrom-ui-mode)
      (oset room output-marker (point-max-marker))
      ;; Create an empty line for the typing notification marker
      (insert "\n")
      (oset room typing-marker (point-max-marker))
      (insert "\n")
      (insert (propertize "> " 'read-only t 'rear-nonsticky t 'front-sticky t))
      (oset room input-marker (point-max-marker))
      (maelstrom-log-debug room "Created buffer for %s" (maelstrom-room-name room)))
    buf))

(cl-defmethod maelstrom-ui-room-format-timestamp ((room maelstrom-ui-room) timestamp-ms)
  (let* ((time (seconds-to-time (/ timestamp-ms 1000.0))))
    (format-time-string (oref room timestamp-format) time)))

(cl-defmethod maelstrom-ui-room-format-message ((room maelstrom-ui-room)
                                                sender timestamp-ms message)
  ;; % is builtin
  (let* ((fmt-spec (format-spec-make
                    ?t (maelstrom-ui-room-format-timestamp room timestamp-ms)
                    ?u (maelstrom-room-fontify-sender room sender)
                    ?s message)))
    (format-spec (oref room display-format) fmt-spec)))

(cl-defmethod maelstrom-ui-room-handle-basic-message ((room maelstrom-ui-room) sender timestamp-ms content)
  ;; Only handle basic messages like this when we're in our room buffer.
  (maelstrom-log-debug room "Handling basic message for room %s" (maelstrom-room-name room))
  (maelstrom-log-debug room "Room Buffer: %s, Current Buffer: %s"
                       (maelstrom-room-buffer room) (current-buffer))
  (when (eq (current-buffer) (maelstrom-room-buffer room))
    (save-mark-and-excursion
      (goto-char (marker-position (oref room output-marker)))
      (let* ((full-text (maelstrom-ui-room-format-message
                         room sender timestamp-ms (map-elt content 'body))))
        (maelstrom-log-debug room "Inserting text %s in room %s at %s"
                             full-text (maelstrom-room-name room)
                             (marker-position (oref room output-marker)))
        (insert (propertize (concat full-text "\n") 'read-only t 'rear-nonsticky t 'front-sticky t))
        (set-marker (oref room output-marker) (point))))))

(cl-defmethod maelstrom-room-handle-text-message :after ((room maelstrom-ui-room) sender timestamp-ms content)
  (maelstrom-ui-room-handle-basic-message room sender timestamp-ms content))

(cl-defmethod maelstrom-room-handle-notice-message :after ((room maelstrom-ui-room) sender timestamp-ms content)
  (maelstrom-ui-room-handle-basic-message room sender timestamp-ms content))

(cl-defmethod maelstrom-room-pre-handle-events ((room maelstrom-ui-room) manual notify-only)
  (when (and manual (not notify-only))
    (oset room old-marker (oref room output-marker))
    (set-marker (oref room output-marker) (point-min))))

(cl-defmethod maelstrom-room-post-handle-events ((room maelstrom-ui-room) manual notify-only)
  (when (and manual (not notify-only))
    (maelstrom-log-debug room "Setting output marker back to %s"
                         (oref room old-marker))
    (oset room output-marker (oref room old-marker))))

(cl-defmethod maelstrom-room-handle-typing-event :after ((room maelstrom-ui-room) event)
  (save-mark-and-excursion
    (goto-char (marker-position (oref room typing-marker)))
    ;; Delete the current line
    (delete-region (point) (save-mark-and-excursion (end-of-line) (point)))
    (let* ((typing-users (mapcar
                          (lambda (user-id)
                            (maelstrom-user-display-name room user-id))
                          (map-nested-elt event '(content user_ids))))
           (verb (if (> (seq-length typing-users) 1) "are" "is")))
      (unless (seq-empty-p typing-users)
        (insert (string-join typing-users ",")
                " "
                verb
                " typing...")))))

(provide 'maelstrom-ui-room)

;;; maelstrom-ui-room.el ends here
