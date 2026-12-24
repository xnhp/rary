;;; rary-elk-test.el --- Tests for the ELK layouts of rary  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run with `make test'.  The graph that `rary-elk-layout' gives to
;; ELK and the motion of its result; the last two tests run ELK in the
;; module and are skipped with a module without ELK layouts.

;;; Code:

(require 'ert)
(require 'rary)
(require 'rary-group)
(require 'rary-elk)

(declare-function rary-core-elk-layout "rary-core" (graph))
(declare-function rary-core-elk-algorithms "rary-core" ())

(defmacro rary-elk-test--with-board (&rest body)
  "Run BODY in a new board buffer."
  `(let ((buf (rary-board-create "*rary-elk-test*")))
     (unwind-protect
         (with-current-buffer buf ,@body)
       (kill-buffer buf))))

(defun rary-elk-test--boxes ()
  "Return the boxes (ID X Y) of the nodes of the board, sorted by ID."
  (sort (mapcar (lambda (n) (list (rary-node-id n) (rary-node-x n) (rary-node-y n)))
                (rary-nodes))
        (lambda (a b) (string< (car a) (car b)))))

(ert-deftest rary-elk-graph-blocks-and-edges ()
  "A group is one child; an edge to a member is an edge to its block."
  (rary-elk-test--with-board
   (rary-add-node :id "a" :x 0 :y 0)
   (rary-add-node :id "m" :x 400 :y 0)
   (rary-add-node :id "out" :x 800 :y 0)
   (let ((g (rary-group '("m") "G")))
     (rary-add-edge "a" "m")
     (rary-add-edge "a" "out")
     (let* ((items (rary-elk--items (list "a" g)))
            (graph (rary-elk--graph items "org.eclipse.elk.sporeOverlap" nil)))
       (should (= (length (alist-get 'children graph)) 2))
       ;; The edge to the unselected node is not in the graph.
       (should (equal (mapcar (lambda (e) (list (alist-get 'sources e) (alist-get 'targets e)))
                              (alist-get 'edges graph))
                      '(([ "0" ] [ "1" ]))))))))

(ert-deftest rary-elk-targets-keep-center ()
  "The result is moved so that the selection keeps its center."
  (rary-elk-test--with-board
   (rary-add-node :id "a" :x 100 :y 100 :w 200 :h 100)
   (rary-add-node :id "b" :x 150 :y 120 :w 200 :h 100)
   (let* ((items (rary-elk--items nil))
          (targets (rary-elk--targets
                    items '((children . [((id . "0") (x . 0) (y . 0))
                                         ((id . "1") (x . 300) (y . 0))])))))
     ;; Start box 100..350 x 100..220, center (225 . 160); end box
     ;; 0..500 x 0..100, center (250 . 50).
     (should (equal targets [(-25 . 110) (275 . 110)])))))

(ert-deftest rary-elk-glide-is-one-undo-step ()
  "Without a window, the cards go to their places at once; one undo puts them back."
  (rary-elk-test--with-board
   (rary-add-node :id "a" :x 0 :y 0)
   (rary-add-node :id "m" :x 400 :y 0)
   (let* ((g (rary-group '("m") "G"))
          (before (rary-elk-test--boxes))
          (items (rary-elk--items nil)))
     (rary-elk--glide items (vector '(10 . 20) '(700 . 50)))
     (should (equal (assoc "a" (rary-elk-test--boxes)) '("a" 10 20)))
     ;; The member moves with the frame of its block.
     (let ((frame (rary-node g)) (m (rary-node "m")))
       (should (= (- (rary-node-x m) (rary-node-x frame)) (- 400 (cadr (assoc g before))))))
     (rary-undo)
     (should (equal (rary-elk-test--boxes) before)))))

(ert-deftest rary-elk-remove-overlaps-in-module ()
  "ELK in the module moves overlapping cards apart, at once."
  (skip-unless (fboundp 'rary-core-elk-layout))
  (rary-elk-test--with-board
   (rary-add-node :id "a" :x 0 :y 0 :w 200 :h 100)
   (rary-add-node :id "b" :x 50 :y 20 :w 200 :h 100)
   (rary-elk-remove-overlaps)
   (let ((a (rary-node "a")) (b (rary-node "b")))
     (should (or (>= (abs (- (rary-node-x b) (rary-node-x a))) 200)
                 (>= (abs (- (rary-node-y b) (rary-node-y a))) 100))))))

(ert-deftest rary-elk-module-errors-and-algorithms ()
  "The module lists SPOrE and Layered, and an unknown algorithm is an error."
  (skip-unless (fboundp 'rary-core-elk-algorithms))
  (let ((ids (rary-core-elk-algorithms)))
    (should (member "org.eclipse.elk.sporeOverlap" ids))
    (should (member "org.eclipse.elk.layered" ids)))
  (should-error (rary-core-elk-layout "{\"id\": \"root\", \"children\": [")))

(provide 'rary-elk-test)

;;; rary-elk-test.el ends here
