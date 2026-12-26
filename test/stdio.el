;;; stdio.el --- Offline tests for binary LSP sessions  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Exercise framing with short reads and a batch Emacs child on live pipes.

;;; Code:

(require 'ert)
(require 'lsp-server)

(defun lsp-server-test--read (bytes)
  "Read all frames in BYTES, returning at most three bytes per input call."
  (let ((pos 0) bodies body)
    (cl-letf (((symbol-function 'lsp-server-io--read)
               (lambda (count)
                 (let ((size (min count 3 (- (length bytes) pos))))
                   (insert (substring bytes pos (+ pos size)))
                   (setq pos (+ pos size))
                   size))))
      (while (setq body (lsp-server-io-read-message))
        (push body bodies)))
    (nreverse bodies)))

(ert-deftest lsp-server-stdio-fragmentation ()
  (let* ((body (encode-coding-string "{\"value\":\"日🌱\"}" 'utf-8-unix))
         (frame (lsp-server-io-frame '(:value "日🌱"))))
    (should-not (multibyte-string-p frame))
    (should (equal frame (concat "Content-Length: 19\r\n\r\n" body)))
    (should (equal (lsp-server-test--read
                    (concat "content-length:\t000000000019 \r\n"
                            "Content-Type: application/vscode-jsonrpc; charset=utf-8\r\n\r\n"
                            body "Content-Length: 0\r\n\r\n" frame))
                   (list body "" body)))))

(ert-deftest lsp-server-stdio-partial-header ()
  (let ((frame (lsp-server-io-frame []))
        (pos 0)
        next-count)
    (cl-letf (((symbol-function 'lsp-server-io--read)
               (lambda (count)
                 (when (= pos 7) (setq next-count count))
                 (let ((size (min count (- (length frame) pos))))
                   (insert (substring frame pos (+ pos size)))
                   (setq pos (+ pos size))
                   size))))
      (should (equal (lsp-server-io-read-message) "[]")))
    ;; The reader asked for only the eighth byte before returning a body.
    (should (equal next-count 1))))

(ert-deftest lsp-server-stdio-malformed-frames ()
  (dolist (bytes (list "Content-Length: 2\r\n\r\n{"
                       "Content-Length: 0\r\n"
                       "Content-Length: 2\n\n{}"
                       "No-Length: 0\r\n\r\n"
                       "Content-Length: -1\r\n\r\n"
                       "Content-Length: 1.0\r\n\r\n"
                       "Content-Length: 67108865\r\n\r\n"
                       "Content-Length: 0\r\ncontent-length: 0\r\n\r\n"
                       (concat "X: " (make-string 8192 ?a) "\r\n\r\n")))
    (should-error (lsp-server-test--read bytes) :type 'lsp-server-framing-error)))

(defun lsp-server-test--frame (&rest fields)
  "Frame a JSON-RPC object with FIELDS."
  (lsp-server-io-frame (cons :jsonrpc (cons "2.0" fields))))

(defun lsp-server-test--session (packets status &optional eof)
  "Send PACKETS over a pipe, checking STATUS and optionally sending EOF.
Each packet pairs input bytes with the expected output bytes.  Wait for
each response while stdin remains open."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (let* ((stderr (generate-new-buffer " *lsp-server stderr*"))
           (proc (make-process
                  :name "lsp-server-test" :buffer (current-buffer)
                  :command (list (or (getenv "EMACS") "emacs") "-Q" "--batch"
                                 "-L" "." "-l" "maint/echo-server.el"
                                 "-f" "lsp-server-echo-main")
                  :coding 'binary :connection-type 'pipe :stderr stderr
                  :sentinel #'ignore :noquery t)))
      (unwind-protect
          (with-timeout (15 (ert-fail (with-current-buffer stderr (buffer-string))))
            (dolist (packet packets)
              (process-send-string proc (car packet))
              (while (and (< (buffer-size) (length (cdr packet)))
                          (process-live-p proc))
                (accept-process-output proc 0.1))
              (ert-info ((format "Child stderr: %s"
                                 (with-current-buffer stderr (buffer-string))))
                (should (equal (buffer-string) (cdr packet))))
              (erase-buffer))
            (when eof (process-send-eof proc))
            (while (process-live-p proc) (accept-process-output proc 0.1))
            (should (eq (process-status proc) 'exit))
            (should (= status (process-exit-status proc)))
            (should (zerop (buffer-size))))
        (delete-process proc)
        (kill-buffer stderr)))))

(ert-deftest lsp-server-stdio-pipelined-requests ()
  (let ((init (lsp-server-test--frame :method "initialize" :id "init"))
        (data '(:text "日本語🌱\n" :false :json-false :null :null :items []))
        (large (list :text (make-string 262144 ?🌱))))
    (lsp-server-test--session
     (list
      (cons (substring init 0 7) "")
      (cons (substring init 7)
            (lsp-server-test--frame :id "init" :result '(:capabilities nil)))
      (cons (concat (lsp-server-test--frame :method "$/echo" :id "🌱" :params data)
                    (lsp-server-test--frame :method "$/notify" :params [1])
                    (lsp-server-test--frame :method "$/echo" :id 0 :params []))
            (concat (lsp-server-test--frame :id "🌱" :result data)
                    (lsp-server-test--frame :method "$/received" :params [1])
                    (lsp-server-test--frame :id 0 :result [])))
      (cons (lsp-server-test--frame :method "$/echo" :id 4 :params large)
            (lsp-server-test--frame :id 4 :result large))
      (cons (concat (lsp-server-test--frame :method "shutdown" :id 5 :params :null)
                    (lsp-server-test--frame :method "exit" :params :null))
            (lsp-server-test--frame :id 5 :result :null)))
     0)))

(ert-deftest lsp-server-stdio-errors-and-eof ()
  (let ((parse (lsp-server-test--frame
                :id :null :error '(:code -32700 :message "Parse error"))))
    (lsp-server-test--session
     (list
      (cons (concat "Content-Length: 0\r\n\r\nContent-Length: 1\r\n\r\n"
                    (unibyte-string 255) "Content-Length: 1\r\n\r\n\0"
                    (lsp-server-test--frame :method "initialize" :id 1))
            (concat parse parse parse
                    (lsp-server-test--frame :id 1 :result '(:capabilities nil))))
      (cons (concat (lsp-server-test--frame :method "$/fail" :id 2)
                    (lsp-server-test--frame :method "$/error")
                    (lsp-server-test--frame :method "$/error" :id 3))
            (concat (lsp-server-test--frame
                     :id 2 :error '(:code -32603 :message "Internal error"))
                    (lsp-server-test--frame
                     :id 3 :error '(:code -32602 :message "Missing text"
                                          :data (:field "text"))))))
     0 t))
  (lsp-server-test--session
   (list (cons (lsp-server-test--frame :method "exit") "")) 1)
  (lsp-server-test--session '(("Content-Length: 2\r\n\r\n{" . "")) 1 t))

;;; stdio.el ends here
