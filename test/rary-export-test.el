;;; rary-export-test.el --- Tests for rary-export  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run with `make test'.

;;; Code:

(require 'ert)
(require 'rary)
(require 'rary-group)
(require 'rary-export)

(defun rary-export-test--png-size (file)
  "Return the size (W . H) in the header of the PNG FILE."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file nil 16 24)
    (let ((b (append (buffer-string) nil)))
      (cl-flet ((int (l) (seq-reduce (lambda (acc x) (+ (* acc 256) x)) l 0)))
        (cons (int (seq-take b 4)) (int (seq-drop b 4)))))))

(ert-deftest rary-export-frames-writes-board-frames-and-html ()
  "The board and each frame get a PNG and an SVG of their box, and the HTML lists the frames."
  (let ((buf (rary-board-create "*rary-export-test*"))
        (dir (make-temp-file "rary-export" t))
        (rary-export-margin 10))
    (unwind-protect
        (with-current-buffer buf
          (let ((a (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50 :title "A"))
                (b (rary-add-node :id "b" :x 200 :y 0 :w 100 :h 50 :title "B")))
            (rary-add-edge a b :label "to b")
            (rary-group (list a) "Group <A>")
            (let ((files (mapcar #'file-name-nondirectory (rary-export-frames dir 2))))
              (should (equal (sort files #'string<)
                             (sort (list "board.png" "board.svg" "board.html"
                                         (concat "frame-1-group-a.png") "frame-1-group-a.svg")
                                   #'string<)))
              ;; The PNG has 2 pixels per world unit of the box with its margin.
              (let ((box (rary-export--box (rary-nodes))))
                (should (equal (rary-export-test--png-size (expand-file-name "board.png" dir))
                               (cons (* 2 (nth 2 box)) (* 2 (nth 3 box))))))
              (with-temp-buffer
                (insert-file-contents (expand-file-name "board.html" dir))
                (should (search-forward "<svg id=\"board\"" nil t))
                (should (search-forward "\"title\":\"Group <A>\"" nil t))
                (should-not (search-forward "<?xml" nil t))))))
      (kill-buffer buf)
      (delete-directory dir t))))

(ert-deftest rary-export-box-checks-the-format ()
  "An unknown format is an error of the module."
  (let ((buf (rary-board-create "*rary-export-test*")))
    (unwind-protect
        (with-current-buffer buf
          (should-error (rary-export-box "/tmp/x.gif" 'gif '(0 0 10 10))))
      (kill-buffer buf))))

(provide 'rary-export-test)

;;; rary-export-test.el ends here
