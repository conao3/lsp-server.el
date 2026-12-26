;;; lsp-server-tests.el --- Language server regression tests  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Verify LSP locations and JSON-RPC dispatch.

;;; Code:

(require 'cort)
(require 'lsp-server)

(cort-deftest lsp-server-utf16-round-trip
  '((:equal
     (with-temp-buffer
       (insert "\t日🌱a\né")
       (narrow-to-region 2 5)
       (list (lsp-server-utf16-length 2 4)
             (lsp-server-point-to-position 4)
             (lsp-server-position-to-point '(:line 0 :character 4))
             (lsp-server-position-to-point '(:line 0 :character 99))
             (lsp-server-position-to-point '(:line 20 :character 0))
             (buffer-narrowed-p)))
     '(3 (:line 0 :character 4) 4 5 7 t))
    (:cort-error 'error
     (with-temp-buffer
       (insert "日🌱")
       (lsp-server-position-to-point '(:line 0 :character 2))))
    (:cort-error 'error
     (with-temp-buffer
       (lsp-server-position-to-point '(:line 0 :character -1))))))

(cort-deftest lsp-server-notifications-and-isolation
  '((:equal
     (let ((server (lsp-server-create))
           (other (lsp-server-create))
           (init "{\"jsonrpc\":\"2.0\",\"method\":\"initialize\",\"id\":0}")
           (echo "{\"jsonrpc\":\"2.0\",\"method\":\"example\",\"id\":0}"))
       (dolist (connection (list server other))
         (lsp-server-register-method connection "initialize" (lambda (_) :null))
         (lsp-server-dispatch-message connection init))
       (lsp-server-register-method
        server "example" (lambda (_)
                           (lsp-server-notify "first" [])
                           (lsp-server-notify "second" [])
                           :json-false))
       (list (lsp-server-dispatch-message server echo)
             (lsp-server-dispatch-message other echo)))
     '(((:jsonrpc "2.0" :method "first" :params [])
        (:jsonrpc "2.0" :method "second" :params [])
        (:jsonrpc "2.0" :id 0 :result :json-false))
       ((:jsonrpc "2.0" :id 0
         :error (:code -32601 :message "Method not found")))))))

(cort-deftest lsp-server-position-encodings
  '((:equal
     (with-temp-buffer
       (insert "aé日🌱\nnext\n")
       (narrow-to-region 3 6)
       (mapcar (lambda (encoding)
                 (let ((position (lsp-server-point-to-position 5 encoding)))
                   (list position
                         (lsp-server-position-to-point position encoding)
                         (lsp-server-point-to-position 8 encoding))))
               '("utf-8" "utf-16" "utf-32")))
     '(((:line 0 :character 10) 5 (:line 1 :character 2))
       ((:line 0 :character 5) 5 (:line 1 :character 2))
       ((:line 0 :character 4) 5 (:line 1 :character 2))))
    (:equal
     (with-temp-buffer
       (insert "a🌱\n")
       (list (lsp-server-utf16-length 3 1)
             (lsp-server-position-to-point '(:line 1 :character 2))
             (lsp-server-position-to-point
              (list :line (1+ most-positive-fixnum) :character 0))))
     '(3 4 4))
    (:equal
     (with-temp-buffer
       (insert "日🌱x")
       (put-text-property 1 2 'field 'prefix)
       (put-text-property 2 4 'field 'text)
       (list (lsp-server-point-to-position 3)
             (lsp-server-position-to-point '(:line 0 :character 3))))
     '((:line 0 :character 3) 3))
    (:equal
     (with-temp-buffer
       (insert "日🌱x\n\nend")
       (put-text-property 2 4 'field 'text)
       (narrow-to-region 2 3)
       (mapcar (lambda (place)
                 (lsp-server-position-to-point
                  (list :line (car place) :character (cdr place)) "utf-32"))
               (list '(0 . 0) '(0 . 2) '(0 . 3) '(0 . 4) '(1 . 1) '(2 . 2)
                     (cons 0 (1+ most-positive-fixnum)))))
     '(1 3 4 4 5 8 4))
    (:cort-error 'error
     (with-temp-buffer
       (insert "é")
       (lsp-server-position-to-point '(:line 0 :character 1) "utf-8")))
    (:cort-error 'error
     (with-temp-buffer
       (lsp-server-point-to-position 1 "ascii")))))

(defun lsp-server-test--dispatch (server method &rest fields)
  "Dispatch METHOD on SERVER with extra JSON FIELDS."
  (lsp-server-dispatch-message
   server
   (encode-coding-string
    (json-serialize (append (list :jsonrpc "2.0" :method method) fields)
                    :null-object :null :false-object :json-false)
    'utf-8-unix)))

(defun lsp-server-test--error-code (messages)
  "Return the error code from the first message in MESSAGES."
  (plist-get (plist-get (car messages) :error) :code))

(cort-deftest lsp-server-lifecycle
  '((:equal
     (let ((server (lsp-server-create)))
       (lsp-server-register-method
        server "initialize" (lambda (_)
                              (lsp-server-notify "$/invalid" 'not-json)
                              :null))
       (let* ((failed-init (lsp-server-test--dispatch server "initialize" :id 0))
              (before-init (lsp-server-test--dispatch server "example" :id 1))
              (init
               (progn
                 (lsp-server-register-method
                  server "initialize"
                  (lambda (_)
                    (lsp-server-notify "window/logMessage" '(:type 3 :message "Ready"))
                    '(:capabilities nil)))
                 (lsp-server-test--dispatch server "initialize" :id 2)))
              (extra-init (lsp-server-test--dispatch server "initialize" :id 3))
              (failed-shutdown
               (progn
                 (lsp-server-register-method
                  server "shutdown" (lambda (_) (error "Cleanup incomplete")))
                 (lsp-server-test--dispatch server "shutdown" :id 4)))
              (still-running
               (progn
                 (lsp-server-register-method server "example" (lambda (_) t))
                 (lsp-server-test--dispatch server "example" :id 5)))
              (shutdown
               (progn
                 (lsp-server-register-method server "shutdown" nil)
                 (lsp-server-test--dispatch server "shutdown" :id 6)))
              (after-shutdown (lsp-server-test--dispatch server "example" :id 7)))
         (lsp-server-test--dispatch server "exit")
         (list (lsp-server-test--error-code failed-init)
               (lsp-server-test--error-code before-init)
               (mapcar (lambda (msg) (or (plist-get msg :id) (plist-get msg :method)))
                       init)
               (lsp-server-test--error-code extra-init)
               (lsp-server-test--error-code failed-shutdown)
               (plist-get (car still-running) :result)
               (plist-get (car shutdown) :result)
               (lsp-server-test--error-code after-shutdown)
               (lsp-server-exit-status server))))
     '(-32603 -32002 (2 "window/logMessage") -32600 -32603 t :null -32600 0))
    (:equal
     (let ((server (lsp-server-create)))
       (lsp-server-test--dispatch server "exit")
       (lsp-server-exit-status server))
     1)))

(cort-deftest lsp-server-error-responses
  '((:equal
     (let ((server (lsp-server-create)))
       (lsp-server-register-method server "initialize" (lambda (_) :null))
       (lsp-server-test--dispatch server "initialize" :id 0)
       (lsp-server-register-method
        server "validate"
        (lambda (params)
          (lsp-server-notify "$/not-sent" [])
          (if params
              (lsp-server-signal-error -32602 "Expected title" :null)
            (lsp-server-signal-error -32602 "Expected title"))))
       (list (lsp-server-test--dispatch server "validate" :params [])
             (lsp-server-test--dispatch server "validate" :id "α" :params [])
             (lsp-server-test--dispatch server "validate" :id 2)
             (lsp-server-test--dispatch server "validate" :id 3 :params :json-false)
             (lsp-server-test--dispatch server "missing" :id 4)))
     '(nil
       ((:jsonrpc "2.0" :id "α" :error (:code -32602 :message "Expected title"
                                       :data :null)))
       ((:jsonrpc "2.0" :id 2 :error (:code -32602 :message "Expected title")))
       ((:jsonrpc "2.0" :id 3 :error (:code -32602 :message "Invalid params")))
       ((:jsonrpc "2.0" :id 4 :error (:code -32601 :message "Method not found")))))
    (:equal
     (let ((server (lsp-server-create)))
       (mapcar
        (lambda (payload)
          (let ((messages (lsp-server-dispatch-message server payload)))
            (list (plist-get (car messages) :id)
                  (lsp-server-test--error-code messages))))
        '("{" "{}" "[]" "{\"jsonrpc\":\"1.0\",\"method\":\"example\",\"id\":0}"
          "{\"method\":\"\0\"}")))
     '((:null -32700) (:null -32600) (:null -32600) (:null -32600)
       (:null -32700)))))

(cort-deftest lsp-server-request-ids
  '((:equal
     (mapcar
      (lambda (id)
        (let ((server (lsp-server-create))
              (calls 0))
          (dolist (method '("initialize" "shutdown"))
            (lsp-server-register-method
             server method (lambda (_) (setq calls (1+ calls)) :null)))
          (let ((replies (mapcar (lambda (method)
                                   (car (lsp-server-test--dispatch server method :id id)))
                                 '("initialize" "shutdown"))))
            (list (mapcar (lambda (reply) (plist-get reply :id)) replies)
                  (mapcar (lambda (reply) (lsp-server-test--error-code (list reply)))
                          replies)
                  calls (lsp-server-state server)))))
      '(:null -2147483649 2147483648 -2147483648 2147483647 "x"))
     '(((:null :null) (-32600 -32600) 0 new)
       ((:null :null) (-32600 -32600) 0 new)
       ((:null :null) (-32600 -32600) 0 new)
       ((-2147483648 -2147483648) (nil nil) 2 shutdown)
       ((2147483647 2147483647) (nil nil) 2 shutdown)
       (("x" "x") (nil nil) 2 shutdown)))))

(cort-deftest lsp-server-null-params-without-parameters
  '((:equal
     (let ((server (lsp-server-create))
           (received 'unset))
       (lsp-server-register-method server "initialize" (lambda (_) :null))
       (lsp-server-register-method
        server "shutdown" (lambda (params) (setq received params)))
       (lsp-server-test--dispatch server "initialize" :id 0)
       (let* ((invalid (lsp-server-test--dispatch server "shutdown" :id 1 :params 42))
              (shutdown (lsp-server-test--dispatch
                         server "shutdown" :id 2 :params :null)))
         (lsp-server-test--dispatch server "exit" :params :null)
         (list (lsp-server-test--error-code invalid)
               shutdown received (lsp-server-exit-status server))))
     '(-32602 ((:jsonrpc "2.0" :id 2 :result :null)) nil 0))))

(cort-deftest lsp-server-registration
  '((:equal
     (let ((server (lsp-server-create))
           events)
       (lsp-server-declare-capability server "hoverProvider" t)
       (lsp-server-register-request server "example" #'identity)
       (lsp-server-register-notification
        server "example" (lambda (params) (push params events)))
       (lsp-server-defmethod server "shutdown" (params)
         (push (list 'shutdown params) events))
       (lsp-server-defmethod server "exit" (params)
         (push (list 'exit params) events))
       (let* ((init (car (lsp-server-test--dispatch server "initialize" :id 0)))
              (caps (plist-get (plist-get init :result) :capabilities))
              (reply (lsp-server-test--dispatch server "example" :id 1 :params [1])))
         (lsp-server-test--dispatch server "example" :params [2])
         (lsp-server-test--dispatch server "shutdown" :id 2 :params :null)
         (lsp-server-test--dispatch server "exit" :params :null)
         (list (gethash "hoverProvider" caps)
               (hash-table-count (lsp-server-capabilities (lsp-server-create)))
               (plist-get (car reply) :result)
               (nreverse events) (lsp-server-exit-status server))))
     '(t 0 [1] ([2] (shutdown nil) (exit nil)) 0))))

;;; lsp-server-tests.el ends here
