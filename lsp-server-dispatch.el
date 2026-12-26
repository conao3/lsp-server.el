;;; lsp-server-dispatch.el --- Dispatch LSP methods  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Route JSON-RPC requests and notifications and track the LSP lifecycle.

;;; Code:

(require 'cl-lib)
(require 'json)

(cl-defstruct (lsp-server (:constructor lsp-server-create ()))
  (methods (make-hash-table :test #'equal))
  (capabilities (make-hash-table :test #'equal))
  (state 'new)
  exit-status)

(defconst lsp-server-error-parse -32700)
(defconst lsp-server-error-invalid-request -32600)
(defconst lsp-server-error-method-not-found -32601)
(defconst lsp-server-error-invalid-params -32602)
(defconst lsp-server-error-internal -32603)
(defconst lsp-server-error-server-not-initialized -32002)
(defconst lsp-server-error-request-cancelled -32800)

(defvar lsp-server--notifications nil
  "Notifications queued by the active handler in reverse order.")

(defun lsp-server-declare-capability (server name value)
  "Advertise a capability with string NAME and JSON VALUE on SERVER.
The default initialize response includes all declared capabilities."
  (puthash name value (lsp-server-capabilities server)))

(defmacro lsp-server-defmethod (server method args &rest body)
  "Register METHOD on SERVER with argument list ARGS and handler BODY.
ARGS binds one parameter object.  BODY returns the request result."
  (declare (indent 3) (debug (form form lambda-list body)))
  `(lsp-server-register-method ,server ,method (lambda ,args ,@body)))

(defun lsp-server-register-request (server method handler)
  "Register HANDLER for requests only on SERVER for METHOD."
  (lsp-server-register-method server method handler 'request))

(defun lsp-server-register-notification (server method handler)
  "Register HANDLER for notifications only on SERVER for METHOD."
  (lsp-server-register-method server method handler 'notification))

(defun lsp-server-register-method (server method handler &optional kind)
  "Register HANDLER for METHOD on SERVER.
KIND restricts the handler to `request' or `notification', defaulting
to both.  Pass nil for HANDLER to remove the registration.
HANDLER takes parameters as a plist or vector and returns a
JSON-serializable result for a request.  Use :null for JSON null,
:json-false for false, [] for an empty array, and an empty hash table
for an empty object."
  (let ((methods (lsp-server-methods server)))
    (dolist (type (if kind (list kind) '(request notification)))
      (if handler
          (puthash (cons type method) handler methods)
        (remhash (cons type method) methods)))))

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
      (lsp-server--error id lsp-server-error-server-not-initialized "Server not initialized"))
     ((or (eq state 'shutdown)
          (and (eq state 'running) (equal method "initialize")))
      (lsp-server--error id lsp-server-error-invalid-request "Invalid request for server state"))
     ((equal method "shutdown")
      (when handler (funcall handler params))
      (list :jsonrpc "2.0" :id id :result :null))
     ((member method '("exit" "initialized"))
      (lsp-server--error id lsp-server-error-invalid-request "Expected notification"))
     (handler
      (list :jsonrpc "2.0" :id id :result (funcall handler params)))
     ((equal method "initialize")
      (list :jsonrpc "2.0" :id id
            :result (list :capabilities (lsp-server-capabilities server))))
     (t (lsp-server--error id lsp-server-error-method-not-found "Method not found")))))

(defun lsp-server--handle-notification (server method handler params)
  "Handle METHOD on SERVER using HANDLER and PARAMS when appropriate."
  (cond
   ((equal method "exit")
    (setf (lsp-server-exit-status server)
          (if (eq (lsp-server-state server) 'shutdown) 0 1))
    (when handler (funcall handler params))
    (setq lsp-server--notifications nil))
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
         ;; LSP narrows JSON-RPC request IDs to strings and signed 32-bit integers.
         (valid-id (or (stringp id)
                       (and (integerp id) (<= -2147483648 id 2147483647))))
         (params (and object (plist-get request :params)))
         ;; Some clients send null for these methods, which take no parameters.
         (params (unless (and (eq params :null)
                              (member method '("shutdown" "exit")))
                   params))
         (kind (if request-p 'request 'notification))
         (handler (gethash (cons kind method) (lsp-server-methods server)))
         lsp-server--notifications)
    (cond
     ((not (and object (equal (plist-get request :jsonrpc) "2.0")
                (stringp method) (or (not request-p) valid-id)))
      (list (lsp-server--error :null lsp-server-error-invalid-request "Invalid request")))
     ((not (or (listp params) (vectorp params)))
      (when request-p
        (list (lsp-server--error id lsp-server-error-invalid-params "Invalid params"))))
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
           (list (lsp-server--error id lsp-server-error-internal "Internal error")))))))))

(defun lsp-server-dispatch-message (server payload)
  "Dispatch UTF-8 JSON PAYLOAD on SERVER and return outgoing messages."
  (let ((text (decode-coding-string payload 'utf-8-unix)))
    (condition-case nil
        (if (cl-some (lambda (char)
                       ;; Emacs 29 and older signal a non-JSON error for a raw NUL.
                       (or (= char 0) (> char #x10ffff) (<= #xd800 char #xdfff)))
                     text)
            (list (lsp-server--error :null lsp-server-error-parse "Parse error"))
          (lsp-server--dispatch
           server
           (json-parse-string text :object-type 'plist
                              :null-object :null :false-object :json-false)))
      (json-error (list (lsp-server--error :null lsp-server-error-parse "Parse error"))))))

(provide 'lsp-server-dispatch)
;;; lsp-server-dispatch.el ends here
