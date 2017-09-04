;;; maelstrom.el --- Emacs Matrix Client -*- lexical-binding: t; -*-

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

;; Maelstrom is a client and SDK for the matrix protocol, written in Emacs lisp.
;; It can serve as both a library on which other packages may build, and a
;; dedicated client to a matrix server.

;;; Code:

(require 'maelstrom-client)
(require 'maelstrom-buffer-room)
(require 'maelstrom-user)
(require 'maelstrom-sync)

(defvar maelstrom-registered-clients (make-hash-table :test #'equal))
(defvar maelstrom-default-client nil)

(defgroup maelstrom ()
  "Emacs interface for interacting with the matrix API"
  :prefix 'maelstrom
  :group 'applications)

(cl-defun maelstrom-register-client (&key name default base-url username
                                          room-settings
                                          (sync-interval 100)
                                          (sync-timeout-ms 30000)
                                          (max-sync-retries 3)
                                          notifier-type
                                          notifier-settings
                                          notifier-extra-settings
                                          transport-type
                                          transport-settings
                                          (logged-levels maelstrom-default-logged-levels)
                                          (log-format (oref-default 'maelstrom-logger log-format))
                                          (log-time-format (oref-default 'maelstrom-logger time-format)))
  (unless (and notifier-type
               (require notifier-type nil t))
    (error "Must specify a valid notifier type"))
  (unless (and transport-type
               (require transport-type nil t))
    (error "Must specify a valid transport type"))
  (let* ((new-logger (maelstrom-logger
                      :logged-levels logged-levels
                      :log-buffer-name (format "%s - %s"
                                               maelstrom-log-buffer-prefix
                                               name)
                      :log-format log-format
                      :time-format log-time-format))
         (new-transport (apply transport-type
                               :logger new-logger
                               transport-settings))
         (new-notifier (apply notifier-type
                              :logger new-logger
                              :extra-settings notifier-extra-settings notifier-settings))
         (new-api (maelstrom-api :base-url base-url
                                 :logger new-logger
                                 :sync-timeout sync-timeout-ms
                                 :tport new-transport))
         (new-sync (maelstrom-sync :api new-api
                                   :logger new-logger
                                   :sync-interval sync-interval
                                   :max-sync-retries max-sync-retries))
         (watchdog (timer-create))
         (new-client (maelstrom-client :name name
                                       :api new-api
                                       :logger new-logger
                                       :username username
                                       :room-settings room-settings
                                       :notifier new-notifier)))

    ;; Finish settings up the sync handler
    (oset new-sync :callback
          (apply-partially 'maelstrom-client-sync-callback new-client))
    (oset new-sync :watchdog-timeout-callback
          (apply-partially 'maelstrom-client-logout new-client))

    ;; The server won't respond for exactly the sync timeout, so give a little
    ;; extra so the watchdog doesn't kill it too soon
    (maelstrom-sync-set-watchdog new-sync watchdog (+ (/ sync-timeout-ms 1000.0)
                                                          10))

    (oset new-client :sync new-sync)

    (map-put maelstrom-registered-clients name new-client)
    (when default
      (setq maelstrom-default-client new-client))))

(defvar maelstrom-default-registered-clients)

(defun maelstrom-custom-register-client (var value)
  (set var value)
  (maelstrom-register-clients value))

(defun maelstrom-register-clients (&optional clients)
  "If CLIENTS is nil, then use `maelstrom-default-registered-clients'."
  (setq clients (or clients maelstrom-default-registered-clients))
  (pcase-dolist (`(,name ,default ,base-url ,username ,sync-interval
                         ,room-type ,room-settings
                         ,notifier-type ,notifier-settings ,notifier-extra-settings
                         ,transport-type ,transport-settings
                         ,logged-levels ,log-format ,log-time-format)
                 clients)
    (maelstrom-register-client :name name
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

(defcustom maelstrom-default-registered-clients nil
  "List of clients to register on startup.

See the documentation of `maelstrom-register-client' for details of each option."
  :group 'maelstrom
  :set 'maelstrom-custom-register-client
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
           (string :tag "Log Format" ,(oref-default 'maelstrom-logger log-format))
           (string :tag "Log Time Format" ,(oref-default 'maelstrom-logger time-format)))))

;;;###autoload
(defun maelstrom-login-registered-clients ()
  (interactive)
  (dolist (client (map-values maelstrom-registered-clients))
    (maelstrom-client-login client)))

(defun maelstrom-logout-registered-clients ()
  (interactive)
  (dolist (client (map-values maelstrom-registered-clients))
    (maelstrom-client-logout client)))

(defun maelstrom--completing-read-map (prompt map)
  (map-elt map (completing-read prompt map) nil 'equal))

(defun maelstrom--choose-client (use-default)
  (if (and use-default maelstrom-default-client)
      maelstrom-default-client
    (maelstrom--completing-read-map "Client: " maelstrom-registered-clients)))

(defun maelstrom-client--room-map (client)
  (map-apply
   (lambda (_ room)
     (cons (oref room name) room))
   (oref client rooms)))

(defun maelstrom-client--choose-room (client)
  (let ((room-map (maelstrom-client--room-map client)))
    (maelstrom--completing-read-map "Room: " room-map)))

(defun maelstrom-client--choose-active-room (client)
  (let ((room-map (maelstrom-client--room-map client)))
    (maelstrom--completing-read-map "Room: " (map-filter (lambda (_ room) (maelstrom-room-live-p room)) room-map))))

(defun maelstrom-activate-room (room &optional other-window)
  "If prefix arg is given, use other window.

If double prefix arg is given select the client.  Otherwise, use the default."
  (interactive
   (let ((clnt (maelstrom--choose-client (not (eq current-prefix-arg 16)))))
     (list (maelstrom-client--choose-room clnt) (eq current-prefix-arg 4))))
  (maelstrom-room-activate room)
  (maelstrom-room-switch-to-buffer room other-window))

(defun maelstrom-activate-room-by-name (room &optional other-window)
  (let ((rooms (maelstrom-client--room-map maelstrom-default-client)))
    (maelstrom-activate-room (map-elt rooms room nil 'equal) other-window)))

(defun maelstrom-deactivate-room (room)
  (interactive
   (let ((clnt (maelstrom--choose-client (not current-prefix-arg))))
     (list (maelstrom-client--choose-active-room clnt))))
  (maelstrom-room-deactivate room))

(provide 'maelstrom)

;;; maelstrom.el ends here
