;;; rary-test.el --- Tests for rary  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run with `make test'.  The tests run in batch: no board is shown.

;;; Code:

(require 'ert)
(require 'rary)

(declare-function rary-core-hit "rary-core" (board x y tolerance))
(declare-function rary-core-text-height "rary-core" (board id))
(defvar rary-fx)
(declare-function rary-core-set-image-label-style "rary-core" (board style))
(declare-function rary-core-set-caption-style "rary-core" (board style))
(declare-function rary-core-set-popover-hover "rary-core" (board key))
(declare-function rary-core-set-popover "rary-core" (board popover))
(declare-function rary-core-set-hud-style "rary-core" (board outline width))
(declare-function rary-core-set-text-min-px "rary-core" (board px))
(declare-function rary-core-key-tracking-start "rary-core" ())
(declare-function rary-core-key-tracking-stop "rary-core" ())
(declare-function rary-core-keys-down "rary-core" ())
(declare-function rary-core-render "rary-core" (board canvas width height view-x view-y zoom))
(declare-function rary-core-set-toolbar "rary-core" (board toolbar))
(declare-function rary-core-put-nodes "rary-core" (board nodes))
(declare-function rary-core-remove-nodes "rary-core" (board ids))

(defmacro rary-test--with-board (&rest body)
  "Run BODY in a new board buffer, then kill the buffer."
  (declare (indent 0))
  `(let ((buf (rary-board-create "*rary-test*")))
     (unwind-protect
         (with-current-buffer buf ,@body)
       (kill-buffer buf))))

(defvar display-line-numbers-mode)

(ert-deftest rary-test-mode-no-line-numbers ()
  "A board shows no line numbers, also with the global mode on."
  (let ((global global-display-line-numbers-mode))
    (unwind-protect
        (progn
          (global-display-line-numbers-mode 1)
          (rary-test--with-board
            (should display-line-numbers-mode)
            (should-not display-line-numbers)))
      (global-display-line-numbers-mode (if global 1 -1)))))

