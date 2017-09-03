;;; maelstrom-room.el --- Maelstrom rooms  -*- lexical-binding: t; -*-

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

(require 'maelstrom-api)
(require 'maelstrom-client)
(require 'maelstrom-logger)
(require 'maelstrom-notifier)

(declare-function maelstrom-user "maelstrom-user.el")
(declare-function maelstrom-user-display-name "maelstrom-user.el")

(defvar-local maelstrom-current-room nil)

(defgroup maelstrom-room ()
  "Customization settings for rooms."
  :prefix 'maelstrom-room
  :group 'maelstrom)

(defface maelstrom-user
  '((t :underline t))
  "Basic face for users."
  :group 'maelstrom-room)

(defface maelstrom-self
  '((t :inherit 'maelstrom-user :foreground "red"))
  "Face for self in maelstrom buffer."
  :group 'maelstrom-room)

(defface maelstrom-others
  '((t :inherit 'maelstrom-user :foreground "blue"))
  "Face for other users in a room buffer."
  :group 'maelstrom-room)

(defclass maelstrom-room (maelstrom-logged)
  ((client :initarg :client
           :type maelstrom-client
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
             :type maelstrom-notifier)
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

(cl-defmethod maelstrom-room-api ((room maelstrom-room))
  (oref (oref room client) api))

(cl-defmethod maelstrom-room-send-message ((room maelstrom-room) message &key (msg-type "m.text"))
  (maelstrom-api-send-message (maelstrom-room-api room) (oref room id) message :msg-type msg-type))

(cl-defmethod maelstrom-room-handle-events ((room maelstrom-room) data &key manual)
  ;; Temporarily suppress notifications if the user is already in the buffer for this room
  (cl-letf (((oref room suppress-notifications) (or (oref room suppress-notifications)
                                                    (eq (current-buffer) (maelstrom-room-buffer room)))))
    (with-current-buffer (maelstrom-room-buffer room)
      (maelstrom-room-pre-handle-events room manual)
      (seq-do
       (lambda (event)
         (map-let (type content) event
           (maelstrom-log-info room "Type: %s" type)
           (maelstrom-log-debug room "Content: %s" content)
           (pcase type
             ('"m.room.message" (maelstrom-room-handle-message-event room event :manual manual))
             ('"m.room.name" (maelstrom-room-handle-name-event room event))
             ('"m.room.topic" (maelstrom-room-handle-topic-event room event))
             ('"m.room.avatar" (maelstrom-room-handle-avatar-event room event)))))
       data)
      (maelstrom-room-post-handle-events room manual))))

(cl-defmethod maelstrom-room-handle-ephemeral-events ((room maelstrom-room) data)
  (with-current-buffer (maelstrom-room-buffer room)
    (seq-do
     (lambda (event)
       (map-let (type) event
         (maelstrom-log-info room "Ephemeral Event Type: %s" type)
         (pcase type
           ('"m.typing" (maelstrom-room-handle-typing-event room event)))))
     data)))

(cl-defmethod maelstrom-room-activate ((room maelstrom-room))
  (unless (oref room live)
    (with-current-buffer (maelstrom-room-make-buffer room)
      (oset room buffer (current-buffer))
      (setq maelstrom-current-room room)
      (add-hook 'kill-buffer-hook 'maelstrom-kill-current-room nil t)
      (add-hook 'post-self-insert-hook 'maelstrom-handle-typing-current-room nil t)
      (maelstrom-room-load-events room)
      (goto-char (point-max)))
    (oset room live t)))

(cl-defgeneric maelstrom-room-make-buffer ((room maelstrom-room))
  (ignore room))

(cl-defmethod maelstrom-room-pre-handle-events ((room maelstrom-room) _manual)
  (ignore room))

(cl-defmethod maelstrom-room-post-handle-events ((room maelstrom-room) _manual)
  (ignore room))

(cl-defmethod maelstrom-room-buffer-name ((room maelstrom-room))
  "Name of the buffer."
  (format "*Maelstrom* - %s - %s" (oref (oref room client) name) (oref room name)))

(cl-defmethod maelstrom-room-update-last-batch ((room maelstrom-room) last-batch)
  (oset room :last-batch last-batch))

(cl-defmethod maelstrom-room-load-events ((room maelstrom-room) &optional num-msgs-to-load)
  (maelstrom-log-info room "Last Token: %s" (oref room last-batch))
  (let ((callback (lambda (room data)
                    (maelstrom-room-update-last-batch room (map-elt data 'end))
                    ;; This is always manual
                    (maelstrom-room-handle-events room (seq-reverse (map-elt data 'chunk)) :manual t)))
        (num-msgs (or num-msgs-to-load (oref room num-msgs-to-load))))
    (maelstrom-api-get-room-messages (maelstrom-room-api room)
                                  (oref room id)
                                  (oref room last-batch)
                                  "b"
                                  :limit num-msgs
                                  :callback (apply-partially callback room))))

(defun maelstrom-room-load-message-for-current-room (num-msgs)
  (interactive "NNumber of Messages to Load: ")
  (maelstrom-room-load-events maelstrom-current-room num-msgs))

(cl-defmethod maelstrom-room-buffer ((room maelstrom-room))
  (get-buffer (maelstrom-room-buffer-name room)))

(cl-defmethod maelstrom-room-deactivate ((room maelstrom-room) &optional (kill-buf t))
  (when-let ((want-to-kill kill-buf)
             (buf (maelstrom-room-buffer room)))
    (kill-buffer buf))
  (oset room :live nil)
  (oset room :last-batch ""))

(cl-defmethod maelstrom-room-destroy ((room maelstrom-room))
  (maelstrom-room-deactivate room t)
  (oset room :members nil))

(cl-defmethod maelstrom-room-make-member ((room maelstrom-room) member-message)
  (pcase-let* (((map ('sender user-id) ('content content)) member-message)
               ;; Avatar URL may still exist, but it will be nil, so enforce
               ;; the empty string
               (avatar-url (or (map-elt content 'avatar\_url) ""))
               (name (or (map-elt content 'displayname user-id) user-id))
               (_ (maelstrom-log-debug room "Creating Member for room %s - Name: %s, Avatar: %s, ID: %s"
                                    (oref room name) name avatar-url user-id))
               (new-member (maelstrom-user :room room
                                        :id user-id
                                        :display-name name
                                        :logger (oref room logger)
                                        :avatar-url avatar-url)))
    (map-put (oref room members) (intern user-id) new-member)))

(cl-defmethod maelstrom-room-get-user-by-id ((room maelstrom-room) sender-id)
  (map-elt (oref room members) (intern sender-id)))

(cl-defmethod maelstrom-room-get-sender ((room maelstrom-room) sender)
  ;; Find SENDER in members
  ;; Get name of user
  (maelstrom-user-display-name (maelstrom-room-get-user-by-id room sender)))

(cl-defmethod maelstrom-room-live-p ((room maelstrom-room))
  (oref room live))

(defun maelstrom-send-to-current-room (msg-str)
  (maelstrom-room-send-message maelstrom-current-room msg-str))

(defun maelstrom-kill-current-room (&optional kill-buf)
  (when-let ((room maelstrom-current-room))
    (maelstrom-room-deactivate room kill-buf)))

(cl-defmethod maelstrom-room-name ((room maelstrom-room))
  (oref room name))

(cl-defmethod maelstrom-room-user-id ((room maelstrom-room))
  (oref (oref room client) user-id))

(cl-defmethod maelstrom-room-fontify-sender ((room maelstrom-room) sender-id)
  (let* ((user (maelstrom-room-get-user-by-id room sender-id))
         (name (maelstrom-user-display-name user)))
    (if (string-equal sender-id (maelstrom-room-user-id room))
        (propertize name 'face 'maelstrom-self)
      (propertize name 'face 'maelstrom-others))))

(cl-defmethod maelstrom-room--sender-is-me-p ((room maelstrom-room) sender-id)
  (string-equal sender-id (maelstrom-room-user-id room)))

(cl-defmethod maelstrom-room-switch-to-buffer ((room maelstrom-room) &optional other-window)
  (let ((buf (maelstrom-room-buffer room)))
    (if other-window
        (switch-to-buffer-other-window buf)
      (switch-to-buffer buf))))

;; Typing Notifications

(defvar maelstrom-room-continue-typing-timer nil)
(defvar maelstrom-room-stop-typing-timer nil)

(cl-defmethod maelstrom-room-send-typing-notification ((room maelstrom-room) typing &key timeout-ms)
  (maelstrom-api-send-typing (maelstrom-room-api room)
                          (oref room id)
                          (oref (oref room client) user-id)
                          typing
                          :timeout-ms timeout-ms))

;; TODO Three magic numbers here; all should be configurable

(cl-defmethod maelstrom-room-stop-typing ((room maelstrom-room))
  (maelstrom-log-debug room "Sending stop typing command")
  (cancel-timer maelstrom-room-continue-typing-timer)
  (setq maelstrom-room-continue-typing-timer nil
        maelstrom-room-stop-typing-timer nil)
  (maelstrom-room-send-typing-notification room nil))

(cl-defmethod maelstrom-room--restart-stop-timer ((room maelstrom-room))
  (when maelstrom-room-stop-typing-timer
    (cancel-timer maelstrom-room-stop-typing-timer))
  ;; This isn't an idle timer, because we want it to be sent when the user stops
  ;; typing, not when they haven't done anything in Emacs.
  (setq maelstrom-room-stop-typing-timer
        (run-at-time 5 nil 'maelstrom-room-stop-typing room)))

(cl-defmethod maelstrom-room-start-typing ((room maelstrom-room))
  (maelstrom-log-debug room "Sending typing command")
  (maelstrom-room-send-typing-notification room t :timeout-ms 30000)
  (maelstrom-room--restart-stop-timer room))

(cl-defmethod maelstrom-room-handle-typing ((room maelstrom-room))
  ;; Start the continue typing timer if it's not running
  (unless maelstrom-room-continue-typing-timer
    (setq maelstrom-room-continue-typing-timer
          (run-at-time nil 20 'maelstrom-room-start-typing room)))
  (maelstrom-room--restart-stop-timer room))

(defun maelstrom-handle-typing-current-room ()
  (maelstrom-room-handle-typing maelstrom-current-room))

;; Event Handling

(cl-defmethod maelstrom-room-handle-name-event ((room maelstrom-room) event)
  (maelstrom-log-info room "[%s] Got Name Event" (maelstrom-room-name room))
  (maelstrom-log-debug room "Name Event in Room %s - %s" (maelstrom-room-name room) event))

(cl-defmethod maelstrom-room-handle-topic-event ((room maelstrom-room) event)
  (maelstrom-log-info room "[%s] Got Topic Event" (maelstrom-room-name room))
  (maelstrom-log-debug room "Topic Event in Room %s - %s" (maelstrom-room-name room) event))

(cl-defmethod maelstrom-room-handle-avatar-event ((room maelstrom-room) event)
  (maelstrom-log-info room "[%s] Got Avatar Event" (maelstrom-room-name room))
  (maelstrom-log-debug room "Avatar Event in Room %s - %s" (maelstrom-room-name room) event))

(cl-defmethod maelstrom-room-handle-message-event ((room maelstrom-room) message &key manual)
  (map-let (sender ('origin\_server\_ts ts) content) message
    (maelstrom-log-info room "Handling Message Event - Type: %s" (map-elt content 'msgtype))
    ;; Don't display notifications if:
    ;; - We're manually loading events
    ;; - Notifications are suppressed for this room (which will happen if the
    ;;   room is the current buffer)
    ;; - The sender is our current user name
    (unless (or manual
                (oref room suppress-notifications)
                (maelstrom-room--sender-is-me-p room sender))
      (maelstrom-room-notify room sender (map-elt content 'body)))
    (pcase (map-elt content 'msgtype)
      ('"m.text" (maelstrom-room-handle-text-message room sender ts content))
      ('"m.emote" (maelstrom-room-handle-emote-message room sender ts content))
      ('"m.notice" (maelstrom-room-handle-notice-message room sender ts content))
      ('"m.image" (maelstrom-room-handle-image-message room sender ts content))
      ('"m.file" (maelstrom-room-handle-file-message room sender ts content))
      ('"m.location" (maelstrom-room-handle-location-message room sender ts content))
      ('"m.video" (maelstrom-room-handle-video-message room sender ts content))
      ('"m.audio" (maelstrom-room-handle-audio-message room sender ts content)))))

(cl-defmethod maelstrom-room-handle-text-message ((room maelstrom-room) sender timestamp-ms content)
  (maelstrom-log-info room "Got Text Message")
  (maelstrom-log-debug room "Text Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (maelstrom-room-name room) sender timestamp-ms content))

(cl-defmethod maelstrom-room-handle-emote-message ((room maelstrom-room) sender timestamp-ms content)
  (maelstrom-log-info room "Got Emote Message")
  (maelstrom-log-debug room "Emote Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (maelstrom-room-name room) sender timestamp-ms content))

(cl-defmethod maelstrom-room-handle-notice-message ((room maelstrom-room) sender timestamp-ms content)
  (maelstrom-log-info room "Got Notice Message")
  (maelstrom-log-debug room "Notice Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (maelstrom-room-name room) sender timestamp-ms content))

(cl-defmethod maelstrom-room-handle-image-message ((room maelstrom-room) sender timestamp-ms content)
  (maelstrom-log-info room "Got Image Message")
  (maelstrom-log-debug room "Image Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (maelstrom-room-name room) sender timestamp-ms content))

(cl-defmethod maelstrom-room-handle-file-message ((room maelstrom-room) sender timestamp-ms content)
  (maelstrom-log-info room "Got File Message")
  (maelstrom-log-debug room "File Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (maelstrom-room-name room) sender timestamp-ms content))

(cl-defmethod maelstrom-room-handle-location-message ((room maelstrom-room) sender timestamp-ms content)
  (maelstrom-log-info room "Got Location Message")
  (maelstrom-log-debug room "Location Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (maelstrom-room-name room) sender timestamp-ms content))

(cl-defmethod maelstrom-room-handle-video-message ((room maelstrom-room) sender timestamp-ms content)
  (maelstrom-log-info room "Got Video Message")
  (maelstrom-log-debug room "Video Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (maelstrom-room-name room) sender timestamp-ms content))

(cl-defmethod maelstrom-room-handle-audio-message ((room maelstrom-room) sender timestamp-ms content)
  (maelstrom-log-info room "Got Audio Message")
  (maelstrom-log-debug room "Audio Message in Room %s - Sender: %s, Timestamp: %s, Content: %s"
                    (maelstrom-room-name room) sender timestamp-ms content))

(cl-defmethod maelstrom-room-handle-typing-event ((room maelstrom-room) event)
  (maelstrom-log-info room "Handling Typing Event")
  (maelstrom-log-debug room "Typing Event in Room %s - Event: %s"
                    (maelstrom-room-name room) event))

(cl-defmethod maelstrom-room-notify ((room maelstrom-room) sender text)
  (let ((msg (format "%s - %s" (maelstrom-room-get-sender room sender) text)))
    (maelstrom-notifier-notify (oref room notifier) msg room)))

(provide 'maelstrom-room)

;;; maelstrom-room.el ends here
