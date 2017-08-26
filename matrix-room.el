;;; matrix-room.el --- Matrix rooms  -*- lexical-binding: t; -*-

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

(require 'matrix-api)
(require 'matrix-client)
(require 'matrix-logger)
(require 'matrix-notifier)

(declare-function matrix-user "matrix-user.el")
(declare-function matrix-user-display-name "matrix-user.el")

(defvar-local matrix-current-room nil)

(defgroup matrix-room ()
  "Customization settings for rooms."
  :prefix 'matrix-room
  :group 'matrix)

(defface matrix-user
  '((t :underline t))
  "Basic face for users."
  :group 'matrix-room)

(defface matrix-self
  '((t :inherit 'matrix-user :foreground "red"))
  "Face for self in matrix buffer."
  :group 'matrix-room)

(defface matrix-others
  '((t :inherit 'matrix-user :foreground "blue"))
  "Face for other users in a room buffer."
  :group 'matrix-room)

(defclass matrix-room (matrix-logged)
  ((client :initarg :client
           :type matrix-client
           :documentation "Client")
   (id :initarg :id
       :type symbol
       :documentation "ID for this room")
   (name :initarg :name
         :type string
         :initform ""
         :documentation "Name of the room.")
   (aliases :initarg :aliases
            :type sequence
            :documentation "List of aliases for the room.")
   (members :initarg :members
            :type list
            :initform nil
            :documentation "List of members (users) of this room.")
   (last-batch :initarg :last-batch
               :initform "")
   (buffer :initarg :buffer
           :initform nil)
   (notifier :initarg :notifier
             :type matrix-notifier)
   ;; Default chosen at random
   (num-msgs-to-load :initarg :num-msgs-to-load
                     :type integer
                     :initform 10)
   (live :initarg :live
         :initform nil
         :type boolean
         :documentation "Whether the room should receive events as they are received.")
   (suppress-notifications :initarg :suppress-notifications
                           :initform nil
                           :type boolean
                           :documentation "Internal slot to suppress notifications.")))

(cl-defmethod matrix-room-api ((room matrix-room))
  (oref (oref room client) api))

(cl-defmethod matrix-room-send-message ((room matrix-room) message &key (msg-type "m.text"))
  (matrix-api-send-message (matrix-room-api room) (oref room id) message :msg-type msg-type))

(cl-defmethod matrix-room-handle-events ((room matrix-room) data &key manual)
  ;; Temporarily suppress notifications if the user is already in the buffer for this room
  (cl-letf (((oref room suppress-notifications) (or (oref room suppress-notifications)
                                                    (eq (current-buffer) (matrix-room-buffer room)))))
    (with-current-buffer (matrix-room-buffer room)
      (matrix-room-pre-handle-events room manual)
      (seq-do
       (lambda (event)
         (map-let (type content) event
           (matrix-log-info room "Type: %s" type)
           (matrix-log-debug room "Content: %s" content)
           (pcase type
             ('"m.room.message" (matrix-room-handle-message-event room event :manual manual))
             ('"m.room.name" (matrix-room-handle-name-event room event))
             ('"m.room.topic" (matrix-room-handle-topic-event room event))
             ('"m.room.avatar" (matrix-room-handle-avatar-event room event)))))
       data)
      (matrix-room-post-handle-events room manual))))

(cl-defmethod matrix-room-handle-ephemeral-events ((room matrix-room) data)
  (with-current-buffer (matrix-room-buffer room)
    (seq-do
     (lambda (event)
       (map-let (type) event
         (matrix-log-info room "Ephemeral Event Type: %s" type)
         (pcase type
           ('"m.typing" (matrix-room-handle-typing-event room event)))))
     data)))

(cl-defmethod matrix-room-activate ((room matrix-room))
  (unless (oref room live)
    (with-current-buffer (matrix-room-make-buffer room)
      (oset room buffer (current-buffer))
      (setq matrix-current-room room)
      (add-hook 'kill-buffer-hook 'matrix-kill-current-room nil t)
      (add-hook 'post-self-insert-hook 'matrix-handle-typing-current-room nil t)
      (matrix-room-load-events room)
      (goto-char (point-max)))
    (oset room live t)))

(cl-defgeneric matrix-room-make-buffer ((room matrix-room))
  (ignore room))

(cl-defmethod matrix-room-pre-handle-events ((room matrix-room) _manual)
  (ignore room))

(cl-defmethod matrix-room-post-handle-events ((room matrix-room) _manual)
  (ignore room))

(cl-defmethod matrix-room-buffer-name ((room matrix-room))
  "Name of the buffer."
  (format "*Matrix* - %s - %s" (oref (oref room client) name) (oref room name)))

(cl-defmethod matrix-room-update-last-batch ((room matrix-room) last-batch)
  (oset room :last-batch last-batch))

(cl-defmethod matrix-room-load-events ((room matrix-room) &optional num-msgs-to-load)
  (matrix-log-info room "Last Token: %s" (oref room last-batch))
  (let ((callback (lambda (room data)
                    (matrix-room-update-last-batch room (map-elt data 'end))
                    ;; This is always manual
                    (matrix-room-handle-events room (seq-reverse (map-elt data 'chunk)) :manual t)))
        (num-msgs (or num-msgs-to-load (oref room num-msgs-to-load))))
    (matrix-api-get-room-messages (matrix-room-api room)
                                  (oref room id)
                                  (oref room last-batch)
                                  "b"
                                  :limit num-msgs
                                  :callback (apply-partially callback room))))

(defun matrix-room-load-message-for-current-room (num-msgs)
  (interactive "NNumber of Messages to Load: ")
  (matrix-room-load-events matrix-current-room num-msgs))

(cl-defmethod matrix-room-buffer ((room matrix-room))
  (get-buffer (matrix-room-buffer-name room)))

(cl-defmethod matrix-room-deactivate ((room matrix-room) &optional (kill-buf t))
  (when-let ((want-to-kill kill-buf)
             (buf (matrix-room-buffer room)))
    (kill-buffer buf))
  (oset room :live nil)
  (oset room :last-batch ""))

(cl-defmethod matrix-room-destroy ((room matrix-room))
  (matrix-room-deactivate room t)
  (oset room :members nil))

(cl-defmethod matrix-room-make-member ((room matrix-room) member-message)
  (pcase-let* (((map ('sender user-id) ('content content)) member-message)
               ;; Avatar URL may still exist, but it will be nil, so enforce
               ;; the empty string
               (avatar-url (or (map-elt content 'avatar\_url) ""))
               (name (or (map-elt content 'displayname user-id) user-id))
               (_ (matrix-log-debug room "Creating Member for room %s - Name: %s, Avatar: %s, ID: %s"
                                    (oref room name) name avatar-url user-id))
               (new-member (matrix-user :room room
                                        :id user-id
                                        :display-name name
                                        :logger (oref room logger)
                                        :avatar-url avatar-url)))
    (map-put (oref room members) (intern user-id) new-member)))

(cl-defmethod matrix-room-get-user-by-id ((room matrix-room) sender-id)
  (map-elt (oref room members) (intern sender-id)))

(cl-defmethod matrix-room-get-sender ((room matrix-room) sender)
  ;; Find SENDER in members
  ;; Get name of user
  (matrix-user-display-name (matrix-room-get-user-by-id room sender)))

(cl-defmethod matrix-room-live-p ((room matrix-room))
  (oref room live))

(defun matrix-send-to-current-room (msg-str)
  (matrix-room-send-message matrix-current-room msg-str))

(defun matrix-kill-current-room (&optional kill-buf)
  (when-let ((room matrix-current-room))
    (matrix-room-deactivate room kill-buf)))

(cl-defmethod matrix-room-name ((room matrix-room))
  (oref room name))

(cl-defmethod matrix-room-user-id ((room matrix-room))
  (oref (oref room client) user-id))

(cl-defmethod matrix-room-fontify-sender ((room matrix-room) sender-id)
  (let* ((user (matrix-room-get-user-by-id room sender-id))
         (name (matrix-user-display-name user)))
    (if (string-equal sender-id (matrix-room-user-id room))
        (propertize name 'face 'matrix-self)
      (propertize name 'face 'matrix-others))))

(cl-defmethod matrix-room--sender-is-me-p ((room matrix-room) sender-id)
  (string-equal sender-id (matrix-room-user-id room)))

(cl-defmethod matrix-room-switch-to-buffer ((room matrix-room) &optional other-window)
  (let ((buf (matrix-room-buffer room)))
    (if other-window
        (switch-to-buffer-other-window buf)
      (switch-to-buffer buf))))

;; Typing Notifications

(defvar matrix-room-continue-typing-timer nil)
(defvar matrix-room-stop-typing-timer nil)

(cl-defmethod matrix-room-send-typing-notification ((room matrix-room) typing &key timeout-ms)
  (matrix-api-send-typing (matrix-room-api room)
                          (oref room id)
                          (oref (oref room client) user-id)
                          typing
                          :timeout-ms timeout-ms))

;; TODO Three magic numbers here; all should be configurable

(cl-defmethod matrix-room-stop-typing ((room matrix-room))
  (matrix-log-debug room "Sending stop typing command")
  (cancel-timer matrix-room-continue-typing-timer)
  (setq matrix-room-continue-typing-timer nil
        matrix-room-stop-typing-timer nil)
  (matrix-room-send-typing-notification room nil))

(cl-defmethod matrix-room--restart-stop-timer ((room matrix-room))
  (when matrix-room-stop-typing-timer
    (cancel-timer matrix-room-stop-typing-timer))
  ;; This isn't an idle timer, because we want it to be sent when the user stops
  ;; typing, not when they haven't done anything in Emacs.
  (setq matrix-room-stop-typing-timer
        (run-at-time 5 nil 'matrix-room-stop-typing room)))

(cl-defmethod matrix-room-start-typing ((room matrix-room))
  (matrix-log-debug room "Sending typing command")
  (matrix-room-send-typing-notification room t :timeout-ms 30000)
  (matrix-room--restart-stop-timer room))

(cl-defmethod matrix-room-handle-typing ((room matrix-room))
  ;; Start the continue typing timer if it's not running
  (unless matrix-room-continue-typing-timer
    (setq matrix-room-continue-typing-timer
          (run-at-time nil 20 'matrix-room-start-typing room)))
  (matrix-room--restart-stop-timer room))

(defun matrix-handle-typing-current-room ()
  (matrix-room-handle-typing matrix-current-room))

;; Event Handling

(cl-defmethod matrix-room-handle-name-event ((room matrix-room) event)
  (matrix-log-info room "[%s] Got Name Event" (matrix-room-name room))
  (matrix-log-debug room "Name Event in Room %s - %s" (matrix-room-name room) event))

(cl-defmethod matrix-room-handle-topic-event ((room matrix-room) event)
  (matrix-log-info room "[%s] Got Topic Event" (matrix-room-name room))
  (matrix-log-debug room "Topic Event in Room %s - %s" (matrix-room-name room) event))

(cl-defmethod matrix-room-handle-avatar-event ((room matrix-room) event)
  (matrix-log-info room "[%s] Got Avatar Event" (matrix-room-name room))
  (matrix-log-debug room "Avatar Event in Room %s - %s" (matrix-room-name room) event))

(cl-defmethod matrix-room-handle-message-event ((room matrix-room) message &key manual)
  (map-let (sender ('origin\_server\_ts ts) content) message
    (matrix-log-info room "Handling Message Event - Type: %s" (map-elt content 'msgtype))
    ;; Don't display notifications if:
    ;; - We're manually loading events
    ;; - Notifications are suppressed for this room (which will happen if the
    ;;   room is the current buffer)
    ;; - The sender is our current user name
    (unless (or manual
                (oref room suppress-notifications)
                (matrix-room--sender-is-me-p room sender))
      (matrix-room-notify room sender (map-elt content 'body)))
    (pcase (map-elt content 'msgtype)
      ('"m.text" (matrix-room-handle-text-message room sender ts content))
      ('"m.emote" (matrix-room-handle-emote-message room sender ts content))
      ('"m.notice" (matrix-room-handle-notice-message room sender ts content))
      ('"m.image" (matrix-room-handle-image-message room sender ts content))
      ('"m.file" (matrix-room-handle-file-message room sender ts content))
      ('"m.location" (matrix-room-handle-location-message room sender ts content))
      ('"m.video" (matrix-room-handle-video-message room sender ts content))
      ('"m.audio" (matrix-room-handle-audio-message room sender ts content)))))

(cl-defmethod matrix-room-handle-text-message ((room matrix-room) sender timestamp-ms content)
  (matrix-log-info room "Got Text Message")
  (matrix-log-debug room "Text Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (matrix-room-name room) sender timestamp-ms content))

(cl-defmethod matrix-room-handle-emote-message ((room matrix-room) sender timestamp-ms content)
  (matrix-log-info room "Got Emote Message")
  (matrix-log-debug room "Emote Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (matrix-room-name room) sender timestamp-ms content))

(cl-defmethod matrix-room-handle-notice-message ((room matrix-room) sender timestamp-ms content)
  (matrix-log-info room "Got Notice Message")
  (matrix-log-debug room "Notice Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (matrix-room-name room) sender timestamp-ms content))

(cl-defmethod matrix-room-handle-image-message ((room matrix-room) sender timestamp-ms content)
  (matrix-log-info room "Got Image Message")
  (matrix-log-debug room "Image Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (matrix-room-name room) sender timestamp-ms content))

(cl-defmethod matrix-room-handle-file-message ((room matrix-room) sender timestamp-ms content)
  (matrix-log-info room "Got File Message")
  (matrix-log-debug room "File Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (matrix-room-name room) sender timestamp-ms content))

(cl-defmethod matrix-room-handle-location-message ((room matrix-room) sender timestamp-ms content)
  (matrix-log-info room "Got Location Message")
  (matrix-log-debug room "Location Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (matrix-room-name room) sender timestamp-ms content))

(cl-defmethod matrix-room-handle-video-message ((room matrix-room) sender timestamp-ms content)
  (matrix-log-info room "Got Video Message")
  (matrix-log-debug room "Video Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (matrix-room-name room) sender timestamp-ms content))

(cl-defmethod matrix-room-handle-audio-message ((room matrix-room) sender timestamp-ms content)
  (matrix-log-info room "Got Audio Message")
  (matrix-log-debug room "Audio Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (matrix-room-name room) sender timestamp-ms content))

(cl-defmethod matrix-room-handle-typing-event ((room matrix-room) event)
  (matrix-log-info room "Handling Typing Event")
  (matrix-log-debug room "Typing Event in Room %s - Event: %s"
                    (matrix-room-name room) event))

(cl-defmethod matrix-room-notify ((room matrix-room) sender text)
  (let ((msg (format "%s - %s" (matrix-room-get-sender room sender) text)))
    (matrix-notifier-notify (oref room notifier) msg room)))

(provide 'matrix-room)

;;; matrix-room.el ends here
