;;; rary-elk-test.el --- Tests for the ELK layouts of rary  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run with `make test'.  The graph that `rary-elk-layout' gives to
;; ELK and the motion of its result; two tests run ELK in the ELK
;; module rary-elk-core and are skipped when it is not built.  Then the keys
;; and the Layout submenu of the context menu.

;;; Code:

(require 'ert)
(require 'rary)
(require 'rary-group)
(require 'rary-elk)

(declare-function rary-elk-core-layout "rary-elk-core" (graph))
(declare-function rary-elk-core-algorithms "rary-elk-core" ())

(defun rary-elk-test--module-p ()
  "Load the ELK module and return non-nil, or return nil when it is not built."
  (ignore-error user-error
    (rary-elk--check-module)
    t))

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
  (skip-unless (rary-elk-test--module-p))
  (rary-elk-test--with-board
   (rary-add-node :id "a" :x 0 :y 0 :w 200 :h 100)
   (rary-add-node :id "b" :x 50 :y 20 :w 200 :h 100)
   (rary-elk-remove-overlaps)
   (let ((a (rary-node "a")) (b (rary-node "b")))
     (should (or (>= (abs (- (rary-node-x b) (rary-node-x a))) 200)
                 (>= (abs (- (rary-node-y b) (rary-node-y a))) 100))))))

(ert-deftest rary-elk-module-errors-and-algorithms ()
  "The module lists SPOrE and Layered, and an unknown algorithm is an error."
  (skip-unless (rary-elk-test--module-p))
  (let ((ids (rary-elk-core-algorithms)))
    (should (member "org.eclipse.elk.sporeOverlap" ids))
    (should (member "org.eclipse.elk.layered" ids)))
  (should-error (rary-elk-core-layout "{\"id\": \"root\", \"children\": [")))

(ert-deftest rary-elk-module-missing ()
  "Without the ELK module, a layout is a user error that names the build command."
  (let* ((dir (file-name-as-directory (make-temp-file "rary-elk-test" t)))
         (load-path (list dir)))
    (unwind-protect
        (should (string-match-p "rary-build-module"
                                (cadr (should-error (rary-elk--require 'rary-elk-test-no-module)
                                                    :type 'user-error))))
      (delete-directory dir t))))

(ert-deftest rary-elk-module-reload ()
  "A changed ELK library loads from a copy and rebinds the functions.
A library with the content of the loaded module reloads nothing."
  (skip-unless (rary-elk-test--module-p))
  (let ((file (locate-file rary--elk-module load-path (list module-file-suffix)))
        (fn (symbol-function 'rary-elk-core-layout))
        ;; A copy has the content of the loaded module: forget its checksum.
        (rary--elk-module-hash "other"))
    (should (rary--reload-elk-module file))
    (should-not (eq (symbol-function 'rary-elk-core-layout) fn))
    (should (equal rary--elk-module-hash (rary--file-hash file)))
    (should (member "org.eclipse.elk.layered" (rary-elk-core-algorithms)))
    (setq fn (symbol-function 'rary-elk-core-layout))
    (should-not (rary--reload-elk-module file))
    (should (eq (symbol-function 'rary-elk-core-layout) fn))))

;;; Menu and keys

(defconst rary-elk-test--commands
  '(rary-layout rary-elk-remove-overlaps rary-elk-layered rary-elk-pack rary-elk-layout)
  "The commands of the Layout submenu, in order.")

(defun rary-elk-test--layout-commands (menu)
  "Return the commands of the Layout submenu of MENU, or nil without one."
  (let (layout)
    (map-keymap (lambda (_key item)
                  (when (and (eq (car-safe item) 'menu-item) (equal (nth 1 item) "Layout"))
                    (setq layout (nth 2 item))))
                menu)
    (when layout
      (let (commands)
        (map-keymap (lambda (_key item)
                      (when (eq (car-safe item) 'menu-item)
                        (push (nth 2 item) commands)))
                    layout)
        (nreverse commands)))))

(ert-deftest rary-elk-keys ()
  "The board keys run the ELK layouts, and L still runs `rary-layout'."
  (should (eq (keymap-lookup rary-mode-map "O") #'rary-elk-remove-overlaps))
  (should (eq (keymap-lookup rary-mode-map "H") #'rary-elk-layered))
  (should (eq (keymap-lookup rary-mode-map "P") #'rary-elk-pack))
  (should (eq (keymap-lookup rary-mode-map "A") #'rary-elk-layout))
  (should (eq (keymap-lookup rary-mode-map "L") #'rary-layout))
  (should (eq (keymap-lookup rary-mode-map "G") #'rary-group)))

(ert-deftest rary-elk-context-menu ()
  "The Layout submenu replaces Lay out on the background and is on a multi-selection."
  (rary-elk-test--with-board
   (rary-add-node :id "a" :x 0 :y 0)
   (rary-add-node :id "b" :x 50 :y 20)
   (let ((menu (rary-context-menu nil 0 0)))
     (should (equal (rary-elk-test--layout-commands menu) rary-elk-test--commands))
     ;; The submenu is at the place of the Lay out item, which is gone.
     (should (equal (nth 2 (assq 'layout (cdr menu))) "Layout"))
     (let (names)
       (map-keymap (lambda (_key item)
                     (when (eq (car-safe item) 'menu-item) (push (nth 1 item) names)))
                   menu)
       (should-not (member "Lay out" names))))
   ;; One selected node: no Layout, which would lay out all nodes.
   (rary-select '("a"))
   (should-not (rary-elk-test--layout-commands (rary-context-menu '(node "a" body) 0 0)))
   (rary-select '("a" "b"))
   (should (equal (rary-elk-test--layout-commands (rary-context-menu '(node "a" body) 0 0))
                  rary-elk-test--commands))
   ;; An edge has no Layout.
   (should-not (rary-elk-test--layout-commands
                (rary-context-menu (list 'edge (rary-add-edge "a" "b")) 0 0)))))

(provide 'rary-elk-test)

;;; rary-elk-test.el ends here
