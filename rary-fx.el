;;; rary-fx.el --- Hover, enter and leave effects of rary boards  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Visual feedback for the boards of rary.el, on the animation clock of
;; the board:
;;
;; - Hover: a card lifts (it moves up, its shadow grows), its port shows,
;;   an edge under the pointer gets wider, a link in the text of a node
;;   gets a light tint.  After `rary-fx-focus-delay' on a card, its edges
;;   take the selection color, its neighbors get a ring and the other
;;   nodes and edges fade (focus and context).
;; - Enter and leave: a new node pops in, a deleted node and its edges
;;   fade out, an edge from the port draws itself, the selection look
;;   grows in, and a theme change crossfades the board.
;;
;; A small tween engine changes the effect values of the module (see
;; docs/module-api.md, "Effects").  A tween runs only during a
;; transition: an idle board has no clock.  `rary-mode' loads this file.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'rary)

(declare-function rary-core-set-node-fx "rary-core" (board id prop value))
(declare-function rary-core-set-edge-fx "rary-core" (board id prop value))
(declare-function rary-core-set-focus "rary-core" (board dim node-ids edge-ids))
(declare-function rary-core-set-node-highlight "rary-core" (board id start end))
(declare-function rary-core-crossfade-start "rary-core" (board canvas))
(declare-function rary-core-set-edge-color "rary-core" (board id color))
(declare-function rary-core-set-crossfade "rary-core" (board alpha))
(declare-function rary-core-put-node "rary-core" (board node))
(declare-function rary-core-set-node-style "rary-core" (board id style))
(declare-function rary-core-put-edge "rary-core" (board edge))
(declare-function rary-core-remove-node "rary-core" (board id))
(declare-function rary-core-remove-edge "rary-core" (board id))
(declare-function rary-core-set-node-image "rary-core" (board id file tint flip))
(declare-function rary-core-text-index-at "rary-core" (board id x y))
(declare-function rary-text--render "rary-text" (node))

;;; Options

