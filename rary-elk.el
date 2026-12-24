;;; rary-elk.el --- ELK layouts of the selected nodes  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Lay out the selected nodes of a board with an algorithm of the
;; Eclipse Layout Kernel (ELK, https://eclipse.dev/elk/).  The layout
;; runs in the module, by elk-layout, the Rust port of ELK
;; (https://github.com/openedges/elk-rs), with the ELK JSON graph of
;; elkjs.  The call waits for the layout: a few cards take a few
;; milliseconds, SPOrE on 200 overlapping cards about 0.3 s.
;;
;; - `rary-elk-remove-overlaps' pushes the selected cards apart until no
;;   two overlap and keeps their arrangement (ELK SPOrE overlap removal).
;; - `rary-elk-layered' places the selected cards in layers along their
;;   edges (ELK Layered).
;; - `rary-elk-pack' packs the selected cards into rows (ELK Rectangle
;;   Packing).
;; - `rary-elk-layout' runs any ELK algorithm with any options;
;;   interactively, it offers the algorithms of the module
;;   (`rary-core-elk-algorithms').
;;
;; Only the selected nodes take part (all nodes when less than two are
;; selected); the other nodes do not move and the layout does not see
;; them.  A group moves as one block, as in `rary-layout'.  The result
;; keeps the center of the selection where it was.  The cards glide to
;; their places, and the layout is one undo step.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'rary)

(declare-function rary-core-move-node "rary-core" (board id x y))
(declare-function rary-core-elk-layout "rary-core" (graph))
(declare-function rary-core-elk-algorithms "rary-core" ())

(defgroup rary-elk nil
  "ELK layouts on rary boards."
  :group 'rary)

(defcustom rary-elk-glide-seconds 0.5
  "Seconds the cards take to glide to their places after an ELK layout."
  :type 'number)

(defun rary-elk--check-module ()
  "Signal a `user-error' when the module has no ELK layouts."
  (unless (fboundp 'rary-core-elk-layout)
    (user-error "The rary-core module has no ELK layouts.  Run M-x rary-build-module")))

(defun rary-elk--run (graph)
  "Lay out GRAPH, an ELK JSON graph as an alist, in the module.
Return the graph that ELK returned, as an alist."
  (rary-elk--check-module)
  (json-parse-string (rary-core-elk-layout (json-encode graph)) :object-type 'alist))

(defun rary-elk--items (node-ids)
  "Return the vector of nodes of an ELK layout of NODE-IDS.
These are the free nodes of `rary--layout-nodes': cards and blocks."
  (vconcat (cl-loop for (node . free) in (rary--layout-nodes node-ids)
                    when free collect node)))

(defun rary-elk--graph (items algorithm options)
  "Return the ELK JSON graph of ITEMS for ALGORITHM with OPTIONS.
OPTIONS is an alist of ELK option names and values.  An edge between
two items, or between members of two blocks, is an edge of the graph."
  (let ((owner (make-hash-table :test #'equal))
        (n 0)
        edges)
    ;; The ELK ID of an item is its index: the ID of a block has a NUL,
    ;; which `json-parse-string' refuses.
    (cl-loop for node across items
             for i from 0
             do (puthash (rary-node-id node) (number-to-string i) owner)
             (pcase-dolist (`(,id . ,_) (plist-get (rary-node-data node) :rary-block))
               (puthash id (number-to-string i) owner)))
    (dolist (e (rary-edges))
      (let ((from (gethash (rary-edge-from e) owner))
            (to (gethash (rary-edge-to e) owner)))
        (when (and from to (not (equal from to)))
          (push `((id . ,(format "e%d" (cl-incf n)))
                  (sources . [,from]) (targets . [,to]))
                edges))))
    `((id . "root")
      (layoutOptions . ,(cons (cons "elk.algorithm" algorithm) options))
      (children . ,(vconcat
                    (cl-loop for node across items
                             for i from 0
                             collect `((id . ,(number-to-string i))
                                       (x . ,(rary-node-x node)) (y . ,(rary-node-y node))
                                       (width . ,(rary-node-w node)) (height . ,(rary-node-h node))))))
      (edges . ,(vconcat (nreverse edges))))))

(defun rary-elk--center (boxes)
  "Return the center (X . Y) of the bounding box of BOXES, a list (X Y W H)."
  (let ((x0 (apply #'min (mapcar #'car boxes)))
        (y0 (apply #'min (mapcar #'cadr boxes)))
        (x1 (apply #'max (mapcar (lambda (b) (+ (nth 0 b) (nth 2 b))) boxes)))
        (y1 (apply #'max (mapcar (lambda (b) (+ (nth 1 b) (nth 3 b))) boxes))))
    (cons (/ (+ x0 x1) 2.0) (/ (+ y0 y1) 2.0))))

(defun rary-elk--targets (items result)
  "Return the vector of new top left corners (X . Y) of ITEMS from RESULT.
RESULT is the graph that ELK returned.  The corners are moved so that
the selection keeps its center."
  (let* ((pos (make-hash-table :test #'equal))
         (start (cl-loop for node across items
                         collect (list (rary-node-x node) (rary-node-y node)
                                       (rary-node-w node) (rary-node-h node)))))
    (seq-doseq (c (alist-get 'children result))
      (puthash (alist-get 'id c) (cons (alist-get 'x c) (alist-get 'y c)) pos))
    (let* ((end (cl-loop for node across items
                         for i from 0
                         for (x . y) = (or (gethash (number-to-string i) pos)
                                           (cons (rary-node-x node) (rary-node-y node)))
                         collect (list x y (rary-node-w node) (rary-node-h node))))
           (c0 (rary-elk--center start))
           (c1 (rary-elk--center end))
           (dx (- (car c0) (car c1)))
           (dy (- (cdr c0) (cdr c1))))
      (vconcat (mapcar (lambda (b) (cons (round (+ (nth 0 b) dx)) (round (+ (nth 1 b) dy))))
                       end)))))

(defun rary-elk--glide (items targets)
  "Glide ITEMS to TARGETS, a vector of top left corners, as one undo step."
  (let* ((n (length items))
         (free (make-vector n t))
         ;; The items of `rary--layout-move-blocks': (NODE . FREE).
         (pairs (cl-map 'vector (lambda (node) (cons node t)) items))
         (start (cl-map 'vector (lambda (node) (cons (rary-node-x node) (rary-node-y node))) items))
         (t0 nil)
         (dur (float rary-elk-glide-seconds)))
    (cl-labels
        ((corner (i u)
           (let ((a (aref start i)) (b (aref targets i)))
             (cons (+ (car a) (* u (- (car b) (car a))))
                   (+ (cdr a) (* u (- (cdr b) (cdr a)))))))
         (put (u)
           ;; The work of `rary-move-node' without the undo entries.
           (dotimes (i n)
             (let ((node (aref items i)))
               (unless (plist-get (rary-node-data node) :rary-block)
                 (when-let* ((live (gethash (rary-node-id node) rary--nodes)))
                   (pcase-let ((`(,x . ,y) (corner i u)))
                     (setf (rary-node-x live) x
                           (rary-node-y live) y)
                     (unless rary--bulk
                       (rary-core-move-node rary--board (rary-node-id live) x y))
                     (rary--changed 'update 'node (rary-node-id live)))))))
           (rary--layout-move-blocks pairs free (lambda (i) (corner i u))))
         (finish (u)
           (let ((rary-inhibit-undo t))
             (dotimes (i n)
               (let ((node (aref items i)))
                 (unless (plist-get (rary-node-data node) :rary-block)
                   (when (gethash (rary-node-id node) rary--nodes)
                     (pcase-let ((`(,x . ,y) (corner i u)))
                       (rary-move-node (rary-node-id node) (round x) (round y))))))))
           (rary--layout-move-blocks
            pairs free (lambda (i) (pcase-let ((`(,x . ,y) (corner i u)))
                                     (cons (round x) (round y))))
            t)
           ;; One undo step back to the start.
           (rary-undo-group
             (dotimes (i n)
               (let ((node (aref items i)))
                 (pcase (plist-get (rary-node-data node) :rary-block)
                   ('nil (when (gethash (rary-node-id node) rary--nodes)
                           (rary--record (list #'rary-move-node (rary-node-id node)
                                               (car (aref start i)) (cdr (aref start i)))
                                         (rary-node-id node))))
                   (block (pcase-dolist (`(,id ,x ,y) block)
                            (when (gethash id rary--nodes)
                              (rary--record (list #'rary-move-node id x y) id))))))))
           nil))
      (rary-run-animation
       'rary-elk
       (lambda (now)
         (cond ((null now) (finish (if t0 (min 1.0 (/ (- (float-time) t0) dur)) 0.0)))
               ((= now 1.0e+INF) (finish 1.0))
               (t (unless t0 (setq t0 now))
                  (let ((u (min 1.0 (/ (- now t0) dur))))
                    (if (>= u 1.0)
                        (finish 1.0)
                      ;; Ease out: fast start, soft landing.
                      (put (- 1.0 (expt (- 1.0 u) 3)))
                      t)))))))))

(defun rary-elk-layout (algorithm &optional node-ids options)
  "Lay out NODE-IDS with the ELK ALGORITHM and OPTIONS.
ALGORITHM is an ELK algorithm ID such as \"org.eclipse.elk.layered\".
OPTIONS is an alist of ELK option names and values (strings, numbers
or booleans).  Without NODE-IDS (interactively: when less than two
nodes are selected), all nodes take part.  The layout runs in the
module, then the cards glide to their places."
  (interactive (progn
                 (rary-elk--check-module)
                 (list (completing-read "ELK algorithm: " (rary-core-elk-algorithms) nil t)
                       (and (cdr (rary-selected-nodes)) (rary-selected-nodes)))))
  (rary--check)
  (let ((items (rary-elk--items node-ids)))
    (when (< (length items) 2)
      (user-error "Nothing to lay out"))
    (rary-elk--glide items (rary-elk--targets
                            items (rary-elk--run (rary-elk--graph items algorithm options))))))

(defun rary-elk-remove-overlaps (&optional node-ids)
  "Push NODE-IDS apart until no two overlap, and keep their arrangement.
ELK SPOrE overlap removal grows a tree over the cards and moves them
only as far as needed.  Interactively, the selected nodes, or all
nodes when less than two are selected."
  (interactive (list (and (cdr (rary-selected-nodes)) (rary-selected-nodes))))
  (rary-elk-layout "org.eclipse.elk.sporeOverlap" node-ids
                   `(("elk.spacing.nodeNode" . ,rary--layout-gap))))

(defun rary-elk-layered (&optional node-ids)
  "Place NODE-IDS in layers from left to right along their edges.
Interactively, the selected nodes, or all nodes when less than two are
selected."
  (interactive (list (and (cdr (rary-selected-nodes)) (rary-selected-nodes))))
  (rary-elk-layout "org.eclipse.elk.layered" node-ids
                   `(("elk.direction" . "RIGHT")
                     ("elk.spacing.nodeNode" . ,rary--layout-gap)
                     ("elk.layered.spacing.nodeNodeBetweenLayers" . ,(* 2 rary--layout-gap)))))

(defun rary-elk-pack (&optional node-ids)
  "Pack NODE-IDS into rows.
Interactively, the selected nodes, or all nodes when less than two are
selected."
  (interactive (list (and (cdr (rary-selected-nodes)) (rary-selected-nodes))))
  (rary-elk-layout "org.eclipse.elk.rectpacking" node-ids
                   `(("elk.spacing.nodeNode" . ,rary--layout-gap))))

(provide 'rary-elk)

;;; rary-elk.el ends here
