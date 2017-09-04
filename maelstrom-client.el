;;; maelstrom-client.el --- Client -*- lexical-binding: t; -*-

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

(require 'maelstrom-api)
(require 'maelstrom-logger)
(require 'auth-source)
(require 'maelstrom-util)

(declare-function maelstrom-room-destroy "maelstrom-room.el")
(declare-function maelstrom-room-make-member "maelstrom-room.el")
(declare-function maelstrom-room-handle-events "maelstrom-room.el")
(declare-function maelstrom-room-handle-ephemeral-events "maelstrom-room.el")
(declare-function maelstrom-room-live-p "maelstrom-room.el")
(declare-function maelstrom-room-name "maelstrom-room.el")
(declare-function maelstrom-room-update-last-batch "maelstrom-room.el")

(defclass maelstrom-client (maelstrom-logged)
  ((api :initarg :api
        :type maelstrom-api)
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
   (room-settings :initarg :room-settings
                  :type list
                  :documentation
"Settings for new rooms.

This should be an association list of the form (ROOM-ID-OR-NAME . PLIST).

he plist is passed directly to the constructor for the room type.

The only required key in PLIST is :type, which is the type of room to create.
This should be the full class name.

ROOM-ID-OR-NAME may also be the symbol 'default, which handles
the settings of any room not in the list.  Rooms that are in the
list will have the default settings merged with their own, with
the room settings overriding the default settings.")
   (notifier :initarg :notifier
             :type maelstrom-notifier)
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

(cl-defmethod maelstrom-client-get-password ((client maelstrom-client))
  (when-let ((auth-source-creation-prompts
              '((username . "Matrix identity: ")
                (secret . "Matrix password for %u (homeserver: %h): ")))
             (found (nth 0 (auth-source-search :host (maelstrom-client-homeserver-host client)
                                               :user (oref client username)
                                               :require '(:user :secret)
                                               :create t)))
             (secret (plist-get found :secret)))
    (let ((save-func (plist-get found :save-function)))
      (when save-func (funcall save-func)))
    (if (functionp secret)
        (funcall secret)
      secret)))

(cl-defmethod maelstrom-client-login ((client maelstrom-client))
  (let* ((username (oref client username))
         (password (maelstrom-client-get-password client)))
    (maelstrom-api-login-password (oref client api) username password
                                  :callback (apply-partially 'maelstrom-client-handle-login client))))

;; Second argument is API, which we don't need
(cl-defmethod maelstrom-client-handle-login ((client maelstrom-client) _api data)
  (maelstrom-log-info client "Handling Client Login")
  (oset client :user-id (map-elt data 'user\_id))
  ;; Start the sync driver
  (maelstrom-client-sync-driver client))

(cl-defmethod maelstrom-client-logout ((client maelstrom-client))
  (maelstrom-api-logout (oref client api)
                        :callback (apply-partially 'maelstrom-client-handle-logout client)))

(cl-defmethod maelstrom-client-handle-logout ((client maelstrom-client) &rest _args)
  (maelstrom-log-info client "Handling Client Logout")
  (map-do
   (lambda (_ room)
     (maelstrom-room-destroy room))
   (oref client rooms))
  (cancel-timer (oref client sync-watchdog))
  (oset client :user-id "")
  (oset client :sync-token nil)
  (oset client :rooms nil))

(defun maelstrom--get-data-from-state (state-list state-type)
  (seq-find
   (lambda (event)
     (string-equal (map-elt event 'type) state-type))
   state-list))

(defun maelstrom--get-multiple-from-state (state-list state-type)
  (seq-filter
   (lambda (event)
     (string-equal (map-elt event 'type) state-type))
   state-list))

(cl-defmethod maelstrom-client-get-settings-for-room ((client maelstrom-client) room-id name)
  (maelstrom-log-debug client "Finding settings for room %s (name: %s)"
                       room-id name)
  (let ((default-settings (map-elt (oref client room-settings) 'default))
        (room-settings (or (map-elt (oref client room-settings) room-id nil 'equal)
                           (map-elt (oref client room-settings) name nil 'equal))))
    (maelstrom-log-debug client "Found settings %s" room-settings)
    (maelstrom-combine-plists default-settings room-settings)))

(cl-defmethod maelstrom-client-add-room ((client maelstrom-client) room-id data)
  ;; data is a "Joined Room" object (see Matrix doc for details)
  (maelstrom-log-info client "Making room for %s" room-id)
  (let* ((state (map-nested-elt data '(state events)))
         (name (map-nested-elt (maelstrom--get-data-from-state state "m.room.name") '(content name) (symbol-name room-id)))
         (aliases (map-nested-elt (maelstrom--get-data-from-state state "m.room.aliases") '(content aliases)))
         (members (maelstrom--get-multiple-from-state state "m.room.member"))
         (room-settings (maelstrom-client-get-settings-for-room client room-id name))
         (room-type (plist-get room-settings :type))
         ;; Can't have type in here
         (final-settings (maelstrom-plist-delete room-settings :type))
         (new-room (and (require room-type nil t)
                        (apply room-type
                          :client client
                          :id room-id
                          :name name
                          :members members
                          :aliases aliases
                          :notifier (oref client notifier)
                          :logger (oref client logger)
                          final-settings))))
    (maelstrom-log-debug client "Members: %s" members)
    ;; Add the members to the new room
    (seq-do (lambda (member) (maelstrom-room-make-member new-room member)) members)
    (map-put (oref client rooms) room-id new-room))
  (maelstrom-log-info client "Finished making room for %s" room-id))

(cl-defmethod maelstrom-client-sync-driver ((client maelstrom-client))
  "Drives sync requests.

Repeatedly sends /sync queries."
  (with-slots (api sync-token) client
    (maelstrom-log-debug client "Calling sync driver")
    (maelstrom-api-sync api (oref api sync-timeout)
                        (apply-partially #'maelstrom-client-sync-handler client)
                        :since sync-token)
    (maelstrom-client-restart-watchdog client)))

(cl-defmethod maelstrom-client-restart-watchdog ((client maelstrom-client))
  (with-slots (sync-watchdog) client
    ;; Activate the watchdog
    (cancel-timer sync-watchdog)
    (maelstrom-log-debug client "Repeat Interval: %s"
                         (timer--repeat-delay sync-watchdog))
    (timer-set-time sync-watchdog
                    (timer-relative-time (current-time)
                                         (timer--repeat-delay sync-watchdog))
                    (timer--repeat-delay sync-watchdog))
    (timer-activate sync-watchdog)))

(cl-defmethod maelstrom-client-sync-handler ((client maelstrom-client) data)
  "DATA contains the response from the server."
  (unless (string-empty-p (oref client user-id))
    (maelstrom-log-info client "Calling Sync Handler")

    ;; NIL data means there was an error.
    (when data
      ;; Reset the sync retries and watchdog
      (oset client :sync-retries 0)
      (maelstrom-log-debug client "Cancelling watchdog timer")
      (cancel-timer (oref client sync-watchdog))

      ;; Store next_batch
      (maelstrom-log-debug client "Setting sync token to %s" (map-elt data 'next\_batch))
      (oset client :sync-token (map-elt data 'next\_batch))
      (maelstrom-log-debug client "Got sync data %s" data)

      ;; TODO Handle presence

      ;; Parse DATA, calling room-*-handler for each type
      (map-let (join leave invite) (map-elt data 'rooms)
        (seq-do (lambda (data) (maelstrom-client-room-join-handler client data)) join)
        (seq-do (lambda (data) (maelstrom-client-room-leave-handler client data)) leave)
        (seq-do (lambda (data) (maelstrom-client-room-invite-handler client data)) invite))

      ;; Call sync-handler again
      (run-at-time (/ (oref client sync-interval) 1000.0) nil 'maelstrom-client-sync-driver client))))

(cl-defmethod maelstrom-client--sync-watchdog ((client maelstrom-client))
  "Called when CLIENT has waited too long for a sync response."
  (maelstrom-api-cancel-request (oref client api))
  (cl-incf (oref client sync-retries))
  ;; If we haven't exceeded the max retries yet, try again
  (if (< (oref client sync-retries)
         (oref client max-sync-retries))
      (maelstrom-client-sync-driver client)
    (message "Maelstrom: Max sync retries exceeded; logging out")
    ;; We don't have a connection, so don't bother sending the logout command
    (maelstrom-client-handle-logout client)))

(cl-defmethod maelstrom-client-room-join-handler ((client maelstrom-client) data)
  "Handle a join.

DATA is an alist with the car as the room name symbol."
  (let ((room-id (car data))
        (room-state (cdr data)))
    (maelstrom-log-info client "Handling Join for %s" room-id)
    (unless (map-contains-key (oref client rooms) room-id)
      (maelstrom-client-add-room client room-id room-state))

    ;; Check for "live" rooms, and pass them new events
    (when-let ((room (map-elt (oref client rooms) room-id)))
      (when (maelstrom-room-live-p room)
        (maelstrom-log-debug client "Passing room state to room %s; state: %s" room-id room-state)
        ;; Also set last-batch
        (maelstrom-room-update-last-batch room (map-nested-elt room-state '(timeline prev\_batch)))
        (maelstrom-room-handle-events room (map-nested-elt room-state '(timeline events)))
        (maelstrom-room-handle-ephemeral-events room (map-nested-elt room-state '(ephemeral events)))))))

(cl-defmethod maelstrom-client-room-leave-handler ((client maelstrom-client) data)
  (let ((room-id (car data)))
    (maelstrom-log-info client "Handling Leave for %s" room-id)
    ;; Ignore invitations to joined rooms
    (when-let ((room (map-elt (oref client rooms) room-id)))
      (maelstrom-log-info client "Leaving Room %s" (maelstrom-room-name room))
      ;; Delete the room, along with its buffer
      (maelstrom-room-destroy room)
      ;; Clear it from CLIENT
      (map-delete (oref client rooms) room-id))))

(cl-defmethod maelstrom-client-room-invite-handler ((client maelstrom-client) data)
  ;; Ask the user, then create a new room
  (let* ((room-id (car data))
         (room-state (cdr data))
         (name (map-nested-elt (maelstrom--get-data-from-state room-state "m.room.name")
                               '(content name)
                               (symbol-name room-id))))
    (maelstrom-log-info client "Handling Invite for %s" name)
    ;; Ignore invitations to joined rooms
    (when (and (not (map-contains-key (oref client rooms) room-id))
               (yes-or-no-p "Received invitation to room %s.  Would you like to join?" name))
      (maelstrom-client-add-room client room-id room-state))))

(cl-defmethod maelstrom-client-room-names ((client maelstrom-client))
  (mapcar
   (lambda (room) (oref room name))
   (map-values (oref client rooms))))

(cl-defmethod maelstrom-client-homeserver-host ((client maelstrom-client))
  (oref (oref client api) base-url))

(cl-defmethod maelstrom-client-get-room-by-name ((client maelstrom-client) name)
  "Get the room in CLIENT for string NAME."
  (cdr
   (seq-find
    (pcase-lambda (`(_ . ,room))
      (string-equal (oref room name) name))
    (oref client rooms))))

(cl-defmethod maelstrom-client-set-watchdog ((client maelstrom-client) watchdog timeout)
  ;; Set this to go off at the next interval of TIMEOUT
  (timer-set-time watchdog
                  (timer-next-integral-multiple-of-time (current-time) timeout)
                  timeout)
  (timer-set-function watchdog 'maelstrom-client--sync-watchdog (list client))
  (timer-activate watchdog t) ;; Make watchdog inactive to start
  (oset client sync-watchdog watchdog))

(provide 'maelstrom-client)

;;; maelstrom-client.el ends here
