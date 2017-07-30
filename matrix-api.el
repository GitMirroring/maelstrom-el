;;; matrix-api.el --- Access matrix API -*- lexical-binding: t; -*-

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

(require 'eieio-base)
(require 'request)
(require 'map)
(require 'subr-x)
(require 'json)
(require 'matrix-log)

(defclass matrix-api ()
  ((base-url :initarg :base-url
             :initform  "https://matrix.org"
             :type string
             :documentation "URI to your Matrix homeserver, defaults to the official homeserver.")
   (access-token :initarg :access-token
                 :type string
                 :initform ""
                 :documentation "Matrix access token (access_token)")
   (txn-id :initarg :txn-id
           :initform 1
           :type integer
           :documentation "Running transaction ID.")
   (sync-timeout :initarg :sync-timeout
                 :documentation "Sync timeout, in ms."
                 :type integer
                 :initform 30000)))

(cl-defmethod matrix-api-reset-state ((api matrix-api))
  "Reset the internal state of API."
  (oset api access-token ""))

(cl-defmethod matrix-api-create-endpoint ((api matrix-api) api-path path)
  ;; Everything should have a '/' already
  (with-slots (base-url) api
    (format "%s%s%s" base-url api-path path)))

(cl-defmethod matrix-api-query-params ((api matrix-api) query-params)
  "Add the access token to QUERY-PARAMS."
  ;; TODO Also handle user_id
  (unless (string-empty-p (oref api access-token))
    (push (cons "access_token" (oref api access-token)) query-params))
  query-params)

(cl-defmethod matrix-api-error-handler ((api matrix-api) &key error-thrown &allow-other-keys)
  ;; Ignore this for now, but it might be used later.
  (ignore api)
  (matrix--log-error (error-message-string error-thrown)))

;; Attempt at using simple url-retrieve to remove request dependency
;; (cl-defmethod matrix-api-url-retrieve ((api matrix-api) method path
;;                                        &key query-params content headers
;;                                        (api-path "/_matrix/client/r0") callback)
;;   (let* ((url-request-extra-headers (cons '("Content-Type" . "application/json") headers))
;;          (url-request-data (json-encode content))
;;          (url-request-method (upcase method)))
;;     ;; TODO Handle parsing the response and query parameters
;;     (url-retrieve (matrix-api-create-endpoint api api-path path) callback)))

(cl-defmethod matrix-api-request ((api matrix-api) method path
                                  &key query-params content headers
                                  (api-path "/_matrix/client/r0") callback)
  (unless (assoc "Content-Type" headers)
    (map-put headers "Content-Type" "application/json")
    (setq content (json-encode content)))
  (matrix--log-debug "Parameters - type: %s, params: %s, content: %s, headers: %s"
                     (upcase method)
                     (matrix-api-query-params api query-params)
                     content
                     headers)
  (request (matrix-api-create-endpoint api api-path path)
           :type (upcase method)
           :params (matrix-api-query-params api query-params)
           :sync (not callback)
           :parser 'json-read
           :data content
           :headers headers
           :error (apply-partially #'matrix-api-error-handler api)
           :success callback))

(cl-defmethod matrix-api-get ((api matrix-api) path &key query-params callback (api-path "/_matrix/client/r0"))
  (let ((resp (matrix-api-request api "GET" path
                             :query-params query-params
                             :callback callback
                             :api-path api-path)))
    (if callback
        resp
      ;; Don't process this if a callback was specified
      (request-response-data resp))))

(cl-defmethod matrix-api-default-callback ((api matrix-api) &key data response)
  ;; Ignore this for now, but it might be used later.
  (ignore api)
  (matrix--log-debug "Result of PUT/POST: data=%s, response=%s" data response))

(cl-defmethod matrix-api-put ((api matrix-api) path &key query-params content headers callback (api-path "/_matrix/client/r0"))
  (setq callback (or callback (apply-partially #'matrix-api-default-callback api)))
  (matrix-api-request api "PUT" path
                          :query-params query-params
                          :content content
                          :callback callback
                          :api-path api-path
                          :headers headers))

(cl-defmethod matrix-api-post ((api matrix-api) path &key query-params content headers callback (api-path "/_matrix/client/r0"))
  (setq callback (or callback (apply-partially #'matrix-api-default-callback api)))
  (matrix-api-request api "POST" path
                          :query-params query-params
                          :callback callback
                          :content content
                          :api-path api-path
                          :headers headers))

(cl-defmethod matrix-api-login ((api matrix-api) login-type arg-list &key callback)
  "Attempt to log in to the Matrix homeserver.

LOGIN-TYPE is the value for the `type' key.
ARG-LIST is an alist of additional key/values to add to the submitted JSON."
  (let ((cb (cl-function
             (lambda (api callback &key data &allow-other-keys)
               (when-let ((token (map-elt data 'access_token)))
                 (message "Got access token")
                 (oset api :access-token token)
                 (when callback (funcall callback api data)))))))
    (matrix-api-post api "/login"
                            :content (cons `("type" . ,login-type) arg-list)
                            :callback (apply-partially cb api callback))))

(cl-defmethod matrix-api-login-password ((api matrix-api) username password &key callback)
  (matrix-api-login api "m.login.password"
                           `(("user"     . ,username)
                             ("password" . ,password))
                           :callback callback))

(cl-defmethod matrix-api-logout ((api matrix-api) &key callback)
  (let ((cb (cl-function
             (lambda (api callback &key error-thrown &allow-other-keys)
               (unless error-thrown
                 (matrix--log-info "Logged out")
                 (matrix-api-reset-state api)
                 (when callback (funcall callback api)))))))
    (matrix-api-post api "/logout"
                            :callback (apply-partially cb api callback))))

;; TODO Handle failure (sync timeout)

(cl-defmethod matrix-api-sync ((api matrix-api) timeout-ms callback
                               &key since filter full-state set-presence)
  (let ((query-params `(("timeout" . ,(number-to-string timeout-ms)))))
    (when since
      (map-put query-params "since" since))
    (when filter
      (map-put query-params "filter" filter))
    (when full-state
      (map-put query-params "full_state" full-state))
    (when set-presence
      (map-put query-params "set_presence" set-presence))
    (matrix-api-get api "/sync"
                           :query-params query-params
                           :callback callback)))

;; TODO Handle Responses for each of these; return it to the user or run a callback
(cl-defmethod matrix-api-create-room ((api matrix-api) &key room-id public invitees)
  (let ((content `(("visibility" . ,(if public "public" "private")))))
    (when room-id
      (map-put content "room_alias_name" room-id))
    (when invitees
      (map-put content "invite" invitees))
    (matrix-api-post api "/createRoom" :content content)))

(cl-defmethod matrix-api-join-room ((api matrix-api) room-id)
  (matrix-api-post api (format "/join/%s" room-id)))

(cl-defmethod matrix-api-send-state-event ((api matrix-api) room-id event-type
                                           content &key state-key timestamp)
  (let ((path (format "/rooms/%s/state/%s%s" room-id event-type
                      (when state-key (format "/%s" state-key))))
        (query-params ()))
    (when timestamp
      (map-put query-params "ts" timestamp))
    (matrix-api-put api path
      :content content
      :query-params query-params)))

;; NOTE In general, we shouldn't need to set timestamp manually
;;      Would help to have it documented, nonetheless
;; TODO matrix-api-compute-txn-id
(cl-defmethod matrix-api-send-message-event ((api matrix-api) room-id event-type content &key txn-id timestamp)
  (let* ((txn-id (or txn-id (cl-incf (oref api txn-id))))
         (path (format "/rooms/%s/send/%s/%s" room-id event-type txn-id))
         (query-params ()))
    (when timestamp
      (map-put query-params "ts" timestamp))
    (matrix-api-put api path
      :content content
      :query-params query-params)))

(cl-defmethod matrix-api-send-message ((api matrix-api) room-id body &key (msg-type "m.text") timestamp)
  (let ((final-content `(("msgtype" . ,msg-type)
                         ("body"    . ,body))))
    (matrix-api-send-message-event
     api room-id "m.room.message"
     final-content :timestamp timestamp)))

(cl-defmethod matrix-api-send-content ((api matrix-api) room-id item-url
                                       item-name msg-type &key info timestamp)
  (let ((content
         `(("url" . ,item-url)
           ("msgtype" . ,msg-type)
           ("body" . ,item-name)
           ("info" . ,info))))
    (matrix-api-send-message-event api room-id "m.room.message" content :timestamp timestamp)))

(cl-defmethod matrix-api-send-location ((api matrix-api) room-id geo-uri name
                                        &key thumb-info thumb-url timestamp)
  (let ((content
         `(("geo_uri" . ,geo-uri)
           ("msgtype" . "m.location")
           ("body"    . ,name))))
    (when thumb-info
      (map-put content "thumbnail_info" thumb-info))
    (when thumb-url
      (map-put content "thumbnail_url" thumb-url))
    (matrix-api-send-message-event api room-id "m.room.message" content :timestamp timestamp)))

;; TOKEN is typically prev_batch
(cl-defmethod matrix-api-get-room-messages ((api matrix-api) room-id token direction
                                            &key (limit 10) to callback)
  (let ((params `(("roomId" . ,room-id)
                  ("from"   . ,token)
                  ("dir"    . ,direction)
                  ("limit"  . ,limit)))
        (cb (cl-function
             (lambda (callback &key data &allow-other-keys)
               (when callback
                 (funcall callback data))))))
    (when to (map-put params "to" to))
    (matrix-api-get api (format "/rooms/%s/messages" room-id)
                           :query-params params
                           :callback (apply-partially cb callback))))

(cl-defmethod matrix-api-get-room-name ((api matrix-api) room-id)
  (map-elt (matrix-api-get api (format "/rooms/%s/state/m.room.name" room-id)) 'name))

(cl-defmethod matrix-api-set-room-name ((api matrix-api) room-id name &key timestamp)
  (let ((body `(("name" . ,name))))
    (matrix-api-send-state-event api room-id "m.room.name" body :timestamp timestamp)))

(cl-defmethod matrix-api-get-room-topic ((api matrix-api) room-id)
  (matrix-api-get api (format "/rooms/%s/state/m.room.topic" room-id)))

(cl-defmethod matrix-api-set-room-topic ((api matrix-api) room-id topic &key timestamp)
  (let ((body `(("topic" . ,topic))))
    (matrix-api-send-state-event api room-id "m.room.topic" body :timestamp timestamp)))

(cl-defmethod matrix-api-join-room ((api matrix-api) room-id)
  (matrix-api-post api (format "/rooms/%s/leave" room-id)))

(cl-defmethod matrix-api-invite-user ((api matrix-api) room-id user-id)
  (matrix-api-post api (format "/rooms/%s/invite" room-id) `(("user_id" . ,user-id))))

(cl-defmethod matrix-api-kick-user ((api matrix-api) room-id user-id &key (reason ""))
  (matrix-api-set-membership api room-id user-id "leave" reason))

;; TODO Extract response data
(cl-defmethod matrix-api-get-membership ((api matrix-api) room-id user-id)
  (matrix-api-get api (format "/rooms/%s/state/m.room.member/%s" room-id user-id) :callback nil))

(cl-defmethod matrix-api-set-membership ((api matrix-api) room-id user-id membership
                                         &key (reason "") profile timestamp)
  (let ((body `(("membership" . ,membership)
                ("reason"     . ,reason))))
    (when-let (display-name (map-elt profile 'display-name))
      (map-put body "displayname" display-name))
    (when-let (avatar-url (map-elt profile 'avatar-url))
      (map-put body "avatar_url" avatar-url))
    (matrix-api-send-state-event api room-id "m.room.member" body
                                        :state-key user-id
                                        :timestamp timestamp)))

(cl-defmethod matrix-api-ban-user ((api matrix-api) room-id user-id &key (reason ""))
  (let ((body `(("user_id" . ,user-id)
                ("reason"  . ,reason))))
    (matrix-api-post api (format "/rooms/%s/ban" room-id)
                            :content body)))

(cl-defmethod matrix-api-unban-user ((api matrix-api) room-id user-id)
  (let ((body `(("user_id" . ,user-id))))
    (matrix-api-post api (format "/rooms/%s/unban" room-id)
                            :content body)))

(cl-defmethod matrix-api-get-user-tags ((api matrix-api) user-id room-id)
  (matrix-api-get api (format "/user/%s/rooms/%s/tags" user-id room-id)))

(cl-defmethod matrix-api-remove-user-tag ((api matrix-api) user-id room-id tag)
  (matrix-api-request api "DELETE" (format "/user/%s/rooms/%s/tags/%s" user-id room-id tag)))

(cl-defmethod matrix-api-add-user-tag ((api matrix-api) user-id room-id tag &key order body)
  (let ((content
         (cond
          (body body)
          (order `(("order" . ,order)))
          (t nil))))
    (matrix-api-put api (format "/user/%s/rooms/%s/tags/%s" user-id room-id tag)
                           :content content)))

(cl-defmethod matrix-api-set-account-data ((api matrix-api) user-id type account-data)
  (matrix-api-put api (format "/user/%s/account_data/%s" user-id type)
                         :content account-data))

(cl-defmethod matrix-api-set-room-account-data ((api matrix-api) user-id room-id type account-data)
  (matrix-api-put api (format "/user/%s/rooms/%s/account_data/%s" user-id room-id type)
                         :content account-data))

(cl-defmethod matrix-api-get-room-state ((api matrix-api) room-id)
  (matrix-api-get api (format "/rooms/%s/state" room-id)))

(cl-defmethod matrix-api-get-filter ((api matrix-api) user-id filter-id)
  (matrix-api-get api (format "/user/%s/filter/%s" user-id filter-id)))

(cl-defmethod matrix-api-create-filter ((api matrix-api) user-id filter-params)
  (matrix-api-post api (format "/user/%s/filter" user-id) :content filter-params))

(cl-defmethod matrix-api-upload-media ((api matrix-api) content content-type)
  (matrix-api-post api "" :content content
                          :content-type `(("Content-type" . ,content-type))
                          :api-path "/_matrix/media/r0/upload"))

(cl-defmethod matrix-api-get-display-name ((api matrix-api) user-id)
  (let ((resp (matrix-api-get api (format "/profile/%s/displayname" user-id))))
    (map-elt resp 'displayname)))

(cl-defmethod matrix-api-set-display-name ((api matrix-api) user-id display-name)
  (matrix-api-put api (format "/profile/%s/displayname" user-id)
                         :content `(("displayname" . ,display-name))))

(cl-defmethod matrix-api-get-avatar-url ((api matrix-api) user-id)
  (let ((resp (matrix-api-get api (format "/profile/%s/avatar_url" user-id))))
    (map-elt resp 'avatar\_url)))

(cl-defmethod matrix-api-set-avatar-url ((api matrix-api) user-id avatar-url)
  (matrix-api-put api (format "/profile/%s/avatar_url" user-id)
                         :content `(("avatar_url" . ,avatar-url))))

(cl-defmethod matrix-api-get-room-id ((api matrix-api) room-alias)
  (let ((resp (matrix-api-get api (format "/directory/room/%s" room-alias))))
    (map-elt resp 'room\_id)))

(cl-defmethod matrix-api-set-room-alias ((api matrix-api) room-id room-alias)
  (matrix-api-put api (format "/directory/room/%s" room-alias)
    :content `(("room_id" . ,room-id))))

(cl-defmethod matrix-api-remove-room-alias ((api matrix-api) room-alias)
  (matrix-api-request api "DELETE" (format "/directory/room/%s" room-alias)))

(cl-defmethod matrix-api-get-room-members ((api matrix-api) room-id)
  (map-elt (matrix-api-get api (format "/rooms/%s/members" room-id)) 'chunk))

(cl-defmethod matrix-api-send-typing ((api matrix-api) room-id user-id typing &key timeout-ms)
  (matrix-api-put api (format "/rooms/%s/typing/%s" room-id user-id)
                  :content `(("timeout" . ,timeout-ms)
                             ("typing"  . ,typing))))

(provide 'matrix-api)
;;; matrix-api.el ends here
