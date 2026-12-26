;;; lsp-server-io.el --- Batch Emacs transport  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Read and write byte-counted LSP frames on standard I/O.

;;; Code:

(require 'json)
(require 'rx)

(define-error 'lsp-server-framing-error "Invalid LSP frame")

(defconst lsp-server-io--max-header 8192)
(defconst lsp-server-io--max-body (* 64 1024 1024))

(defvar lsp-server-io--offset nil
  "Byte offset for redirected regular files, or nil for pipes.")

(defun lsp-server-io--read (count)
  "Insert up to COUNT bytes from stdin before point and return their count."
  (let ((start lsp-server-io--offset)
        (coding-system-for-read 'binary))
    (if (and (null start) (< emacs-major-version 29))
        ;; Older Emacs cannot do bounded reads on pipes.  Read one block
        ;; at most and let the caller retry short reads.
        (let ((before (point))
              (block (format "bs=%d" (min count 65536))))
          (unless (equal 0 (call-process "dd" "/dev/stdin" '(t nil) nil
                                         block "count=1"))
            (signal 'file-error '("Failed to read stdin with dd")))
          (- (point) before))
      ;; Reopening a regular file resets its cursor.
      (let* ((end (+ (or start 0) count))
             (size (cadr (insert-file-contents-literally "/dev/stdin" nil start end))))
        (when start (setq lsp-server-io--offset (+ start size)))
        (forward-char size)
        size))))

(defun lsp-server-io--header ()
  "Read one CRLF-terminated header line or return nil at clean EOF."
  (let ((start (point)))
    ;; A longer read could block waiting for the next frame.
    (while (and (< (buffer-size) lsp-server-io--max-header)
                (> (lsp-server-io--read 1) 0)
                (not (eq (char-before) ?\n))))
    (unless (zerop (buffer-size))
      (unless (and (>= (- (point) start) 2)
                   (eq (char-before) ?\n)
                   (eq (char-before (1- (point))) ?\r))
        (signal 'lsp-server-framing-error '("Invalid or incomplete header")))
      (buffer-substring-no-properties start (- (point) 2)))))

(defun lsp-server-io-read-message ()
  "Read one UTF-8 body as raw bytes, or return nil at EOF between frames."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (let (line length)
      (while (and (setq line (lsp-server-io--header)) (not (equal line "")))
        (unless (string-match
                 (rx string-start (group (+ (any "!-9;-~"))) ":"
                     (* (any " \t")) (group (* (any "\t -~"))) string-end)
                 line)
          (signal 'lsp-server-framing-error '("Invalid header field")))
        (when (equal (downcase (match-string 1 line)) "content-length")
          (let ((value (match-string 2 line)))
            (unless (and (null length)
                         ;; Bound significant digits before converting to an integer.
                         (string-match
                          (rx string-start (* "0") (group (** 1 8 (in "0-9")))
                              (* (any " \t")) string-end)
                          value))
              (signal 'lsp-server-framing-error '("Invalid Content-Length")))
            (setq length (string-to-number (match-string 1 value)))
            (when (> length lsp-server-io--max-body)
              (signal 'lsp-server-framing-error '("Body too large"))))))
      (when line
        (unless length
          (signal 'lsp-server-framing-error '("Missing Content-Length")))
        (erase-buffer)
        (while (< (buffer-size) length)
          (when (zerop (lsp-server-io--read (- length (buffer-size))))
            (signal 'lsp-server-framing-error '("Incomplete body"))))
        (buffer-string)))))

(defun lsp-server-io-frame (message)
  "Encode MESSAGE as a unibyte LSP frame."
  (let ((body (encode-coding-string
               (json-serialize message :null-object :null :false-object :json-false)
               'utf-8-unix)))
    (concat (format "Content-Length: %d\r\n\r\n" (string-bytes body)) body)))

(defun lsp-server-io-write-messages (messages)
  "Write MESSAGES as individual binary frames to stdout."
  (let ((coding-system-for-write 'binary))
    (dolist (message messages)
      (send-string-to-terminal (lsp-server-io-frame message)))))

(provide 'lsp-server-io)
;;; lsp-server-io.el ends here
