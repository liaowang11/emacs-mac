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

(provide 'macappkit-tests)

;;; macappkit-tests.el ends here
