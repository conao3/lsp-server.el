;;; lsp-server.el --- Build language servers in Emacs Lisp  -*- lexical-binding: t; -*-

;; Copyright (C) 2020  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Version: 0.0.1
;; Keywords: tools
;; Package-Requires: ((emacs "27.1"))
;; URL: https://github.com/conao3/lsp-server.el

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <http://www.gnu.org/licenses/>.

;;; Commentary:

;; Register handlers with `lsp-server-register-method' and call `lsp-server-run'
;; from batch Emacs to exchange framed messages over standard I/O.


;;; Code:

(require 'lsp-server-dispatch)
(require 'lsp-server-io)
(require 'lsp-server-position)

(defgroup lsp-server nil
  "Server for Language Server Protocol (LSP)."
  :prefix "lsp-server-"
  :group 'tools
  :link '(url-link :tag "Github" "https://github.com/conao3/lsp-server.el"))

;;;###autoload
(defun lsp-server-run (server)
  "Run SERVER in batch Emacs over standard I/O.
Return the LSP exit status, zero at clean EOF, or one on framing errors."
  (unless noninteractive
    (user-error "Run lsp-server with batch Emacs"))
  (unless (and (fboundp 'json-parse-string) (fboundp 'json-serialize))
    (error "LSP server requires an Emacs build with native JSON support"))
  (let ((enable-local-variables nil)
        (enable-local-eval nil)
        (standard-output #'external-debugging-output)
        (lsp-server-io--offset (when (file-regular-p "/dev/stdin") 0))
        payload)
    (condition-case err
        (progn
          (while (and (not (lsp-server-exit-status server))
                      (setq payload (lsp-server-io-read-message)))
            (lsp-server-io-write-messages
             (lsp-server-dispatch-message server payload)))
          (or (lsp-server-exit-status server) 0))
      ((lsp-server-framing-error file-error)
       (message "lsp-server: %s" (error-message-string err))
       1))))

(provide 'lsp-server)

;; Local Variables:
;; indent-tabs-mode: nil
;; End:

;;; lsp-server.el ends here