(defgroup rary-fx nil
  "Visual feedback of rary boards."
  :group 'rary)

(defcustom rary-fx t
  "Non-nil means that boards show hover, enter and leave effects.
The effects are the card lift, the port hint, the focus on the
connections of a card, the wide edge and the link tint under the
pointer, the pop of new nodes, the fade of deleted nodes, the edge that
draws itself, the selection that grows in and the theme crossfade.
Nil turns them all off.  The other animations of `rary-animate' stay."
  :type 'boolean)

(defcustom rary-hover-focus t
  "Non-nil means that a card under the pointer shows its connections.
After `rary-fx-focus-delay' seconds on a card with edges, its edges take
the selection color, its neighbors get a ring and the other nodes and
edges fade.  There is no focus on a board with less than 3 nodes or
during a drag."
  :type 'boolean)

(defcustom rary-fx-durations
  '((lift-in . 0.16) (lift-out . 0.2) (port . 0.14) (edge . 0.14) (focus . 0.22)
    (pop . 0.26) (stagger . 0.025) (stagger-total . 0.3) (leave . 0.16)
    (draw-edge . 0.22) (select . 0.12) (crossfade . 0.3))
  "Durations of the effects in seconds.
`lift-in' and `lift-out': the card lift on hover and after it.  `port':
the port hint.  `edge': the wide edge under the pointer.  `focus': the
fade of the other elements.  `pop': a new node.  `stagger': the delay
between two new nodes of a paste, `stagger-total' its maximum for all
nodes.  `leave': a deleted node.  `draw-edge': an edge from the port.
`select': the selection look.  `crossfade': a theme change."
  :type '(alist :key-type symbol :value-type number))

(defcustom rary-fx-focus-delay 0.25
  "Seconds on a card before `rary-hover-focus' shows its connections."
  :type 'number)

(defconst rary-fx--dim 0.45
  "Part of the background color in the elements out of focus.")

(defconst rary-fx--limit 60
  "Maximum number of nodes that enter or leave with an effect at once.")

(defconst rary-fx--ghost "rary-fx-ghost:"
  "Prefix of the module IDs of the nodes and edges that leave.")

;;; Board state

(defvar-local rary-fx--tweens nil
  "Hash table from a key to the running tween of that key.
A key is (node ID . PROP), (edge ID . PROP) or (board . PROP).")

(defvar-local rary-fx--values nil
  "Hash table from a key to its value in the module, when not the default.")

(defvar-local rary-fx--hover-node nil "ID of the node under the pointer, or nil.")
(defvar-local rary-fx--hover-part nil "Part of the node under the pointer.")
(defvar-local rary-fx--hover-edge nil "ID of the edge under the pointer, or nil.")
(defvar-local rary-fx--focus nil "ID of the node in focus, or nil.")
(defvar-local rary-fx--focus-sets nil
  "Cons (NODE-IDS . EDGE-IDS) of the last focus, kept while the fade goes out.")
(defvar-local rary-fx--focus-timer nil "Timer of the focus delay, or nil.")
(defvar-local rary-fx--dragged nil "Non-nil when a drag changed the model.")
(defvar-local rary-fx--link nil "List (ID START END) of the highlighted link, or nil.")
(defvar-local rary-fx--selected nil "The selected node IDs at the last selection change.")
(defvar-local rary-fx--ghosts nil
  "Hash table from a module ghost ID to the ID of the node or edge that left.")

(defvar rary-fx--clock #'float-time
  "Function that returns the time in seconds.  The tests replace it.")

;;; Tween engine

(cl-defstruct (rary-fx--tween (:constructor rary-fx--tween-make)
                              (:copier nil))
  "A change of one value from FROM to TO.
START is the time of the start, DUR the duration in seconds, EASE the
easing function and DONE a function called at the end, or nil."
  from to start dur ease done)

(defun rary-fx--out (u)
  "Return the cubic ease-out value of U, from 0 to 1."
  (- 1.0 (expt (- 1.0 u) 3)))

(defun rary-fx--in (u)
  "Return the quadratic ease-in value of U, from 0 to 1."
  (* u u))

(defun rary-fx--spring (u)
  "Return the value of U on a light spring: one overshoot of 10 % at most."
  (let ((s 1.70158) (v (- u 1.0)))
    (+ 1.0 (* (+ s 1.0) v v v) (* s v v))))

(defun rary-fx-ease (ease u)
  "Return the value of the easing EASE at U.
EASE is `out', `in', `in-out', `spring' or `linear'.  U is clamped to
0..1.  The value is exactly 0.0 at 0 and exactly 1.0 at 1."
  (let ((u (min 1.0 (max 0.0 (float u)))))
    (cond ((= u 0.0) 0.0)
          ((= u 1.0) 1.0)
          (t (funcall (pcase ease
                        ('out #'rary-fx--out)
                        ('in #'rary-fx--in)
                        ('in-out #'rary--ease)
                        ('spring #'rary-fx--spring)
                        (_ #'identity))
                      u)))))

(defun rary-fx--default (prop)
  "Return the default value of the effect PROP."
  (pcase prop
    ((or 'scale 'alpha 'select 'width 'length) 1.0)
    (_ 0.0)))

(defun rary-fx--prop (key)
  "Return the effect name of KEY."
  (if (eq (car key) 'board) (cdr key) (cddr key)))

(defun rary-fx--duration (name)
  "Return the duration NAME of `rary-fx-durations'."
  (or (alist-get name rary-fx-durations) 0.2))

(defun rary-fx--init ()
  "Make the tables of the current board when it has none."
  (unless rary-fx--tweens
    (setq rary-fx--tweens (make-hash-table :test #'equal)
          rary-fx--values (make-hash-table :test #'equal)
          rary-fx--ghosts (make-hash-table :test #'equal))))

(defun rary-fx-value (key)
  "Return the value of the effect KEY in the module of the current board.
KEY is (node ID . PROP), (edge ID . PROP) or (board . PROP)."
  (rary-fx--init)
  (gethash key rary-fx--values (rary-fx--default (rary-fx--prop key))))

(defun rary-fx--focus-vectors ()
  "Return the vectors (NODE-IDS EDGE-IDS) of the focus."
  (list (vconcat (car rary-fx--focus-sets)) (vconcat (cdr rary-fx--focus-sets))))

(defun rary-fx--apply (key value)
  "Set the effect KEY to VALUE in the module and schedule a redraw."
  (if (= value (rary-fx--default (rary-fx--prop key)))
      (remhash key rary-fx--values)
    (puthash key value rary-fx--values))
  (pcase key
    (`(board . dim) (apply #'rary-core-set-focus rary--board (min 1.0 (max 0.0 value))
                           (rary-fx--focus-vectors)))
    (`(board . crossfade) (rary-core-set-crossfade rary--board (min 1.0 (max 0.0 value))))
    (`(,type ,id . ,prop)
     (when (if (eq type 'node) (or (gethash id rary--nodes) (gethash id rary-fx--ghosts))
             (or (gethash id rary--edges) (gethash id rary-fx--ghosts)))
       ;; A ghost can be gone from the module (a `rary--sync'): drop it then.
       (condition-case nil
           (funcall (if (eq type 'node) #'rary-core-set-node-fx #'rary-core-set-edge-fx)
                    rary--board id (symbol-name prop)
                    (if (eq prop 'scale) (min 4.0 (max 0.0 value)) (min 1.0 (max 0.0 value))))
         (error (when (gethash id rary-fx--ghosts)
                  (rary-fx--drop-ghost id)))))))
  (rary--schedule))

(defun rary-fx--running-p ()
  "Return non-nil when the effects can animate on the current board."
  (and rary-animate (rary--visible-p)))

(defun rary-fx-tween (key to dur &optional ease from delay done)
  "Change the effect KEY to TO in DUR seconds with the easing EASE.
KEY is (node ID . PROP), (edge ID . PROP) or (board . PROP).  EASE
defaults to `out'.  The tween starts from FROM, else from the current
value, so a new target reverses a running tween with no jump.  It
starts after DELAY seconds.  DONE is a function called at the end.
When the target does not change, do nothing.  When `rary-animate' is
nil or no window shows the board, set TO at once."
  (rary-fx--init)
  (let ((old (gethash key rary-fx--tweens)))
    (when from
      (rary-fx--apply key (float from)))
    (unless (and (not from) (not delay)
                 (if old (= (rary-fx--tween-to old) to) (= (rary-fx-value key) to)))
      (puthash key (rary-fx--tween-make :from (rary-fx-value key) :to (float to)
                                        :start (+ (funcall rary-fx--clock) (or delay 0))
                                        :dur dur :ease (or ease 'out) :done done)
               rary-fx--tweens)
      (if (assoc 'rary-fx rary--anims)
          ;; The clock of the board runs: the next frame takes the tween.
          nil
        (rary-run-animation 'rary-fx #'rary-fx--frame)))))

(defun rary-fx--frame (now)
  "Step all tweens of the board to the time NOW.  Return non-nil while some run.
NOW 1.0e+INF puts them at their end, NOW nil stops them where they are.
This is the animation `rary-fx' of the board clock."
  (rary-fx--init)
  (if (null now)
      (progn (clrhash rary-fx--tweens) nil)
    (let (ended)
      (maphash
       (lambda (key tw)
         (let* ((dur (rary-fx--tween-dur tw))
                (u (if (or (<= dur 0) (= now 1.0e+INF)) 1.0
                     (/ (- now (rary-fx--tween-start tw)) dur))))
           (when (>= u 0)
             (let ((from (rary-fx--tween-from tw))
                   (to (rary-fx--tween-to tw)))
               (rary-fx--apply key (if (>= u 1.0) to
                                     (+ from (* (- to from) (rary-fx-ease (rary-fx--tween-ease tw) u)))))
               (when (>= u 1.0)
                 (push (cons key tw) ended))))))
       rary-fx--tweens)
      (pcase-dolist (`(,key . ,tw) ended)
        (when (eq (gethash key rary-fx--tweens) tw)
          (remhash key rary-fx--tweens))
        (when (rary-fx--tween-done tw)
          (funcall (rary-fx--tween-done tw))))
      (> (hash-table-count rary-fx--tweens) 0))))

(defun rary-fx--forget (type id)
  "Drop the tweens and the values of element ID of TYPE (`node' or `edge')."
  (dolist (table (list rary-fx--tweens rary-fx--values))
    (dolist (key (cl-loop for k being the hash-keys of table
                          when (and (eq (car k) type) (equal (cadr k) id)) collect k))
      (remhash key table))))

(defun rary-fx--clear ()
  "Put all effects of the current board back to their defaults at once."
  (when rary-fx--values
    (when rary-fx--focus-timer
      (cancel-timer rary-fx--focus-timer))
    (clrhash rary-fx--tweens)
    (dolist (key (hash-table-keys rary-fx--values))
      (rary-fx--apply key (rary-fx--default (rary-fx--prop key))))
    (maphash (lambda (gid _) (rary-fx--drop-ghost gid)) (copy-hash-table rary-fx--ghosts))
    (when rary-fx--link
      (rary-fx--highlight nil))
    (setq rary-fx--focus nil rary-fx--focus-sets nil rary-fx--focus-timer nil
          rary-fx--hover-node nil rary-fx--hover-edge nil)))

;;; Hover

(defun rary-fx--card-p (id)
  "Return non-nil when node ID is a card or a text node (it has a port)."
  (let ((n (gethash id rary--nodes)))
    (and n (memq (rary-node-kind n) '(card text)))))

(defun rary-fx--node-targets (id)
  "Tween the hover effects of node ID to the targets of the board state."
  (when-let* ((n (gethash id rary--nodes)))
    (let* ((hover (equal id rary-fx--hover-node))
           (card (eq (rary-node-kind n) 'card))
           (port (and hover (rary-fx--card-p id) (not (member id rary--selected-nodes))))
           (ring (and rary-fx--focus (not (equal id rary-fx--focus))
                      (member id (car rary-fx--focus-sets)))))
      (rary-fx-tween (cl-list* 'node id 'lift) (if (and hover card) 1.0 0.0)
                     (rary-fx--duration (if hover 'lift-in 'lift-out)))
      (rary-fx-tween (cl-list* 'node id 'port) (if port 1.0 0.0) (rary-fx--duration 'port))
      (rary-fx-tween (cl-list* 'node id 'grow) (if (and hover (eq rary-fx--hover-part 'port)) 1.0 0.0)
                     (rary-fx--duration 'port))
      (rary-fx-tween (cl-list* 'node id 'ring) (if ring 1.0 0.0) (rary-fx--duration 'focus)))))

(defun rary-fx--edge-targets (id)
  "Tween the hover and focus effects of edge ID to their targets."
  (when (gethash id rary--edges)
    (let ((focus (and rary-fx--focus (member id (cdr rary-fx--focus-sets)))))
      (rary-fx-tween (cl-list* 'edge id 'width)
                     (cond ((equal id rary-fx--hover-edge) 1.8) (focus 1.5) (t 1.0))
                     (rary-fx--duration 'edge))
      (rary-fx-tween (cl-list* 'edge id 'mix) (if focus 1.0 0.0) (rary-fx--duration 'focus)))))

(defun rary-fx--focusable-p (id)
  "Return non-nil when a hover on node ID can start the focus."
  (let ((n (gethash id rary--nodes)))
    (and rary-hover-focus n (not track-mouse) (not rary-fx--dragged)
         (memq (rary-node-kind n) '(card text image))
         (not (eq rary-fx--hover-part 'port))
         (>= (hash-table-count rary--nodes) 3)
         (rary-node-edges id))))

(defun rary-fx--set-focus (id)
  "Put node ID in focus, or remove the focus when ID is nil."
  (let ((old-sets rary-fx--focus-sets))
    (setq rary-fx--focus id)
    (when id
      (let ((edges (rary-node-edges id)))
        (setq rary-fx--focus-sets
              (cons (delete-dups (cons id (mapcan (lambda (e) (list (rary-edge-from e) (rary-edge-to e)))
                                                  edges)))
                    (mapcar #'rary-edge-id edges)))))
    (rary-fx-tween '(board . dim) (if id rary-fx--dim 0.0) (rary-fx--duration 'focus))
    ;; The new sets take effect at once when the dim does not change.
    (when (and id (= (rary-fx-value '(board . dim)) rary-fx--dim))
      (rary-fx--apply '(board . dim) rary-fx--dim))
    ;; The last nil makes `append' copy the sets: `delete-dups' changes its list.
    (dolist (n (delete-dups (append (car old-sets) (car rary-fx--focus-sets) nil)))
      (rary-fx--node-targets n))
    (dolist (e (delete-dups (append (cdr old-sets) (cdr rary-fx--focus-sets) nil)))
      (rary-fx--edge-targets e))))

(defun rary-fx--focus-fire (buffer id)
  "Put node ID in focus on the board in BUFFER when it is still under the pointer."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq rary-fx--focus-timer nil)
      (cond (track-mouse (setq rary-fx--dragged t))
            ((and (equal id rary-fx--hover-node) (rary-fx--focusable-p id))
             (rary-fx--set-focus id))))))

(defun rary-fx--arm-focus ()
  "Start the focus of the hovered node after the delay, or switch it at once.
When a focus shows already, the new card takes it with no delay."
  (when rary-fx--focus-timer
    (cancel-timer rary-fx--focus-timer)
    (setq rary-fx--focus-timer nil))
  (let ((id rary-fx--hover-node))
    (cond ((not (and id (rary-fx--focusable-p id)))
           (when rary-fx--focus
             (rary-fx--set-focus nil)))
          ((or rary-fx--focus (not (rary-fx--running-p)))
           (unless (equal id rary-fx--focus)
             (rary-fx--set-focus id)))
          (t (setq rary-fx--focus-timer
                   (run-with-timer rary-fx-focus-delay nil #'rary-fx--focus-fire
                                   (current-buffer) id))))))

(defun rary-fx--hover (hit _px _py)
  "Update the hover effects for the new element HIT under the pointer.
This is in `rary-hover-functions'."
  (when rary--board
    (rary-fx--init)
    (if (not rary-fx)
        (rary-fx--clear)
      (let ((old-node rary-fx--hover-node)
            (old-edge rary-fx--hover-edge))
        ;; The action bar of a node keeps the hover of the node.
        (setq rary-fx--hover-node (and (memq (car hit) '(node actions)) (cadr hit))
              rary-fx--hover-part (and (eq (car hit) 'node) (nth 2 hit))
              rary-fx--hover-edge (and (eq (car hit) 'edge) (cadr hit)))
        (dolist (id (delete-dups (delq nil (list old-node rary-fx--hover-node))))
          (rary-fx--node-targets id))
        (dolist (id (delete-dups (delq nil (list old-edge rary-fx--hover-edge))))
          (rary-fx--edge-targets id))
        (unless (equal old-node rary-fx--hover-node)
          (when rary-fx--link
            (rary-fx--highlight nil)))
        (rary-fx--arm-focus)))))

(defun rary-fx--highlight (link)
  "Highlight LINK, a list (ID START END), or nothing when LINK is nil."
  (unless (equal link rary-fx--link)
    (when (and rary-fx--link (gethash (car rary-fx--link) rary--nodes))
      (rary-core-set-node-highlight rary--board (car rary-fx--link) nil nil))
    (setq rary-fx--link link)
    (when link
      (apply #'rary-core-set-node-highlight rary--board link))
    (rary--schedule)))

(defun rary-fx--motion (px py)
  "Highlight the link of the hovered node at canvas pixel PX, PY.
This is in `rary-pointer-move-functions'."
  (when (and rary-fx rary--board rary-fx--hover-node (fboundp 'rary-text--render))
    (let ((node (gethash rary-fx--hover-node rary--nodes)))
      (when (and node (memq (rary-node-format node) '(org markdown)))
        (let* ((w (rary-pixel-to-world px py))
               (i (rary-core-text-index-at rary--board (rary-node-id node) (car w) (cdr w)))
               (link (and i (cl-find-if (lambda (l) (and (<= (nth 0 l) i) (< i (nth 1 l))))
                                        (cdr (rary-text--render node))))))
          (rary-fx--highlight (and link (list (rary-node-id node) (nth 0 link) (nth 1 link)))))))))

;;; Selection

(defun rary-fx--selection-changed ()
  "Grow in the selection look of the new selected nodes.
This is in `rary-selection-changed-hook'."
  (when (and rary--board (not rary--bulk))
    (rary-fx--init)
    (let ((old rary-fx--selected))
      (setq rary-fx--selected rary--selected-nodes)
      (when rary-fx
        (dolist (id rary--selected-nodes)
          (unless (member id old)
            (rary-fx-tween (cl-list* 'node id 'select) 1.0 (rary-fx--duration 'select) 'out 0.0)))
        ;; The port hint shows only on a node that is not selected.
        (dolist (id (cl-set-exclusive-or old rary--selected-nodes :test #'equal))
          (rary-fx--node-targets id))))))

;;; Enter

(defun rary-fx--enter (ids)
  "Pop in the new nodes IDS: a light spring from 0.92 and a fade in.
Several nodes start one after the other.  Return non-nil when the
nodes got the effect.  This is in `rary-node-enter-functions'."
  (when (and rary-fx rary--board (not rary--bulk))
    (rary-fx--init)
    (let* ((ids (cl-remove-if-not (lambda (id) (gethash id rary--nodes)) ids))
           (n (length ids))
           (pop (rary-fx--duration 'pop))
           (step (min (rary-fx--duration 'stagger)
                      (/ (rary-fx--duration 'stagger-total) (max 1 (1- n))))))
      (cl-loop for id in ids
               for i from 0
               for delay = (* i step)
               while (< i rary-fx--limit)
               do (rary-fx-tween (cl-list* 'node id 'scale) 1.0 pop 'spring 0.92 delay)
                  (rary-fx-tween (cl-list* 'node id 'alpha) 1.0 (* 0.7 pop) 'out 0.0 delay))
      t)))

(defun rary-fx--grow-edge (id)
  "Draw edge ID from its source to its target."
  (rary-fx-tween (cl-list* 'edge id 'length) 1.0 (rary-fx--duration 'draw-edge) 'out 0.0))

;;; Leave

(defun rary-fx--ghost-id (id)
  "Return the module ID of the ghost of element ID."
  (concat rary-fx--ghost id))

(defun rary-fx--drop-ghost (gid)
  "Remove the ghost GID from the module and forget it."
  (when (gethash gid rary-fx--ghosts)
    (remhash gid rary-fx--ghosts)
    (rary-fx--forget 'node gid)
    (rary-fx--forget 'edge gid)
    (ignore-errors (rary-core-remove-edge rary--board gid))
    (ignore-errors (rary-core-remove-node rary--board gid))
    (rary--schedule)))

(defun rary-fx--leave-edge (id)
  "Put a ghost of edge ID in the module and fade it out."
  (let* ((e (gethash id rary--edges))
         (gid (rary-fx--ghost-id id))
         (v (copy-sequence (rary--edge-vector e))))
    (aset v 0 gid)
    (dolist (i '(1 2))
      (when (gethash (rary-fx--ghost-id (aref v i)) rary-fx--ghosts)
        (aset v i (rary-fx--ghost-id (aref v i)))))
    (puthash gid (list 'edge id v) rary-fx--ghosts)
    (rary-core-put-edge rary--board v)
    (when (rary-edge-color e)
      (rary-core-set-edge-color rary--board gid (rary-edge-color e)))
    (dolist (prop '(width mix length))
      (let ((value (rary-fx-value (cl-list* 'edge id prop))))
        (unless (= value (rary-fx--default prop))
          (rary-fx--apply (cl-list* 'edge gid prop) value))))
    (rary-fx-tween (cl-list* 'edge gid 'alpha) 0.0 (rary-fx--duration 'leave) 'out nil nil
                   (lambda () (rary-fx--drop-ghost gid)))))

(defun rary-fx--leave-node (id)
  "Put a ghost of node ID in the module, then scale it down and fade it out.
The ghost edges of node ID go to the ghost."
  (let* ((n (gethash id rary--nodes))
         (gid (rary-fx--ghost-id id))
         (v (copy-sequence (rary--node-vector n))))
    (aset v 0 gid)
    (puthash gid (list 'node id) rary-fx--ghosts)
    (rary-core-put-node rary--board v)
    (when (rary--image-p n)
      (rary-core-set-node-image rary--board gid (or (rary-node-image n) (car (rary-node-frames n)))
                                (rary-node-tint n) (rary-node-flip n)))
    (when (rary-node-style n)
      (rary-core-set-node-style rary--board gid (rary--style-vector (rary-node-style n))))
    (rary-core-set-node-fx rary--board gid "ghost" 1)
    (dolist (prop '(scale alpha lift))
      (let ((value (rary-fx-value (cl-list* 'node id prop))))
        (unless (= value (rary-fx--default prop))
          (rary-fx--apply (cl-list* 'node gid prop) value))))
    ;; The ghost edges of the node end at the ghost now.
    (maphash (lambda (_ g)
               (when (eq (car g) 'edge)
                 (let ((ev (nth 2 g)))
                   (dolist (i '(1 2))
                     (when (equal (aref ev i) id)
                       (aset ev i gid)
                       (rary-core-put-edge rary--board ev))))))
             rary-fx--ghosts)
    (let ((leave (rary-fx--duration 'leave)))
      (rary-fx-tween (cl-list* 'node gid 'scale) 0.94 leave 'out)
      (rary-fx-tween (cl-list* 'node gid 'alpha) 0.0 leave 'out nil nil
                     (lambda () (rary-fx--drop-ghost gid))))))

(defun rary-fx--deleting (type id)
  "Make the ghost of element ID of TYPE before it leaves the board.
No ghost under `rary-inhibit-change-hooks', and no ghost of a node
that `rary-fade-node' fades to 0 or of its edges: they do not show.
This is in `rary-delete-functions'."
  (when (and rary-fx rary--board (not rary--bulk) (not rary-inhibit-change-hooks)
             (not (and rary--opacity
                       (cl-some (lambda (n) (eql 0.0 (gethash n rary--opacity)))
                                (if (eq type 'node)
                                    (list id)
                                  (let ((e (gethash id rary--edges)))
                                    (and e (list (rary-edge-from e) (rary-edge-to e)))))))))
    (rary-fx--init)
    (when (and (rary-fx--running-p) (< (hash-table-count rary-fx--ghosts) rary-fx--limit))
      (if (eq type 'node) (rary-fx--leave-node id) (rary-fx--leave-edge id)))))

;;; Model changes

(defun rary-fx--changed (op type id)
  "Follow the model change OP of element ID of TYPE.
This is in `rary-change-functions'."
  (when (and rary--board (not rary--bulk))
    (rary-fx--init)
    (pcase (list op type)
      (`(add node)
       (rary-fx--forget 'node id)
       ;; The undo of a delete during its fade: the node comes back, not its ghost.
       (let ((gid (rary-fx--ghost-id id)))
         (when (gethash gid rary-fx--ghosts)
           (maphash (lambda (k g) (when (and (eq (car g) 'edge)
                                             (member gid (list (aref (nth 2 g) 1) (aref (nth 2 g) 2))))
                                    (rary-fx--drop-ghost k)))
                    (copy-hash-table rary-fx--ghosts))
           (rary-fx--drop-ghost gid))))
      (`(add edge)
       (rary-fx--forget 'edge id)
       (rary-fx--drop-ghost (rary-fx--ghost-id id))
       (when (and rary-fx (memq this-command '(rary-mouse-down rary-link)) (not rary--replaying))
         (rary-fx--grow-edge id)))
      (`(delete ,_)
       (rary-fx--forget type id)
       (when (equal id rary-fx--hover-node) (setq rary-fx--hover-node nil))
       (when (equal id rary-fx--hover-edge) (setq rary-fx--hover-edge nil))
       (when (equal id (car rary-fx--link)) (setq rary-fx--link nil))
       (when (equal id rary-fx--focus) (rary-fx--set-focus nil)))
      (`(update node)
       ;; A move or a resize in a drag: no focus until the drag ends.
       (when track-mouse
         (setq rary-fx--dragged t)
         (when rary-fx--focus
           (rary-fx--set-focus nil)))))))

(defun rary-fx--post-command ()
  "After a drag, give the focus back to the card under the pointer.
This is in `post-command-hook'."
  (when (and rary-fx--dragged (derived-mode-p 'rary-mode))
    (setq rary-fx--dragged nil)
    (when (and rary-fx rary--board)
      (rary-fx--arm-focus))))

;;; Theme

(defun rary-fx-crossfade ()
  "Crossfade the current board from its last frame to its next frames.
Call it before a change of the look of the board, for example a new
appearance.  Do nothing when `rary-fx' is nil or the board cannot
animate."
  (when (and rary-fx (derived-mode-p 'rary-mode) rary--board (rary-fx--running-p)
             (> (rary--width) 1))
    (rary-fx--init)
    (rary-core-crossfade-start rary--board rary--canvas)
    (rary-fx-tween '(board . crossfade) 0.0 (rary-fx--duration 'crossfade) 'in-out 1.0)))

(defun rary-fx--theme-changed (&rest _)
  "Crossfade each shown board from its last frame to the new theme.
This is in `enable-theme-functions' and `disable-theme-functions'."
  (dolist (buf (buffer-list))
    (with-current-buffer buf
      (rary-fx-crossfade))))

(defun rary-fx--reloaded ()
  "Send the effect values to the new module board.
The tweens ended before the reload, and the ghosts are gone with the
old board.  This is in `rary-module-reloaded-hook'."
  (when rary-fx--values
    (maphash (lambda (gid _) (rary-fx--forget 'node gid) (rary-fx--forget 'edge gid))
             rary-fx--ghosts)
    (clrhash rary-fx--ghosts)
    (clrhash rary-fx--tweens)
    (setq rary-fx--link nil)
    (let (values)
      (maphash (lambda (key value) (push (cons key value) values)) rary-fx--values)
      (dolist (kv values)
        (rary-fx--apply (car kv) (cdr kv))))))

(add-hook 'rary-hover-functions #'rary-fx--hover)
(add-hook 'rary-module-reloaded-hook #'rary-fx--reloaded)
(add-hook 'rary-pointer-move-functions #'rary-fx--motion)
(add-hook 'rary-selection-changed-hook #'rary-fx--selection-changed)
(add-hook 'rary-node-enter-functions #'rary-fx--enter)
(add-hook 'rary-delete-functions #'rary-fx--deleting)
(add-hook 'rary-change-functions #'rary-fx--changed)
(add-hook 'post-command-hook #'rary-fx--post-command)
(add-hook 'enable-theme-functions #'rary-fx--theme-changed)
(add-hook 'disable-theme-functions #'rary-fx--theme-changed)

(provide 'rary-fx)
;;; rary-fx.el ends here
