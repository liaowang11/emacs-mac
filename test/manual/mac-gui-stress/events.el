;;; events.el --- random mouse, key, scroll and menu events  -*- lexical-binding: t; no-byte-compile: t -*-

;; run.sh sets ev-out, ev-secs and ev-seed.  The events go through AppKit,
;; so the GUI thread works with frames, windows, scroll bars and menus
;; while the Lisp thread allocates and collects.

;;; Code:

(setq inhibit-startup-screen t ring-bell-function #'ignore) (random (format "%s" ev-seed))
(module-load (getenv "EVENTS_MODULE"))
(defvar ev-n 0) (defvar ev-cmds 0) (defvar ev-max 0) (defvar ev-counts nil) (defvar ev-end 0) (defvar ev-moved 0)
(defun ev-log (f &rest a) (write-region (concat (format-time-string "%T ") (apply #'format f a) "\n") nil ev-out t 'quiet))
(defun ev-gc () (if (fboundp 'igc-collect) (igc-collect) (garbage-collect)))
(defun ev-pick (l) (nth (random (length l)) l))
(add-hook 'post-command-hook (lambda () (setq ev-cmds (1+ ev-cmds))))
(setq track-mouse t) (global-set-key [mouse-movement] (lambda () (interactive) (setq ev-moved (1+ ev-moved))))
(global-set-key [down-mouse-3] nil) (global-set-key [mouse-3] #'ignore)
(let ((m (make-sparse-keymap "Big"))) (dotimes (i 25) (define-key m (vector (intern (format "it%d" i))) (list 'menu-item (format "Item %d" i) #'ignore :help (format "help string %d %s" i (make-string 40 ?h))))) (defvar ev-menu m))
(global-set-key [f5] (lambda () (interactive) (evt-key 125 63233 0) (evt-key 125 63233 0) (evt-key 53 27 0) (run-at-time 0.3 nil (lambda () (evt-key 53 27 0))) (x-popup-menu '((50 50) nil) ev-menu)))
(global-set-key [f6] (lambda () (interactive) (popup-menu ev-menu '((50 50) nil))))
(setq mouse-autoselect-window t)
(defun ev-one ()
  (let* ((w (frame-pixel-width)) (h (frame-pixel-height)) (x (random w)) (y (+ 30 (random h))) (k (random 13)))
    (cl-incf (alist-get k ev-counts 0))
    (pcase k
      ((or 0 1 2) (dotimes (_ 6) (evt-mouse 5 (random w) (+ 30 (random h)))))
      (3 (evt-mouse 1 x y) (dotimes (_ 4) (evt-mouse 6 (random w) (+ 30 (random h)))) (evt-mouse 2 x y))
      (4 (dotimes (_ 5) (evt-scroll (- (random 80) 40) x y)))
      (5 (dotimes (_ 5) (evt-key 0 (+ 97 (random 26)) 0)) (evt-key 36 13 0))
      (6 (evt-key (ev-pick '(125 126)) (ev-pick '(63233 63232)) 0))
      (7 (evt-ax))
      (8 (if (> (length (window-list)) 4) (delete-other-windows) (ignore-errors (split-window nil nil (ev-pick '(right below))))))
      (9 (let ((f (ev-pick (frame-list)))) (if (> (length (frame-list)) 3) (delete-frame f t) (make-frame `((width . 50) (height . 12) (left . ,(random 300)) (top . ,(random 300)) (vertical-scroll-bars . right))))))
      (10 (evt-key 96 63240 0))
      (11 (make-list 400000 k) (dotimes (i 3000) (put-text-property (max 1 (- (point-max) i 1)) (max 1 (- (point-max) i)) 'face 'bold)))
      (12 (when (zerop (random 3)) (ev-gc))))
    (cl-incf ev-n)))
(require 'cl-lib)
(defun ev-tick ()
  (let ((t0 (float-time))) (condition-case e (ev-one) (error (ev-log "ERR %S" e))) (setq ev-max (max ev-max (- (float-time) t0))))
  (when (zerop (% ev-n 100)) (ev-log "n=%d cmds=%d moved=%d ax=%d frames=%d max=%.2f" ev-n ev-cmds ev-moved (evt-ax) (length (frame-list)) ev-max))
  (if (< (float-time) ev-end) (run-at-time 0.004 nil #'ev-tick)
    (ev-log "END n=%d cmds=%d moved=%d ax=%d counts=%S" ev-n ev-cmds ev-moved (evt-ax) (sort ev-counts #'car-less-than-car)) (set-buffer-modified-p nil) (let (kill-emacs-hook) (kill-emacs 0))))
(run-at-time 1 nil (lambda () (find-file-read-only (expand-file-name "lisp/simple.el" source-directory)) (switch-to-buffer "*t*") (insert-file-contents (expand-file-name "lisp/subr.el" source-directory) nil 0 90000) (text-mode) (setq ev-end (+ (float-time) ev-secs)) (ev-log "START %d" (emacs-pid)) (ev-tick)))

;;; events.el ends here
