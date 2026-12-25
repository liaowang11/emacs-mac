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

(require 'cl-lib)
(require 'ert)
(require 'ert-x)
(require 'pixel-scroll)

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

;; Deliver a signal to another GUI Emacs while its Lisp thread is waiting
;; for the GUI thread.

(defun macappkit-tests--signal-auto-saves (signal form &optional text)
  "Check that SIGNAL ends an Emacs evaluating FORM, after auto-saving.
TEXT is the expected text, or \"text\" if nil."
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
            (should (equal (with-temp-buffer
                             (insert-file-contents
                              (expand-file-name "#file#" dir))
                             (buffer-string))
                           (or text "text"))))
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

;; The main thread blocks input while it waits for events.  A nonlocal
;; exit in another thread used to unblock it, which hung Emacs.

(ert-deftest macappkit-tests-throw-in-thread ()
  (skip-unless (eq window-system 'mac))
  (macappkit-tests--signal-auto-saves
   'TERM
   '(progn
      (dotimes (_ 3)
        (make-thread (lambda ()
                       (catch 'done
                         (sleep-for 0.3)
                         (throw 'done t))
                       (sleep-for 0.3))))
      (thread-yield)
      (run-at-time 1 nil (lambda () (insert "more"))))
   "textmore"))

;; The GUI thread used to process events in the middle of drawing by a
;; thread other than the main one.

(ert-deftest macappkit-tests-draw-in-thread ()
  (skip-unless (eq window-system 'mac))
  (macappkit-tests--signal-auto-saves
   'TERM
   '(progn
      (dotimes (_ 2)
        (make-thread (lambda ()
                       (dotimes (_ 150)
                         (redraw-display)
                         (redisplay t)
                         (sleep-for 0.001)))))
      (run-at-time 1.5 nil (lambda () (insert "more"))))
   "textmore"))

;; The main thread used to sleep on, unaware of a timer that another
;; thread had created before it exited.

(ert-deftest macappkit-tests-timer-from-thread ()
  (skip-unless (eq window-system 'mac))
  (macappkit-tests--signal-auto-saves
   'TERM
   '(progn
      (blink-cursor-mode -1)
      (dotimes (i 3)
        (run-at-time (* i 0.45) nil
                     #'make-thread
                     (lambda ()
                       (sleep-for 0.1)
                       (run-at-time 0.1 nil
                                    (lambda (time)
                                      (when (time-less-p nil time)
                                        (insert "1")))
                                    (time-add nil 0.3))))))
   "text111"))

;; Wheel events of the mac port have pixel deltas in a plist.

(ert-deftest macappkit-tests-pixel-scroll-precision ()
  (skip-unless (eq window-system 'mac))
  (save-window-excursion
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (dotimes (i 200) (insert (format "%d\n" i)))
      (goto-char (point-min))
      (pixel-scroll-precision-mode 1)
      (unwind-protect
          (let ((height (frame-char-height)))
            (redisplay t)
            (cl-flet ((scroll (type delta)
                        (pixel-scroll-precision
                         (list type (posn-at-point) 1
                               (list :delta-y (/ delta 10)
                                     :scrolling-delta-y delta)))
                        (redisplay t)
                        (+ (window-vscroll nil t)
                           (* height
                              (1- (line-number-at-pos (window-start)))))))
              (should (= (scroll 'wheel-down -5.0) 5))
              (should (= (scroll 'wheel-down -40.0) 45))
              (should (= (scroll 'wheel-up 10.0) 35))))
        (pixel-scroll-precision-mode -1)))))

(provide 'macappkit-tests)

;;; macappkit-tests.el ends here