(ert-deftest rary-test-node-add-update-delete ()
  (rary-test--with-board
    (should (equal (rary-add-node :id "a" :title "A" :text "body") "a"))
    (let ((n (rary-node "a")))
      (should (equal (list (rary-node-x n) (rary-node-y n) (rary-node-w n) (rary-node-h n))
                     '(0 0 220 110)))
      (should (eq (rary-node-format n) 'plain))
      (should (eq (rary-node-kind n) 'card)))
    (rary-update-node "a" :title "B" :color #xff0000 :data '(:k 1))
    (should (equal (rary-node-title (rary-node "a")) "B"))
    (should (equal (rary-node-data (rary-node "a")) '(:k 1)))
    (rary-move-node "a" 10 20)
    (should (equal (list (rary-node-x (rary-node "a")) (rary-node-y (rary-node "a"))) '(10 20)))
    (rary-add-node :id "b")
    (rary-raise-node "a")
    (should (equal (mapcar #'rary-node-id (rary-nodes)) '("b" "a")))
    (rary-delete-node "a")
    (should-not (rary-node "a"))
    (should (equal (mapcar #'rary-node-id (rary-nodes)) '("b")))
    ;; A bad value changes nothing.
    (should-error (rary-update-node "b" :title "ok" :x "bad") :type 'wrong-type-argument)
    (should (null (rary-node-title (rary-node "b"))))
    (should-error (rary-update-node "b" :nope 1))))

;; A late release on a board runs no global region command.
(ert-deftest rary-test-late-release-keys ()
  (dolist (key '([drag-mouse-1] [drag-mouse-2] [mouse-2] [mouse-3]))
    (should (eq (lookup-key rary-mode-map key) #'ignore))))

;; A reserved number is never in a generated ID; a lower one changes nothing.
(ert-deftest rary-test-reserve-ids ()
  (rary-test--with-board
    (should (equal (rary-add-node) "n1"))
    (rary-reserve-ids 10)
    (should (equal (rary-add-node) "n11"))
    (rary-reserve-ids 3)
    (should (equal (rary-add-node) "n12"))))

(ert-deftest rary-test-update-node-box ()
  "A change of the box goes to the module and keeps the text; undo is right."
  (rary-test--with-board
    (rary-add-node :id "a" :x 0 :y 0 :w 200 :h 50 :text "one two three four five six seven")
    (rary-add-node :id "b" :x 0 :y 400 :w 120 :h 50 :text "one two three four five six seven")
    (let ((s0 (rary-test--state)))
      (rary-update-node "a" :x 500 :y 10 :w 120 :data '(:k 1))
      (should (equal (aref (rary-core-hit rary--board 510 20 0) 1) "a"))
      (should-not (rary-core-hit rary--board 5 5 0))
      ;; The module text of "a" wraps as the same text at the same width.
      (should (= (rary-core-text-height rary--board "a") (rary-core-text-height rary--board "b")))
      (rary-undo)
      (should (equal (rary-test--state) s0))
      (should (equal (aref (rary-core-hit rary--board 5 5 0) 1) "a"))
      ;; Without undo, no step.
      (let ((undo rary--undo))
        (let ((rary-inhibit-undo t))
          (rary-update-node "a" :x 30 :h 80))
        (should (eq rary--undo undo))
        (should (equal (list (rary-node-x (rary-node "a")) (rary-node-h (rary-node "a"))) '(30 80))))
      ;; A change of the text sends the new text.
      (rary-update-node "a" :w 120 :text "one")
      (should (< (rary-core-text-height rary--board "a") (rary-core-text-height rary--board "b"))))))

(ert-deftest rary-test-edge-add-update-delete ()
  (rary-test--with-board
    (rary-add-node :id "a")
    (rary-add-node :id "b")
    (rary-add-node :id "c")
    (should (equal (rary-add-edge "a" "b" :id "ab" :label "L") "ab"))
    (should (eq (rary-edge-kind (rary-edge "ab")) 'arrow))
    (rary-update-edge "ab" :kind 'dashed)
    (should (eq (rary-edge-kind (rary-edge "ab")) 'dashed))
    (rary-add-edge "b" "c" :id "bc")
    (should (= (length (rary-edges)) 2))
    (should (equal (mapcar #'rary-edge-id (rary-node-edges "a")) '("ab")))
    (rary-delete-edge "bc")
    (should-not (rary-edge "bc"))
    (should-error (rary-add-edge "a" "zz"))
    (should-error (rary-delete-edge "bc"))))

(ert-deftest rary-test-delete-node-removes-edges ()
  (rary-test--with-board
    (rary-add-node :id "a")
    (rary-add-node :id "b")
    (rary-add-node :id "c")
    (rary-add-edge "a" "b" :id "ab")
    (rary-add-edge "c" "a" :id "ca")
    (rary-add-edge "b" "c" :id "bc")
    (rary-delete-node "a")
    (should (equal (mapcar #'rary-edge-id (rary-edges)) '("bc")))))

(ert-deftest rary-test-errors ()
  (rary-test--with-board
    (rary-add-node :id "a")
    (should-error (rary-add-node :id "a"))
    (should-error (rary-move-node "zz" 0 0))
    (should-error (rary-update-node "zz"))
    (should-error (rary-delete-node "zz"))
    (should-error (rary-select '("zz"))))
  (with-temp-buffer
    (should-error (rary-add-node) :type 'user-error)))

(ert-deftest rary-test-generated-ids ()
  (rary-test--with-board
    (rary-add-node :id "n2")
    (should (equal (rary-add-node) "n1"))
    (should (equal (rary-add-node) "n3"))
    (should (string-prefix-p "e" (rary-add-edge "n1" "n2")))))

(ert-deftest rary-test-selection ()
  (rary-test--with-board
    (let ((count 0))
      (add-hook 'rary-selection-changed-hook (lambda () (cl-incf count)) nil t)
      (rary-add-node :id "a")
      (rary-add-node :id "b")
      (rary-add-edge "a" "b" :id "ab")
      (rary-select '("a" "b") '("ab"))
      (should (equal (rary-selected-nodes) '("a" "b")))
      (should (equal (rary-selected-edges) '("ab")))
      (rary-select '("a" "b") '("ab"))
      (should (= count 1))
      (rary-delete-node "b")
      (should (equal (rary-selected-nodes) '("a")))
      (should (equal (rary-selected-edges) nil))
      (should (= count 3))
      (rary-select nil)
      (should (null (rary-selected-nodes))))))

(ert-deftest rary-test-change-hooks ()
  (rary-test--with-board
    (let (calls)
      (add-hook 'rary-change-functions (lambda (&rest args) (push args calls)) nil t)
      (rary-add-node :id "a")
      (rary-add-node :id "b")
      (rary-add-edge "a" "b" :id "ab")
      (rary-move-node "a" 1 1)
      (rary-update-edge "ab" :label "x")
      (rary-clear)
      (should (equal (nreverse calls)
                     '((add node "a") (add node "b") (add edge "ab")
                       (update node "a") (update edge "ab")
                       (delete edge "ab") (delete node "a") (delete node "b"))))
      (should (null (rary-nodes))))))

(ert-deftest rary-test-boards-are-independent ()
  (let ((a (rary-board-create))
        (b (rary-board-create)))
    (unwind-protect
        (progn
          (should-not (equal (buffer-name a) (buffer-name b)))
          (with-current-buffer a
            (rary-add-node :id "x" :x 0 :y 0))
          (with-current-buffer b
            (should-not (rary-node "x"))
            (should-not (rary-hit 10 10))
            (rary-add-node :id "x" :x 500 :y 500))
          (with-current-buffer a
            (should (equal (rary-hit 10 10) '(node "x" body)))
            (should (= (rary-node-x (rary-node "x")) 0))))
      (kill-buffer a)
      (kill-buffer b))))

(ert-deftest rary-test-kill-frees-board ()
  (let* ((buf (rary-board-create))
         (board (buffer-local-value 'rary--board buf)))
    (kill-buffer buf)
    (should-error (rary-core-hit board 0 0 1))))

(ert-deftest rary-test-view ()
  (rary-test--with-board
    (rary-set-view 1 2 100)
    (should (equal (rary-view) '(1.0 2.0 4.0)))
    (rary-set-view 0 0 0.001)
    (should (equal (rary-view) '(0.0 0.0 0.1)))
    (rary-set-view 100 50 2)
    (should (equal (rary-pixel-to-world 20 10) '(110.0 . 55.0)))
    (rary-fit-view)
    (should (equal (rary-view) '(0.0 0.0 1.0)))))

(ert-deftest rary-test-hit ()
  (rary-test--with-board
    (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50)
    (rary-add-node :id "b" :x 300 :y 0 :w 100 :h 50)
    (rary-add-edge "a" "b" :id "ab")
    (should (equal (rary-hit 10 10) '(node "a" body)))
    (should (equal (rary-hit 200 28) '(edge "ab")))
    (should-not (rary-hit 200 300))
    (rary-select '("a"))
    (should (equal (rary-hit 100 25) '(node "a" port)))
    (should (equal (rary-hit 95 45) '(node "a" resize)))))

(ert-deftest rary-test-fit-height-and-format ()
  (rary-test--with-board
    (rary-add-node :id "a" :title "T" :text (string-join (make-list 80 "word") " "))
    (rary-node-fit-height "a")
    (should (> (rary-node-h (rary-node "a")) 110))
    (rary-add-node :id "u" :text "a & <b>" :format 'unknown)
    (should (equal (rary-format-plain (rary-node "u")) "a &amp; &lt;b&gt;"))))

(ert-deftest rary-test-batch-redraw ()
  (rary-test--with-board
    (rary-add-node :id "a")
    (should rary--timer)
    (should-not (rary-redraw))
    (should-not rary--timer)
    (rary-add-node :id "b")
    ;; The timer runs and does not fail without a graphic window.
    (let ((end (+ (float-time) 10)))
      (while (and rary--timer (< (float-time) end))
        (accept-process-output nil 0.05)))
    (should-not rary--timer)
    ;; No window shows the board: it stays dirty until a window shows it.
    (should rary--dirty)
    (should (equal (rary-theme) rary--default-theme))))

(defun rary-test--state ()
  "Return a copy of the nodes in z-order and of the edges sorted by ID."
  (list (mapcar #'copy-rary-node (rary-nodes))
        (sort (mapcar #'copy-rary-edge (rary-edges))
              (lambda (a b) (string< (rary-edge-id a) (rary-edge-id b))))))

(ert-deftest rary-test-undo-redo ()
  (rary-test--with-board
    (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50 :title "A" :data '(:k 1))
    (rary-add-node :id "b" :x 300 :y 0 :w 100 :h 50 :color #x00ff00)
    (rary-add-node :id "c" :x 0 :y 300)
    (rary-add-edge "a" "b" :id "ab" :label "L" :kind 'dashed)
    (rary-add-edge "c" "a" :id "ca")
    (let ((s0 (rary-test--state))
          (calls 0))
      (add-hook 'rary-change-functions (lambda (&rest _) (cl-incf calls)) nil t)
      ;; Update, move and raise: one step each.
      (rary-update-node "a" :title "B" :w 150)
      (rary-move-node "b" 5 6)
      (rary-raise-node "a")
      (rary-update-edge "ab" :label "M")
      (rary-undo)
      (should (equal (rary-edge-label (rary-edge "ab")) "L"))
      (rary-undo)
      (should (equal (mapcar #'rary-node-id (rary-nodes)) '("a" "b" "c")))
      (rary-undo)
      (rary-undo)
      (should (equal (rary-test--state) s0))
      (should (> calls 4))
      ;; Redo all, then undo all again.
      (dotimes (_ 4) (rary-redo))
      (should (equal (rary-node-title (rary-node "a")) "B"))
      (should (equal (mapcar #'rary-node-id (rary-nodes)) '("b" "c" "a")))
      (should-error (rary-redo) :type 'user-error)
      (dotimes (_ 4) (rary-undo))
      (should (equal (rary-test--state) s0))
      ;; Delete a node in the middle of the z-order with its edges.
      (rary-delete-node "b")
      (should-not (rary-edge "ab"))
      (rary-undo)
      (should (equal (rary-test--state) s0))
      ;; The module has the node back at its place: "c" is above "b".
      (should (equal (rary-hit 310 10) '(node "b" body)))
      (rary-redo)
      (should-not (rary-node "b"))
      (rary-undo)
      ;; Undo of an add deletes the node.
      (rary-add-node :id "d")
      (rary-undo)
      (should-not (rary-node "d"))
      (should (equal (rary-test--state) s0)))))

(ert-deftest rary-test-undo-group-and-limit ()
  (rary-test--with-board
    (rary-add-node :id "a")
    (rary-add-node :id "b")
    (let ((s0 (rary-test--state)))
      (rary-undo-group
        (dotimes (i 50)
          (rary-move-node "a" i i)
          (rary-move-node "b" (- i) i))
        (rary-undo-group
          (rary-update-node "a" :title "T")))
      (should (equal (length rary--undo) 3))
      (rary-undo)
      (should (equal (rary-test--state) s0))
      ;; A new action clears the redo stack.
      (rary-move-node "a" 1 1)
      (should-error (rary-redo) :type 'user-error))
    (let ((rary-undo-limit 5))
      (dotimes (i 10) (rary-move-node "a" i 0))
      (should (= (length rary--undo) 5)))
    ;; Bulk mode and `rary-clear' do not record and empty the stacks.
    (let ((rary--bulk t))
      (rary-add-node :id "c"))
    (should (null rary--undo))
    (rary-move-node "a" 0 0)
    (rary-undo)
    (rary-clear)
    (should (null rary--undo))
    (should (null rary--redo))))

(ert-deftest rary-test-public-undo-calls ()
  (rary-test--with-board
    (should-not (rary-last-undo-step))
    (rary-add-node :id "a" :title "A")
    (rary-update-node "a" :title "B")
    ;; The last step stays the same object until the next change.
    (let ((step (rary-last-undo-step)))
      (should step)
      (should (eq (rary-last-undo-step) step))
      ;; An entry of the client is one step; undo applies it.
      (let (log)
        (rary-record-undo (list (lambda (x) (push x log)) 1))
        (should-not (eq (rary-last-undo-step) step))
        (rary-undo)
        (should (equal log '(1))))
      (should (eq (rary-last-undo-step) step))
      ;; In a group, the entry joins the step of the group.
      (rary-undo-group
        (rary-update-node "a" :title "C")
        (rary-record-undo (list #'ignore)))
      (should (= (length (rary-last-undo-step)) 2))
      ;; With `rary-inhibit-undo', nothing is recorded.
      (let ((last (rary-last-undo-step))
            (rary-inhibit-undo t))
        (rary-record-undo (list #'ignore))
        (should (eq (rary-last-undo-step) last))))))

(ert-deftest rary-test-delete-selection ()
  (rary-test--with-board
    (rary-add-node :id "a")
    (rary-add-node :id "b")
    (rary-add-node :id "c")
    (rary-add-edge "a" "b" :id "ab")
    (rary-add-edge "b" "c" :id "bc")
    (rary-add-edge "c" "a" :id "ca")
    (let ((s0 (rary-test--state)))
      (rary-select '("a") '("bc"))
      ;; An interactive call asks first; "no" deletes nothing.
      (cl-letf (((symbol-function 'y-or-n-p) #'ignore))
        (should-error (call-interactively #'rary-delete-selection) :type 'user-error))
      (should (equal (rary-test--state) s0))
      (cl-letf (((symbol-function 'y-or-n-p) #'always))
        (call-interactively #'rary-delete-selection))
      (should (equal (mapcar #'rary-node-id (rary-nodes)) '("b" "c")))
      (should (null (rary-edges)))
      (should (null (rary-selected-nodes)))
      (rary-undo)
      (should (equal (rary-test--state) s0)))))

(ert-deftest rary-test-link ()
  (rary-test--with-board
    (rary-add-node :id "a")
    (rary-add-node :id "b")
    (rary-select '("b" "a"))
    (let ((id (rary-link)))
      (should (equal (rary-edge-from (rary-edge id)) "b"))
      (should (equal (rary-edge-to (rary-edge id)) "a")))
    (should-not (rary-link))
    (should (= (length (rary-edges)) 1))
    (rary-select '("a"))
    (should-not (rary-link))))

(ert-deftest rary-test-toggle-and-order ()
  (should (equal (rary--toggle "b" '("a")) '("a" "b")))
  (should (equal (rary--toggle "a" '("a" "b")) '("b")))
  (rary-test--with-board
    (dolist (id '("a" "b" "c")) (rary-add-node :id id))
    (rary-select '("c" "a" "b" "a"))
    (should (equal (rary-selected-nodes) '("c" "a" "b")))
    (rary-select-all)
    (should (equal (rary-selected-nodes) '("a" "b" "c")))
    (rary-select-none)
    (should (null (rary-selected-nodes)))
    (rary-select-next)
    (should (equal (rary-selected-nodes) '("a")))
    (rary-select-previous)
    (should (equal (rary-selected-nodes) '("c")))
    (rary-select-next)
    (should (equal (rary-selected-nodes) '("a")))))

(ert-deftest rary-test-nearest ()
  (let* ((mk (lambda (id x y) (make-rary-node :id id :x x :y y :w 100 :h 50)))
         (o (funcall mk "o" 0 0))
         (r (funcall mk "r" 400 20))
         (r2 (funcall mk "r2" 200 150))
         (u (funcall mk "u" 30 -300))
         (far (funcall mk "far" 300 -290))
         (nodes (list o r r2 u far)))
    ;; "r2" is nearer than "r" but at 37 degrees: still in the cone.
    (should (eq (rary--nearest o nodes 'right) r2))
    (should (eq (rary--nearest o nodes 'up) u))
    ;; "far" is at 44 degrees above the right direction of "u".
    (should (eq (rary--nearest u nodes 'right) far))
    (should-not (rary--nearest o nodes 'left))
    (should-not (rary--nearest o (list o) 'down))))

(ert-deftest rary-test-nodes-in-rect ()
  (let ((nodes (list (make-rary-node :id "a" :x 0 :y 0 :w 100 :h 50)
                     (make-rary-node :id "b" :x 200 :y 0 :w 100 :h 50)
                     (make-rary-node :id "c" :x 0 :y 200 :w 100 :h 50))))
    (should (equal (rary--nodes-in-rect nodes 90 40 210 60) '("a" "b")))
    ;; Corners in any order.
    (should (equal (rary--nodes-in-rect nodes 210 60 90 40) '("a" "b")))
    (should (equal (rary--nodes-in-rect nodes -10 -10 5 300) '("a" "c")))
    (should-not (rary--nodes-in-rect nodes 120 60 180 190))))

(ert-deftest rary-test-new-node ()
  (rary-test--with-board
    (let ((id (rary-new-node 100 100)))
      (should (equal (rary-node-title (rary-node id)) "New node"))
      ;; The default function centers the node on the point.
      (should (= (rary-node-x (rary-node id)) -10))
      (should (equal (rary-selected-nodes) (list id)))
      (rary-undo)
      (should-not (rary-nodes)))
    (let ((rary-new-node-function
           (lambda (x y) (rary-add-node :id "custom" :x x :y y :kind 'text))))
      (should (equal (rary-new-node 5 6) "custom"))
      (should (eq (rary-node-kind (rary-node "custom")) 'text))
      (should (= (rary-node-x (rary-node "custom")) 5)))))

(ert-deftest rary-test-reveal-and-nudge ()
  (rary-test--with-board
    (rary-add-node :id "a" :x 1000 :y 500 :w 100 :h 50)
    (rary-set-view 0 0 1)
    ;; The canvas is 1 x 1 pixel in batch: the node is larger than the
    ;; view, so the view shows its top left with the margin.
    (rary-reveal-node "a")
    (should (equal (rary-view) '(980.0 480.0 1.0)))
    (rary-select '("a"))
    (rary-nudge 'left)
    (rary-nudge 'down)
    (should (equal (list (rary-node-x (rary-node "a")) (rary-node-y (rary-node "a")))
                   '(990 510)))))

(defun rary-test--item (menu key)
  "Return the menu item KEY of MENU: (menu-item NAME COMMAND . PROPS)."
  (cdr (assq key (cdr menu))))

(defun rary-test--keys (menu)
  "Return the item keys of MENU in order."
  (mapcar #'car (cl-remove-if-not #'consp (cdr menu))))

(defun rary-test--enabled (menu key)
  "Return the :enable value of the item KEY of MENU."
  (plist-get (nthcdr 3 (rary-test--item menu key)) :enable))

(defmacro rary-test--clean (&rest body)
  "Run BODY with an empty clipboard and kill ring, and no menu hook."
  (declare (indent 0))
  `(let ((rary--clipboard nil) (rary--paste-count 0) (kill-ring nil) (kill-ring-yank-pointer nil)
         (interprogram-cut-function nil) (interprogram-paste-function nil)
         (rary-context-menu-functions nil))
     ,@body))

(ert-deftest rary-test-context-menu ()
  (rary-test--clean
    (rary-test--with-board
      (rary-add-node :id "a" :color #xdcfce7)
      (rary-add-node :id "b")
      (rary-add-edge "a" "b" :id "ab" :kind 'line)
      ;; Node menu: Rename needs one selected node.
      (rary-select '("a" "b"))
      (let ((m (rary-context-menu '(node "a" body) 0 0)))
        (should (equal (rary-test--keys m)
                       '(rename link-new color sep-edit copy cut duplicate delete sep-order zoom-to raise)))
        (should-not (rary-test--enabled m 'rename))
        (dolist (k '(copy cut duplicate delete raise zoom-to))
          (should (rary-test--enabled m k)))
        (let ((colors (nth 2 (rary-test--item m 'color))))
          (should (equal (rary-test--keys colors)
                         (append (mapcar (lambda (c) (intern (car c))) rary-colors)
                                 '(Default custom))))
          (should (equal (plist-get (nthcdr 3 (rary-test--item colors 'Green)) :button)
                         '(:radio . t)))
          (should (equal (plist-get (nthcdr 3 (rary-test--item colors 'Blue)) :button)
                         '(:radio))))
        ;; The Gray item sets the color of all selected nodes.
        (funcall (nth 2 (rary-test--item (nth 2 (rary-test--item m 'color)) 'Gray)))
        (should (equal (mapcar #'rary-node-color (rary-nodes)) '(#xe5e7eb #xe5e7eb))))
      (rary-select '("a"))
      (should (rary-test--enabled (rary-context-menu '(node "a" body) 0 0) 'rename))
      ;; Edge menu.
      (rary-select nil '("ab"))
      (let* ((m (rary-context-menu '(edge "ab") 0 0))
             (kinds (nth 2 (rary-test--item m 'kind))))
        (should (equal (rary-test--keys m) '(edit-label kind color delete)))
        (should (rary-test--enabled m 'edit-label))
        (should (equal (rary-test--keys kinds) '(arrow line dashed flow step)))
        (should (equal (plist-get (nthcdr 3 (rary-test--item kinds 'line)) :button) '(:radio . t)))
        (funcall (nth 2 (rary-test--item kinds 'dashed)))
        (should (eq (rary-edge-kind (rary-edge "ab")) 'dashed)))
      ;; Background menu: no clipboard, no kill, no redo.
      (let ((m (rary-context-menu nil 10 20)))
        (should (equal (rary-test--keys m)
                       '(new-node paste paste-text sep-view select-all search fit-view layout minimap
                         appearance background undo redo)))
        (should-not (rary-test--enabled m 'paste))
        (should-not (rary-test--enabled m 'paste-text))
        (should (rary-test--enabled m 'undo))
        (should-not (rary-test--enabled m 'redo))
        ;; New node here: centered on the point.
        (funcall (nth 2 (rary-test--item m 'new-node)))
        (should (= (rary-node-x (rary-node (car (rary-selected-nodes)))) -100)))
      (rary-select '("a"))
      (rary-copy)
      (rary-undo)
      (let ((m (rary-context-menu nil 10 20)))
        (should (rary-test--enabled m 'paste))
        (should (rary-test--enabled m 'paste-text))
        (should (rary-test--enabled m 'redo))))))

(ert-deftest rary-test-context-menu-hook ()
  (rary-test--clean
    (rary-test--with-board
      (let* (args
             (rary-context-menu-functions
              (list (lambda (menu &rest rest)
                      (setq args rest)
                      (define-key-after menu [mine] '(menu-item "Mine" ignore))
                      menu))))
        (should (eq (car (last (rary-test--keys (rary-context-menu nil 5 6)))) 'mine))
        (should (equal args '(nil 5 6)))))))

(ert-deftest rary-test-set-color ()
  (rary-test--clean
    (rary-test--with-board
      (rary-add-node :id "a")
      (rary-add-node :id "b" :color #x111111)
      (rary-add-node :id "c")
      (rary-select '("a" "b"))
      (let ((steps (length rary--undo)))
        (rary-set-color #xfee2e2)
        (should (= (length rary--undo) (1+ steps))))
      (should (equal (mapcar #'rary-node-color (rary-nodes)) '(#xfee2e2 #xfee2e2 nil)))
      (rary-undo)
      (should (equal (mapcar #'rary-node-color (rary-nodes)) '(nil #x111111 nil)))
      (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "Gray")))
        (call-interactively #'rary-set-color))
      (should (= (rary-node-color (rary-node "a")) #xe5e7eb))
      (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "Default")))
        (call-interactively #'rary-set-color))
      (should-not (rary-node-color (rary-node "b")))
      (rary-select nil)
      (should-error (call-interactively #'rary-set-color) :type 'user-error))))

(defun rary-test--fill-copy ()
  "Add the nodes a, b and c with the edges ab and bc, and select a and b."
  (rary-add-node :id "a" :x 100 :y 50 :title "A" :text "body a" :data '(:k (1 2)))
  (rary-add-node :id "b" :x 400 :y 80 :title "B" :color #xdbeafe)
  (rary-add-node :id "c" :x 0 :y 300)
  (rary-add-edge "a" "b" :id "ab" :label "L" :kind 'dashed)
  (rary-add-edge "b" "c" :id "bc")
  (rary-select '("b" "a")))

(ert-deftest rary-test-copy-paste ()
  (rary-test--clean
    (rary-test--with-board
      (rary-test--fill-copy)
      (rary-copy)
      ;; The nodes are in z-order, only the edge between them is copied.
      (should (equal (mapcar #'car (car rary--clipboard)) '("a" "b")))
      (should (equal (mapcar (lambda (e) (list (car e) (cadr e))) (cdr rary--clipboard))
                     '(("a" "b"))))
      (should (equal (current-kill 0) "A\n\nbody a\n\nB"))
      (let ((s0 (rary-test--state))
            (ids (rary-paste)))
        (should (= (length ids) 2))
        (should-not (cl-intersection ids '("a" "b" "c") :test #'equal))
        (should (equal (rary-selected-nodes) ids))
        (let ((a2 (rary-node (car ids)))
              (b2 (rary-node (cadr ids))))
          (should (equal (list (rary-node-x a2) (rary-node-y a2)) '(124 74)))
          (should (equal (rary-node-title a2) "A"))
          (should (equal (rary-node-data a2) '(:k (1 2))))
          (should (= (rary-node-color b2) #xdbeafe))
          (let ((e (car (rary-node-edges (car ids)))))
            (should (equal (list (rary-edge-from e) (rary-edge-to e) (rary-edge-label e)
                                 (rary-edge-kind e))
                           (list (car ids) (cadr ids) "L" 'dashed)))))
        (should (= (length (rary-edges)) 3))
        ;; The second paste goes 24 units further.
        (should (= (rary-node-x (rary-node (car (rary-paste)))) 148))
        ;; Paste at a point: the top left of the group goes there.
        (let ((ids (rary-paste 1000 2000)))
          (should (equal (mapcar (lambda (id) (let ((n (rary-node id)))
                                                (list (rary-node-x n) (rary-node-y n))))
                                 ids)
                         '((1000 2000) (1300 2030)))))
        ;; One undo step for each paste.
        (dotimes (_ 3) (rary-undo))
        (should (equal (rary-test--state) s0))))))

(ert-deftest rary-test-cut-and-duplicate ()
  (rary-test--clean
    (rary-test--with-board
      (rary-test--fill-copy)
      (let ((s0 (rary-test--state)))
        (rary-cut)
        (should (equal (mapcar #'rary-node-id (rary-nodes)) '("c")))
        (should (null (rary-edges)))
        (rary-undo)
        (should (equal (rary-test--state) s0))
        (rary-paste)
        (should (= (length (rary-nodes)) 5)))
      ;; Duplicate: the clipboard and the kill ring stay.
      (rary-select '("c"))
      (let ((clip rary--clipboard)
            (kills (copy-sequence kill-ring))
            (ids (rary-duplicate)))
        (should (eq rary--clipboard clip))
        (should (equal kill-ring kills))
        (should (equal (rary-selected-nodes) ids))
        (should (equal (rary-node-y (rary-node (car ids))) 324)))
      (rary-select nil)
      (should-error (rary-duplicate) :type 'user-error))))

(ert-deftest rary-test-paste-between-boards ()
  (rary-test--clean
    (let ((other (rary-board-create)))
      (unwind-protect
          (progn
            (rary-test--with-board
              (rary-test--fill-copy)
              (rary-copy))
            (with-current-buffer other
              (rary-add-node :id "n1")
              (let ((ids (rary-paste)))
                (should (= (length ids) 2))
                (should-not (member "n1" ids))
                (should (equal (mapcar #'rary-node-title (rary-nodes)) '(nil "A" "B")))
                (should (= (length (rary-edges)) 1)))))
        (kill-buffer other)))))

(ert-deftest rary-test-paste-text-and-rename ()
  (rary-test--clean
    (rary-test--with-board
      (should-error (rary-paste) :type 'user-error)
      (kill-new "* Heading\ntext")
      (let ((n (rary-node (rary-paste-text 10 20))))
        (should (equal (list (rary-node-x n) (rary-node-y n) (rary-node-text n) (rary-node-format n))
                       '(10 20 "* Heading\ntext" org)))
        (should (equal (rary-selected-nodes) (list (rary-node-id n))))
        (rary-rename (rary-node-id n) "Renamed")
        (should (equal (rary-node-title n) "Renamed"))
        (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "Typed")))
          (call-interactively #'rary-rename)
          (should (equal (rary-node-title n) "Typed"))
          (let ((rary-rename-functions (list (lambda (_) (user-error "Refused")))))
            (should-error (call-interactively #'rary-rename) :type 'user-error))
          (rary-select nil)
          (should-error (call-interactively #'rary-rename) :type 'user-error))))))

(ert-deftest rary-test-raise-selection ()
  (rary-test--with-board
    (dolist (id '("a" "b" "c" "d")) (rary-add-node :id id))
    (rary-select '("c" "a"))
    (rary-raise-selection)
    (should (equal (mapcar #'rary-node-id (rary-nodes)) '("b" "d" "a" "c")))
    (rary-undo)
    (should (equal (mapcar #'rary-node-id (rary-nodes)) '("a" "b" "c" "d")))))

;;; Animation, minimap and layout

(defun rary-test--clock-p ()
  "Return non-nil when a rary animation timer is in `timer-list'."
  (cl-find #'rary--tick timer-list :key #'timer--function))

(defmacro rary-test--with-shown-board (&rest body)
  "Run BODY in a new board buffer shown in the selected window.
In batch, the selected window is on a visible frame, so the clock can run."
  (declare (indent 0))
  `(let ((buf (rary-board-create "*rary-test*"))
         (old (window-buffer)))
     (unwind-protect
         (progn (switch-to-buffer buf)
                ,@body)
       (switch-to-buffer old)
       (kill-buffer buf))))

(defun rary-test--frames (&optional seconds)
  "Let the timers run for SECONDS (default 0.1)."
  (let ((end (+ (float-time) (or seconds 0.1))))
    (while (< (float-time) end)
      (accept-process-output nil 0.01))))

(ert-deftest rary-test-tick-makes-no-redraw-timer ()
  "A change in an animation of the tick draws in the tick: no redraw timer."
  (rary-test--with-shown-board
    (rary-add-node :id "a")
    (rary-test--frames)
    (let* ((board (current-buffer))
           (other (rary-board-create "*rary-test-other*"))
           (made nil)
           (count (lambda (_time _repeat fn &rest args)
                    (when (eq fn #'rary--timer-redraw)
                      (push (car args) made)))))
      (rary-test--frames)
      (advice-add 'run-with-timer :before count)
      (unwind-protect
          (progn
            (rary--animate 'test (lambda (_now)
                                   (rary-move-node "a" 5 5)
                                   ;; Another board still gets its timer.
                                   (with-current-buffer other
                                     (rary-add-node :id "o"))
                                   nil))
            (rary--tick board)
            (should (equal (rary-node-x (rary-node "a")) 5))
            (should-not rary--dirty)
            (should (equal made (list other))))
        (advice-remove 'run-with-timer count)
        (kill-buffer other)))))

(ert-deftest rary-test-flow-clock ()
  (rary-test--with-shown-board
    (rary-add-node :id "a")
    (rary-add-node :id "b" :x 400)
    (rary-add-edge "a" "b" :id "ab")
    (rary-test--frames)
    ;; An idle board has no clock.
    (should-not (rary-test--clock-p))
    (rary-update-edge "ab" :kind 'flow)
    (should (rary-test--clock-p))
    (rary-test--frames)
    (should (rary-test--clock-p))
    ;; The clock stops when the last flow edge goes (after its leave fade).
    (rary-delete-edge "ab")
    (rary-test--frames 0.3)
    (should-not (rary-test--clock-p))
    (rary-add-edge "a" "b" :id "ab" :kind 'flow)
    (should (rary-test--clock-p))
    ;; A buried board has no clock.  Batch has no redisplay, so the
    ;; test calls the hook that redisplay calls when the board shows again.
    (switch-to-buffer (get-buffer-create "*rary-test-other*"))
    (rary-test--frames)
    (should-not (rary-test--clock-p))
    (switch-to-buffer buf)
    (rary--shown (selected-window))
    (should (rary-test--clock-p))
    (let ((rary-animate nil))
      (rary-test--frames)
      (should-not (rary-test--clock-p)))
    (rary--clock)
    (should (rary-test--clock-p))
    (kill-buffer "*rary-test-other*"))
  ;; The kill of the board cancels its clock.
  (should-not (rary-test--clock-p)))

(ert-deftest rary-test-spin-clock ()
  (rary-test--with-shown-board
    (rary-test--frames)
    (should-not (rary-test--clock-p))
    ;; A spinning toolbar button starts the clock, at `rary--spin-fps'.
    (rary-set-toolbar 'top '((:key run :spin t :color "#d97706")))
    (should (rary-test--clock-p))
    (rary-test--frames)
    (should (rary-test--clock-p))
    ;; The clock stops when the last spin stops, and when the toolbar goes.
    (rary-update-toolbar-button 'run :spin nil)
    (rary-test--frames)
    (should-not (rary-test--clock-p))
    (rary-update-toolbar-button 'run :spin t)
    (should (rary-test--clock-p))
    (rary-set-toolbar nil nil)
    (rary-test--frames)
    (should-not (rary-test--clock-p))
    ;; No clock when `rary-animate' is nil.
    (let ((rary-animate nil))
      (rary-set-toolbar 'top '((:key run :spin t)))
      (rary-test--frames)
      (should-not (rary-test--clock-p)))))

(ert-deftest rary-test-ease ()
  (should (eql (rary--ease 0) 0.0))
  (should (eql (rary--ease 1) 1.0))
  (should (eql (rary--ease 2) 1.0))
  (should (= (rary--ease 0.5) 0.5))
  (should (< (rary--ease 0.1) 0.1))
  (should (> (rary--ease 0.9) 0.9))
  (should (cl-loop for i from 1 to 100
                   always (<= (rary--ease (/ (1- i) 100.0)) (rary--ease (/ i 100.0)))))
  ;; A view animation ends exactly on the target.
  (rary-test--with-shown-board
    (rary-set-view 0 0 1)
    (rary-animate-view 123.25 -40.5 2.5 0.05)
    (should (assq 'view rary--anims))
    (rary-test--frames 0.15)
    (should-not rary--anims)
    (should (equal (rary-view) '(123.25 -40.5 2.5)))
    ;; Pan only, without a zoom change.
    (rary-animate-view 10 20 2.5 0.05)
    (rary-test--frames 0.15)
    (should (equal (rary-view) '(10.0 20.0 2.5)))
    ;; `rary-set-view' and an input stop the motion where it is.
    (rary-animate-view 1000 1000 1 10)
    (rary-test--frames 0.05)
    (rary--input)
    (should-not rary--anims)
    (should-not (equal (rary-view) '(1000.0 1000.0 1.0)))))

(ert-deftest rary-test-animate-off ()
  (rary-test--with-shown-board
    (let ((rary-animate nil)
          (alphas nil))
      (rary-animate-view 5 6 3 10)
      (should (equal (rary-view) '(5.0 6.0 3.0)))
      (should-not rary--anims)
      (rary-add-node :id "a")
      (cl-letf (((symbol-function 'rary-core-set-node-opacity)
                 (lambda (_board id alpha) (push (cons id alpha) alphas))))
        (rary-fade-node "a" 0 1 10))
      (should (equal (car alphas) '("a" . 1.0)))
      (should-not rary--anims)
      (rary-add-node :id "b")
      (rary-layout)
      (should-not rary--anims)
      (should-not (rary-test--overlap-p))
      (should-not (rary-test--clock-p)))))

(ert-deftest rary-test-fade-new-node ()
  (rary-test--with-shown-board
    (let* ((rary-fx nil)
           (id (rary-new-node 0 0)))
      (should (assoc (cons 'fade id) rary--anims))
      (rary-test--frames 0.3)
      (should-not rary--anims))))

(defun rary-test--overlap-p ()
  "Return the first two nodes that overlap, or nil."
  (cl-loop for (a . rest) on (rary-nodes)
           thereis (cl-loop for b in rest
                            thereis (and (< (rary-node-x a) (+ (rary-node-x b) (rary-node-w b)))
                                         (< (rary-node-x b) (+ (rary-node-x a) (rary-node-w a)))
                                         (< (rary-node-y a) (+ (rary-node-y b) (rary-node-h b)))
                                         (< (rary-node-y b) (+ (rary-node-y a) (rary-node-h a)))
                                         (list a b)))))

(defun rary-test--distance (a b)
  "Return the distance between the centers of nodes A and B (IDs)."
  (let ((a (rary-node a)) (b (rary-node b)))
    (sqrt (+ (expt (- (+ (rary-node-x a) (/ (rary-node-w a) 2.0))
                      (+ (rary-node-x b) (/ (rary-node-w b) 2.0)))
                   2)
             (expt (- (+ (rary-node-y a) (/ (rary-node-h a) 2.0))
                      (+ (rary-node-y b) (/ (rary-node-h b) 2.0)))
                   2)))))

(ert-deftest rary-test-layout ()
  (rary-test--with-board
    ;; 30 nodes on top of each other, in a chain.
    (dotimes (i 30)
      (rary-add-node :id (format "n%d" i) :x (* 7 (% i 3)) :y (* 5 (% i 4))
                     :w (+ 160 (* 10 (% i 5))) :h (+ 60 (* 20 (% i 3)))))
    (dotimes (i 29)
      (rary-add-edge (format "n%d" i) (format "n%d" (1+ i))))
    (let ((before (rary-test--state))
          (steps (length rary--undo)))
      (rary-layout)
      (should-not (rary-test--overlap-p))
      (should-not rary--anims)
      ;; Integer positions, and one undo step for the whole layout.
      (should (cl-every (lambda (n) (integerp (rary-node-x n))) (rary-nodes)))
      (should (= (length rary--undo) (1+ steps)))
      (rary-undo)
      (should (equal (rary-test--state) before))
      (rary-redo)
      (should-not (rary-test--overlap-p))))
  ;; Connected nodes end closer than unconnected nodes.
  (rary-test--with-board
    (rary-add-node :id "a" :x 0 :y 0)
    (rary-add-node :id "b" :x 900 :y 300)
    (rary-add-node :id "c" :x 300 :y 900)
    (rary-add-node :id "d" :x 1200 :y 1000)
    (rary-add-edge "a" "b")
    (rary-add-edge "c" "d")
    (rary-layout)
    (should (< (rary-test--distance "a" "b") (min (rary-test--distance "a" "c")
                                                  (rary-test--distance "b" "c"))))
    (should (< (rary-test--distance "c" "d") (min (rary-test--distance "b" "d")
                                                  (rary-test--distance "a" "d")))))
  ;; Only the given nodes move.
  (rary-test--with-board
    (rary-add-node :id "a" :x 0 :y 0)
    (rary-add-node :id "b" :x 10 :y 10)
    (rary-add-node :id "c" :x 20 :y 20)
    (rary-layout '("b" "c"))
    (should (equal (list (rary-node-x (rary-node "a")) (rary-node-y (rary-node "a"))) '(0 0)))
    (should-not (rary-test--overlap-p))))

(ert-deftest rary-test-layout-animated ()
  (rary-test--with-shown-board
    (dotimes (i 6)
      (rary-add-node :id (format "n%d" i) :x (* 5 i) :y 0))
    (let ((steps (length rary--undo)))
      (rary-layout)
      (should (assq 'layout rary--anims))
      (rary-test--frames 0.1)
      ;; An input stops the layout, keeps the positions, records one step.
      (let ((x (rary-node-x (rary-node "n5"))))
        (rary--input)
        (should-not (assq 'layout rary--anims))
        (should (= (length rary--undo) (1+ steps)))
        (should (= (rary-node-x (rary-node "n5")) (round x)))))))

(ert-deftest rary-test-minimap ()
  (rary-test--with-board
    (should-not rary--minimap)
    (rary-toggle-minimap)
    (should rary--minimap)
    (should-not rary--undo)
    (rary-toggle-minimap)
    (should-not rary--minimap)
    (let ((rary-minimap t))
      (with-current-buffer (rary-board-create "*rary-test-2*")
        (should rary--minimap)
        (kill-buffer)))
    ;; A stub of the module: the panel is the pixels 100..300, and a
    ;; pixel shows the world point 10 times its coordinates.
    (cl-letf (((symbol-function 'rary-core-minimap-hit)
               (lambda (_board px py)
                 (and (<= 100 px 300) (<= 100 py 300) (vector (* 10.0 px) (* 10.0 py))))))
      (should-not (rary--minimap-map 150 150))
      (rary-toggle-minimap)
      (should-not (rary--minimap-map 50 150))
      ;; The pointer off the canvas: no call of the module with nil.
      (should-not (rary--minimap-map nil nil))
      (rary--hover-update nil nil)
      (should (equal (rary--minimap-map 150 160) '(1500.0 1600.0 10.0)))
      ;; The right edge of the panel uses the pixel on the left.
      (should (equal (rary--minimap-map 300 160) '(3000.0 1600.0 10.0)))
      (rary-set-view 0 0 2)
      ;; The canvas is 1 x 1 pixel in batch: the center is at 0.5 pixel.
      (rary--minimap-center (rary--minimap-map 150 160) 0 0)
      (should (equal (rary-pixel-to-world 0.5 0.5) '(1500.0 . 1600.0)))
      ;; A drag of 3, -2 pixels keeps the map of the press.
      (rary--minimap-center (rary--minimap-map 150 160) 3 -2)
      (should (equal (rary-pixel-to-world 0.5 0.5) '(1530.0 . 1580.0)))
      (should (= (nth 2 (rary-view)) 2.0)))))

;;; Client API: images, backdrop, HUD, hover, drop, animations

(ert-deftest rary-test-image-node ()
  (rary-test--clean
    (rary-test--with-board
      (let ((real (symbol-function 'rary-core-set-node-image))
            calls)
        (cl-letf (((symbol-function 'rary-core-set-node-image)
                   (lambda (&rest args) (push (cdr args) calls) (apply real args))))
          (rary-add-node :id "a" :kind 'image :image "/no/a.svg" :tint #x112233 :flip t)
          (rary-add-node :id "b")
          (should (equal calls '(("a" "/no/a.svg" #x112233 t))))
          ;; A node without an image sends nothing, a change of an
          ;; other key sends nothing.
          (setq calls nil)
          (rary-update-node "b" :tint #x445566)
          (rary-update-node "a" :title "T")
          (should-not calls)
          (rary-update-node "a" :flip nil)
          (should (equal calls '(("a" "/no/a.svg" #x112233 nil))))
          ;; A removed image sends nil once.
          (setq calls nil)
          (rary-update-node "a" :image nil)
          (rary-update-node "a" :tint nil)
          (should (equal calls '(("a" nil #x112233 nil))))
          ;; Undo sends the old values.
          (setq calls nil)
          (rary-undo)
          (rary-undo)
          (rary-undo)
          (should (equal (nreverse calls) '(("a" "/no/a.svg" #x112233 nil)
                                            ("a" "/no/a.svg" #x112233 t))))
          ;; Copy and paste, delete and undo: the slots follow.
          (setq calls nil)
          (rary-select '("a"))
          (rary-copy)
          (let* ((id (car (rary-paste)))
                 (n (rary-node id)))
            (should (equal (list (rary-node-image n) (rary-node-tint n) (rary-node-flip n))
                           '("/no/a.svg" #x112233 t)))
            (should (equal calls (list (list id "/no/a.svg" #x112233 t))))
            (rary-delete-node "a")
            (setq calls nil)
            (rary-undo)
            (should (equal calls '(("a" "/no/a.svg" #x112233 t))))
            ;; A sync sends all images: the module needs them for new IDs.
            (setq calls nil)
            (rary--sync)
            (should (equal (sort (mapcar #'car calls) #'string<) (sort (list "a" id) #'string<))))))
      (should-error (rary-update-node "b" :image 3) :type 'wrong-type-argument)
      (should-error (rary-update-node "b" :flip 1) :type 'wrong-type-argument)
      (should-error (rary-update-node "b" :tint "red") :type 'wrong-type-argument))))

(ert-deftest rary-test-backdrop-and-hud ()
  (rary-test--with-board
    (let ((real-backdrop (symbol-function 'rary-core-set-backdrop))
          (real-hud (symbol-function 'rary-core-set-hud))
          (rects '((-1e6 0 1e6 500 #x87ceeb #xffffff) (0 500 100 600 #x00aa00 #x00aa00)))
          (items '(("Score" 0.5 10 center 14 nil) ("Left" 0.0 -10 left 12 #xff0000)))
          sent)
      (cl-letf (((symbol-function 'rary-core-set-backdrop)
                 (lambda (board v) (push v sent) (funcall real-backdrop board v)))
                ((symbol-function 'rary-core-set-hud)
                 (lambda (board v) (push v sent) (funcall real-hud board v))))
        (rary-set-backdrop rects)
        (should (equal rary--backdrop rects))
        (should (equal (car sent) [[-1e6 0 1e6 500 #x87ceeb #xffffff]
                                   [0 500 100 600 #x00aa00 #x00aa00]]))
        (rary-set-hud items)
        (should (equal rary--hud items))
        (should (equal (car sent) [["Score" 0.5 10 "center" 14 nil]
                                   ["Left" 0.0 -10 "left" 12 #xff0000]]))
        ;; A bad value sends nothing and changes nothing.
        (setq sent nil)
        (should-error (rary-set-backdrop '((0 0 1 1 nil #xffffff))))
        (should-error (rary-set-backdrop '((0 0 1 #xffffff #xffffff))))
        (should-error (rary-set-backdrop '((0 0 "1" 1 0 0))))
        (should-error (rary-set-backdrop [(0 0 1 1 0 0)]) :type 'wrong-type-argument)
        (should-error (rary-set-hud '(("x" 0.5 10 middle 14 nil))))
        (should-error (rary-set-hud '((x 0.5 10 left 14 nil))))
        (should-error (rary-set-hud '(("x" 0.5 10 left 14 "red"))))
        (should-error (rary-set-hud '(("x" 0.5 10 left 14 nil :size 20))))
        (should-error (rary-set-hud '((nil 0.5 10 left nil nil :image "sun.svg"))))
        (should-error (rary-set-hud '((nil 0.5 10 left nil nil :image "/tmp/sun.txt"))))
        (should-error (rary-set-hud '((nil 0.5 10 left nil nil :image "/tmp/sun.svg" :size 0))))
        (should-error (rary-set-hud '((nil 0.5 10 left nil nil :image "/tmp/sun.svg" :bad 1))))
        (should-error (rary-set-hud '((nil 0.5 10 left nil nil :image))))
        (should-not sent)
        (should (equal rary--backdrop rects))
        (should (equal rary--hud items))
        ;; An image item: the vector has TEXT "", the size in pixels (default 20) and the
        ;; file.  A missing file is no error.
        (let ((images '((nil 0.5 40 center nil nil :image "/tmp/rary-no-sun.svg")
                        ("Rain" 0.5 -10 right 12 #xff0000 :image "/tmp/rary-no-rain.PNG" :size 32))))
          (rary-set-hud images)
          (should (equal (car sent) [["" 0.5 40 "center" 20 nil "/tmp/rary-no-sun.svg"]
                                     ["" 0.5 -10 "right" 32 #xff0000 "/tmp/rary-no-rain.PNG"]]))
          (rary-set-hud items)
          (setq sent nil))
        ;; `rary-clear' keeps them, nil removes them.
        (rary-clear)
        (should (equal (list rary--backdrop rary--hud) (list rects items)))
        (rary-set-backdrop nil)
        (rary-set-hud nil)
        (should (equal sent '([] [])))
        (should-not (or rary--backdrop rary--hud))))))

(defun rary-test--posn (x y)
  "Return a mouse position at pixel X, Y of the selected window."
  (list (selected-window) nil (cons x y) 0 nil 1 nil nil nil nil))

(defun rary-test--drag (events)
  "Press the mouse button at the first position of EVENTS and drag.
EVENTS is a list of (X . Y).  The last position is the release."
  (let* ((start (rary-test--posn (caar events) (cdar events)))
         (queue (append (mapcar (lambda (xy) (list 'mouse-movement (rary-test--posn (car xy) (cdr xy))))
                                (butlast (cdr events)))
                        (let ((end (car (last events))))
                          (list (list (if (cdr events) 'drag-mouse-1 'mouse-1)
                                      start (rary-test--posn (car end) (cdr end))))))))
    (cl-letf (((symbol-function 'read-event) (lambda (&rest _) (pop queue))))
      (rary-mouse-down (list 'down-mouse-1 start)))))

(ert-deftest rary-test-drop-hook ()
  (rary-test--with-shown-board
    (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50)
    (rary-add-node :id "b" :x 300 :y 0 :w 100 :h 50)
    (let ((s0 (rary-test--state))
          drops)
      (add-hook 'rary-drop-functions
                (lambda (ids)
                  (push (list ids (rary-node-x (rary-node "a"))) drops)
                  (rary-update-node "a" :title "Dropped"))
                nil t)
      (rary-test--drag '((10 . 10) (30 . 20) (60 . 30) (60 . 30)))
      ;; The hook runs once, after the last move.
      (should (equal drops '((("a") 50.0))))
      (should (equal (rary-node-title (rary-node "a")) "Dropped"))
      ;; The change of the hook is in the undo step of the drag.
      (rary-undo)
      (should (equal (rary-test--state) s0))
      ;; A click does not run the hook.
      (setq drops nil)
      (rary-test--drag '((10 . 10) (10 . 10)))
      (should-not drops))))

(ert-deftest rary-test-hover ()
  (let (timer)
    (rary-test--with-board
      (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50)
      (rary-add-node :id "b" :x 300 :y 0 :w 100 :h 50)
      (rary-add-edge "a" "b" :id "ab")
      (should (eq (get-text-property (point-min) 'help-echo) #'rary--hover-echo))
      ;; Without a hook function, the board does not track the pointer.
      (should-not (rary--hover-echo (selected-window) nil 1))
      (let (calls)
        (add-hook 'rary-hover-functions (lambda (&rest args) (push args calls)) nil t)
        (rary--hover-update 10 10)
        (rary--hover-update 20 12)
        (rary--hover-update 200 28)
        (rary--hover-update 200 300)
        (rary--hover-update 210 310)
        (rary--hover-update 310 10)
        (rary--hover-update 320 20)
        (rary--hover-update nil nil)
        ;; One call for each change only.
        (should (equal (nreverse calls)
                       '(((node "a" body) 10 10) ((edge "ab") 200 28) (nil 200 300)
                         ((node "b" body) 310 10) (nil nil nil))))
        (should-not (rary-hovered))
        ;; A timer checks the pointer only while an element is hovered.
        (should-not rary--hover-timer)
        (rary--hover-update 10 10)
        (should (equal (rary-hovered) '(node "a" body)))
        (should (setq timer rary--hover-timer))
        ;; In batch, the pointer is not on the canvas.
        (rary--hover-check (current-buffer))
        (should-not (rary-hovered))
        (should-not rary--hover-timer)
        (should-not (memq timer timer-list))
        (rary--hover-update 10 10)
        (setq timer rary--hover-timer)))
    ;; The kill of the board cancels the timer.
    (should-not (memq timer timer-list))))

;; ERT tests below use `rary-core-hit' with a fixed answer: in batch,
;; no frame draws, so the module has no popover map.

(ert-deftest rary-test-decor ()
  (rary-test--with-board
    (let ((real (symbol-function 'rary-core-set-decor))
          (items '((back rect (0 0 100 50 8) (#xff0000 1.0) 1.0 over)
                   (back ellipse (50 50 20 10) (radial 50 50 20 #x000000 0.3 #x000000 0) 1 over)
                   (back path (0 0 10 0 10 10) (linear 0 0 10 0 #x00ff00 1 #x0000ff 0.5) 0.5 over)
                   (front line (0 -1e6 0 1e6 2) (#x3a3852 0.6) 1 over)
                   (front rect (-1e6 -1e6 0 1e6 0) (#x808080 0.4) 1 saturation)))
          sent)
      (cl-letf (((symbol-function 'rary-core-set-decor)
                 (lambda (board v) (prog1 (funcall real board v) (push v sent)))))
        (rary-set-decor items)
        (should (equal rary--decor items))
        (should (equal (car sent)
                       [["back" "rect" [0 0 100 50 8] [#xff0000 1.0] 1.0 "over"]
                        ["back" "ellipse" [50 50 20 10] ["radial" 50 50 20 #x000000 0.3 #x000000 0] 1 "over"]
                        ["back" "path" [0 0 10 0 10 10] ["linear" 0 0 10 0 #x00ff00 1 #x0000ff 0.5] 0.5 "over"]
                        ["front" "line" [0 -1e6 0 1e6 2] [#x3a3852 0.6] 1 "over"]
                        ["front" "rect" [-1e6 -1e6 0 1e6 0] [#x808080 0.4] 1 "saturation"]]))
        ;; A bad item changes nothing.  The module checks the numbers.
        (setq sent nil)
        (dolist (bad '((middle rect (0 0 1 1 0) (0 1) 1 over)
                       (back square (0 0 1 1 0) (0 1) 1 over)
                       (back rect (0 0 1 1 0) (0 1) 1 multiply)
                       (back rect (0 0 1 1 0) nil 1 over)
                       (back rect (0 0 1 1) (0 1) 1 over)
                       (back rect (0 0 1 1 -2) (0 1) 1 over)
                       (back path (0 0 1 1) (0 1) 1 over)
                       (back ellipse (0 0 1 1.0e+NaN) (0 1) 1 over)
                       (back rect (0 0 1 1 0) (0 1.5) 1 over)
                       (back rect (0 0 1 1 0) (0 1) 1.2 over)
                       (back rect (0 0 1 1 0) (radial 0 0 0 0 1 0 1) 1 over)
                       (back rect (0 0 1 1 0) (conic 0 0 1 0 1 0 1) 1 over)
                       (back rect (0 0 1 1 0) (linear 0 0 1 0 1 0) 1 over)
                       (back rect (0 0 1 1 0) (0 1) 1)))
          (should-error (rary-set-decor (list bad))))
        (should-error (rary-set-decor [(back rect (0 0 1 1 0) (0 1) 1 over)]) :type 'wrong-type-argument)
        (should-not sent)
        (should (equal rary--decor items))
        ;; `rary-clear' keeps it, nil removes it.
        (rary-clear)
        (should (equal rary--decor items))
        (rary-set-decor nil)
        (should (equal sent '([])))
        (should-not rary--decor)))))

(ert-deftest rary-test-popover ()
  (rary-test--with-board
    (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50)
    (let ((real (symbol-function 'rary-core-set-popover))
          (icon (expand-file-name "examples/assets/check.svg" rary--directory))
          sent)
      (cl-letf (((symbol-function 'rary-core-set-popover)
                 (lambda (board v) (prog1 (funcall real board v) (push v sent)))))
        (should-not (rary-popover))
        (should (eq (rary-show-popover "a" "Title" nil #xe8705e `((done . ,icon) (open . ,icon))) t))
        (should (equal (car sent) `["a" "Title" "" #xe8705e [["done" ,icon] ["open" ,icon]]]))
        (should (equal (rary-popover) "a"))
        ;; A button can have a TIP: a vector of three elements.
        (should (eq (rary-show-popover "a" "Title" nil #xe8705e `((done ,icon "Mark as done") (open . ,icon))) t))
        (should (equal (car sent) `["a" "Title" "" #xe8705e [["done" ,icon "Mark as done"] ["open" ,icon]]]))
        ;; A file that cannot be read gives nil, and the popover shows.
        (should-not (rary-show-popover "a" "T" "S" #x000000 '((x . "/no/icon.svg"))))
        (should (equal (rary-popover) "a"))
        (setq sent nil)
        (dolist (bad (list (list "" "T" "S" 0 nil) (list "a" 'T "S" 0 nil) (list "a" "T" "S" nil nil)
                           (list "a" "T" "S" 0 '(("done" . "/x.svg"))) (list "a" "T" "S" 0 '((done . nil)))
                           (list "a" "T" "S" 0 '((done "/x.svg" tip))) (list "a" "T" "S" 0 '((done "/x.svg" "Tip" "more")))))
          (should-error (apply #'rary-show-popover bad)))
        (should-not sent)
        (rary-hide-popover)
        (rary-hide-popover)
        (should (equal sent '(nil)))
        (should-not (rary-popover))))
    ;; The module answers ["popover" ID KEY]: KEY is a symbol, or nil outside the buttons.
    (let ((answer ["popover" "a" "done"]))
      (cl-letf (((symbol-function 'rary-core-hit) (lambda (&rest _) answer)))
        (should (equal (rary-hit 10 10) '(popover "a" done)))
        (should (eq (rary--pointer-at 10 10) 'hand))
        (setq answer ["popover" "a" ""])
        (should (equal (rary-hit 10 10) '(popover "a" nil)))
        (should (eq (rary--pointer-at 10 10) 'arrow))))
    ;; A selected image node has no port and no resize handle.
    (rary-add-node :id "i" :x 200 :y 0 :w 100 :h 50 :kind 'image)
    (rary-select '("i"))
    (should (equal (rary-hit 300 25) '(node "i" body)))
    (should (equal (rary-hit 299 49) '(node "i" body)))
    (should (eq (rary--pointer-at 299 49) 'hand))))

(ert-deftest rary-test-popover-click-and-hover ()
  (rary-test--with-shown-board
    (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50)
    (rary-select '("a"))
    (let ((answer ["popover" "a" "done"])
          (s0 (rary-test--state))
          clicks hovers)
      (add-hook 'rary-popover-functions (lambda (id key) (push (list id key) clicks)) nil t)
      (add-hook 'rary-hover-functions (lambda (hit &rest _) (push hit hovers)) nil t)
      (cl-letf (((symbol-function 'rary-core-hit) (lambda (&rest _) answer)))
        ;; A click on a button runs the hook and changes nothing else.
        (rary-test--drag '((10 . 10) (10 . 10)))
        (should (equal clicks '(("a" done))))
        (should (equal (rary-selected-nodes) '("a")))
        (should (equal (rary-view) '(0.0 0.0 1.0)))
        (should (equal (rary-test--state) s0))
        ;; A drag from a button and a click on the body do nothing.
        (setq clicks nil)
        (rary-test--drag '((10 . 10) (40 . 30) (60 . 30)))
        (setq answer ["popover" "a" ""])
        (rary-test--drag '((10 . 10) (10 . 10)))
        (should-not clicks)
        (should (equal (rary-view) '(0.0 0.0 1.0)))
        (should (equal (rary-selected-nodes) '("a")))
        ;; The hover gives the popover with its key.
        (setq answer ["popover" "a" "open"])
        (rary--hover-update 10 10)
        (should (equal hovers '((popover "a" open))))
        (should (equal (rary-hovered) '(popover "a" open)))
        (rary--hover-update nil nil)))))

(ert-deftest rary-test-popover-hover-key ()
  (rary-test--with-shown-board
    (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50)
    (let ((icon (expand-file-name "examples/assets/check.svg" rary--directory))
          (answer ["popover" "a" "done"])
          sent)
      (rary-show-popover "a" "T" nil #xe8705e `((done ,icon "Mark as done")))
      (cl-letf (((symbol-function 'rary-core-hit) (lambda (&rest _) answer))
                ((symbol-function 'rary-core-set-popover-hover)
                 (lambda (_board key) (push key sent))))
        ;; Without a hover function, a board with a popover tracks the
        ;; pointer: the hovered key goes to the module and the board draws again.
        (setq rary--dirty nil)
        (cl-letf (((symbol-function 'rary--pointer-xy) (lambda () '(10 . 10))))
          (should-not (rary--hover-echo (selected-window) nil 1)))
        (should (equal sent '("done")))
        (should rary--dirty)
        ;; The same key again sends nothing.  The rest of the card sends nil.
        (rary--hover-update 12 10)
        (should (equal sent '("done")))
        (setq answer ["popover" "a" ""])
        (rary--hover-update 14 10)
        (should (equal sent '(nil "done")))
        (rary--hover-update 15 10)
        (should (equal sent '(nil "done")))
        ;; A hide of the popover sends nil and forgets the key.
        (setq answer ["popover" "a" "done"])
        (rary--hover-update 10 10)
        (rary-hide-popover)
        (should (equal sent '(nil "done" nil "done")))
        (should-not rary--popover-hover)
        (rary--hover-update nil nil)))
    ;; The module accepts the two forms of a button, and a hover key.
    (let ((icon (expand-file-name "examples/assets/check.svg" rary--directory)))
      (should (rary-core-set-popover rary--board `["a" "T" "" 0 [["done" ,icon "Tip"] ["open" ,icon]]]))
      (should-error (rary-core-set-popover rary--board `["a" "T" "" 0 [["done" ,icon "Tip" "x"]]]))
      (should-not (rary-core-set-popover-hover rary--board "done"))
      (should-not (rary-core-set-popover-hover rary--board nil)))))

(ert-deftest rary-test-toolbar ()
  (rary-test--with-board
    ;; The toolbar of the client alone (test/rary-look-test.el has the appearance button).
    (setq-local rary-appearance-button nil)
    (let ((real (symbol-function 'rary-core-set-toolbar))
          (icon (expand-file-name "examples/assets/check.svg" rary--directory))
          sent)
      (cl-letf (((symbol-function 'rary-core-set-toolbar)
                 (lambda (board v) (prog1 (funcall real board v) (push v sent)))))
        (should-not (rary-toolbar))
        (should (eq (rary-set-toolbar 'top `((:key cal :icon ,icon :tip "Calendar (j)" :state on)
                                             nil
                                             (:key mail :badge "3" :progress 0.6)
                                             (:key off :state off)))
                    t))
        (should (equal (car sent)
                       `["top" [["cal" ,icon "Calendar (j)" "on" "" nil]
                                ["" nil "" "normal" "" nil]
                                ["mail" nil "" "normal" "3" 0.6]
                                ["off" nil "" "off" "" nil]]]))
        (should (eq (car (rary-toolbar)) 'top))
        ;; One button changes, the others stay.
        (should (eq (rary-update-toolbar-button 'mail :badge "4" :progress nil) t))
        (should (equal (car sent)
                       `["top" [["cal" ,icon "Calendar (j)" "on" "" nil]
                                ["" nil "" "normal" "" nil]
                                ["mail" nil "" "normal" "4" nil]
                                ["off" nil "" "off" "" nil]]]))
        (should (equal (nth 2 (cadr (rary-toolbar))) '(:key mail :badge "4" :progress nil)))
        ;; :color and :spin add two elements to the vector of the button.
        (should (eq (rary-update-toolbar-button 'mail :color "#16a34a" :spin t) t))
        (should (equal (aref (aref (car sent) 1) 2) ["mail" nil "" "normal" "4" nil #x16a34a t]))
        (should (eq (rary-update-toolbar-button 'mail :spin nil) t))
        (should (equal (aref (aref (car sent) 1) 2) ["mail" nil "" "normal" "4" nil #x16a34a nil]))
        (should (eq (rary-update-toolbar-button 'mail :color nil) t))
        (should (equal (aref (aref (car sent) 1) 2) ["mail" nil "" "normal" "4" nil]))
        ;; A file that cannot be read gives nil, and the toolbar shows.
        (should-not (rary-update-toolbar-button 'cal :icon "/no/icon.svg"))
        (should (equal (aref (aref (aref (car sent) 1) 0) 1) "/no/icon.svg"))
        ;; A bad value sends nothing and changes nothing.
        (setq sent nil)
        (let ((tb (rary-toolbar)))
          (dolist (bad '((middle ((:key a)))
                         (top [(:key a)])
                         (top ((:key "a")))
                         (top ((:key a :state pressed)))
                         (top ((:key a :progress 1.5)))
                         (top ((:key a :progress "half")))
                         (top ((:key a :badge 3)))
                         (top ((:key a :icon icon)))
                         (top ((:key a :color 1)))
                         (top ((:key a :color "#zzzzzz")))
                         (top ((:key a :color "16a34a")))
                         (top ((:key a :spin 1)))
                         (top ((:key a :tip)))))
            (should-error (apply #'rary-set-toolbar bad)))
          (should-error (rary-update-toolbar-button 'nope :badge "1"))
          (should-error (rary-update-toolbar-button nil :badge "1"))
          (should-error (rary-update-toolbar-button 'mail :key 'other))
          (should-error (rary-update-toolbar-button 'mail :state 'pressed))
          (should-not sent)
          (should (equal (rary-toolbar) tb)))
        ;; `rary-clear' keeps it, nil removes it.
        (rary-clear)
        (should (rary-toolbar))
        (should (eq (rary-set-toolbar nil nil) t))
        (should (equal sent '(nil)))
        (should-not (rary-toolbar))
        (should-error (rary-update-toolbar-button 'mail :badge "1"))))
    ;; The module answers ["toolbar" KEY]: KEY is a symbol, or nil on the rest of the bar.
    (let ((answer ["toolbar" "cal"]))
      (cl-letf (((symbol-function 'rary-core-hit) (lambda (&rest _) answer)))
        (should (equal (rary-hit 10 10) '(toolbar cal)))
        (should (eq (rary--pointer-at 10 10) 'hand))
        (setq answer ["toolbar" ""])
        (should (equal (rary-hit 10 10) '(toolbar nil)))
        (should (eq (rary--pointer-at 10 10) 'arrow))))))

(ert-deftest rary-test-toolbar-module-hit ()
  ;; The module hit: nothing before the first frame, then the bar and its buttons.
  (skip-unless (fboundp 'rary-core-render))
  (rary-test--with-board
    (rary-set-toolbar 'top-left '((:key a) (:key b :state off)))
    (should-not (rary-hit 30 30))
    (let ((canvas (list 'image :type 'canvas :id 'rary-test-toolbar :data-width 300 :data-height 200)))
      (rary-core-render rary--board canvas 300 200 0 0 1)
      ;; The bar is at 8, 8; button a from 12 to 48, button b from 50 to 86.
      (should (equal (rary-hit 30 30) '(toolbar a)))
      (should (equal (rary-hit 68 30) '(toolbar nil)))
      (should-not (rary-hit 150 150))
      ;; The module checks the vectors, and a bad one changes nothing.
      (dolist (bad '(["middle" []] ["top"] ["top" [["a" nil "" "pressed" "" nil]]]
                     ["top" [["a" nil "" "on" "" 2]]] ["top" [["a" nil "" "on" ""]]]
                     ["top" [[a nil "" "on" "" nil]]]))
        (should-error (rary-core-set-toolbar rary--board bad)))
      (rary-core-render rary--board canvas 300 200 0 0 1)
      (should (equal (rary-hit 30 30) '(toolbar a)))
      ;; The bulk node functions: an unknown ID or a bad vector changes nothing.
      (should (= (rary-core-put-nodes rary--board [["p" 100 100 50 50 "" "" "card" nil]
                                                   ["q" 200 100 50 50 "" "" "card" nil]])
                 2))
      (should-error (rary-core-put-nodes rary--board [["r" 0 0 1 1 "" "" "card" nil] ["s" 0 0]]))
      (should-error (rary-core-remove-nodes rary--board ["p" "zz"]))
      (rary-core-render rary--board canvas 300 200 0 0 1)
      (should (equal (rary-core-hit rary--board 120 120 0) ["node" "p" "body"]))
      (should-not (rary-core-hit rary--board 0.5 0.5 0))
      (should (= (rary-core-remove-nodes rary--board ["p" "q"]) 2))
      (should-not (rary-core-hit rary--board 120 120 0)))))

(ert-deftest rary-test-toolbar-click-and-hover ()
  (rary-test--with-shown-board
    (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50)
    (rary-select '("a"))
    (rary-set-toolbar 'top '((:key cal :tip "Calendar (j)")))
    (let ((answer ["toolbar" "cal"])
          (s0 (rary-test--state))
          (undo rary--undo)
          clicks hovers sent)
      (add-hook 'rary-toolbar-functions (lambda (key) (push key clicks)) nil t)
      (cl-letf (((symbol-function 'rary-core-hit) (lambda (&rest _) answer))
                ((symbol-function 'rary-core-set-toolbar-hover)
                 (lambda (_board key) (push key sent))))
        ;; A click on a button runs the hook and changes nothing else.
        (rary-test--drag '((10 . 10) (10 . 10)))
        (should (equal clicks '(cal)))
        (should (equal (rary-selected-nodes) '("a")))
        (should (equal (rary-view) '(0.0 0.0 1.0)))
        (should (equal (rary-test--state) s0))
        (should (eq rary--undo undo))
        ;; A drag from a button and a click on the rest of the bar do nothing.
        (setq clicks nil)
        (rary-test--drag '((10 . 10) (40 . 30) (60 . 30)))
        (setq answer ["toolbar" ""])
        (rary-test--drag '((10 . 10) (10 . 10)))
        (should-not clicks)
        (should (equal (rary-view) '(0.0 0.0 1.0)))
        (should (equal (rary-selected-nodes) '("a")))
        ;; Without a hover function, the toolbar tracks the pointer: the
        ;; hovered key goes to the module and the board draws again.
        (setq answer ["toolbar" "cal"])
        (setq rary--dirty nil)
        (cl-letf (((symbol-function 'rary--pointer-xy) (lambda () '(10 . 10))))
          (should-not (rary--hover-echo (selected-window) nil 1)))
        (should (equal sent '("cal")))
        (should rary--dirty)
        (should (equal (rary-hovered) '(toolbar cal)))
        ;; The same key again sends nothing.  The rest of the bar sends nil.
        (rary--hover-update 12 10)
        (should (equal sent '("cal")))
        (setq answer ["toolbar" ""])
        (rary--hover-update 14 10)
        (should (equal sent '(nil "cal")))
        ;; The hover hook gets the toolbar with its key.
        (add-hook 'rary-hover-functions (lambda (hit &rest _) (push hit hovers)) nil t)
        (setq answer ["toolbar" "cal"])
        (rary--hover-update 10 10)
        (should (equal hovers '((toolbar cal))))
        (should (equal sent '("cal" nil "cal")))
        (rary--hover-update nil nil)
        (should (equal sent '(nil "cal" nil "cal")))))))

(ert-deftest rary-test-add-delete-nodes ()
  (rary-test--with-board
    (rary-add-node :id "a" :x 0 :y 0)
    (rary-add-node :id "b" :x 300 :y 0)
    (rary-add-node :id "c" :x 600 :y 0)
    (let ((s0 (rary-test--state))
          (sent 0)
          calls)
      (add-hook 'rary-change-functions (lambda (&rest args) (push args calls)) nil t)
      (cl-letf* ((put (symbol-function 'rary-core-put-nodes))
                 ((symbol-function 'rary-core-put-nodes)
                  (lambda (&rest args) (cl-incf sent) (apply put args))))
        (should (equal (rary-add-nodes '((:id "x" :x 10 :title "X") (:x 20) (:id "y" :kind image)))
                       (list "x" (concat "n" (number-to-string rary--counter)) "y")))
        (should (= sent 1)))
      ;; One hook call with all IDs, the nodes on top in their order.
      (let ((ids (caddr (car calls))))
        (should (equal calls `((add-many node ,ids))))
        (should (equal (mapcar #'rary-node-id (last (rary-nodes) 3)) ids)))
      (should (equal (rary-node-title (rary-node "x")) "X"))
      (should (eq (rary-node-kind (rary-node "y")) 'image))
      ;; One undo step removes all of them.
      (rary-undo)
      (should (equal (rary-test--state) s0))
      (rary-redo)
      (should (= (length (rary-nodes)) 6))
      (rary-undo)
      ;; A bad plist or a duplicate ID adds nothing.
      (setq calls nil)
      (should-error (rary-add-nodes '((:id "p") (:id "q" :x "bad"))))
      (should-error (rary-add-nodes '((:id "p") (:id "p"))))
      (should-error (rary-add-nodes '((:id "a"))))
      (should-error (rary-add-nodes [(:id "p")]) :type 'wrong-type-argument)
      (should (equal (rary-test--state) s0))
      (should-not calls)
      ;; A delete takes the edges, and its undo puts all back in the z-order.
      (rary-add-edge "a" "b" :id "ab" :label "L")
      (rary-add-edge "b" "c" :id "bc")
      (rary-add-edge "a" "c" :id "ac")
      (rary-select '("a" "b") '("ac"))
      (let ((s1 (rary-test--state))
            (deleted nil))
        (add-hook 'rary-delete-functions (lambda (type id) (push (list type id) deleted)) nil t)
        (setq calls nil)
        (rary-delete-nodes '("c" "a" "c"))
        (should (equal (mapcar #'rary-node-id (rary-nodes)) '("b")))
        (should-not (rary-edges))
        (should (equal (rary-selected-nodes) '("b")))
        (should-not (rary-selected-edges))
        (should (equal (length deleted) 5))
        (should (equal (sort (mapcar #'cadr (cl-remove 'node deleted :key #'car)) #'string<)
                       '("ab" "ac" "bc")))
        (should (equal (length calls) 2))
        (should (equal (car calls) '(delete-many node ("c" "a"))))
        (should (equal (car (cadr calls)) 'delete-many))
        (should (equal (sort (copy-sequence (nth 2 (cadr calls))) #'string<) '("ab" "ac" "bc")))
        ;; The module has the nodes no more.
        (should-not (rary-hit 650 50))
        (should (equal (rary-hit 350 50) '(node "b" body)))
        (rary-undo)
        (should (equal (rary-test--state) s1))
        (should (equal (rary-hit 650 50) '(node "c" body)))
        (rary-redo)
        (should (equal (mapcar #'rary-node-id (rary-nodes)) '("b")))
        (rary-undo)
        (should (equal (rary-test--state) s1))
        ;; A node in the middle of the z-order goes back to its place.
        (rary-delete-nodes '("b"))
        (rary-undo)
        (should (equal (rary-test--state) s1))
        (should (equal (rary-hit 350 50) '(node "b" body)))
        ;; An unknown ID deletes nothing.
        (should-error (rary-delete-nodes '("a" "zz")))
        (should (equal (rary-test--state) s1))))))

(ert-deftest rary-test-inhibit-change-hooks ()
  (rary-test--with-board
    (let (calls)
      (add-hook 'rary-change-functions (lambda (&rest args) (push args calls)) nil t)
      (let ((rary-inhibit-change-hooks t))
        (rary-add-node :id "a")
        (rary-add-nodes '((:id "b") (:id "c")))
        (rary-move-node "a" 5 5)
        (rary-update-node "a" :title "A")
        (rary-raise-node "b")
        (rary-add-edge "a" "b" :id "ab")
        (rary-delete-node "c")
        (rary-delete-nodes '("b"))
        (rary-add-node :id "d")
        (rary-clear))
      (should-not calls)
      ;; The changes still record undo.
      (let ((rary-inhibit-change-hooks t))
        (rary-add-node :id "a")
        (rary-move-node "a" 5 5))
      (rary-undo)
      (should (equal (rary-node-x (rary-node "a")) 0))
      ;; The undo and this move run outside the binding.
      (rary-move-node "a" 1 1)
      (should (equal calls '((update node "a") (update node "a")))))))

(ert-deftest rary-test-add-delete-nodes-speed ()
  ;; 300 image nodes in and out in less than 15 ms, the image files read.
  (rary-test--with-board
    (let* ((file (expand-file-name "examples/assets/person.svg" rary--directory))
           (plists (cl-loop for i below 300
                            collect (list :id (format "s%d" i) :x (* 60 i) :y 0 :w 40 :h 80
                                          :kind 'image :image file :tint #x6b86b8 :title "Task")))
           (ids (mapcar (lambda (p) (plist-get p :id)) plists)))
      (dotimes (i 50)
        (rary-add-node :id (format "base%d" i) :x (* 220 i) :y 400))
      ;; `make test' loads the source: measure the compiled code.
      (mapc #'byte-compile '(rary-add-nodes rary-delete-nodes rary--set rary--plist rary--node-vector
                             rary-format-plain rary--send rary--send-image rary--record
                             rary--changed rary--schedule rary--set-selection rary--new-id))
      ;; The first round reads the image file.  The best of 3 rounds
      ;; leaves out a garbage collection and the load of the machine.
      (rary-delete-nodes (rary-add-nodes plists))
      (let ((ms (cl-loop repeat 3
                         minimize (progn
                                    (garbage-collect)
                                    (let ((start (float-time)))
                                      (rary-add-nodes plists)
                                      (rary-delete-nodes ids)
                                      (* 1000 (- (float-time) start)))))))
        (message "300 image nodes added and deleted in %.1f ms" ms)
        (should (< ms 15)))
      (should (= (length (rary-nodes)) 50)))))

(ert-deftest rary-test-run-animation ()
  (rary-test--with-shown-board
    (let ((frames 0)
          state)
      (rary-run-animation 'mine (lambda (now)
                                  (cond ((null now) (setq state 'stopped) nil)
                                        ((= now 1.0e+INF) (setq state 'ended) nil)
                                        (t (cl-incf frames) t))))
      (should (assoc 'mine rary--anims))
      (rary-test--frames 0.05)
      (should (> frames 0))
      ;; A mouse movement is not an input: the view motion goes on.
      (rary-animate-view 100 100 1 10)
      (let ((last-input-event (list 'mouse-movement (rary-test--posn 1 1))))
        (rary--input))
      (should (assq 'view rary--anims))
      (rary-stop-animation 'mine t)
      (should (eq state 'ended))
      (should-not (assoc 'mine rary--anims))
      ;; Keys are compared with `equal'.
      (rary-run-animation (cons 'my "key") (lambda (now) (if now t (setq state 'stopped) nil)))
      (rary-stop-animation (cons 'my "key"))
      (should (eq state 'stopped))
      (should-not (assoc (cons 'my "key") rary--anims)))))

(ert-deftest rary-test-edit-edge-label ()
  (rary-test--with-board
    (rary-add-node :id "a")
    (rary-add-node :id "b")
    (rary-add-edge "a" "b" :id "ab" :label "old")
    (rary-select nil '("ab"))
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) " new label ")))
      (rary-edit-edge-label))
    (should (equal (rary-edge-label (rary-edge "ab")) "new label"))
    (dolist (answer '("" "   "))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) answer)))
        (rary-edit-edge-label))
      (should-not (rary-edge-label (rary-edge "ab"))))))

(ert-deftest rary-test-hover-pointer ()
  (rary-test--with-board
    (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50)
    (rary-add-node :id "b" :x 300 :y 0 :w 100 :h 50)
    (rary-add-edge "a" "b" :id "ab")
    (rary-select '("a"))
    ;; Each hit kind gives its shape.
    (should (eq (rary--pointer-at 10 10) 'hand))
    (should (eq (rary--pointer-at 100 25) 'hand))
    (should (eq (rary--pointer-at 95 45) 'hdrag))
    (should (eq (rary--pointer-at 200 28) 'hand))
    (should (eq (rary--pointer-at 200 300) 'arrow))
    ;; No movement event reaches the command loop: no command runs, so
    ;; `pre-command-hook' (animations, the film) does not run for a movement.
    (should-not track-mouse)
    (should-not (lookup-key rary-mode-map [mouse-movement]))
    ;; The canvas character calls `rary--hover-echo' at each movement.
    (should (eq (get-text-property (point-min) 'help-echo) #'rary--hover-echo))
    (should (eq (get-text-property (point-min) 'pointer) 'arrow))
    (let ((win (selected-window))
          (xy '(10 . 10))
          (redraws 0)
          (anim (cons 'view #'ignore))
          (modified (buffer-modified-p)))
      (set-window-buffer win (current-buffer))
      (redisplay)
      (setq rary--dirty nil)
      (push anim rary--anims)
      (cl-letf (((symbol-function 'rary--pointer-xy) (lambda () xy))
                ((symbol-function 'rary-redraw) (lambda () (cl-incf redraws))))
        (dolist (case '(((10 . 10) . hand) ((95 . 45) . hdrag) ((200 . 300) . arrow)
                        ((200 . 28) . hand)))
          (setq xy (car case))
          (should-not (rary--hover-echo win nil 1))
          (should (eq (get-text-property (point-min) 'pointer) (cdr case))))
        ;; During a drag the shape of the press stays.
        (setq xy '(200 . 300))
        (let ((track-mouse t))
          (rary--hover-echo win nil 1))
        (should (eq (get-text-property (point-min) 'pointer) 'hand))
        ;; Off the canvas, the shape stays.
        (setq xy nil)
        (rary--hover-echo win nil 1)
        (should (eq (get-text-property (point-min) 'pointer) 'hand)))
      ;; A hover never draws, never marks the buffer and never stops an animation.
      (should (= redraws 0))
      (should-not rary--dirty)
      (should (eq (buffer-modified-p) modified))
      (should (memq anim rary--anims))
      (setq rary--anims (delq anim rary--anims)))))

;;; Client API: styles, captions, theme

(ert-deftest rary-test-styles ()
  (rary-test--with-board
    (let ((real-label (symbol-function 'rary-core-set-image-label-style))
          (real-hud (symbol-function 'rary-core-set-hud-style))
          (real-min (symbol-function 'rary-core-set-text-min-px))
          sent)
      (cl-letf (((symbol-function 'rary-core-set-image-label-style)
                 (lambda (board v) (push v sent) (funcall real-label board v)))
                ((symbol-function 'rary-core-set-hud-style)
                 (lambda (board o w) (push (list o w) sent) (funcall real-hud board o w)))
                ((symbol-function 'rary-core-set-text-min-px)
                 (lambda (board px) (push px sent) (funcall real-min board px))))
        ;; Image labels: the plist becomes [MODE COLOR OUTLINE SIZE].
        (rary-set-image-label-style :mode 'text :color #xf1efe9 :outline #x3a3852 :size 11)
        (should (equal (car sent) ["text" #xf1efe9 #x3a3852 11 nil]))
        (should (equal rary--image-label-style '(:mode text :color #xf1efe9 :outline #x3a3852 :size 11)))
        ;; :screen: a size on the screen, the fifth element.
        (rary-set-image-label-style :mode 'text :size 11 :screen 'yes)
        (should (equal (car sent) ["text" nil nil 11 t]))
        (rary-set-image-label-style)
        (should (equal (car sent) ["pill" nil nil nil nil]))
        (should-not rary--image-label-style)
        ;; HUD outline and text size.
        (rary-set-hud-style nil nil)
        (should (equal (car sent) '(nil nil)))
        (rary-set-hud-style #x112233 1.5)
        (should (equal (car sent) '(#x112233 1.5)))
        (should (equal rary--hud-style '(#x112233 1.5)))
        (rary-set-text-min-px 4)
        (should (equal (car sent) 4))
        (should (equal rary--text-min-px 4))
        ;; A bad value sends nothing and changes nothing.
        (setq sent nil)
        (should-error (rary-set-image-label-style :mode 'box))
        (should-error (rary-set-image-label-style :mode 'text :color "red"))
        (should-error (rary-set-image-label-style :outline -1))
        (should-error (rary-set-image-label-style :size 0))
        (should-error (rary-set-image-label-style :weight 600))
        (should-error (rary-set-image-label-style :mode))
        (should-error (rary-set-hud-style "white" 3) :type 'wrong-type-argument)
        (should-error (rary-set-hud-style nil -1))
        (should-error (rary-set-text-min-px 'small))
        (should-error (rary-set-text-min-px 101))
        (should-not sent)
        (should (equal (list rary--image-label-style rary--hud-style rary--text-min-px)
                       '(nil (#x112233 1.5) 4)))
        ;; The module checks its own arguments.  A style of 4 elements stays valid.
        (should-not (rary-core-set-image-label-style rary--board ["text" nil nil 11]))
        (should-error (rary-core-set-image-label-style rary--board ["text" nil nil 11 t 1]))
        (should-error (rary-core-set-image-label-style rary--board ["text" nil nil]))
        (should-error (rary-core-set-image-label-style rary--board ["bold" nil nil nil]))
        (should-error (rary-core-set-hud-style rary--board nil 101))
        (should-error (rary-core-set-text-min-px rary--board -1))))))

(ert-deftest rary-test-caption-style ()
  (rary-test--with-board
    (let ((real (symbol-function 'rary-core-set-caption-style))
          sent)
      (cl-letf (((symbol-function 'rary-core-set-caption-style)
                 (lambda (board v) (push v sent) (funcall real board v))))
        (setq rary--dirty nil)
        (rary-set-caption-style :screen t)
        (should (equal sent '([t])))
        (should (equal rary--caption-style '(:screen t)))
        (should rary--dirty)
        (rary-set-caption-style)
        (should (equal (car sent) [nil]))
        (should-not rary--caption-style)
        ;; A bad key sends nothing and changes nothing.
        (setq sent nil)
        (should-error (rary-set-caption-style :size 10))
        (should-error (rary-set-caption-style :screen))
        (should-not sent)
        (should-not rary--caption-style)
        ;; The module checks its own argument.
        (should-error (rary-core-set-caption-style rary--board []))
        (should-error (rary-core-set-caption-style rary--board [t t]))))))

(ert-deftest rary-test-caption ()
  (rary-test--with-board
    (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50)
    (rary-add-node :id "b" :x 300 :y 0 :w 100 :h 50)
    ;; A caption on top of "a", and one alone.
    (rary-add-node :id "c" :x 0 :y 0 :w 100 :h 50 :kind 'caption :text "9 h")
    (rary-add-node :id "d" :x 150 :y 200 :w 100 :h 50 :kind 'caption :text "10 h")
    (should (equal (aref (rary--node-vector (rary-node "c")) 7) "caption"))
    ;; The hit test skips it: the node below, or nothing.
    (should (equal (rary-hit 10 10) '(node "a" body)))
    (should-not (rary-hit 200 225))
    (should (eq (rary--pointer-at 200 225) 'arrow))
    ;; The selection and the keyboard navigation skip it.
    (should (equal (mapcar #'rary-node-id (rary--selectable-nodes)) '("a" "b")))
    (rary-select-all)
    (should (equal (rary-selected-nodes) '("a" "b")))
    (rary-select nil)
    (rary-select-next)
    (rary-select-next)
    (should (equal (rary-selected-nodes) '("b")))
    (rary-select-next)
    (should (equal (rary-selected-nodes) '("a")))
    (rary-select-previous)
    (should (equal (rary-selected-nodes) '("b")))
    (rary-select '("a"))
    (rary-select-toward 'down)
    (should (equal (rary-selected-nodes) '("a")))
    (rary-select-toward 'right)
    (should (equal (rary-selected-nodes) '("b")))
    ;; The layout does not move it.
    (should (equal (mapcar (lambda (c) (rary-node-id (car c))) (rary--layout-nodes nil)) '("a" "b")))))

(ert-deftest rary-test-refresh-theme ()
  (rary-test--with-board
    (let ((theme [#x101010 #x202020 #x303030 #xf0f0f0 #xe0e0e0 #x808080 #xf3b847 "Sans 9"])
          sent)
      (setq-local rary-theme-function (lambda () theme))
      (setq rary--dirty nil)
      (cl-letf (((symbol-function 'rary-core-set-theme) (lambda (_board v) (push v sent))))
        (rary-refresh-theme)
        (should (equal sent (list theme)))
        (should rary--dirty)
        ;; The old private name stays.
        (rary--send-theme)
        (should (equal sent (list theme theme))))
      (with-temp-buffer
        (should-error (rary-refresh-theme) :type 'user-error)))))

(ert-deftest rary-test-format-loads-rary-text ()
  ;; A board that shows an `org' node loads `rary-text', so the node is
  ;; not raw markup.  Run in a new Emacs: this one has `rary-text' already.
  (with-temp-buffer
    (should (zerop (call-process
                    (expand-file-name invocation-name invocation-directory) nil t nil
                    "-Q" "--batch" "-L" rary--directory "-l" "rary" "--eval"
                    "(with-current-buffer (rary-board-create)
                       (prin1 (featurep 'rary-text))
                       (rary-add-node :id \"a\" :format 'org :text \"*bold*\")
                       (prin1 (list (featurep 'rary-text) (aref (rary--node-vector (rary-node \"a\")) 6))))")))
    (should (string-search "nil(t \"<b>bold</b>" (buffer-string)))))

;;; Keys held down

(defmacro rary-test--with-fake-keys (start &rest body)
  "Run BODY with a fake key module.  START is the result of its start.
In BODY, `calls' is the list of the module calls, the last one first."
  (declare (indent 1))
  `(let ((calls nil)
         (window-system 'pgtk)
         (rary--key-clients 0)
         (rary-key-tracking-p nil))
     (cl-letf (((symbol-function 'rary-core-key-tracking-start)
                (lambda () (push 'start calls) ,start))
               ((symbol-function 'rary-core-key-tracking-stop)
                (lambda () (push 'stop calls) nil))
               ((symbol-function 'rary-core-keys-down)
                (lambda () (list "Right" "space"))))
       ,@body)))

(ert-deftest rary-test-key-tracking-clients ()
  (rary-test--with-fake-keys t
    (should-not (rary-keys-down))
    (should (rary-key-tracking-start))
    (should (rary-key-tracking-start))
    (should rary-key-tracking-p)
    (should (equal (rary-keys-down) '("Right" "space")))
    (should (rary-key-down-p "space"))
    (should-not (rary-key-down-p "Left"))
    ;; The first stop keeps the tracking for the other client.
    (rary-key-tracking-stop)
    (should rary-key-tracking-p)
    (should-not (memq 'stop calls))
    (rary-key-tracking-stop)
    (should-not rary-key-tracking-p)
    (should-not (rary-keys-down))
    (should (equal calls '(stop start start)))
    ;; A stop without a client does nothing.
    (rary-key-tracking-stop)
    (should (= rary--key-clients 0))
    (should (equal calls '(stop start start)))))

(ert-deftest rary-test-key-tracking-not-possible ()
  (rary-test--with-fake-keys nil
    (should-not (rary-key-tracking-start))
    (should (= rary--key-clients 0))
    (should-not rary-key-tracking-p))
  (rary-test--with-fake-keys t
    (let ((window-system 'x))
      (should-not (rary-key-tracking-start))
      (should-not calls))))

(ert-deftest rary-test-key-tracking-module-batch ()
  ;; In batch, GTK has no widget: the module installs nothing.
  (skip-unless (fboundp 'rary-core-key-tracking-start))
  (should-not (rary-core-key-tracking-start))
  (should-not (rary-core-keys-down))
  (rary-core-key-tracking-stop))

(ert-deftest rary-test-hidden-board-draws-when-shown ()
  (let ((buf (rary-board-create "*rary-test*"))
        (old (window-buffer)))
    (unwind-protect
        (with-current-buffer buf
          ;; A change while no window shows the board, as a theme change.
          (rary-add-node :id "a")
          (rary-redraw)
          (should rary--dirty)
          (should (memq #'rary--shown window-buffer-change-functions))
          (switch-to-buffer buf)
          ;; Batch runs no window change functions: run the hook of the board.
          (run-hook-with-args 'window-buffer-change-functions (selected-window))
          (should-not rary--dirty))
      (switch-to-buffer old)
      (kill-buffer buf))))

;;; Text face, footer, callbacks that change the buffer

(ert-deftest rary-test-text-face ()
  ;; The theme vector takes the family and height of `rary-text-face', and
  ;; a change sends the new font at once, so the fitted heights follow it.
  (make-face 'rary-test--small)
  (set-face-attribute 'rary-test--small nil :family "Rary Test Sans" :height 100)
  (make-face 'rary-test--big)
  (set-face-attribute 'rary-test--big nil :family "Rary Test Serif" :height 200)
  (cl-letf (((symbol-function 'display-graphic-p) #'always)
            ((symbol-function 'face-background) (lambda (&rest _) "#ffffff"))
            ((symbol-function 'face-foreground) (lambda (&rest _) "#000000"))
            ;; In batch, the frame has no colors: read the hex digits.
            ((symbol-function 'color-name-to-rgb)
             (lambda (name &rest _)
               (let ((n (/ (1- (length name)) 3)))
                 (mapcar (lambda (i) (/ (string-to-number (substring name (+ 1 (* i n)) (+ 1 (* (1+ i) n))) 16)
                                        (1- (expt 16.0 n))))
                         '(0 1 2))))))
    (rary-test--with-board
      (rary-add-node :id "a" :w 200 :text "Some words for a body text of a few lines in a card.")
      (let ((set-theme (symbol-function 'rary-core-set-theme))
            sent)
        (cl-letf (((symbol-function 'rary-core-set-theme)
                   (lambda (b v) (push (aref v 7) sent) (funcall set-theme b v))))
          (setq-local rary-text-face 'rary-test--small)
          (should (equal (car sent) "Rary Test Sans 10"))
          (should (equal (aref (rary-theme) 7) "Rary Test Sans 10"))
          (rary-node-fit-height "a")
          (let ((small (rary-node-h (rary-node "a"))))
            (setq-local rary-text-face 'rary-test--big)
            (should (equal (car sent) "Rary Test Serif 20"))
            (rary-node-fit-height "a")
            (should (> (rary-node-h (rary-node "a")) small)))
          (should (eq (default-value 'rary-text-face) 'default))
          ;; A face with no height, as `variable-pitch': the height of `default'.
          (make-face 'rary-test--family)
          (set-face-attribute 'rary-test--family nil :family "Rary Test Mono")
          (setq-local rary-text-face 'rary-test--family)
          (should (equal (car sent) (format "Rary Test Mono %g" (/ (face-attribute 'default :height) 10.0))))
          ;; A change of the default value goes to the boards with no local value.
          (kill-local-variable 'rary-text-face)
          (setq sent nil)
          (unwind-protect
              (progn (setq-default rary-text-face 'rary-test--small)
                     (should (equal (car sent) "Rary Test Sans 10")))
            (setq-default rary-text-face 'default)))))))

(ert-deftest rary-test-footer ()
  (rary-test--with-board
    (let ((put (symbol-function 'rary-core-put-node))
          (footer "opus · 38 s · $0.04")
          vectors)
      (cl-letf (((symbol-function 'rary-core-put-node)
                 (lambda (b v) (push v vectors) (funcall put b v))))
        (rary-add-node :id "a" :w 200 :title "A" :text "Body text" :footer footer)
        (should (equal (rary-node-footer (rary-node "a")) footer))
        (should (equal (aref (car vectors) 9) footer))
        (rary-node-fit-height "a")
        (let ((with (rary-node-h (rary-node "a"))))
          (rary-update-node "a" :footer nil)
          (should-not (rary-node-footer (rary-node "a")))
          (should (equal (aref (car vectors) 9) ""))
          (rary-node-fit-height "a")
          (should (< (rary-node-h (rary-node "a")) with))
          ;; Undo puts the footer back.
          (rary-undo)
          (rary-undo)
          (should (equal (rary-node-footer (rary-node "a")) footer))
          (should (equal (aref (car vectors) 9) footer)))
        (should-error (rary-update-node "a" :footer 3) :type 'wrong-type-argument)))))

(ert-deftest rary-test-title-prefix ()
  (rary-test--with-board
    (let ((put (symbol-function 'rary-core-put-node))
          vectors)
      (cl-letf (((symbol-function 'rary-core-put-node)
                 (lambda (b v) (push v vectors) (funcall put b v))))
        ;; Without a prefix, the vector keeps its ten elements.
        (rary-add-node :id "a" :w 200 :title "Disposal saves")
        (should (= (length (car vectors)) 10))
        (should-not (rary-node-title-prefix (rary-node "a")))
        (rary-update-node "a" :title-prefix "silver-crow")
        (should (equal (rary-node-title-prefix (rary-node "a")) "silver-crow"))
        (should (= (length (car vectors)) 11))
        (should (equal (aref (car vectors) 10) "silver-crow"))
        (should (equal (rary--search-matches "silver") '("a")))
        (rary-update-node "a" :title-prefix nil)
        (should (= (length (car vectors)) 10))
        ;; Undo puts the prefix back.
        (rary-undo)
        (should (equal (rary-node-title-prefix (rary-node "a")) "silver-crow"))
        (should (equal (aref (car vectors) 10) "silver-crow"))
        (rary-add-node :id "b" :title "B" :title-prefix "keen-delta")
        (should (equal (aref (car vectors) 10) "keen-delta"))
        (should-error (rary-update-node "a" :title-prefix 3) :type 'wrong-type-argument)))))

(ert-deftest rary-test-callback-selects-other-window ()
  ;; A button callback that selects a window of another buffer: the rest
  ;; of the mouse handler runs in the board (toko.el issue 1).
  (rary-test--with-shown-board
    (rary-add-node :id "a" :x 0 :y 0 :title "A")
    (rary-select '("a"))
    (let* ((board (current-buffer))
           (other (get-buffer-create "*rary-test-other*"))
           (open (lambda (&rest _) (select-window (split-window)) (switch-to-buffer other)))
           (rary-action-bar-functions (list open))
           (rary-toolbar-functions (list open))
           (rary-popover-functions (list open))
           (rary-board-title-functions (list open))
           (posn (rary-test--posn 5 5))
           hit)
      (unwind-protect
          (dolist (h '((actions "a" view) (toolbar mail) (popover "a" open) (title)))
            (setq hit h)
            (cl-letf (((symbol-function 'rary-hit) (lambda (&rest _) hit))
                      ((symbol-function 'read-event) (lambda (&rest _) (list 'mouse-1 posn posn))))
              (rary-mouse-down (list 'down-mouse-1 posn)))
            (should (eq (window-buffer (selected-window)) other))
            (delete-window)
            (set-buffer board)
            (should (eq (window-buffer (selected-window)) board))
            (should (equal (rary-selected-nodes) '("a")))
            (should (zerop rary--depth)))
        (delete-other-windows))
      ;; The context menu: an item that selects another window.  The
      ;; menu is the last form of the command.
      (unwind-protect
          (cl-letf (((symbol-function 'rary-hit) (lambda (&rest _) '(node "a" body)))
                    ((symbol-function 'popup-menu) open))
            (rary-context-menu-open (list 'down-mouse-3 posn))
            (should (eq (window-buffer (selected-window)) other)))
        (delete-other-windows)
        (switch-to-buffer board)
        (kill-buffer other))
      (should (equal (rary-selected-nodes) '("a"))))))

;;; Screen transition

(declare-function rary-core-set-veil "rary-core" (board veil))

(defmacro rary-test--veils (var &rest body)
  "Run BODY with the veils sent to the module pushed on VAR."
  (declare (indent 1))
  `(let ((real (symbol-function 'rary-core-set-veil)))
     (cl-letf (((symbol-function 'rary-core-set-veil)
                (lambda (board veil) (push veil ,var) (funcall real board veil))))
       ,@body)))

(ert-deftest rary-test-transition-args ()
  (rary-test--with-board
    (dolist (bad '((wipe) (iris :color 3) (iris :color "no-such-color") (iris :close -1) (fade :open "1")
                   (iris :x 1) (iris :x2 1 :y2 "2") (iris :midpoint 3) (fade :done "f") (iris :foo 1) (iris :x)))
      (should-error (apply #'rary-run-transition bad)))
    (should-not (rary-transition-active-p))
    ;; Nothing to stop: no error.
    (rary-stop-transition)))

(ert-deftest rary-test-transition-at-once ()
  ;; With `rary-animate' nil (or no window), a transition ends at once.
  (rary-test--with-board
    (let ((rary-animate nil) order veils)
      (rary-test--veils veils
        (should (eq (rary-run-transition 'fade :midpoint (lambda () (push (list 'mid (rary-transition-active-p)) order))
                                         :done (lambda () (push (list 'done (rary-transition-active-p)) order)))
                    t)))
      (should (equal (reverse order) '((mid t) (done nil))))
      (should-not (rary-transition-active-p))
      ;; The veil covered the canvas at the midpoint, and it is gone at the end.
      (should (equal (car (last veils)) [0 1.0 nil nil nil]))
      (should-not (car veils)))))

(ert-deftest rary-test-transition-clock ()
  (rary-test--with-shown-board
    (let ((rary-animate t) order veils)
      (rary-test--veils veils
        (rary-run-transition 'iris :x 100 :y 50 :x2 300 :y2 200 :color "#102030"
                             :close 0.1 :hold 0.05 :open 0.1
                             :midpoint (lambda () (push 'mid order) (rary-set-view 0 0 2))
                             :done (lambda () (push 'done order)))
        (should (rary-transition-active-p))
        ;; The clicks do not reach the board; the keys do.
        (should (eq (key-binding [down-mouse-1]) #'ignore))
        (should (eq (key-binding [double-mouse-1]) #'ignore))
        (should (eq (key-binding [S-down-mouse-1]) #'ignore))
        (should (eq (key-binding "n") #'rary-new-node))
        (with-timeout (5 (ert-fail "The transition did not end"))
          (while (rary-transition-active-p)
            (accept-process-output nil 0.01))))
      (should (equal (reverse order) '(mid done)))
      (should (eq (key-binding [down-mouse-1]) #'rary-mouse-down))
      (let* ((veils (delq nil (reverse veils)))
             (full (cl-position-if (lambda (v) (equal (aref v 2) 0.0)) veils))
             (last-full (cl-position-if (lambda (v) (equal (aref v 2) 0.0)) veils :from-end t)))
        ;; The iris closes on the pixel of (100, 50), then opens on the pixel
        ;; of (300, 200) in the view of the midpoint.
        (should full)
        (should (cl-every (lambda (v) (and (= (aref v 0) #x102030) (= (aref v 1) 1.0))) veils))
        (let ((close (seq-take veils full))
              (open (seq-drop veils (1+ last-full))))
          (should (cl-every (lambda (v) (equal (cons (aref v 3) (aref v 4)) (rary-test--px 100 50 1))) close))
          (should (cl-every (lambda (v) (equal (cons (aref v 3) (aref v 4)) (rary-test--px 300 200 2))) open))
          ;; The radius gets smaller, then larger.
          (should (equal (mapcar (lambda (v) (aref v 2)) close)
                         (sort (mapcar (lambda (v) (aref v 2)) close) #'>)))
          (should (equal (mapcar (lambda (v) (aref v 2)) open)
                         (sort (mapcar (lambda (v) (aref v 2)) open) #'<)))))
      (should-not (car veils)))))

(defun rary-test--px (x y zoom)
  "Return the canvas pixel of the world point X, Y in the view (0 0 ZOOM)."
  (let ((s (* zoom rary--scale)))
    (cons (* x s) (* y s))))

(ert-deftest rary-test-transition-stop ()
  (rary-test--with-shown-board
    (let ((rary-animate t) order veils)
      (rary-test--veils veils
        ;; A stop before the midpoint calls :midpoint, then :done.
        (rary-run-transition 'iris :close 10 :midpoint (lambda () (push 'mid order))
                             :done (lambda () (push 'done order)))
        (rary-test--frames 0.05)
        (should-not order)
        (rary-stop-transition)
        (should (equal (reverse order) '(mid done)))
        (should-not (rary-transition-active-p))
        (should-not (car veils))
        ;; After the midpoint: only :done.
        (setq order nil)
        (rary-run-transition 'fade :close 0 :hold 10 :midpoint (lambda () (push 'mid order))
                             :done (lambda () (push 'done order)))
        (with-timeout (5 (ert-fail "No midpoint"))
          (while (not order)
            (accept-process-output nil 0.01)))
        (should (equal order '(mid)))
        (should (rary-transition-active-p))
        (rary-stop-transition)
        (should (equal (reverse order) '(mid done)))
        ;; A stop in the midpoint ends the transition there, and calls :done once.
        (setq order nil)
        (rary-run-transition 'fade :close 0.02 :midpoint (lambda () (push 'mid order) (rary-stop-transition))
                             :done (lambda () (push 'done order)))
        (rary-test--frames 0.2)
        (should (equal (reverse order) '(mid done)))
        ;; A new transition ends the running one first.
        (setq order nil)
        (rary-run-transition 'fade :close 10 :done (lambda () (push 'first order)))
        (rary-run-transition 'fade :close 10 :done (lambda () (push 'second order)))
        (should (equal order '(first)))
        (rary-stop-transition)
        (should (equal order '(second first)))
        (should-not (rary-transition-active-p))))))

(provide 'rary-test)
;;; rary-test.el ends here
