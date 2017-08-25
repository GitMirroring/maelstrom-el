;;; matrix.el --- Emacs Matrix Client -*- lexical-binding: t; -*-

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

(require 'matrix-client)
(require 'matrix-room)
(require 'matrix-user)

(defvar matrix-registered-clients (make-hash-table :test #'equal))
(defvar matrix-default-client nil)

(defgroup matrix ()
  "Emacs interface for interacting with the matrix API"
  :prefix 'matrix
  :group 'applications)

(cl-defun matrix-register-client (&key name default base-url username
                                       room-type
                                       room-settings
                                       (sync-interval 100)
                                       (sync-timeout-ms 30000)
                                       (max-sync-retries 3)
                                       (room-event-handling nil)
                                       notifier-type
                                       notifier-settings
                                       notifier-extra-settings
                                       transport-type
                                       transport-settings
                                       (logged-levels matrix-default-logged-levels)
                                       (log-format (oref-default 'matrix-logger log-format))
                                       (log-time-format (oref-default 'matrix-logger time-format)))
  (unless (and notifier-type
               (require notifier-type nil t))
    (error "Must specify a valid notifier type"))
  (unless (and transport-type
               (require transport-type nil t))
    (error "Must specify a valid transport type"))
  (unless (and room-type
               (require room-type nil t))
    (error "Must specify a valid room type"))
  (let* ((new-logger (matrix-logger
                      :logged-levels logged-levels
                      :log-buffer-name (format "%s - %s"
                                               matrix-log-buffer-prefix
                                               name)
                      :log-format log-format
                      :time-format log-time-format))
         (new-transport (apply transport-type
                               :logger new-logger
                               transport-settings))
         (new-notifier (apply notifier-type
                              :logger new-logger
                              :extra-settings notifier-extra-settings notifier-settings))
         (new-api (matrix-api :base-url base-url
                              :logger new-logger
                              :sync-timeout sync-timeout-ms
                              :tport new-transport))
         (watchdog (timer-create))
         (new-client (matrix-client :name name
                                    :api new-api
                                    :logger new-logger
                                    :username username
                                    :room-factory room-type
                                    :room-settings room-settings
                                    :room-event-handling room-event-handling
                                    :notifier new-notifier
                                    :sync-interval sync-interval
                                    :max-sync-retries max-sync-retries)))
    ;; The server won't respond for exactly the sync timeout, so give a little
    ;; extra so the watchdog doesn't kill it too soon
    (matrix-client-set-watchdog new-client watchdog (+ (/ sync-timeout-ms 1000.0)
                                                       10))
    (map-put matrix-registered-clients name new-client)
    (when default
      (setq matrix-default-client new-client))))

(defvar matrix-default-registered-clients)

(defun matrix-custom-register-client (var value)
  (set var value)
  (matrix-register-clients value))

(defun matrix-register-clients (&optional clients)
  "If CLIENTS is nil, then use `matrix-default-registered-clients'."
  (setq clients (or clients matrix-default-registered-clients))
  (pcase-dolist (`(,name ,default ,base-url ,username ,sync-interval
                         ,room-type ,room-settings
                         ,notifier-type ,notifier-settings ,notifier-extra-settings
                         ,transport-type ,transport-settings
                         ,logged-levels ,log-format ,log-time-format)
                 clients)
    (matrix-register-client :name name
                            :default default
                            :base-url base-url
                            :username username
                            :sync-interval sync-interval
                            :room-type room-type
                            :room-settings room-settings
                            :notifier-type notifier-type
                            :notifier-settings notifier-settings
                            :notifier-extra-settings notifier-extra-settings
                            :transport-type transport-type
                            :transport-settings transport-settings
                            :logged-levels logged-levels
                            :log-format log-format
                            :log-time-format log-time-format)))

(defcustom matrix-default-registered-clients nil
  "List of clients to register on startup.

See the documentation of `matrix-register-client' for details of each option."
  :group 'matrix
  :set 'matrix-custom-register-client
  :type `(repeat
          (list
           (string :tag "Name")
           (boolean :tag "Default" nil)
           (string :tag "Homeserver URL")
           (string :tag "Username")
           (integer :tag "Sync Interval" 100)
           (symbol :tag "Room Type")
           (plist :tag "Room Settings")
           (symbol :tag "Notifier Type")
           (plist :tag "Notifier Settings")
           (plist :tag "Notifier Extra Settings")
           (symbol :tag "Transport Type")
           (plist :tag "Transport Settings")
           (repeat :tag "Logged Levels" symbol)
           (string :tag "Log Format" ,(oref-default 'matrix-logger log-format))
           (string :tag "Log Time Format" ,(oref-default 'matrix-logger time-format)))))

;;;###autoload
(defun matrix-login-registered-clients ()
  (interactive)
  (dolist (client (map-values matrix-registered-clients))
    (matrix-client-login client)))

(defun matrix-logout-registered-clients ()
  (interactive)
  (dolist (client (map-values matrix-registered-clients))
    (matrix-client-logout client)))

(defun matrix--completing-read-map (prompt map)
  (map-elt map (completing-read prompt map) nil 'equal))

(defun matrix--choose-client (use-default)
  (if (and use-default matrix-default-client)
      matrix-default-client
    (matrix--completing-read-map "Client: " matrix-registered-clients)))

(defun matrix-client--room-map (client)
  (map-apply
   (lambda (_ room)
     (cons (oref room name) room))
   (oref client rooms)))

(defun matrix-client--choose-room (client)
  (let ((room-map (matrix-client--room-map client)))
    (matrix--completing-read-map "Room: " room-map)))

(defun matrix-client--choose-active-room (client)
  (let ((room-map (matrix-client--room-map client)))
    (matrix--completing-read-map "Room: " (map-filter (lambda (_ room) (matrix-room-live-p room)) room-map))))

(defun matrix-activate-room (room &optional other-window)
  "If prefix arg is given, use other window.

If double prefix arg is given select the client.  Otherwise, use the default."
  (interactive
   (let ((clnt (matrix--choose-client (not (eq current-prefix-arg 16)))))
     (list (matrix-client--choose-room clnt) (eq current-prefix-arg 4))))
  (matrix-room-activate room)
  (matrix-room-switch-to-buffer room other-window))

(defun matrix-activate-room-by-name (room &optional other-window)
  (let ((rooms (matrix-client--room-map matrix-default-client)))
    (matrix-activate-room (map-elt rooms room nil 'equal) other-window)))

(defun matrix-deactivate-room (room)
  (interactive
   (let ((clnt (matrix--choose-client (not current-prefix-arg))))
     (list (matrix-client--choose-active-room clnt))))
  (matrix-room-deactivate room))

(provide 'matrix)

;;; matrix.el ends here
