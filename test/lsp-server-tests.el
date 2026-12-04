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

;;; lsp-server-tests.el ends here
