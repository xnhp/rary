;;; rary-guide.el --- A pointer, key caps and a subtitle for demo films  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; The guide shows what a demo film of a board does.  A film calls
;; its commands directly, so the screen shows no click and no key.
;; The guide adds them: a mouse pointer that glides to its target, a
;; frame on the target, a click ripple, key caps and a subtitle.  The
;; module draws the guide above all (the panel and the toast too), and
;; the guide takes no clicks.
;;
;; A film calls the real command in THEN, at the moment of the gesture:
;;
;;   (rary-guide-say "Send the card")
;;   (rary-guide-click '(panel send) (lambda () (rary-panel--press 'send)))
;;
;; One gesture runs at a time, on the animation clock of the board
;; (see `rary-run-animation').  `rary-guide-busy-p' is non-nil while
;; it runs.  Without a window on a graphic frame, or with
;; `rary-animate' nil, each gesture ends at once: THEN runs before the
;; call returns.
;;
;; `rary-guide-progress' shows the step of the film, its pause and a
;; key hint below the subtitle, with a thin progress bar.

;;; Code:

(require 'cl-lib)
(require 'rary)
(require 'rary-panel)

(declare-function rary-core-set-guide "rary-core" (board guide))
(declare-function rary-core-part-box "rary-core" (board part key))

(defconst rary-guide-move-time 0.6 "Default seconds of a pointer move.")
(defconst rary-guide--fade-time 0.18 "Seconds of the fade in of the target frame.")
(defconst rary-guide--press-time 0.08 "Seconds of a press of the pointer or of the keys.")
(defconst rary-guide--release-time 0.12 "Seconds of a release of the pointer or of the keys.")
(defconst rary-guide--ripple-time 0.45 "Seconds of the click ripple.")
(defconst rary-guide--show-time 0.25 "Seconds that the key caps show before their press.")
(defconst rary-guide--spot 14.0
  "Logical pixels from a point target to the sides of its frame.")

(defvar-local rary-guide-bottom-margin 24
  "Logical pixels from the canvas bottom to the bottom of the subtitle.
A client with its own bar at the bottom of the canvas sets it larger
in the board buffer.  The next change of the guide uses it.")

(defvar-local rary-guide--at nil
  "Canvas pixel (X . Y) of the pointer tip, or nil when no pointer shows.")
(defvar-local rary-guide--press 0.0 "Press of the pointer, 0.0 (up) to 1.0 (down).")
(defvar-local rary-guide--ripple nil "Click ripple (X Y PHASE) in canvas pixels, or nil.")
(defvar-local rary-guide--frame nil "Target frame (X0 Y0 X1 Y1 ALPHA) in canvas pixels, or nil.")
(defvar-local rary-guide--text nil "Subtitle, or nil.")
(defvar-local rary-guide--keys nil "Key caps, a list of strings.")
(defvar-local rary-guide--key-press 0.0 "Press of the key caps, 0.0 (up) to 1.0 (down).")
(defvar-local rary-guide--progress nil
  "Progress of the film (STEP COUNT PAUSED HINT), or nil.
See `rary-guide-progress'.")

;;; State

(defun rary-guide--send ()
  "Send the guide to the module and schedule a redraw."
  (rary-core-set-guide
   rary--board
   (and (or rary-guide--at rary-guide--ripple rary-guide--frame rary-guide--text rary-guide--keys
            rary-guide--progress)
        (vector (and rary-guide--at
                     (vector (car rary-guide--at) (cdr rary-guide--at) rary-guide--press))
                (and rary-guide--ripple (vconcat rary-guide--ripple))
                (and rary-guide--frame (vconcat rary-guide--frame))
                rary-guide--text
                (vconcat rary-guide--keys)
                rary-guide--key-press
                rary-guide-bottom-margin
                (and rary-guide--progress (vconcat rary-guide--progress)))))
  (rary--schedule))

(defun rary-guide--live-p ()
  "Return non-nil when the gestures animate.
That is when `rary-animate' is non-nil and a window on a visible
graphic frame shows the board."
  (and rary-animate
       (cl-some (lambda (w) (display-graphic-p (window-frame w)))
                (get-buffer-window-list nil nil 'visible))))

(defun rary-guide--run (key steps)
  "Run STEPS one after the other, as the animation KEY.
STEPS is a list of (SECONDS . FN).  FN gets the part of its step
done, 0.0 to 1.0, at each frame, and 1.0 once at the end of the
step.  A step of 0 seconds calls FN once with 1.0.  Without
`rary-guide--live-p', all the steps run now."
  (let ((start (float-time))
        (buffer (current-buffer)))
    (cl-flet ((step (now)
                ;; NOW nil: stop here.  A step can end the gesture (a
                ;; new gesture in THEN): STEPS is then empty.
                (and now steps (buffer-live-p buffer)
                     (with-current-buffer buffer
                       (let ((e (- now start)))
                         (while (and steps (>= e (caar steps)))
                           (let ((s (pop steps)))
                             (setq e (- e (car s)) start (+ start (car s)))
                             (funcall (cdr s) 1.0)))
                         (when steps
                           (funcall (cdar steps) (/ e (caar steps)))
                           t))))))
      (if (rary-guide--live-p)
          (rary--animate key #'step)
        (while (step 1.0e+INF))))))

(defun rary-guide--begin ()
  "End the running gesture and remove the key caps.
The running gesture goes to its end: its THEN runs."
  (while (assoc 'rary-guide rary--anims)
    (rary--stop 'rary-guide t))
  (setq rary-guide--keys nil rary-guide--key-press 0.0))

(defun rary-guide--then (then)
  "Return the last step of a gesture: it calls THEN when THEN is non-nil."
  (list (cons 0 (lambda (_) (when then (funcall then))))))

(defun rary-guide--need-function (f what)
  "Signal an error when F is not nil and not a function.  WHAT names F."
  (unless (or (null f) (functionp f))
    (error "Bad guide %s, need a function: %S" what f)))

;;; Targets

(defun rary-guide--part (part key)
  "Return the canvas box (X0 Y0 X1 Y1) of PART KEY in the last frame, or nil.
PART and KEY are the arguments of the module function part_box.  A
pending change draws first, so that the box is the one on the screen;
in an animation frame, the box of the last frame is good."
  (when (and rary--dirty (not (eq rary--in-tick (current-buffer))))
    (rary-redraw))
  (when-let* ((b (rary-core-part-box rary--board part key)))
    (append b nil)))

(defun rary-guide--around (x y)
  "Return the small box around the canvas pixel X, Y."
  (let ((r (* rary-guide--spot rary--scale)))
    (list (- x r) (- y r) (+ x r) (+ y r))))

(defun rary-guide--panel-spot (key value)
  "Return the module part [PART N I] of the panel element KEY, or nil.
KEY is the key of a button, of a button of a buttons item, or of an
item.  For a choice, chips or a calendar, VALUE picks the row, the
option or the day; nil picks the value of the item (the first row or
option when it has none).  Nil when no panel shows or KEY is not in it."
  (let ((n (cl-position key (plist-get rary-panel--spec :buttons)
                        :key (lambda (b) (plist-get b :key)))))
    (cond
     (n (vector "button" n 0))
     ((cl-loop for item in rary-panel--items
               for n from 0
               for i = (and (eq (plist-get item :type) 'buttons)
                            (cl-position key (plist-get item :buttons) :key (lambda (b) (plist-get b :key))))
               when i return (vector "action" n i)))
     ((setq n (cl-position key rary-panel--items :key (lambda (i) (plist-get i :key))))
      (let* ((item (nth n rary-panel--items))
             (v (or value (alist-get key rary-panel--values))))
        (pcase (plist-get item :type)
          ('toggle (vector "toggle" n 0))
          ('field (vector "field" n 0))
          ((and type (or 'choice 'chips))
           (vector (if (eq type 'choice) "row" "chip") n
                   (or (cl-position v (rary-panel--choices item) :key (lambda (r) (plist-get r :value))
                                    :test #'equal)
                       0)))
          ('calendar
           (let ((i (cl-position v (rary-panel--grid item (alist-get key rary-panel--months))
                                 :test #'equal)))
             (and i (vector "day" n i))))))))))

(defun rary-guide--box (target)
  "Return the canvas box (X0 Y0 X1 Y1) of TARGET, or nil.
Nil when the last frame did not draw the part.  See `rary-guide-move'
for the forms of TARGET.  A bad form is an error."
  (pcase target
    (`(node ,id)
     (let* ((n (rary--get-node id))
            (a (rary--world-pixel (rary-node-x n) (rary-node-y n)))
            (b (rary--world-pixel (+ (rary-node-x n) (rary-node-w n))
                                  (+ (rary-node-y n) (rary-node-h n)))))
       (list (car a) (cdr a) (car b) (cdr b))))
    (`(world ,(and (pred numberp) x) ,(and (pred numberp) y))
     (let ((p (rary--world-pixel x y)))
       (rary-guide--around (car p) (cdr p))))
    (`(screen ,(and (pred numberp) x) ,(and (pred numberp) y))
     (rary-guide--around x y))
    ((and `(box . ,b) (guard (and (proper-list-p b) (= (length b) 4) (cl-every #'numberp b))))
     b)
    (`(,(and (or 'toolbar 'popover) part) ,(and (or (pred symbolp) (pred stringp)) key))
     (rary-guide--part (symbol-name part) (format "%s" key)))
    (`(panel ,key) (rary-guide--panel-box key nil))
    (`(panel ,key ,value) (rary-guide--panel-box key value))
    (_ (error "Bad guide target: %S" target))))

(defun rary-guide--panel-box (key value)
  "Return the canvas box of the panel element KEY with VALUE, or nil.
See `rary-guide--panel-spot'."
  (when-let* ((spot (rary-guide--panel-spot key value)))
    (rary-guide--part "panel" spot)))

(defun rary-guide--center (box default)
  "Return the center (X . Y) of BOX, or DEFAULT when BOX is nil."
  (if box
      (cons (/ (+ (nth 0 box) (nth 2 box)) 2.0) (/ (+ (nth 1 box) (nth 3 box)) 2.0))
    default))

(defun rary-guide--from ()
  "Return the place of the pointer: its tip, or the bottom right corner.
A pointer that does not show yet comes in from the bottom right."
  (or rary-guide--at (cons (or (rary--width) 0) (or (rary--height) 0))))

(defun rary-guide--move-steps (target seconds)
  "Return the steps of a move of the pointer to TARGET in SECONDS.
The old frame fades out at the start; the frame of TARGET fades in
when the pointer arrives.  The box of TARGET is new at each frame: the
pointer follows a target that moves."
  (let ((old rary-guide--frame) from box)
    (list (cons seconds
                (lambda (u)
                  (unless from
                    (setq from (rary-guide--from)))
                  (setq box (rary-guide--box target))
                  (let ((to (rary-guide--center box from))
                        (k (rary--ease u)))
                    (setq rary-guide--at (cons (+ (car from) (* k (- (car to) (car from))))
                                               (+ (cdr from) (* k (- (cdr to) (cdr from)))))
                          rary-guide--frame (and old (< u 0.3)
                                                 (append (take 4 old) (list (* (nth 4 old) (- 1.0 (/ u 0.3))))))))
                  (rary-guide--send)))
          (cons rary-guide--fade-time
                (lambda (u)
                  (setq rary-guide--frame (and box (append box (list (rary--ease u)))))
                  (rary-guide--send))))))

(defun rary-guide--press-step (seconds down)
  "Return a step of SECONDS that presses the pointer (DOWN non-nil) or releases it."
  (cons seconds (lambda (u)
                  (setq rary-guide--press (if down (rary--ease u) (- 1.0 (rary--ease u))))
                  (rary-guide--send))))

(defun rary-guide--ripple ()
  "Start the click ripple at the tip of the pointer.
It runs as its own animation: the next gesture does not cut it."
  (let ((at (rary-guide--from)))
    (rary-guide--run 'rary-guide-ripple
                     (list (cons rary-guide--ripple-time
                                 (lambda (u)
                                   (setq rary-guide--ripple
                                         (and (< u 1.0) (list (car at) (cdr at) (rary--ease-out u))))
                                   (rary-guide--send)))))))

;;; Public functions

(defun rary-guide-move (target &optional seconds then)
  "Move the pointer to TARGET in SECONDS, frame TARGET, then call THEN.
TARGET is one of these forms; each gives a box in canvas pixels:

- (node ID): the box of the node ID in the current view.
- (world X Y): a small box around the world point X, Y.
- (screen X Y): a small box around the canvas pixel X, Y.
- (box X0 Y0 X1 Y1): a box in canvas pixels.
- (toolbar KEY): the toolbar button KEY.
- (popover KEY): the popover button KEY.
- (panel KEY) or (panel KEY VALUE): the panel button KEY, the button
  KEY of a buttons item, or the item KEY.  For a choice, chips or a
  calendar, VALUE picks the row, the option or the day (a date); nil
  picks the value of the item.

The pointer glides to the center of the box with an ease-in-out, in
SECONDS (default `rary-guide-move-time').  The first pointer comes in
from the bottom right corner of the canvas; then it stays at its
place between two gestures.  The frame of the box fades in when the
pointer arrives, then THEN (a function with no argument) runs.  The
toolbar, popover and panel boxes come from the last frame: a part
that does not show gives no box, and the pointer then stays at its
place.  A move removes the key caps.

A new gesture first ends the running one: its THEN runs.  Without a
window on a graphic frame, or with `rary-animate' nil, the move ends
at once and THEN runs before the call returns.  A bad argument
signals an error."
  (rary--check)
  (unless (or (null seconds) (and (numberp seconds) (>= seconds 0)))
    (error "Bad guide seconds, need 0 or more: %S" seconds))
  (rary-guide--need-function then "THEN")
  (rary-guide--box target)
  (rary-guide--begin)
  (rary-guide--run 'rary-guide
                   (append (rary-guide--move-steps target (or seconds rary-guide-move-time))
                           (rary-guide--then then))))

(defun rary-guide-click (target &optional then)
  "Move the pointer to TARGET, click there, then call THEN.
The pointer presses (it gets a bit smaller), a ripple starts from its
tip, the pointer comes up, then THEN (a function with no argument)
runs: THEN is the real action of the film, for example
`rary-panel--press'.  See `rary-guide-move' for TARGET and for the
gesture rules."
  (rary--check)
  (rary-guide--need-function then "THEN")
  (rary-guide--box target)
  (rary-guide--begin)
  (rary-guide--run 'rary-guide
                   (append (rary-guide--move-steps target rary-guide-move-time)
                           (list (rary-guide--press-step rary-guide--press-time t)
                                 (cons 0 (lambda (_) (rary-guide--ripple)))
                                 (rary-guide--press-step rary-guide--release-time nil))
                           (rary-guide--then then))))

(defun rary-guide-drag (from to seconds &optional step-fn then)
  "Drag with the pointer from FROM to TO in SECONDS, then call THEN.
The pointer moves to FROM (see `rary-guide-move' for the targets and
for the gesture rules), presses, moves to TO in SECONDS with an
ease-in-out, and comes up.  During the drag, STEP-FN (a function or
nil) gets the eased part of the drag done, 0.0 to 1.0, at each frame:
the pointer is at FROM + PART x (TO - FROM), and the client moves its
element with it.  STEP-FN gets 1.0 at the end.  Then THEN (a function
with no argument) runs."
  (rary--check)
  (unless (and (numberp seconds) (>= seconds 0))
    (error "Bad guide seconds, need 0 or more: %S" seconds))
  (rary-guide--need-function step-fn "STEP-FN")
  (rary-guide--need-function then "THEN")
  (rary-guide--box from)
  (rary-guide--box to)
  (rary-guide--begin)
  (let (a b)
    (rary-guide--run
     'rary-guide
     (append (rary-guide--move-steps from rary-guide-move-time)
             (list (rary-guide--press-step rary-guide--press-time t)
                   (cons seconds
                         (lambda (u)
                           (unless a
                             (setq a (rary-guide--from)
                                   b (rary-guide--center (rary-guide--box to) a)
                                   rary-guide--frame nil))
                           (let ((k (rary--ease u)))
                             (setq rary-guide--at (cons (+ (car a) (* k (- (car b) (car a))))
                                                        (+ (cdr a) (* k (- (cdr b) (cdr a))))))
                             (rary-guide--send)
                             (when step-fn
                               (funcall step-fn k)))))
                   (rary-guide--press-step rary-guide--release-time nil))
             (rary-guide--then then)))))

(defun rary-guide-keys (keys &optional then)
  "Show the key caps KEYS, press them, then call THEN.
KEYS is a list of strings, one for each cap (for example (\"C-/\")
or (\"E\")), or a string of key names with spaces between them (for
example \"C-x C-s\").  The caps show at the left of the subtitle.
They go down, THEN (a function with no argument) runs, and they come
up.  They stay until the next gesture or subtitle.  See
`rary-guide-move' for the gesture rules."
  (rary--check)
  (let ((keys (if (stringp keys) (split-string keys " " t) keys)))
    (unless (and (proper-list-p keys) keys (cl-every #'stringp keys))
      (error "Bad guide keys, need a string or a list of strings: %S" keys))
    (rary-guide--need-function then "THEN")
    (rary-guide--begin)
    (setq rary-guide--keys keys)
    (rary-guide--send)
    (rary-guide--run 'rary-guide
                     (append (list (cons rary-guide--show-time #'ignore)
                                   (cons rary-guide--press-time
                                         (lambda (u) (setq rary-guide--key-press (rary--ease u)) (rary-guide--send))))
                             (rary-guide--then then)
                             (list (cons rary-guide--release-time
                                         (lambda (u) (setq rary-guide--key-press (- 1.0 (rary--ease u)))
                                           (rary-guide--send))))))))

(defun rary-guide-say (text)
  "Show the subtitle TEXT at the bottom center of the canvas.
TEXT nil or \"\" removes it.  A new subtitle removes the key caps:
call `rary-guide-keys' after it.  The subtitle is a pill in the
background color of the theme, at most 70 % of the canvas wide (a long
text wraps), `rary-guide-bottom-margin' above the canvas bottom."
  (rary--check)
  (unless (or (null text) (stringp text))
    (error "Bad guide text, need a string or nil: %S" text))
  (setq rary-guide--text (and text (not (string-empty-p text)) text)
        rary-guide--keys nil
        rary-guide--key-press 0.0)
  (rary-guide--send))

(defun rary-guide-progress (step count &optional paused hint)
  "Show the progress of the film: step STEP of COUNT.
STEP and COUNT are integers with 1 <= STEP <= COUNT.  PAUSED non-nil
tells that the film is in pause.  HINT is a short string or nil, for
example the keys of the film: \"Space pause, arrows steps\".  The
client gives its text and its language.

The subtitle pill gets a foot line below its text: a glyph (two bars
when the film plays, a triangle in pause), \"STEP / COUNT\" and HINT
in a muted ink.  A thin bar along the bottom of the pill fills in the
accent color on STEP / COUNT of its width.  In pause, the border of
the pill takes the accent color.  Without a subtitle, the pill shows
the foot and the bar only.

STEP nil removes the progress; COUNT, PAUSED and HINT are then not
used.  `rary-guide-say' keeps the progress, `rary-guide-hide' removes
it.  A bad argument signals an error."
  (rary--check)
  (when step
    (unless (and (natnump step) (natnump count) (<= 1 step count))
      (error "Bad guide progress, need integers 1 <= STEP <= COUNT: %S %S" step count))
    (unless (or (null hint) (stringp hint))
      (error "Bad guide hint, need a string or nil: %S" hint)))
  (setq rary-guide--progress (and step (list step count (and paused t) hint)))
  (rary-guide--send))

(defun rary-guide-unframe ()
  "Remove the frame of the target.  The pointer stays at its place.
A film calls it when the target goes away, or before a key acts."
  (rary--check)
  (when rary-guide--frame
    (setq rary-guide--frame nil)
    (rary-guide--send)))

(defun rary-guide-hide ()
  "Remove the guide: pointer, frame, ripple, keys, subtitle and progress.
Stop the running gesture: its THEN does not run.  The next pointer
comes in from the bottom right corner again."
  (rary--check)
  (rary--stop 'rary-guide)
  (rary--stop 'rary-guide-ripple)
  (setq rary-guide--at nil rary-guide--press 0.0 rary-guide--ripple nil rary-guide--frame nil
        rary-guide--text nil rary-guide--keys nil rary-guide--key-press 0.0 rary-guide--progress nil)
  (rary-guide--send))

(defun rary-guide-busy-p ()
  "Return non-nil while a gesture of the guide runs.
A film waits for nil before its next gesture.  The click ripple does
not count."
  (rary--check)
  (and (assoc 'rary-guide rary--anims) t))

(defun rary-guide--reloaded ()
  "Send the guide to the new module board.
This is in `rary-module-reloaded-hook'."
  (when (or rary-guide--at rary-guide--ripple rary-guide--frame rary-guide--text rary-guide--keys
            rary-guide--progress)
    (rary-guide--send)))

(add-hook 'rary-module-reloaded-hook #'rary-guide--reloaded)

(provide 'rary-guide)
;;; rary-guide.el ends here
