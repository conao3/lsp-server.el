;;; lsp-server-io.el --- Batch Emacs transport  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Exchange LSP payloads with the stdio bridge in bin/lsp-server-stdio.

;;; Code:

(require 'json)

(defun lsp-server-io-read-message ()
  "Read one UTF-8 JSON payload as bytes, or return nil at bridge EOF."
  (let ((line (condition-case nil
                  (read-string "")
                (end-of-file nil)
                ;; Batch minibuffer EOF is a generic error on some Emacsen.
                (error nil))))
    (when line
      (base64-decode-string line))))

(defun lsp-server-io-write-messages (messages exit-status)
  "Write MESSAGES and EXIT-STATUS as a JSON line to the bridge."
  (send-string-to-terminal
   (encode-coding-string
    (concat (json-serialize (vector (vconcat messages) (or exit-status :null))
                            :null-object :null :false-object :json-false)
            "\n")
    'utf-8-unix)))

(provide 'lsp-server-io)
;;; lsp-server-io.el ends here
