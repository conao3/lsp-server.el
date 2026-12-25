;;; lsp-server-dispatch.el --- Dispatch LSP methods  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Route JSON-RPC requests and notifications and track the LSP lifecycle.

;;; Code:

(require 'cl-lib)
(require 'json)

(cl-defstruct (lsp-server (:constructor lsp-server-create ()))
  (methods (make-hash-table :test #'equal))
  (state 'new)
  exit-status)

(defvar lsp-server--notifications nil
  "Notifications queued by the active handler in reverse order.")

(defun lsp-server-register-method (server method handler)
  "Register HANDLER for METHOD on SERVER.
HANDLER takes parameters as a plist or vector and returns a
JSON-serializable result for a request.  Use :null for JSON null,
:json-false for false, [] for an empty array, and an empty hash table
for an empty object."
  (puthash method handler (lsp-server-methods server)))

(defun lsp-server-notify (method params)
  "Queue a notification with METHOD and PARAMS from the current handler."
  (push (list :jsonrpc "2.0" :method method :params params)
        lsp-server--notifications))

(define-error 'lsp-server-response-error "LSP handler rejected request")

(cl-defun lsp-server-signal-error (code message &optional (data nil data-p))
  "Stop the current handler with a JSON-RPC error.
CODE is an integer and MESSAGE is a client-facing string.  If
supplied, DATA must be JSON-serializable.  A notification never
receives an error response."
  (unless (and (integerp code) (stringp message))
    (error "JSON-RPC error requires an integer code and a string message"))
  (let ((detail (list :code code :message message)))
    (when data-p
      (setq detail (append detail (list :data data))))
    (ignore (json-serialize detail :null-object :null :false-object :json-false))
    (signal 'lsp-server-response-error (list detail))))

(defun lsp-server--error (id code message)
  "Create a JSON-RPC error response with ID, CODE and MESSAGE."
  (list :jsonrpc "2.0" :id id :error (list :code code :message message)))

(defun lsp-server--handle-request (server method handler id params)
  "Call HANDLER for METHOD on SERVER with ID and PARAMS."
  (let ((state (lsp-server-state server)))
    (cond
     ((and (eq state 'new) (not (equal method "initialize")))
      (lsp-server--error id -32002 "Server not initialized"))
     ((or (eq state 'shutdown)
          (and (eq state 'running) (equal method "initialize")))
      (lsp-server--error id -32600 "Invalid request for server state"))
     ((equal method "shutdown")
      (when handler (funcall handler params))
      (list :jsonrpc "2.0" :id id :result :null))
     (handler
      (list :jsonrpc "2.0" :id id :result (funcall handler params)))
     (t (lsp-server--error id -32601 "Method not found")))))

(defun lsp-server--handle-notification (server method handler params)
  "Handle METHOD on SERVER using HANDLER and PARAMS when appropriate."
  (cond
   ((equal method "exit")
    (setf (lsp-server-exit-status server)
          (if (eq (lsp-server-state server) 'shutdown) 0 1)))
   ((and handler (eq (lsp-server-state server) 'running)
         (not (member method '("initialize" "shutdown"))))
    (funcall handler params)))
  nil)

(defun lsp-server--dispatch (server request)
  "Dispatch REQUEST on SERVER and return a list of outgoing messages."
  (let* ((object (listp request))
         (method (and object (plist-get request :method)))
         (request-p (and object (plist-member request :id)))
         (id (and request-p (plist-get request :id)))
         (valid-id (or (stringp id) (integerp id) (eq id :null)))
         (params (and object (plist-get request :params)))
         ;; Some clients send null for these methods, which take no parameters.
         (params (unless (and (eq params :null)
                              (member method '("shutdown" "exit")))
                   params))
         (handler (gethash method (lsp-server-methods server)))
         lsp-server--notifications)
    (cond
     ((not (and object (equal (plist-get request :jsonrpc) "2.0")
                (stringp method) (or (not request-p) valid-id)))
      (list (lsp-server--error :null -32600 "Invalid request")))
     ((not (or (listp params) (vectorp params)))
      (when request-p
        (list (lsp-server--error id -32602 "Invalid params"))))
     (t
      (condition-case err
          (let* ((response
                  (if request-p
                      (lsp-server--handle-request server method handler id params)
                    (lsp-server--handle-notification server method handler params)))
                 (notifications (nreverse lsp-server--notifications))
                 (messages
                  (if (and response (equal method "initialize"))
                      (cons response notifications)
                    (nconc notifications (when response (list response))))))
            (when messages
              (ignore (json-serialize (vconcat messages)
                                      :null-object :null :false-object :json-false)))
            ;; A failed handler or output must not commit a lifecycle change.
            (when (and response (plist-member response :result))
              (pcase method
                ("initialize" (setf (lsp-server-state server) 'running))
                ("shutdown" (setf (lsp-server-state server) 'shutdown))))
            messages)
        (lsp-server-response-error
         (when request-p
           (list (list :jsonrpc "2.0" :id id :error (cadr err)))))
        (error
         (message "lsp-server: %s: %s" method (error-message-string err))
         (when request-p
           (list (lsp-server--error id -32603 "Internal error")))))))))

(defun lsp-server-dispatch-message (server payload)
  "Dispatch UTF-8 JSON PAYLOAD on SERVER and return outgoing messages."
  (let ((text (decode-coding-string payload 'utf-8-unix)))
    (condition-case nil
        (if (cl-some (lambda (char)
                       ;; Emacs 29 and older signal a non-JSON error for a raw NUL.
                       (or (= char 0) (> char #x10ffff) (<= #xd800 char #xdfff)))
                     text)
            (list (lsp-server--error :null -32700 "Parse error"))
          (lsp-server--dispatch
           server
           (json-parse-string text :object-type 'plist
                              :null-object :null :false-object :json-false)))
      (json-error (list (lsp-server--error :null -32700 "Parse error"))))))

(provide 'lsp-server-dispatch)
;;; lsp-server-dispatch.el ends here
