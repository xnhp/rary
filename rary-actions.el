;;; rary-actions.el --- Action bar over the hovered node of a rary board  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; When the pointer rests on a card for `rary-fx-focus-delay' seconds, a
;; small bar of icon buttons fades in above the top right corner of the
;; card (in the card when there is no room above).  Each button has a
;; tip.  The bar follows the card when the view moves, and it has a
;; constant size on the screen.  It goes away when the pointer leaves
;; the card and the bar, after a short grace delay, so the pointer can
;; go from the card to the bar.  A press elsewhere hides it at once, and
;; it does not show during a drag.
;;
;; The buttons depend on the node: a text card, an image node, a live
;; node or a node with a source.  `rary-node-actions-functions' adds
;; buttons, and `rary-node-actions-filter-functions' drops or reorders
;; them.  The module draws the bar with the look of the toolbar
;; (`rary-core-set-action-bar').  `rary-mode' loads this file.

;;; Code:

(require 'cl-lib)
(require 'rary)

(declare-function rary-core-set-action-bar "rary-core" (board bar))
(declare-function rary-core-set-action-bar-state "rary-core" (board key alpha))
(declare-function rary-live-node-p "rary-live" (node))
(declare-function rary-live-focus "rary-live" (id))
(declare-function rary-live-restart "rary-live" (ids &optional confirm))
(declare-function rary-text-visit-source "rary-text" ())
(declare-function rary-image-view "rary-image" (id))
(declare-function rary-image-replace "rary-image" (id file))
(declare-function rary-image--read-file "rary-image" (prompt))
(declare-function rary-image--card-p "rary-image" (node))
(declare-function rary-image-insert-into-card "rary-image" (id file))
(defvar rary-fx-focus-delay)

(defgroup rary-actions nil
  "Action bar of rary boards."
  :group 'rary)

(defcustom rary-action-bar t
  "Non-nil means that a card under the pointer shows its action bar.
Set it with `setq-local' to nil for a board that has no use for it,
for example a game."
  :type 'boolean)

(defvar rary-node-actions-functions nil
  "Functions called with a node that return more buttons for its action bar.
Each button is a plist with the keys :key (a symbol), :icon (the
absolute name of an SVG or PNG file, drawn in the text color), :tip
\(a string) and :run (a function called with the node ID).  The
buttons of the functions come after the buttons of rary.  A bar has
6 buttons at most: see `rary-node-actions-filter-functions' to drop or
reorder buttons.  The functions run in the board buffer.")

(defvar rary-node-actions-filter-functions nil
  "Functions called with a node and its buttons that return the final buttons.
Each function gets NODE and BUTTONS, the list of the buttons of rary
and of `rary-node-actions-functions', and returns a new list: it can
drop, reorder or add buttons.  The functions run one after the other,
in the board buffer.  The bar shows the first 6 buttons of the result.
The keys of the buttons of rary are `edit', `image', `copy',
`duplicate', `color' and `delete' on a card, `edit', `source', `copy',
`color' and `delete' on a node with a source, `view', `copy', `replace'
and `delete' on an image node, and `focus', `restart' and `delete' on
a live node.  For example, this drops Duplicate from all bars:

  (add-hook \='rary-node-actions-filter-functions
            (lambda (_node buttons)
              (seq-remove (lambda (b) (eq (plist-get b :key) \='duplicate))
                          buttons)))")

(defconst rary-actions--icons
  (expand-file-name "icons" (file-name-directory (or load-file-name buffer-file-name "")))
  "Directory of the icons of the action bar.")

(defconst rary-actions--max 6 "Maximum number of buttons in a bar.")
(defconst rary-actions--grace 0.3
  "Seconds before the bar goes after the pointer leaves the card and the bar.")
(defconst rary-actions--fade-in 0.16 "Seconds of the fade in of the bar.")
(defconst rary-actions--fade-out 0.12 "Seconds of the fade out of the bar.")

;;; Board state

(defvar-local rary-actions--node nil "ID of the node of the bar, or nil.")
(defvar-local rary-actions--buttons nil "Buttons of the bar that shows.")
(defvar-local rary-actions--key nil "Key of the hovered button, or nil.")
(defvar-local rary-actions--alpha 0.0 "Opacity of the bar in the module.")
(defvar-local rary-actions--timer nil "Timer of the show delay or of the grace delay.")

;;; Buttons

(defun rary-actions--icon (name)
  "Return the file name of the icon NAME."
  (expand-file-name (concat name ".svg") rary-actions--icons))

(defun rary-actions--button (key tip run)
  "Return a button with KEY, its icon file KEY.svg, the TIP and the function RUN."
  (list :key key :icon (rary-actions--icon (symbol-name key)) :tip tip :run run))

(defun rary-actions--on-selection (command)
  "Return a function of a node ID that selects the node and runs COMMAND."
  (lambda (id)
    (rary-select (list id))
    (call-interactively command)))

(defun rary-actions--color (id)
  "Select node ID and show the Color menu at the pointer."
  (rary-select (list id))
  (let ((map (rary--color-menu (rary-node-color (rary-node id)))))
    (popup-menu map (if (mouse-event-p last-input-event) last-input-event
                      (list '(0 0) (selected-window))))))

(defun rary-actions-edit (id)
  "Open the editor of node ID, as the Edit button of the action bar.
Select the node, hide the action bar and run
`rary-node-activate-functions' with ID."
  (rary-select (list id))
  (unless rary-node-activate-functions
    (require 'rary-text nil t))
  (rary-actions-hide t)
  (run-hook-with-args 'rary-node-activate-functions id))

(defun rary-actions--buttons (node)
  "Return the buttons of the action bar of NODE, at most `rary-actions--max'.
The buttons of rary and of `rary-node-actions-functions' go through
`rary-node-actions-filter-functions'."
  (let* ((copy (rary-actions--button 'copy "Copy (M-w)" (rary-actions--on-selection #'rary-copy)))
         (delete (rary-actions--button 'delete "Delete (DEL)"
                                       (rary-actions--on-selection #'rary-delete-selection)))
         (own
          (cond
           ((eq (rary-node-kind node) 'image)
            (list (rary-actions--button 'view "View" #'rary-image-view)
                  copy
                  (rary-actions--button 'replace "Replace image..."
                                        (lambda (id)
                                          (rary-image-replace
                                           id (rary-image--read-file "Replace with image: "))))
                  delete))
           ((and (fboundp 'rary-live-node-p) (rary-live-node-p node))
            (list (rary-actions--button 'focus "Focus (RET)" #'rary-live-focus)
                  (rary-actions--button 'restart "Restart"
                                        (lambda (id) (rary-live-restart (list id) t)))
                  delete))
           ((not (memq (rary-node-kind node) '(card text))) nil)
           ((plist-get (rary-node-data node) :ref-type)
            (list (rary-actions--button 'edit "Edit (RET)" #'rary-actions-edit)
                  (rary-actions--button 'source "Visit source (C-c C-j)"
                                        (rary-actions--on-selection #'rary-text-visit-source))
                  copy
                  (rary-actions--button 'color "Color (c)" #'rary-actions--color)
                  delete))
           (t
            (delq nil
             (list (rary-actions--button 'edit "Edit (RET)" #'rary-actions-edit)
                   (and (rary-image--card-p node)
                        (rary-actions--button 'image "Insert image into the card"
                                              (lambda (id)
                                                (rary-image-insert-into-card
                                                 id (rary-image--read-file
                                                     "Insert image into the card: ")))))
                   copy
                   (rary-actions--button 'duplicate "Duplicate (d)"
                                         (rary-actions--on-selection #'rary-duplicate))
                   (rary-actions--button 'color "Color (c)" #'rary-actions--color)
                   delete)))))
         (more (let (out)
                 (run-hook-wrapped 'rary-node-actions-functions
                                   (lambda (fn) (setq out (append out (funcall fn node))) nil))
                 out)))
    (let ((all (append own more)))
      (run-hook-wrapped 'rary-node-actions-filter-functions
                        (lambda (fn) (setq all (funcall fn node all)) nil))
      (take rary-actions--max all))))

;;; Show and hide

(defun rary-actions--send ()
  "Send the hovered key and the opacity of the bar to the module, and redraw."
  (rary-core-set-action-bar-state rary--board (and rary-actions--key (symbol-name rary-actions--key))
                                  rary-actions--alpha)
  (rary--schedule))

(defun rary-actions--cancel ()
  "Cancel the timer of the bar."
  (when rary-actions--timer
    (cancel-timer rary-actions--timer)
    (setq rary-actions--timer nil)))

(defun rary-actions--fade (to)
  "Change the opacity of the bar to TO with an ease-out.
At the end of a fade out, remove the bar."
  (let ((from rary-actions--alpha)
        (dur (if (> to rary-actions--alpha) rary-actions--fade-in rary-actions--fade-out))
        (start (float-time)))
    (rary-run-animation
     'rary-actions
     (lambda (now)
       (when (and now rary-actions--node)
         (let ((u (if (= now 1.0e+INF) 1.0 (min 1.0 (/ (- now start) dur)))))
           (setq rary-actions--alpha (+ from (* (- to from) (- 1.0 (expt (- 1.0 u) 3)))))
           (rary-actions--send)
           (if (< u 1.0)
               t
             (when (= to 0.0)
               (rary-actions--remove))
             nil)))))))

(defun rary-actions--remove ()
  "Remove the bar from the module now."
  (when rary-actions--node
    (setq rary-actions--node nil rary-actions--buttons nil rary-actions--key nil
          rary-actions--alpha 0.0)
    (rary-core-set-action-bar rary--board nil)
    (rary--schedule)))

(defun rary-actions-show (id)
  "Show the action bar of node ID.  Return non-nil when it shows.
The bar fades in.  A bar of another node goes at once."
  (rary--check)
  (rary-actions--cancel)
  (let* ((node (rary-node id))
         (buttons (and node (rary-actions--buttons node))))
    (cond ((not buttons) (rary-actions-hide t) nil)
          ((equal id rary-actions--node)
           (rary-actions--fade 1.0)
           t)
          (t
           (rary-stop-animation 'rary-actions)
           (setq rary-actions--node id rary-actions--buttons buttons
                 rary-actions--key nil rary-actions--alpha 0.0)
           (rary-core-set-action-bar
            rary--board
            (vector id (vconcat (mapcar (lambda (b) (rary--toolbar-button
                                                     (list :key (plist-get b :key)
                                                           :icon (plist-get b :icon)
                                                           :tip (plist-get b :tip))))
                                        buttons))))
           (rary-actions--fade 1.0)
           t))))

(defun rary-actions-hide (&optional now)
  "Hide the action bar: fade it out, or remove it at once with NOW."
  (rary--check)
  (rary-actions--cancel)
  (when rary-actions--node
    (if now
        (progn (rary-stop-animation 'rary-actions)
               (rary-actions--remove))
      (rary-actions--fade 0.0))))

(defun rary-actions--fire (buffer id)
  "Show the bar of node ID on the board in BUFFER when the pointer is still on it."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq rary-actions--timer nil)
      (unless track-mouse
        (if (and id (equal (cadr (rary-hovered)) id) (memq (car (rary-hovered)) '(node actions)))
            (rary-actions-show id)
          (rary-actions-hide))))))

(defun rary-actions--later (seconds id)
  "Call `rary-actions--fire' with ID after SECONDS, in place of the pending call."
  (rary-actions--cancel)
  (setq rary-actions--timer
        (run-with-timer seconds nil #'rary-actions--fire (current-buffer) id)))

(defun rary-actions--hover (hit px _py)
  "Follow the element HIT under the pointer at canvas pixel PX.
This is in `rary-hover-functions'.  A hover without a pixel (from
Lisp, for example the film of `rary-showcase') does not show a bar."
  (when rary--board
    (let ((key (and (eq (car hit) 'actions) (equal (cadr hit) rary-actions--node) (nth 2 hit))))
      (unless (eq key rary-actions--key)
        (setq rary-actions--key key)
        (when rary-actions--node
          (rary-actions--send))))
    (pcase hit
      ((guard (not (and rary-action-bar px)))
       (rary-actions-hide))
      (`(actions ,id . ,_)
       (when (equal id rary-actions--node)
         (rary-actions--cancel)
         (when (< rary-actions--alpha 1.0)
           (rary-actions-show id))))
      (`(node ,id . ,_)
       (cond ((equal id (rary-popover)) (rary-actions-hide t))
             ((equal id rary-actions--node)
              (rary-actions--cancel)
              (when (< rary-actions--alpha 1.0)
                (rary-actions-show id)))
             ;; A bar shows: the next card takes it at once.
             ((and rary-actions--node (> rary-actions--alpha 0.5))
              (rary-actions-show id))
             (t (rary-actions-hide t)
                (rary-actions--later (if (boundp 'rary-fx-focus-delay) rary-fx-focus-delay 0.25)
                                     id))))
      (_ (cond (rary-actions--node (rary-actions--later rary-actions--grace nil))
               (t (rary-actions--cancel)))))))

(defun rary-actions--click (id key)
  "Run the button KEY of the action bar of node ID.
This is in `rary-action-bar-functions'."
  (when-let* ((b (and (equal id rary-actions--node)
                      (cl-find key rary-actions--buttons :key (lambda (b) (plist-get b :key))))))
    (funcall (plist-get b :run) id)))

(defun rary-actions--pre-command ()
  "Hide the bar at once on a press that is not on the bar.
This is in `pre-command-hook'."
  (when (and rary-actions--node (derived-mode-p 'rary-mode)
             (memq (event-basic-type last-input-event) '(mouse-1 mouse-2 mouse-3))
             (memq 'down (event-modifiers last-input-event)))
    (let* ((xy (rary--event-xy last-input-event))
           (hit (rary-hit (car xy) (cdr xy))))
      (unless (eq (car hit) 'actions)
        (rary-actions-hide t)))))

(defun rary-actions--post-command ()
  "After a drag, show the bar again when the pointer stays on the card.
This is in `post-command-hook'."
  (when (and (eq this-command 'rary-mouse-down) (derived-mode-p 'rary-mode) rary--board
             rary-action-bar (not rary-actions--node) (eq (car (rary-hovered)) 'node))
    (rary-actions--later (if (boundp 'rary-fx-focus-delay) rary-fx-focus-delay 0.25)
                         (cadr (rary-hovered)))))

(defun rary-actions--changed (op type id)
  "Remove the bar of a deleted node.  This is in `rary-change-functions'."
  (when (and rary-actions--node (eq type 'node)
             (or (and (eq op 'delete) (equal id rary-actions--node))
                 (and (eq op 'delete-many) (member rary-actions--node id))))
    (rary-actions-hide t)))

(defun rary-actions--reloaded ()
  "Forget the action bar: the new module board has none.
The next hover shows it again.  This is in `rary-module-reloaded-hook'."
  (rary-actions--cancel)
  (rary-actions--remove))

(add-hook 'rary-hover-functions #'rary-actions--hover)
(add-hook 'rary-module-reloaded-hook #'rary-actions--reloaded)
(add-hook 'rary-action-bar-functions #'rary-actions--click)
(add-hook 'rary-change-functions #'rary-actions--changed)
(add-hook 'pre-command-hook #'rary-actions--pre-command)
(add-hook 'post-command-hook #'rary-actions--post-command)

(provide 'rary-actions)
;;; rary-actions.el ends here
