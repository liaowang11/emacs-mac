;;; igc-bench.el --- throughput and pauses, igc against the old GC  -*- lexical-binding: t -*-

;; Batch use:
;;   emacs -Q --batch -l igc-bench.el -f igc-bench-run
;; Environment:
;;   GCT       gc-cons-threshold in bytes (ignored by an igc build)
;;   IGC_REPS  repetitions per case (default 5)
;; Prints, per case: total time (median of the repetitions) and the longest
;; single step (worst repetition), both in ms.  A step is one of STEPS equal
;; slices of the work, so a long step points to a GC pause.

;;; Code:

(setq gc-cons-threshold (string-to-number (or (getenv "GCT") "800000")))
(defvar igc-bench-live nil "Long-lived data, so that a collection has work.")
(defconst igc-bench-steps 200)

(defun igc-bench-conses (_) (dotimes (_ 200) (make-list 100 nil)))
(defun igc-bench-floats (_)
  (let ((x 0.0)) (dotimes (i 20000) (setq x (+ x (* i 1.5)))) x))
(defun igc-bench-strings (_) (dotimes (i 1000) (concat "abc" (number-to-string i))))
(defvar igc-bench-keys nil)
(defvar igc-bench-table nil)
(defun igc-bench-eq-hash (_)
  (dolist (k igc-bench-keys) (gethash k igc-bench-table)))
(defun igc-bench-overlays (i)
  (dotimes (j 1000) (overlays-at (1+ (mod (+ i j) 1000)))))
(defun igc-bench-mutate (i)
  ;; Stores into old objects: exercises the write barrier.
  (dotimes (j 2000)
    (aset igc-bench-live (mod (+ (* i 7919) (* j 104729)) (length igc-bench-live))
          (list i j))))

(dolist (f '(igc-bench-conses igc-bench-floats igc-bench-strings
             igc-bench-eq-hash igc-bench-overlays igc-bench-mutate))
  (byte-compile f))

(defun igc-bench-case (fn reps)
  (let (totals (worst 0.0))
    (dotimes (_ reps)
      (let ((total 0.0))
        (dotimes (i igc-bench-steps)
          (let ((t0 (float-time)) dt)
            (funcall fn i)
            (setq dt (* 1000 (- (float-time) t0)))
            (setq total (+ total dt) worst (max worst dt))))
        (push total totals)))
    (setq totals (sort totals #'<))
    (princ (format "%-20s %9.1f %9.2f\n" fn (nth (/ reps 2) totals) worst))))

(defun igc-bench-run ()
  (let ((reps (string-to-number (or (getenv "IGC_REPS") "5"))))
    (setq igc-bench-live (make-vector 500000 nil))
    (dotimes (i (length igc-bench-live)) (aset igc-bench-live i (list i i)))
    (setq igc-bench-keys (let (l) (dotimes (i 5000) (push (list i) l)) l)
          igc-bench-table (make-hash-table :test 'eq))
    (dolist (k igc-bench-keys) (puthash k t igc-bench-table))
    (princ (format "mps=%s threshold=%s\n%-20s %9s %9s\n" (featurep 'mps)
                   (if (featurep 'mps) "ignored" gc-cons-threshold)
                   "case" "total ms" "max step"))
    (with-temp-buffer
      (insert (make-string 1000 ?x))
      (dotimes (i 50) (make-overlay (1+ i) (+ 500 i)))
      (dolist (fn '(igc-bench-conses igc-bench-floats igc-bench-strings
                    igc-bench-eq-hash igc-bench-overlays igc-bench-mutate))
        (igc-bench-case fn reps)))
    (princ (format "gcs-done=%s\n" gcs-done))))
;;; igc-bench.el ends here
