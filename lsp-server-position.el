;;; lsp-server-position.el --- Convert LSP UTF-16 positions  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Convert positions in an Emacs buffer whose line endings are LF.

;;; Code:

(defun lsp-server-utf16-length (start end)
  "Return the UTF-16 code unit count between buffer positions START and END."
  (/ (length (encode-coding-string
              (buffer-substring-no-properties start end) 'utf-16le-unix))
     2))

(defun lsp-server-point-to-position (position)
  "Convert buffer POSITION to an LSP position plist in the widened buffer."
  (save-restriction
    (widen)
    (save-excursion
      (goto-char position)
      (list :line (1- (line-number-at-pos))
            :character (lsp-server-utf16-length (line-beginning-position)
                                                 (point))))))

(defun lsp-server-position-to-point (position)
  "Convert LSP POSITION to a point in the widened buffer.
Clamp positions past the end of a line or the buffer.  Signal an error
for negative coordinates or a position inside a surrogate pair."
  (let ((line (plist-get position :line))
        (remaining (plist-get position :character)))
    (unless (and (natnump line) (natnump remaining))
      (error "Invalid LSP position: %S" position))
    (save-restriction
      (widen)
      (save-excursion
        (goto-char (point-min))
        (if (/= (forward-line line) 0)
            (point-max)
          (let ((end (line-end-position)))
            (while (and (> remaining 0) (< (point) end))
              (setq remaining (- remaining (if (> (char-after) #xffff) 2 1)))
              (forward-char))
            (when (< remaining 0)
              (error "LSP position splits a UTF-16 surrogate pair: %S" position))
            (point)))))))

(provide 'lsp-server-position)
;;; lsp-server-position.el ends here
