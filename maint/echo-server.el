;;; echo-server.el --- Example LSP server  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Echo client parameters to demonstrate the language server API.

;;; Code:

(require 'lsp-server)

(defun lsp-server-echo-main ()
  "Run the example server in batch Emacs."
  (let ((server (lsp-server-create)))
    (lsp-server-register-request server "$/echo" #'identity)
    (lsp-server-defmethod server "$/error" (_params)
      (lsp-server-signal-error lsp-server-error-invalid-params
                               "Missing text" '(:field "text")))
    (lsp-server-register-notification
     server "$/notify" (lambda (params) (lsp-server-notify "$/received" params)))
    (lsp-server-defmethod server "$/fail" (_params)
      (error "Example handler failure"))
    (kill-emacs (lsp-server-run server))))

(provide 'lsp-server-echo)
;;; echo-server.el ends here
