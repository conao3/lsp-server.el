;;; echo-server.el --- Example LSP server  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Echo client parameters to demonstrate the language server API.

;;; Code:

(require 'lsp-server)

(defun lsp-server-echo-main ()
  "Run the example server in batch Emacs."
  (let ((server (lsp-server-create)))
    (lsp-server-register-method
     server "initialize" (lambda (_params)
                           (list :capabilities (make-hash-table))))
    (lsp-server-register-method server "$/echo" #'identity)
    (lsp-server-register-method
     server "$/error" (lambda (_params)
                        (lsp-server-signal-error -32602 "Missing text"
                                                 '(:field "text"))))
    (lsp-server-register-method
     server "$/notify" (lambda (params) (lsp-server-notify "$/received" params)))
    (lsp-server-register-method
     server "$/fail" (lambda (_params) (error "Example handler failure")))
    (kill-emacs (lsp-server-run server))))

(provide 'lsp-server-echo)
;;; echo-server.el ends here
