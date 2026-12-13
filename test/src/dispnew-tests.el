;;; dispnew-tests.el --- tests for dispnew.c functions -*- lexical-binding: t -*-

;; Copyright (C) 2026 Free Software Foundation, Inc.

;; This file is part of GNU Emacs.

;; GNU Emacs is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; GNU Emacs is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with GNU Emacs.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Run with M-x ert in a fresh text terminal (e.g. 156 columns by
;; 44 lines).  Batch frames do not write a terminal glyph matrix.

;;; Code:

(require 'ert)
(require 'ert-x)
(require 'term)

(defun dispnew-tests--screen (file)
  "Replay the terminal output in FILE and return the displayed text."
  (let ((output (with-temp-buffer
                  (insert-file-contents-literally file)
                  (buffer-string))))
    (with-temp-buffer
      (term-mode)
      (setq-local term-width (frame-width) term-height (frame-total-lines))
      (let ((proc (make-pipe-process :name "dispnew" :buffer (current-buffer)
                                     :noquery t)))
        (unwind-protect
            (progn
              (term-emulate-terminal proc output)
              (buffer-substring-no-properties (point-min) (point-max)))
          (delete-process proc))))))

(ert-deftest dispnew-tests-tty-side-window ()
  "Scrolling the right window must preserve the left window."
  (skip-unless (and (not noninteractive) (not (display-graphic-p))
                    (>= (frame-width) 110) (>= (frame-height) 40)))
  (save-window-excursion
    (delete-other-windows)
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (dotimes (n 100)
        (insert (format "%03d %s\n" n (make-string 60 (+ ?A (% n 26))))))
      (goto-char (point-min))
      (setq-local header-line-format "Header")
      ;; Set the margin before creating the side window so its new
      ;; glyph matrix starts with zero used counts.
      (set-window-margins nil 1 nil)
      (let ((side (generate-new-buffer " *sidebar*")))
        (unwind-protect
            (ert-with-temp-file file
              (with-current-buffer side
                (setq-local mode-line-format nil)
                (dotimes (n 40) (insert (format "SIDEBAR row %02d\n" n)))
                (goto-char (point-min)))
              (set-window-margins
               (display-buffer-in-side-window
                side '((side . left) (window-width . 40))) 1 nil)
              (split-window-below 22)
              (unwind-protect
                  (progn
                    (open-termscript file)
                    (redisplay t)
                    ;; The first scroll copies the unchanged side window.
                    ;; The second consumes the copied row's glyph counts.
                    (dotimes (_ 2)
                      (forward-line 18)
                      (set-window-start nil (point))
                      (redisplay t)))
                (open-termscript nil))
              (let ((screen (dispnew-tests--screen file)))
                (should (string-match-p "036 KKKKK" screen))
                (should (string-match-p "SIDEBAR row 04 +|" screen))))
          (kill-buffer side))))))

(provide 'dispnew-tests)
;;; dispnew-tests.el ends here
