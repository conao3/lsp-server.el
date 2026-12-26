;;; lsp-server-position.el --- Convert LSP positions  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Convert positions in an Emacs buffer whose line endings are LF.

;;; Code:

(defun lsp-server--position-encoding (encoding)
  "Return the supported LSP position ENCODING, defaulting to UTF-16."
  (pcase encoding
    ('nil "utf-16")
    ((or "utf-8" "utf-16" "utf-32") encoding)
    (_ (error "Unsupported LSP position encoding: %S" encoding))))

(defun lsp-server--position-width (char encoding)
  "Return the width of CHAR in code units of ENCODING."
  (pcase encoding
    ("utf-8" (cond ((<= char #x7f) 1)
                   ((<= char #x7ff) 2)
                   ((<= char #xffff) 3)
                   (t 4)))
    ("utf-16" (if (> char #xffff) 2 1))
    ("utf-32" 1)))

(defun lsp-server--position-length (start end encoding)
  "Return the code unit count between START and END in ENCODING."
  (when (> start end)
    (let ((tmp start))
      (setq start end
            end tmp)))
  (unless (<= (point-min) start end (point-max))
    (signal 'args-out-of-range (list start end)))
  (if (equal encoding "utf-32")
      (- end start)
    (let ((length 0))
      (while (< start end)
        (setq length (+ length (lsp-server--position-width (char-after start) encoding))
              start (1+ start)))
      length)))

(defun lsp-server-utf16-length (start end)
  "Return the UTF-16 code unit count between buffer positions START and END."
  (lsp-server--position-length start end "utf-16"))

(defun lsp-server-point-to-position (position &optional encoding)
  "Convert buffer POSITION to an LSP position plist in the widened buffer.
ENCODING is the negotiated \"utf-8\", \"utf-16\" (the default), or \"utf-32\"."
  (let ((encoding (lsp-server--position-encoding encoding))
        (inhibit-field-text-motion t))
    (save-restriction
      (widen)
      (save-excursion
        (goto-char position)
        (list :line (1- (line-number-at-pos))
              :character (lsp-server--position-length
                          (line-beginning-position) (point) encoding))))))

(defun lsp-server-position-to-point (position &optional encoding)
  "Convert LSP POSITION to a point in the widened buffer.
ENCODING is the negotiated \"utf-8\", \"utf-16\" (the default), or \"utf-32\".
Clamp positions past the end of a line or the buffer.  Signal an error
for negative coordinates or an offset in the middle of a character."
  (let ((line (plist-get position :line))
        (remaining (plist-get position :character))
        (encoding (lsp-server--position-encoding encoding))
        (inhibit-field-text-motion t))
    (unless (and (natnump line) (natnump remaining))
      (error "Invalid LSP position: %S" position))
    (save-restriction
      (widen)
      (save-excursion
        (goto-char (point-min))
        (if (or (> line (buffer-size)) (/= (forward-line line) 0))
            (point-max)
          (let ((end (line-end-position)))
            (if (equal encoding "utf-32")
                (goto-char (+ (point) (min remaining (- end (point)))))
              (while (and (> remaining 0) (< (point) end))
                (setq remaining
                      (- remaining (lsp-server--position-width (char-after) encoding)))
                (forward-char)))
            (when (< remaining 0)
              (error "LSP position splits a character (%s): %S" encoding position))
            (point)))))))

(provide 'lsp-server-position)
;;; lsp-server-position.el ends here
