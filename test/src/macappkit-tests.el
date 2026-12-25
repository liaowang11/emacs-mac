;;; macappkit-tests.el --- Tests for macappkit.m  -*- lexical-binding: t; -*-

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

;; These tests need a GUI session of the mac port and are skipped
;; otherwise.

;;; Code:

(require 'ert)
(require 'ert-x)

(defun macappkit-tests--hidden-frame-stays-hidden (parameter)
  "Check that setting PARAMETER on a hidden frame does not show it."
  (let ((frame (make-frame '((visibility . nil)))))
    (unwind-protect
        (progn
          (should-not (frame-visible-p frame))
          (set-frame-parameter frame parameter t)
          (read-event nil nil 0.5)
          (should-not (frame-visible-p frame))
          (make-frame-visible frame)
          (read-event nil nil 0.5)
          (should (eq (frame-visible-p frame) t)))
      (delete-frame frame t))))

(ert-deftest macappkit-tests-hidden-frame-undecorated ()
  (skip-unless (eq window-system 'mac))
  (macappkit-tests--hidden-frame-stays-hidden 'undecorated))

(ert-deftest macappkit-tests-hidden-frame-undecorated-round ()
  (skip-unless (eq window-system 'mac))
  (macappkit-tests--hidden-frame-stays-hidden 'undecorated-round))

(ert-deftest macappkit-tests-lower-child-frame ()
  "A child frame that was shown detached from its parent made this crash."
  (skip-unless (eq window-system 'mac))
  (let ((parameters `((parent-frame . ,(selected-frame)) (minibuffer . nil)
                      (width . 10) (height . 3))))
    ;; The parent window now has an empty list of child windows.
    (delete-frame (make-frame parameters) t)
    (let ((frame (make-frame `((visibility . nil) ,@parameters))))
      (unwind-protect
          (progn
            (set-frame-parameter frame 'undecorated-round t)
            (make-frame-visible frame)
            (read-event nil nil 0.2)
            (lower-frame frame)
            (should (eq (frame-visible-p frame) t)))
        (delete-frame frame t)))))

;; Deliver a signal to another GUI Emacs while its Lisp thread is waiting
;; for the GUI thread.

(defun macappkit-tests--signal-auto-saves (signal form)
  "Check that SIGNAL ends an Emacs evaluating FORM, after auto-saving."
  (ert-with-temp-directory dir
    (let* ((file (expand-file-name "file" dir))
           (ready (expand-file-name "ready" dir))
           (process-environment
            (cons "EMACS_REINVOKED_FROM_SHELL=1" process-environment))
           (process
            (start-process
             "emacs" nil
             (expand-file-name invocation-name invocation-directory)
             "-Q" "-g" "40x10" "--eval"
             (prin1-to-string
              `(progn
                 (find-file ,file)
                 (auto-save-mode 1)
                 (insert "text")
                 (run-at-time 0.5 nil
                              (lambda ()
                                (write-region "" nil ,ready)
                                ,form)))))))
      (unwind-protect
          (progn
            (with-timeout (30 (ert-fail "Emacs didn't start"))
              (while (not (file-exists-p ready))
                (accept-process-output nil 0.1)))
            ;; Let it enter the state to test.
            (sleep-for 2)
            (signal-process process signal)
            (with-timeout (10 (ert-fail "Emacs didn't exit"))
              (while (process-live-p process)
                (accept-process-output nil 0.1)))
            (should (file-exists-p (expand-file-name "#file#" dir))))
        (when (process-live-p process)
          (signal-process process 'KILL))))))

(ert-deftest macappkit-tests-sigterm-idle ()
  (skip-unless (eq window-system 'mac))
  (macappkit-tests--signal-auto-saves 'TERM nil))

(ert-deftest macappkit-tests-sigterm-dialog ()
  (skip-unless (eq window-system 'mac))
  (macappkit-tests--signal-auto-saves
   'TERM '(x-popup-dialog t '("Title" ("Button" . t)))))

(ert-deftest macappkit-tests-crash-in-gui-thread ()
  (skip-unless (eq window-system 'mac))
  (macappkit-tests--signal-auto-saves 'SEGV nil))

(provide 'macappkit-tests)

;;; macappkit-tests.el ends here
