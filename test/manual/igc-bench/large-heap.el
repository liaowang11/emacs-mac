;;; large-heap.el --- longest pauses with a large heap  -*- lexical-binding: t -*-

;; Batch use:
;;   LIVE=6000 emacs -Q --batch -l large-heap.el -f large-heap-run
;; LIVE is the number of thousands of three-element lists that stay alive
;; (default 6000, about 6 million lists).  Prints the total time and the
;; longest of 8000 steps, in ms.  Each step stores new conses into old
;; vectors.

;;; Code:

(defvar large-heap-chunks nil)
(defvar large-heap-ballast nil)

(defun large-heap-fill (live)
  (setq large-heap-chunks (make-vector 500 nil))
  (dotimes (i 500)
    (let ((v (make-vector 1000 nil)))
      (dotimes (j 1000) (aset v j (list i j)))
      (aset large-heap-chunks i v)))
  (dotimes (_ live)
    (let ((v (make-vector 1000 nil)))
      (dotimes (j 1000) (aset v j (list j j j)))
      (push v large-heap-ballast))))

(defun large-heap-step (i)
  (dotimes (j 2000)
    (let ((k (mod (+ (* i 7919) (* j 104729)) 500000)))
      (aset (aref large-heap-chunks (/ k 1000)) (% k 1000) (list i j)))))

(defun large-heap-run ()
  (byte-compile 'large-heap-fill)
  (byte-compile 'large-heap-step)
  (large-heap-fill (string-to-number (or (getenv "LIVE") "6000")))
  (let ((total 0.0) steps)
    (dotimes (i 8000)
      (let ((t0 (float-time)) dt)
        (large-heap-step i)
        (setq dt (* 1000 (- (float-time) t0)))
        (setq total (+ total dt))
        (push dt steps)))
    (setq steps (sort steps #'>))
    (princ (format "mps=%s total %.0f ms, longest steps %s\n"
                   (featurep 'mps) total
                   (mapcar (lambda (x) (format "%.0f" x)) (take 5 steps))))))
;;; large-heap.el ends here
