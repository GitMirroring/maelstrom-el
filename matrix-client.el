;;; matrix-client.el --- Client -*- lexical-binding: t; -*-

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

(require 'matrix-api)
(require 'matrix-logger)
(require 'auth-source)

(declare-function matrix-room-destroy "matrix-room.el")
(declare-function matrix-room-make-member "matrix-room.el")
(declare-function matrix-room-handle-events "matrix-room.el")
(declare-function matrix-room-handle-ephemeral-events "matrix-room.el")
(declare-function matrix-room-live-p "matrix-room.el")
(declare-function matrix-room-name "matrix-room.el")
(declare-function matrix-room-update-last-batch "matrix-room.el")

(defclass matrix-client (matrix-logged)
  ((api :initarg :api
        :type matrix-api)
   (name :initarg :name
         :type string)
   (rooms :initarg :rooms
          :type list
          :initform nil)
   (username :initarg :username
             :type string)
   (sync-token :initarg :sync-token
               :initform nil)
   (user-id :initarg :user-id
            :type string)
   (room-event-handling :initarg :room-event-handling
                        :initform nil)
   (room-factory :initarg :room-factory
                 :initform #'matrix-room
                 :type function)
   (room-settings :initarg :room-settings
                  :type list
                  :documentation "Additional settings to pass to newly created rooms.")
   (notifier :initarg :notifier)
   (sync-interval :initarg :sync-interval
                  :type integer
                  :initform 100
                  :documentation "Sync interval, in ms.")
   (sync-watchdog :initarg :sync-watchdog
                  :type timer)
   (max-sync-retries :initarg :max-sync-retries
                 :type integer
                 :initform 3
                 :documentation "Maximum amount of retries before declaring connection lost.")
   (sync-retries :initarg :sync-retries
                 :type integer
                 :initform 0
                 :documentation "Current amount of sync retries.")))

(cl-defmethod matrix-client-get-password ((client matrix-client))
  (when-let ((auth-source-creation-prompts
              '((username . "Matrix identity: ")
                (secret . "Matrix password for %u (homeserver: %h): ")))
             (found (nth 0 (auth-source-search :host (matrix-client-homeserver-host client)
                                               :user (oref client username)
                                               :require '(:user :secret)
                                               :create t)))
             (secret (plist-get found :secret)))
    (let ((save-func (plist-get found :save-function)))
      (when save-func (funcall save-func)))
    (if (functionp secret)
        (funcall secret)
      secret)))

(cl-defmethod matrix-client-login ((client matrix-client))
  (let* ((username (oref client username))
         (password (matrix-client-get-password client)))
    (matrix-api-login-password (oref client api) username password
                               :callback (apply-partially 'matrix-client-handle-login client))))

;; Second argument is API, which we don't need
(cl-defmethod matrix-client-handle-login ((client matrix-client) _api data)
  (matrix-log-info client "Handling Client Login")
  (oset client :user-id (map-elt data 'user\_id))
  ;; Start the sync driver
  (matrix-client-sync-driver client))

(cl-defmethod matrix-client-logout ((client matrix-client))
  (matrix-api-logout (oref client api)
                     :callback (apply-partially 'matrix-client-handle-logout client)))

(cl-defmethod matrix-client-handle-logout ((client matrix-client) &rest _args)
  (matrix-log-info client "Handling Client Logout")
  (map-do
   (lambda (_ room)
     (matrix-room-destroy room))
   (oref client rooms))
  (cancel-timer (oref client sync-watchdog))
  (oset client :user-id "")
  (oset client :sync-token nil)
  (oset client :rooms nil))

(defun matrix--get-data-from-state (state-list state-type)
  (seq-find
   (lambda (event)
     (string-equal (map-elt event 'type) state-type))
   state-list))

(defun matrix--get-multiple-from-state (state-list state-type)
  (seq-filter
   (lambda (event)
     (string-equal (map-elt event 'type) state-type))
   state-list))

(cl-defmethod matrix-client-add-room ((client matrix-client) room-id data)
  ;; data is a "Joined Room" object (see Matrix doc for details)
  (matrix-log-info client "Making room for %s" room-id)
  (let* ((state (map-nested-elt data '(state events)))
         (name (map-nested-elt (matrix--get-data-from-state state "m.room.name") '(content name) (symbol-name room-id)))
         (aliases (map-nested-elt (matrix--get-data-from-state state "m.room.aliases") '(content aliases)))
         (members (matrix--get-multiple-from-state state "m.room.member"))
         (new-room (apply (oref client room-factory)
                          :client client
                          :id room-id
                          :name name
                          :members members
                          :aliases aliases
                          :notifier (oref client notifier)
                          :logger (oref client logger)
                          (oref client room-settings))))
    (matrix-log-debug client "Members: %s" members)
    ;; Add the members to the new room
    (seq-do (lambda (member) (matrix-room-make-member new-room member)) members)
    (map-put (oref client rooms) room-id new-room))
  (matrix-log-info client "Finished making room for %s" room-id))

(cl-defmethod matrix-client-sync-driver ((client matrix-client))
  "Drives sync requests.

Repeatedly sends /sync queries."
  (with-slots (api sync-token) client
    (matrix-log-debug client "Calling sync driver")
    (matrix-api-sync api (oref api sync-timeout)
                     (apply-partially #'matrix-client-sync-handler client)
                     :since sync-token)
    (matrix-client-restart-watchdog client)))

(cl-defmethod matrix-client-restart-watchdog ((client matrix-client))
  (with-slots (sync-watchdog) client
    ;; Activate the watchdog
    (cancel-timer sync-watchdog)
    (matrix-log-debug client "Repeat Interval: %s"
                      (timer--repeat-delay sync-watchdog))
    (timer-set-time sync-watchdog
                    (timer-relative-time (current-time)
                                         (timer--repeat-delay sync-watchdog))
                    (timer--repeat-delay sync-watchdog))
    (timer-activate sync-watchdog)))

(cl-defmethod matrix-client-sync-handler ((client matrix-client) data)
  "DATA contains the response from the server."
  (unless (string-empty-p (oref client user-id))
    (matrix-log-info client "Calling Sync Handler")

    ;; NIL data means there was an error.
    (when data
      ;; Reset the sync retries and watchdog
      (oset client :sync-retries 0)
      (matrix-log-debug client "Cancelling watchdog timer")
      (cancel-timer (oref client sync-watchdog))

      ;; Store next_batch
      (matrix-log-debug client "Setting sync token to %s" (map-elt data 'next\_batch))
      (oset client :sync-token (map-elt data 'next\_batch))
      (matrix-log-debug client "Got sync data %s" data)

      ;; TODO Handle presence

      ;; Parse DATA, calling room-*-handler for each type
      (map-let (join leave invite) (map-elt data 'rooms)
        (seq-do (lambda (data) (matrix-client-room-join-handler client data)) join)
        (seq-do (lambda (data) (matrix-client-room-leave-handler client data)) leave)
        (seq-do (lambda (data) (matrix-client-room-invite-handler client data)) invite))

      ;; Call sync-handler again
      (run-at-time (/ (oref client sync-interval) 1000.0) nil 'matrix-client-sync-driver client))))

(cl-defmethod matrix-client--sync-watchdog ((client matrix-client))
  "Called when CLIENT has waited too long for a sync response."
  (matrix-api-cancel-request (oref client api))
  (cl-incf (oref client sync-retries))
  (if (< (oref client sync-retries)
         (oref client max-sync-retries))
      ;; If we haven't exceeded the max retries yet, try again
      (matrix-client-sync-driver client)
    (message "Matrix: Max sync retries exceeded; logging out")
    ;; We don't have a connection, so don't bother sending the logout command
    (matrix-client-handle-logout client)))

(cl-defmethod matrix-client-room-join-handler ((client matrix-client) data)
  "Handle a join.

DATA is an alist with the car as the room name symbol."
  (let ((room-id (car data))
        (room-state (cdr data)))
    (matrix-log-info client "Handling Join for %s" room-id)
    (unless (map-contains-key (oref client rooms) room-id)
      (matrix-client-add-room client room-id room-state))

    ;; Check for "live" rooms, and pass them new events
    (when-let ((room (map-elt (oref client rooms) room-id)))
      (when (matrix-room-live-p room)
        (matrix-log-debug client "Passing room state to room %s; state: %s" room-id room-state)
        ;; Also set last-batch
        (matrix-room-update-last-batch room (map-nested-elt room-state '(timeline prev\_batch)))
        (matrix-room-handle-events room (map-nested-elt room-state '(timeline events)))
        (matrix-room-handle-ephemeral-events room (map-nested-elt room-state '(ephemeral events)))))))

(cl-defmethod matrix-client-room-leave-handler ((client matrix-client) data)
  (let ((room-id (car data)))
    (matrix-log-info client "Handling Leave for %s" room-id)
    ;; Ignore invitations to joined rooms
    (when-let ((room (map-elt (oref client rooms) room-id)))
      (matrix-log-info client "Leaving Room %s" (matrix-room-name room))
      ;; Delete the room, along with its buffer
      (matrix-room-destroy room)
      ;; Clear it from CLIENT
      (map-delete (oref client rooms) room-id))))

(cl-defmethod matrix-client-room-invite-handler ((client matrix-client) data)
  ;; Ask the user, then create a new room
  (let* ((room-id (car data))
         (room-state (cdr data))
         (name (map-nested-elt (matrix--get-data-from-state room-state "m.room.name")
                               '(content name)
                               (symbol-name room-id))))
    (matrix-log-info client "Handling Invite for %s" name)
    ;; Ignore invitations to joined rooms
    (when (and (not (map-contains-key (oref client rooms) room-id))
               (yes-or-no-p "Received invitation to room %s.  Would you like to join?" name))
      (matrix-client-add-room client room-id room-state))))

(cl-defmethod matrix-client-room-names ((client matrix-client))
  (mapcar
   (lambda (room) (oref room name))
   (map-values (oref client rooms))))

(cl-defmethod matrix-client-homeserver-host ((client matrix-client))
  (oref (oref client api) base-url))

(cl-defmethod matrix-client-get-room-by-name ((client matrix-client) name)
  "Get the room in CLIENT for string NAME."
  (cdr
   (seq-find
    (pcase-lambda (`(_ . ,room))
      (string-equal (oref room name) name))
    (oref client rooms))))

(cl-defmethod matrix-client-set-watchdog ((client matrix-client) watchdog timeout)
  ;; Set this to go off at the next interval of TIMEOUT
  (timer-set-time watchdog
                  (timer-next-integral-multiple-of-time (current-time) timeout)
                  timeout)
  (timer-set-function watchdog 'matrix-client--sync-watchdog (list client))
  (timer-activate watchdog t) ;; Make watchdog inactive to start
  (oset client sync-watchdog watchdog))

(provide 'matrix-client)
;;; matrix-client.el ends here
