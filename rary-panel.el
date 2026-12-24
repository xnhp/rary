;;; rary-panel.el --- Panels, the board title and the empty hint  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; A panel is a dialog on the canvas of a board: a title, sections of
;; items (a choice list, a segmented control, a switch, a text field, a
;; paragraph, key hints) and buttons.  The module draws it above all, with a scrim
;; when it is centered.  While it shows, the keys and the mouse of the
;; board go to the panel.  Entry points: `rary-show-panel',
;; `rary-panel-update' and `rary-hide-panel'.
;;
;; The board title is a pill at the top left of the canvas
;; (`rary-set-board-title'), and the empty hint a centered text that
;; shows while the board has no node (`rary-set-empty-hint').
;;
;; A toast is a short message at the bottom center of the canvas, with
;; one text button (`rary-show-toast', `rary-hide-toast').

;;; Code:

(require 'cl-lib)
(require 'time-date)
(require 'rary)

(declare-function rary-core-set-panel "rary-core" (board panel))
(declare-function rary-core-set-panel-hover "rary-core" (board hover))
(declare-function rary-core-set-panel-banner "rary-core" (board svg))
(declare-function rary-core-set-panel-fade "rary-core" (board alpha rise))
(declare-function rary-core-set-board-title "rary-core" (board title))
(declare-function rary-core-set-empty-hint "rary-core" (board hint))
(declare-function rary-core-hit "rary-core" (board x y tolerance))
(declare-function rary-core-set-toolbar-hover "rary-core" (board key))
(declare-function rary-core-set-panel-scroll "rary-core" (board scroll bar))
(declare-function rary-core-panel-body "rary-core" (board))
(declare-function rary-core-set-toast "rary-core" (board toast))
(declare-function rary-core-set-toast-look "rary-core" (board hover alpha rise))

(defconst rary-panel--open-time 0.16 "Seconds of the open motion of a panel.")
(defconst rary-panel--close-time 0.12 "Seconds of the close motion of a panel.")
(defconst rary-panel--rise 8.0 "Logical pixels of the rise of a panel that opens.")
(defconst rary-panel--max-rows 12 "Rows that a choice list shows before it scrolls.")
(defconst rary-panel--hint-in 0.18 "Seconds of the fade in of the empty hint.")
(defconst rary-panel--hint-out 0.14 "Seconds of the fade out of the empty hint.")
(defconst rary-panel--wheel-step 80.0 "Logical pixels of the body scroll of one wheel notch.")
(defconst rary-panel--glide-time 0.15 "Seconds of the body glide of one wheel notch.")
(defconst rary-panel--reveal-time 0.18 "Seconds of the body scroll to the focused item.")
(defconst rary-panel--reveal-pad 12.0
  "Logical pixels between the focused item and the body edge after a scroll to it.")
(defconst rary-panel--bar-wait 0.8 "Seconds without a scroll before the scroll bar fades out.")
(defconst rary-panel--bar-time 0.2 "Seconds of the fade out of the scroll bar.")

(defvar-local rary-panel--spec nil "SPEC of the panel that shows, or nil.")
(defvar-local rary-panel--callback nil "CALLBACK of the panel that shows.")
(defvar-local rary-panel--items nil
  "The items of the panel, all sections in order, a list of plists.")
(defvar-local rary-panel--values nil "Alist (KEY . VALUE) of the panel items.")
(defvar-local rary-panel--scroll nil "Alist (KEY . FIRST-ROW) of the choice lists.")
(defvar-local rary-panel--months nil "Alist (KEY . (YEAR MONTH)) of the month that each calendar shows.")
(defvar-local rary-panel--focus nil "Key of the focused item, or nil.")
(defvar-local rary-panel--hover nil "The hovered part [PART N I] in the module, or nil.")
(defvar-local rary-panel--alpha 0.0 "Opacity of the panel in the module.")
(defvar-local rary-panel--title nil "List (TITLE SUBTITLE ICON) of the board title, or nil.")
(defvar-local rary-panel--title-hover nil "Non-nil when the pointer is on the board title.")
(defvar-local rary-panel--hint nil "List (TITLE TEXT KEYS) of the empty hint, or nil.")
(defvar-local rary-panel--hint-alpha 0.0 "Opacity of the empty hint in the module.")
(defvar-local rary-panel--top 0.0 "Scroll of the panel body in logical pixels.")
(defvar-local rary-panel--goal 0.0 "Scroll at the end of the running body glide.")
(defvar-local rary-panel--bar 0.0 "Opacity of the scroll bar of the panel body.")
(defvar-local rary-panel--bar-timer nil "Timer of the fade out of the scroll bar, or nil.")
(defvar-local rary-panel--hint-on nil
  "Non-nil when the empty hint shows or fades in, nil when it fades out or is off.")
(defvar-local rary-panel--edit nil
  "The edit of a field that runs, a list (TOKEN KEY OLD), or nil.
TOKEN is the catch tag of the minibuffer read, KEY the key of the
field and OLD its value before the edit.")
(defvar-local rary-panel--caret 0 "Char index of the caret in the field in edit.")

;;; Spec

(defun rary-panel--plist (plist keys what)
  "Signal an error unless PLIST is a plist with keys in KEYS.
WHAT names the plist in the message."
  (unless (and (proper-list-p plist) (cl-evenp (length plist))
               (cl-loop for k in plist by #'cddr always (memq k keys)))
    (error "Bad panel %s, the keys are %S: %S" what keys plist)))

(defun rary-panel--need (ok what value)
  "Signal an error about WHAT and VALUE unless OK."
  (unless ok
    (error "Bad panel %s: %S" what value)))

(defun rary-panel--check-item (item)
  "Signal an error unless ITEM is a good panel item."
  (unless (and (proper-list-p item) (plist-get item :type))
    (error "Bad panel item, it needs a :type: %S" item))
  (let ((type (plist-get item :type)))
    (pcase type
      ((or 'choice 'chips)
       (let* ((choice (eq type 'choice))
              (list-key (if choice :rows :options))
              (list (plist-get item list-key)))
         (rary-panel--plist item (if choice '(:type :key :rows :value :radio) '(:type :key :options :value))
                            "item")
         (rary-panel--need (memq (plist-get item :radio) '(nil t)) "choice :radio (t or nil)" item)
         (rary-panel--need (and (consp list) (proper-list-p list)) (format "%s %s" type list-key) list)
         (dolist (r list)
           (rary-panel--plist r (if choice '(:value :title :detail :icon :color :badge :disabled :image)
                                  '(:value :label :color :icon :node :disabled :image))
                              (if choice "row" "option"))
           (rary-panel--need (stringp (plist-get r (if choice :title :label)))
                             (if choice "row :title" "option :label") r)
           (dolist (k (if choice '(:detail :icon :badge) '(:icon)))
             (rary-panel--need (string-or-null-p (plist-get r k)) (format "%s %s" (if choice "row" "option") k) r))
           (let ((f (plist-get r :image)))
             (rary-panel--need (or (null f) (rary--image-file-p f))
                               (format "%s :image (an absolute file name of an SVG, PNG, JPEG or GIF image)"
                                       (if choice "row" "option"))
                               r))
           (unless choice
             (rary-panel--need (not (and (plist-get r :node) (plist-get r :image)))
                               "option, :node or :image (not the two)" r)
             (rary-panel--check-node (plist-get r :node) "option :node"))
           (let ((c (plist-get r :color)))
             (rary-panel--need (or (null c) (and (stringp c) (color-name-to-rgb c)))
                               (format "%s :color (a color name or nil)" (if choice "row" "option")) r)))
         (rary-panel--need (or (null (plist-get item :value))
                               (cl-member (plist-get item :value) list
                                          :key (lambda (r) (plist-get r :value)) :test #'equal))
                           (format "%s :value (not in %s)" type list-key) item)))
      ('toggle
       (rary-panel--plist item '(:type :key :label :detail :value) "item")
       (rary-panel--need (stringp (plist-get item :label)) "toggle :label" item)
       (rary-panel--need (string-or-null-p (plist-get item :detail)) "toggle :detail" item)
       (rary-panel--need (memq (plist-get item :value) '(nil t)) "toggle :value (t or nil)" item))
      ('field
       (rary-panel--plist item '(:type :key :label :prompt :value :placeholder :detail :error
                                 :history :completions :submit :list)
                          "item")
       (dolist (k '(:value :label :prompt :placeholder :detail :error))
         (rary-panel--need (string-or-null-p (plist-get item k)) (format "field %s" k) item))
       (rary-panel--need (symbolp (plist-get item :history)) "field :history (a symbol)" item)
       (rary-panel--need (and (proper-list-p (plist-get item :completions))
                              (cl-every #'stringp (plist-get item :completions)))
                         "field :completions (a list of strings)" item)
       (rary-panel--need (memq (plist-get item :submit) '(nil t)) "field :submit (t or nil)" item)
       (rary-panel--need (symbolp (plist-get item :list)) "field :list (the key of a choice item)" item))
      ('text
       (rary-panel--plist item '(:type :text :face) "item")
       (rary-panel--need (stringp (plist-get item :text)) "text :text" item)
       (rary-panel--need (memq (plist-get item :face) '(nil dim normal code)) "text :face" item))
      ('preview
       (rary-panel--plist item '(:type :node :height) "item")
       (rary-panel--need (plist-get item :node) "preview :node" item)
       (rary-panel--check-node (plist-get item :node) "preview :node")
       (let ((h (plist-get item :height)))
         (rary-panel--need (or (null h) (and (numberp h) (<= 20 h 2000))) "preview :height (20 to 2000)" item)))
      ('buttons
       (rary-panel--plist item '(:type :buttons) "item")
       (let ((buttons (plist-get item :buttons)))
         (rary-panel--need (and (consp buttons) (proper-list-p buttons)) "buttons :buttons" item)
         (dolist (b buttons)
           (rary-panel--plist b '(:key :label :icon :hint :disabled :bind) "item button")
           (rary-panel--need (and (plist-get b :key) (symbolp (plist-get b :key))
                                  (not (memq (plist-get b :key) '(cancel change month))))
                             "item button :key (a symbol, not cancel, change or month)" b)
           (rary-panel--need (stringp (plist-get b :label)) "item button :label" b)
           (dolist (k '(:icon :hint))
             (rary-panel--need (string-or-null-p (plist-get b k)) (format "item button %s" k) b))
           (rary-panel--check-bind b "item button"))))
      ('calendar
       (rary-panel--plist item '(:type :key :value :month :today :first-day :day-names :month-names :marks)
                          "item")
       (dolist (k '(:value :today))
         (rary-panel--need (or (null (plist-get item k)) (rary-panel--date-p (plist-get item k)))
                           (format "calendar %s (a date (YEAR MONTH DAY) or nil)" k) item))
       (let ((m (plist-get item :month)))
         (rary-panel--need (or (null m) (and (proper-list-p m) (= (length m) 2) (cl-every #'natnump m)
                                             (<= 1 (nth 1 m) 12)))
                           "calendar :month (a month (YEAR MONTH) or nil)" item))
       (rary-panel--need (memq (plist-get item :first-day) '(nil 0 1 2 3 4 5 6))
                         "calendar :first-day (0 for Sunday to 6 for Saturday)" item)
       (dolist (k '((:day-names . 7) (:month-names . 12)))
         (let ((v (plist-get item (car k))))
           (rary-panel--need (or (null v) (and (proper-list-p v) (= (length v) (cdr k)) (cl-every #'stringp v)))
                             (format "calendar %s (a list of %d strings)" (car k) (cdr k)) item)))
       (rary-panel--need (and (proper-list-p (plist-get item :marks))
                              (cl-every #'rary-panel--date-p (plist-get item :marks)))
                         "calendar :marks (a list of dates (YEAR MONTH DAY))" item))
      ('keys
       (rary-panel--plist item '(:type :rows) "item")
       (rary-panel--need (and (proper-list-p (plist-get item :rows))
                              (cl-every (lambda (r) (and (consp r) (stringp (car r)) (stringp (cdr r))))
                                        (plist-get item :rows)))
                         "keys :rows, need ((KEY . DESCRIPTION) ...)" item))
      (_ (error "Bad panel item :type %S, need choice, chips, toggle, field, calendar, text, keys, preview or buttons" type)))
    (when (memq type '(choice chips toggle field calendar))
      (rary-panel--need (and (plist-get item :key) (symbolp (plist-get item :key))) "item :key" item))))

(defconst rary-panel--node-keys '(:title :text :format :color :style :w :h :footer :data
                                  :theme :background :pattern)
  "Keys of the node plist of a preview item or of a chip.
:theme, :background and :pattern are the look of the sample, not keys
of the node: see `rary-panel--sample-theme'.")

(defun rary-panel--check-node (node what)
  "Signal an error about WHAT unless NODE is nil or a node plist of a sample card.
See `rary-panel--node-keys'."
  (when node
    (rary-panel--plist node rary-panel--node-keys what)
    (cl-loop for (k v) on node by #'cddr
             do (pcase k
                  ((or :w :h) (rary-panel--need (and (numberp v) (> v 0)) (format "%s %s" what k) node))
                  (:data (rary-panel--need (listp v) (format "%s :data" what) node))
                  (:theme (rary-panel--need (or (memq v '(nil light dark)) (and (vectorp v) (= (length v) 8)))
                                            (format "%s :theme" what) node))
                  (:background (rary-panel--need (rary--color-p v) (format "%s :background" what) node))
                  (:pattern (rary-panel--need (memq v (cons nil rary--patterns)) (format "%s :pattern" what) node))
                  (_ (rary-panel--need (funcall (alist-get k rary--node-keys) v)
                                       (format "%s %s" what k) node))))))

(defun rary-panel--sample-theme (node)
  "Return the theme vector of the sample NODE, a node plist, or nil.
Nil means the theme of the board.  NODE has a look of its own when it
has the key :theme or :background.  :theme is `light' or `dark' (the
built-in palettes of `rary-set-appearance', with the font of the
board), or a theme vector of `rary-theme'; nil is the palette of the
board.  :background is a color #xRRGGBB, or nil for the background of
that palette; without the key, the background color of the board.  A
tint of `rary-background-colors' shows its color for that palette."
  (when (or (plist-member node :theme) (plist-member node :background))
    (let* ((theme (plist-get node :theme))
           (v (if (vectorp theme)
                  (copy-sequence theme)
                (let ((rary--appearance (or theme rary--appearance)))
                  (rary--look-palette))))
           (color (if (plist-member node :background)
                      (plist-get node :background)
                    rary--background-color)))
      (when color
        (aset v 0 (rary--background-tone color (rary-dark-p v))))
      v)))

(defun rary-panel--sample (node)
  "Return the module vector [NODE STYLE THEME PATTERN] of the sample NODE, or nil.
NODE is the node plist of a preview item or of a tile.  The node is a `card'
of 200 x 120 world units by default; its text has the format functions
of the board.  THEME is a theme vector or nil (see
`rary-panel--sample-theme'), PATTERN the name of the pattern of :pattern
or nil: nil is the theme or the pattern of the board."
  (and node
       ;; The first value of a key wins: the keys of NODE, then the defaults.
       (let* ((keys (cl-loop for (k v) on node by #'cddr
                             unless (memq k '(:theme :background :pattern)) nconc (list k v)))
              (n (apply #'make-rary-node (append keys '(:id "sample" :x 0 :y 0 :w 200 :h 120 :kind card)))))
         (vector (rary--node-vector n) (rary--style-vector (rary-node-style n))
                 (rary-panel--sample-theme node)
                 (and (plist-get node :pattern) (symbol-name (plist-get node :pattern)))))))

(defun rary-panel--check-bind (button what)
  "Signal an error unless the :bind of BUTTON is nil or a valid key.
WHAT names the button in the error."
  (let ((k (plist-get button :bind)))
    (rary-panel--need (or (null k) (and (stringp k) (key-valid-p k)))
                      (format "%s :bind (a key for `key-valid-p')" what) button)))

(defun rary-panel--check (spec)
  "Signal an error unless SPEC is a good panel spec.  Return its items.
The items are those of all sections, in order."
  (rary-panel--plist spec '(:title :subtitle :icon :image :banner :width :columns :anchor :sections :buttons :footer :focus)
                     "spec")
  (when-let* ((b (plist-get spec :banner)))
    (rary-panel--plist b '(:svg :height) "banner")
    (rary-panel--need (stringp (plist-get b :svg)) "banner :svg (the text of an SVG document)" b)
    (rary-panel--need (and (numberp (plist-get b :height)) (<= 16 (plist-get b :height) 400))
                      "banner :height (16 to 400)" b))
  (let ((f (plist-get spec :image)))
    (rary-panel--need (or (null f) (rary--image-file-p f))
                      ":image (an absolute file name of an SVG, PNG, JPEG or GIF image)" f))
  (let ((c (plist-get spec :columns)))
    (rary-panel--need (and (proper-list-p c) (cl-every (lambda (w) (and (numberp w) (<= 60 w 2000))) c))
                      ":columns (widths of 60 to 2000)" c))
  (rary-panel--need (stringp (plist-get spec :title)) ":title" (plist-get spec :title))
  (dolist (k '(:subtitle :icon :footer))
    (rary-panel--need (string-or-null-p (plist-get spec k)) k (plist-get spec k)))
  (let ((w (plist-get spec :width)))
    (rary-panel--need (or (null w) (and (numberp w) (<= 120 w 2000))) ":width (120 to 2000)" w))
  (let ((a (plist-get spec :anchor)))
    (rary-panel--need (or (null a) (and (rary--id-p a) (gethash a rary--nodes)))
                      ":anchor (a node ID of the board)" a))
  (rary-panel--need (proper-list-p (plist-get spec :sections)) ":sections" (plist-get spec :sections))
  (let ((items nil) (keys nil))
    (dolist (sec (plist-get spec :sections))
      (rary-panel--plist sec '(:label :items :column) "section")
      (rary-panel--need (string-or-null-p (plist-get sec :label)) "section :label" sec)
      (let ((c (plist-get sec :column)))
        (rary-panel--need (or (null c) (and (natnump c) (< 0 c) (<= c (max 1 (length (plist-get spec :columns))))))
                          "section :column (1 to the number of :columns)" sec))
      (rary-panel--need (proper-list-p (plist-get sec :items)) "section :items" sec)
      (dolist (item (plist-get sec :items))
        (rary-panel--check-item item)
        (when-let* ((k (plist-get item :key)))
          (rary-panel--need (not (memq k keys)) "item :key (two items have it)" k)
          (push k keys))
        (push item items)))
    (let ((buttons (plist-get spec :buttons)) (bkeys nil))
      (rary-panel--need (proper-list-p buttons) ":buttons" buttons)
      (dolist (b buttons)
        (rary-panel--plist b '(:key :label :primary :stay :hint :bind) "button")
        (rary-panel--check-bind b "button")
        (let ((k (plist-get b :key)))
          (rary-panel--need (and k (symbolp k) (not (memq k '(cancel change month))) (not (memq k bkeys)))
                            "button :key (a new symbol, not cancel, change or month)" b)
          (push k bkeys))
        (rary-panel--need (stringp (plist-get b :label)) "button :label" b)
        (rary-panel--need (string-or-null-p (plist-get b :hint)) "button :hint" b)
        (rary-panel--need (memq (plist-get b :stay) '(nil t)) "button :stay (t or nil)" b))
      (rary-panel--need (<= (cl-count-if (lambda (b) (plist-get b :primary)) buttons) 1)
                        ":buttons (one primary button at most)" buttons))
    (let ((f (plist-get spec :focus)))
      (rary-panel--need (or (null f) (memq f keys)) ":focus (the key of an item)" f))
    (dolist (i items)
      (when (eq (plist-get i :type) 'calendar)
        (let ((k (rary-panel--month-key (plist-get i :key))))
          (rary-panel--need (not (memq k keys)) "item :key (the month key of a calendar)" k))))
    (nreverse items)))

;;; Calendar

(defconst rary-panel--day-names '("Su" "Mo" "Tu" "We" "Th" "Fr" "Sa")
  "Default names of the days of a calendar item, from Sunday.")

(defconst rary-panel--month-names
  '("January" "February" "March" "April" "May" "June" "July" "August"
    "September" "October" "November" "December")
  "Default names of the months of a calendar item.")

(defun rary-panel--date-p (date)
  "Return non-nil when DATE is a good date (YEAR MONTH DAY)."
  (and (proper-list-p date) (= (length date) 3) (cl-every #'natnump date)
       (<= 1 (nth 1 date) 12) (<= 1 (nth 2 date) (date-days-in-month (nth 0 date) (nth 1 date)))))

(defun rary-panel--time (year month day)
  "Return the decoded time of noon UTC of YEAR MONTH DAY.
A day or a month out of range goes to the next or the previous month or year."
  (decode-time (encode-time (list 0 0 12 day month year nil nil t)) t))

(defun rary-panel--date (year month day)
  "Return the date (YEAR MONTH DAY).
A DAY or a MONTH out of range goes to the next or the previous month or year."
  (let ((tm (rary-panel--time year month day)))
    (list (decoded-time-year tm) (decoded-time-month tm) (decoded-time-day tm))))

(defun rary-panel--today (item)
  "Return the :today of the calendar ITEM, else the date of today."
  (or (plist-get item :today)
      (let ((tm (decode-time)))
        (list (decoded-time-year tm) (decoded-time-month tm) (decoded-time-day tm)))))

(defun rary-panel--grid (item month)
  "Return the 42 dates of the 6 weeks of the calendar ITEM for MONTH.
MONTH is (YEAR MONTH).  The first date is the first day of the week
\(:first-day) of the week of the first day of MONTH."
  (pcase-let* ((`(,y ,m) month)
               (wd (decoded-time-weekday (rary-panel--time y m 1)))
               (off (mod (- wd (or (plist-get item :first-day) 1)) 7)))
    (cl-loop for i below 42 collect (rary-panel--date y m (+ 1 (- off) i)))))

(defun rary-panel--calendar-months (items old)
  "Return the alist (KEY . (YEAR MONTH)) of the months of the calendar ITEMS.
A month is the :month of the item, else its month in the alist OLD,
else the month of its value, else the month of its :today or of today."
  (cl-loop for i in items
           for k = (plist-get i :key)
           when (eq (plist-get i :type) 'calendar)
           collect (cons k (or (plist-get i :month) (cdr (assq k old))
                               (take 2 (or (alist-get k rary-panel--values) (rary-panel--today i)))))))

(defun rary-panel--calendar-vector (item)
  "Return the module vector of the calendar ITEM."
  (let* ((key (plist-get item :key))
         (month (alist-get key rary-panel--months))
         (value (alist-get key rary-panel--values))
         (today (plist-get item :today))
         (marks (plist-get item :marks))
         (first (or (plist-get item :first-day) 1))
         (names (or (plist-get item :day-names)
                    (cl-loop for i below 7 collect (nth (mod (+ first i) 7) rary-panel--day-names)))))
    (vector "calendar"
            (format "%s %d" (nth (1- (nth 1 month)) (or (plist-get item :month-names) rary-panel--month-names))
                    (car month))
            (vconcat names)
            (vconcat (mapcar (lambda (d)
                               (vector (number-to-string (nth 2 d)) (/= (nth 1 d) (nth 1 month))
                                       (equal d value) (equal d today) (and (member d marks) t)))
                             (rary-panel--grid item month))))))

(defun rary-panel--calendar-move (days &optional months)
  "Move the value of the focused calendar by DAYS days, or by MONTHS months.
A move by months keeps the day, at most the last day of the new month.
Without a value, start from :today or today.  The month that shows
follows the value."
  (let ((item (rary-panel--focused)))
    (when (eq (plist-get item :type) 'calendar)
      (pcase-let ((`(,y ,m ,d) (or (alist-get rary-panel--focus rary-panel--values) (rary-panel--today item))))
        (rary-panel--set rary-panel--focus
                         (if months
                             (let ((first (rary-panel--date y (+ m months) 1)))
                               (list (car first) (nth 1 first)
                                     (min d (date-days-in-month (car first) (nth 1 first)))))
                           (rary-panel--date y m (+ d days))))
        (rary-panel--reveal)))))

;;; State

(defun rary-panel--rgb (color)
  "Return the color name COLOR as an integer #xRRGGBB, or nil for nil.
A \"#RRGGBB\" name gives its value also without a graphic display."
  (cond ((null color) nil)
        ((string-match-p "\\`#[[:xdigit:]]\\{6\\}\\'" color) (string-to-number (substring color 1) 16))
        (t (rary--rgb color))))

(defun rary-panel--item (key)
  "Return the item KEY of the panel, or nil."
  (cl-find key rary-panel--items :key (lambda (i) (plist-get i :key))))

(defun rary-panel--choices (item)
  "Return the rows or the options of ITEM."
  (plist-get item (if (eq (plist-get item :type) 'choice) :rows :options)))

(defun rary-panel--index (item)
  "Return the index of the selected row or option of ITEM, or nil."
  (let ((v (alist-get (plist-get item :key) rary-panel--values)))
    (and v (cl-position v (rary-panel--choices item)
                        :key (lambda (r) (plist-get r :value)) :test #'equal))))

(defun rary-panel--initial (item)
  "Return the :value of ITEM, with \"\" for a field without a value."
  (if (eq (plist-get item :type) 'field)
      (or (plist-get item :value) "")
    (plist-get item :value)))

(defun rary-panel--focusable ()
  "Return the keys of the items that take the focus, in order."
  (cl-loop for i in rary-panel--items
           when (memq (plist-get i :type) '(choice chips toggle field calendar)) collect (plist-get i :key)))

(defun rary-panel--month-key (key)
  "Return the key of the month that the calendar KEY shows: KEY-month."
  (intern (format "%s-month" key)))

(defun rary-panel--values ()
  "Return the alist (KEY . VALUE) of all items with a value, in order.
After the value of a calendar KEY comes (KEY-month . (YEAR MONTH)),
the month that it shows."
  (cl-loop for k in (rary-panel--focusable)
           collect (cons k (alist-get k rary-panel--values))
           when (assq k rary-panel--months)
           collect (cons (rary-panel--month-key k) (alist-get k rary-panel--months))))

(defun rary-panel--vector ()
  "Return the module vector of the panel."
  (let ((spec rary-panel--spec)
        (s (lambda (v) (or v ""))))
    (vector
     (plist-get spec :title) (funcall s (plist-get spec :subtitle))
     (or (plist-get spec :image) (plist-get spec :icon))
     (float (or (plist-get spec :width) 480)) (plist-get spec :anchor)
     (vconcat
      (mapcar
       (lambda (sec)
         (vector
          (funcall s (plist-get sec :label))
          (vconcat
           (mapcar
            (lambda (item)
              (pcase (plist-get item :type)
                ('choice (vector "choice"
                                 (vconcat (mapcar (lambda (r)
                                                    (vector (plist-get r :title)
                                                            (funcall s (plist-get r :detail))
                                                            (plist-get r :icon)
                                                            (funcall s (plist-get r :badge))
                                                            (and (plist-get r :disabled) t)
                                                            (rary-panel--rgb (plist-get r :color))
                                                            (plist-get r :image)))
                                                  (plist-get item :rows)))
                                 (rary-panel--index item)
                                 (alist-get (plist-get item :key) rary-panel--scroll 0)
                                 (or (not (plist-member item :radio)) (plist-get item :radio))))
                ('chips (vector "chips"
                                (vconcat (mapcar (lambda (o)
                                                   (vector (plist-get o :label)
                                                           (and (plist-get o :disabled) t)
                                                           (rary-panel--rgb (plist-get o :color))
                                                           (plist-get o :icon)
                                                           (rary-panel--sample (plist-get o :node))
                                                           (plist-get o :image)))
                                                 (plist-get item :options)))
                                (rary-panel--index item)))
                ('preview (vector "preview" (rary-panel--sample (plist-get item :node))
                                  (float (or (plist-get item :height) 180))))
                ('buttons (vector "buttons"
                                  (vconcat (mapcar (lambda (b)
                                                     (vector (plist-get b :label) (funcall s (plist-get b :hint))
                                                             (plist-get b :icon) (and (plist-get b :disabled) t)))
                                                   (plist-get item :buttons)))))
                ('toggle (vector "toggle" (plist-get item :label)
                                 (funcall s (plist-get item :detail))
                                 (alist-get (plist-get item :key) rary-panel--values)))
                ('field (let ((key (plist-get item :key)))
                          (vector "field" (funcall s (plist-get item :label))
                                  (alist-get key rary-panel--values)
                                  (funcall s (plist-get item :placeholder))
                                  (funcall s (plist-get item :detail))
                                  (and (eq key (nth 1 rary-panel--edit)) rary-panel--caret)
                                  (funcall s (plist-get item :error)))))
                ('calendar (rary-panel--calendar-vector item))
                ('text (vector "text" (plist-get item :text)
                               (symbol-name (or (plist-get item :face) 'normal))))
                ('keys (vector "keys" (vconcat (mapcar (lambda (r) (vector (car r) (cdr r)))
                                                       (plist-get item :rows)))))))
            (plist-get sec :items)))
          (1- (or (plist-get sec :column) 1))))
       (plist-get spec :sections)))
     (vconcat (mapcar (lambda (b) (vector (plist-get b :label) (funcall s (plist-get b :hint))
                                          (and (plist-get b :primary) t)))
                      (plist-get spec :buttons)))
     (funcall s (plist-get spec :footer))
     (and rary-panel--focus
          (cl-position rary-panel--focus rary-panel--items :key (lambda (i) (plist-get i :key))))
     (and (plist-get spec :columns) (vconcat (mapcar #'float (plist-get spec :columns))))
     (and (plist-get spec :image) t)
     (when-let* ((b (plist-get spec :banner)))
       (vector (plist-get b :svg) (float (plist-get b :height)))))))

(defun rary-panel--send ()
  "Send the panel and its body scroll to the module, and redraw.
Return nil when an icon file cannot be read, else t."
  (prog1 (rary-core-set-panel rary--board (rary-panel--vector))
    (rary-panel--send-scroll)))

(defun rary-panel--send-scroll ()
  "Send the body scroll and the scroll bar opacity to the module, and redraw."
  (rary-core-set-panel-scroll rary--board rary-panel--top rary-panel--bar)
  (rary--schedule))

(defun rary-panel--scroll-to (item i)
  "Scroll the choice ITEM so that its row I shows."
  (let* ((key (plist-get item :key))
         (first (alist-get key rary-panel--scroll 0))
         (n (length (plist-get item :rows)))
         (first (max 0 (min (- n rary-panel--max-rows)
                            (cond ((< i first) i)
                                  ((>= i (+ first rary-panel--max-rows)) (- i rary-panel--max-rows -1))
                                  (t first))))))
    (setf (alist-get key rary-panel--scroll) first)))

(defun rary-panel--set (key value)
  "Set the value of the item KEY to VALUE.
When the value changes, send the panel, call the callback with
`change' and return non-nil.  A calendar shows the month of its new
value: when that month is new, call the callback with `month' after
`change'."
  (unless (equal (alist-get key rary-panel--values) value)
    (setf (alist-get key rary-panel--values) value)
    (let ((item (rary-panel--item key))
          (month (alist-get key rary-panel--months)))
      (when (eq (plist-get item :type) 'choice)
        (rary-panel--scroll-to item (rary-panel--index item)))
      (when (and value (eq (plist-get item :type) 'calendar))
        (setf (alist-get key rary-panel--months) (take 2 value)))
      (rary-panel--send)
      (funcall rary-panel--callback 'change (rary-panel--values))
      ;; The callback can close the panel.
      (when (and value rary-panel--spec (eq (plist-get item :type) 'calendar)
                 (not (equal month (take 2 value))))
        (funcall rary-panel--callback 'month (rary-panel--values))))
    t))

(defun rary-panel--show-month (key month)
  "Show MONTH (YEAR MONTH) in the calendar KEY.
When the month changes, send the panel and call the callback with
`month'.  The value does not change."
  (unless (equal (alist-get key rary-panel--months) month)
    (setf (alist-get key rary-panel--months) month)
    (rary-panel--send)
    (funcall rary-panel--callback 'month (rary-panel--values))))

(defun rary-panel--finish (action)
  "Close the panel, then call its callback with ACTION and the values."
  (let ((callback rary-panel--callback)
        (values (rary-panel--values)))
    (rary-panel--close)
    (funcall callback action values)))

(defun rary-panel--press (key)
  "Press the button KEY.
A button with :stay calls the callback and keeps the panel open, with
no motion.  Another button closes the panel first."
  (if (plist-get (cl-find key (plist-get rary-panel--spec :buttons) :key (lambda (b) (plist-get b :key))) :stay)
      (funcall rary-panel--callback key (rary-panel--values))
    (rary-panel--finish key)))

(defun rary-panel--primary ()
  "Return the key of the primary button, or nil."
  (plist-get (cl-find-if (lambda (b) (plist-get b :primary)) (plist-get rary-panel--spec :buttons))
             :key))

;;; Motion

(defun rary-panel--motion (open)
  "Fade the panel in (OPEN non-nil) or out on the animation clock.
At the end of the fade out, remove the panel from the module and
turn off `rary-panel--mode'."
  (let ((board rary--board)
        (buffer (current-buffer))
        (start (float-time))
        (from rary-panel--alpha)
        (time (if open rary-panel--open-time rary-panel--close-time)))
    (when open
      (setq rary-panel--alpha 0.0)
      (rary-core-set-panel-fade board 0.0 rary-panel--rise))
    (rary--animate
     'rary-panel
     (lambda (now)
       (when now
         (let* ((u (if (= now 1.0e+INF) 1.0 (min 1.0 (/ (- now start) time))))
                (p (rary--ease-out u)))
           (with-current-buffer buffer
             (if open
                 (rary-core-set-panel-fade board (setq rary-panel--alpha p)
                                           (* rary-panel--rise (- 1.0 p)))
               (rary-core-set-panel-fade board (setq rary-panel--alpha (* from (- 1.0 p))) 0.0)
               (when (>= u 1.0)
                 (rary-core-set-panel board nil)
                 (rary-core-set-panel-hover board nil)
                 (rary-core-set-panel-fade board 1.0 0.0)
                 (rary-core-set-panel-scroll board 0.0 0.0)
                 (setq rary-panel--alpha 0.0 rary-panel--hover nil)
                 (rary-panel--mode -1)))
             (rary--schedule))
           (< u 1.0)))))))

(defun rary-panel--close ()
  "Forget the panel and fade it out.
The keys and the mouse stay with the panel until the end of the fade.
The body keeps its scroll during the fade."
  (rary-panel--drop-edit)
  (setq rary-panel--spec nil rary-panel--callback nil rary-panel--items nil
        rary-panel--values nil rary-panel--scroll nil rary-panel--months nil rary-panel--focus nil)
  (rary-panel--reset-scroll)
  (rary-panel--motion nil))

;;; Body scroll

(defun rary-panel--reset-scroll ()
  "Stop the body glide and the scroll bar, and forget the body scroll.
Do not send it to the module."
  (rary--stop 'rary-panel-scroll)
  (rary--stop 'rary-panel-bar)
  (when rary-panel--bar-timer
    (cancel-timer rary-panel--bar-timer))
  (setq rary-panel--top 0.0 rary-panel--goal 0.0 rary-panel--bar 0.0 rary-panel--bar-timer nil))

(defun rary-panel--body ()
  "Return the panel body as (VIEW MAX Y0 Y1), or nil before the first frame.
VIEW is its height in view, MAX its largest scroll, Y0 and Y1 the span
of the focused item from the content top (nil without a focus), all in
logical pixels."
  (when-let* ((b (rary-core-panel-body rary--board)))
    (list (aref b 0) (max 0.0 (- (aref b 1) (aref b 0))) (aref b 2) (aref b 3))))

(defun rary-panel--base (max)
  "Return the scroll that a new body scroll starts from, at most MAX.
It is the end of the running glide, else the current scroll."
  (min max (if (assq 'rary-panel-scroll rary--anims) rary-panel--goal rary-panel--top)))

(defun rary-panel--show-bar ()
  "Show the scroll bar of the body, and fade it out after a pause."
  (rary--stop 'rary-panel-bar)
  (setq rary-panel--bar 1.0)
  (when rary-panel--bar-timer
    (cancel-timer rary-panel--bar-timer))
  (setq rary-panel--bar-timer
        (run-with-timer rary-panel--bar-wait nil #'rary-panel--hide-bar (current-buffer))))

(defun rary-panel--hide-bar (buffer)
  "Fade out the scroll bar of the panel body in BUFFER."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq rary-panel--bar-timer nil)
      (when rary--board
        (let ((start (float-time)))
          (rary--animate
           'rary-panel-bar
           (lambda (now)
             (when now
               (let ((u (if (= now 1.0e+INF) 1.0 (min 1.0 (/ (- now start) rary-panel--bar-time)))))
                 (with-current-buffer buffer
                   (setq rary-panel--bar (- 1.0 (rary--ease u)))
                   (rary-panel--send-scroll))
                 (< u 1.0))))))))))

(defun rary-panel--scroll-body (top max &optional time)
  "Scroll the panel body to TOP logical pixels, clamped to 0..MAX.
With TIME, glide there in TIME seconds with an ease-out; else jump.
Show the scroll bar.  Do nothing when TOP is the scroll already."
  (let ((to (min max (max 0.0 top))))
    (unless (= to (rary-panel--base max))
      (rary-panel--show-bar)
      (setq rary-panel--goal to)
      (if (not time)
          (progn (rary--stop 'rary-panel-scroll)
                 (setq rary-panel--top to)
                 (rary-panel--send-scroll))
        (let ((buffer (current-buffer))
              (from rary-panel--top)
              (start (float-time)))
          (rary--animate
           'rary-panel-scroll
           (lambda (now)
             (when now
               (let ((u (if (= now 1.0e+INF) 1.0 (min 1.0 (/ (- now start) time)))))
                 (with-current-buffer buffer
                   (setq rary-panel--top (+ from (* (- to from) (rary--ease-out u))))
                   (rary-panel--send-scroll))
                 (< u 1.0))))))))))

(defun rary-panel--reveal (&optional now)
  "Scroll the panel body so that the focused item shows in full.
Glide in `rary-panel--reveal-time', or jump with NOW.  An item taller
than the body shows its top."
  (pcase (and rary-panel--spec (rary-panel--body))
    (`(,view ,max ,y0 ,y1)
     (when (and y0 (> max 0))
       (let* ((pad rary-panel--reveal-pad)
              (base (rary-panel--base max))
              (top (cond ((< (- y0 pad) base) (- y0 pad))
                         ((> (+ y1 pad) (+ base view)) (min (- y0 pad) (- (+ y1 pad) view)))
                         (t base))))
         ;; Near an end of the content, go to that end: no fade on padding.
         (setq top (cond ((< top (* 2 pad)) 0.0)
                         ((> top (- max (* 2 pad))) max)
                         (t top)))
         (rary-panel--scroll-body top max (and (not now) rary-panel--reveal-time)))))))

;;; Public API

(defun rary-show-panel (spec callback)
  "Show a panel on the current board and call CALLBACK on its actions.
SPEC is a plist:

- :title (a string), :subtitle (a string or nil), :icon (an absolute
  SVG or PNG file name or nil, drawn in the title color), :image (an
  absolute SVG, PNG, JPEG or GIF file name or nil: the icon in the
  colors of the image, in place of :icon), :width (logical pixels, 120
  to 2000, default 480), :footer (a short dim text at the bottom left
  or nil).
- :banner: nil, or a plist (:svg TEXT :height H): a large image at the
  top of the panel, centered.  TEXT is the text of an SVG document (not
  a file name), drawn in its own colors.  H is its height in logical
  pixels, 16 to 400.  Its width follows the proportions of the SVG; a
  banner wider than the panel content gets smaller to fit.  With a
  banner, the title and the subtitle are centered below it and :icon
  and :image do not show.  `rary-panel-set-banner' changes the SVG,
  for example at each image of an animation.  `rary-hit' gives
  \(panel banner) on the banner.
- :columns: nil, or a list of column widths in logical pixels (60 to
  2000), left to right.  The sections then go in columns side by side,
  28 logical pixels apart, and the columns give the panel width in
  place of :width.  A section goes in the column of its :column.
- :anchor: nil (the panel is centered on the canvas and a scrim dims
  the board), or a node ID (the panel is next to the node, with no
  scrim).
- :sections: a list of plists (:label STRING-OR-NIL :items ITEMS
  :column N).  :column, 1 to the number of :columns (default 1), is the
  column of the section.  An item is one of:
  (:type choice :key K :rows ROWS :value V :radio B): selectable rows.  A row
    is a plist (:value V :title S :detail S :icon FILE :color C
    :badge S :disabled BOOL :image FILE).  :color, a color name such as
    \"#2563eb\" or \"orange\", shows a dot of that color in the place
    of the icon; :icon wins when both are set.  :image, an absolute
    SVG, PNG, JPEG or GIF file name, shows a square thumbnail of 24
    logical pixels in the colors of the image in the place of the icon,
    and wins over :icon and :color.  When a row has an icon, a dot or a
    thumbnail, the titles of all rows start after that place.  A list of
    more than 12 rows scrolls.  With :radio nil, the rows are the rows
    of a menu: no radio mark, and the selected row has the light fill
    of a hovered row in place of the fill of a radio list.
  (:type chips :key K :options OPTIONS :value V): a segmented control.
    An option is a plist (:value V :label S :color C :icon FILE :node
    NODE :disabled BOOL).  :color, a color name or nil, shows a dot of
    that color before the label; with the label \"\", the option is a
    color swatch.  :icon, an absolute SVG or PNG file name, shows that
    icon in the ink of the label before it; with the label \"\", the
    option is an icon segment.  :node, a node plist (see below), makes
    the item a grid of tiles: each tile shows the small drawing of its
    card, with its text as bars, and its label under it; the selected
    tile has a border in the selection color.  :image, an absolute SVG,
    PNG, JPEG or GIF file name, also makes the item a grid of tiles: the
    tile shows the image in its own colors, centered and with its
    proportions, in place of a card.  An option has :node or :image,
    not the two.  A file that cannot be read shows an empty box.
  (:type preview :node NODE :height H): a card drawn by the code of the
    nodes on a piece of the board background, H logical pixels high
    (20 to 2000, default 180) and as wide as its column, at the zoom
    that fits it with its style (1 at most).
  (:type buttons :buttons BUTTONS): a row of small buttons.  A button
    is a plist (:key SYM :label S :icon FILE :hint S :disabled BOOL
    :bind KEY).  A click on a button calls CALLBACK with its key and
    the values, and the panel stays.  A :hint of one character is
    also a key.  :bind, a key for `keymap-set' such as \"M-<up>\",
    presses the button too while it is not disabled.
  (:type toggle :key K :label S :detail S :value BOOL): a switch.
  (:type field :key K :label S :prompt S :value STRING :placeholder S
    :detail S :error S :history SYMBOL :completions LIST :submit BOOL): a
    one-line text box.  :label shows above it, :detail dim below it,
    :placeholder dim in it while the text is empty.  :error, a string
    or nil, tells that the value is refused: it shows in place of
    :detail in a danger color, and the box border has that color.
    :value nil is \"\".  The minibuffer edits the text (see below)
    with :prompt (else :label) as prompt and :history as history variable; with
    :completions, a list of strings, it is `completing-read' with no
    required match.  With :submit t, the \`RET' that ends an edit also
    presses the primary button.  :list, the key of a choice item, makes
    the field the search field of that list: during its edit,
    `<up>', `<down>', \\`C-p' and \\`C-n' select the rows of the list,
    and `<escape>' and \\`C-g' close the panel (a cancel).  While the
    panel has no choice item with that key, the arrows do nothing.
  (:type calendar :key K :value (YEAR MONTH DAY) :month (YEAR MONTH)
    :today (YEAR MONTH DAY) :first-day N :day-names NAMES
    :month-names NAMES :marks DATES): a month, with the month name
    and the year between two buttons that show the previous and the
    next month, the names of the days and a grid of 6 weeks.  :value
    is the selected day (a full disc) or nil.  :month is the month
    that shows, by default the month of :value.  :today, a date or
    nil, has a ring.  :first-day is the first day of a week, 0 for
    Sunday to 6 for Saturday (default 1).  :day-names is a list of 7
    strings from :first-day, :month-names a list of 12 strings.
    :marks is a list of dates with a small dot under their number.
    A click on a day selects it, a double click also presses the
    primary button; the two buttons change the month, not the value.
    The value in VALUES is a date (YEAR MONTH DAY) or nil, and VALUES
    also has (KEY-month . (YEAR MONTH)), the month that shows (for
    the key `date', the key is `date-month').
  (:type text :text S :face dim|normal|code): a paragraph.  `code' is
    in a mono font with a fill, 6 lines at most.
  (:type keys :rows ((KEY . DESCRIPTION) ...)): key hints.
- A node plist has the keys :title, :text, :format, :color, :style,
  :footer and :data of a node (see `rary-node'), and :w and :h, the
  size of the card in world units (default 200 and 120).  The text has
  the format functions of the board.
- :buttons: a list of plists (:key SYM :label S :primary BOOL :stay BOOL
  :hint S :bind KEY) at the bottom right.  One button at most is primary.
  A button with :stay t keeps the panel open: its press calls CALLBACK
  with the panel still there, with no fade, and the callback can change
  it with `rary-panel-update' (for example, empty a field for the next
  input) or close it with `rary-hide-panel'.
  :hint is shown dim after the label; a :hint of one character is
  also a key that presses the button, and :bind (a key for
  `keymap-set') is another key that presses it.
- :focus: the key of the item that has the focus first (default: the
  first choice, chips, toggle, field or calendar item).

CALLBACK is called with ACTION and VALUES.  ACTION is the key of a
pressed button, `cancel' (`<escape>', \\`C-g', a click out of the
panel), `change' after each change of a value, or `month' after each
change of the month that a calendar shows (its buttons, the keys, a
click on a day out of the month; after `change' when the value
changed too).  The panel stays open on `change' and `month', and a
`rary-panel-update' in the callback keeps the month that shows when
the spec has no :month.  VALUES is the
alist (KEY . VALUE) of the choice, chips, toggle, field and calendar
items (the value of a field is a string).  A button (except a
button with :stay) or a cancel closes the panel before the call.  A
value such as `custom' is a normal value: the client decides what to
do with it.

While the panel shows, the keys and the mouse of the board go to it:
`TAB' and `S-TAB' move the focus, `<up>' and `<down>' move in a
choice list, `<left>' and `<right>' in a segmented control, `SPC'
turns a switch, `RET' presses the primary button, a digit 1 to 9
selects that row of the focused choice list.  On a focused calendar,
`<left>' and `<right>' move the value by a day, `<up>' and `<down>'
by a week, `<prior>' and `<next>' by a month, and `<home>' selects
:today (else today); the month that shows follows the value.  A
double click on a row presses the primary button.  The keys of Emacs
that the board does not bind still work.

A field is edited in the minibuffer, and the panel shows its text and
its caret at each command: all the editing keys of Emacs work.  A
click on the field, `RET' on the focused field or a printing character
on it (the first input, after the value) starts an edit.  The callback
gets `change' at each change of the text.  `RET' ends the edit, `TAB'
and `S-TAB' (without :completions) end it and move the focus, `C-g'
and `<escape>' cancel it: the value before the edit comes back.  A
click on the panel or the board ends the edit, then acts.  A panel
that closes ends the edit.

A panel is never taller than the canvas less a margin.  When its
sections do not fit, the header and the buttons stay in place and the
sections scroll: with the wheel or the touchpad, and to the focused
item when the focus moves.

A bad SPEC signals an error and changes nothing.  A new panel replaces
the panel that shows, with no call of its callback.  Return nil when
an icon or image file or the banner SVG cannot be read, else t."
  (rary--check)
  (cl-check-type callback function)
  (let ((items (rary-panel--check spec)))
    (rary-panel--drop-edit)
    (setq rary-panel--spec spec
          rary-panel--callback callback
          rary-panel--items items
          rary-panel--scroll nil
          rary-panel--values (cl-loop for i in items
                                      when (plist-get i :key)
                                      collect (cons (plist-get i :key) (rary-panel--initial i)))
          rary-panel--focus (or (plist-get spec :focus) (car (rary-panel--focusable)))
          rary-panel--months (rary-panel--calendar-months items nil))
    (dolist (i items)
      (when (and (eq (plist-get i :type) 'choice) (rary-panel--index i))
        (rary-panel--scroll-to i (rary-panel--index i))))
    (setq rary-panel--hover nil)
    (rary-core-set-panel-hover rary--board nil)
    ;; The pointer belongs to the panel: no toolbar tip under it.
    (when rary--toolbar-hover
      (setq rary--toolbar-hover nil)
      (rary-core-set-toolbar-hover rary--board nil))
    (rary-panel--mode 1)
    (rary-panel--reset-scroll)
    (prog1 (rary-panel--send)
      ;; A body that scrolls shows its bar for a moment.
      (when (> (or (nth 1 (rary-panel--body)) 0) 0)
        (rary-panel--show-bar)
        (rary-panel--send-scroll))
      (rary-panel--reveal t)
      (rary-panel--motion t))))

(defun rary-panel-update (spec)
  "Change the panel that shows to SPEC, in place, with no motion.
SPEC is as in `rary-show-panel'.  An item with a :value key takes that
value; an item without it keeps its value when it is still good.  A
calendar without :month keeps the month that it shows.  The
focus stays on its item when that item still exists, and the sections
keep their scroll.  A field in edit stays in edit and keeps the text
typed, whatever its :value; the edit ends when the field goes.  A bad
SPEC signals an error and changes nothing.  Signal an error when no panel
shows.  Return nil when an icon file or the banner SVG cannot be read,
else t."
  (rary--check)
  (unless rary-panel--spec
    (error "No panel shows"))
  (let* ((items (rary-panel--check spec))
         (keys (delq nil (mapcar (lambda (i) (plist-get i :key)) items))))
    (setq rary-panel--values
          (cl-loop for i in items
                   for k = (plist-get i :key)
                   for same = (eq (plist-get (rary-panel--item k) :type) (plist-get i :type))
                   when k
                   collect (cons k (cond ((and same (eq k (nth 1 rary-panel--edit)))
                                          ;; The field in edit keeps the text typed.
                                          (alist-get k rary-panel--values))
                                         ((plist-member i :value) (rary-panel--initial i))
                                         ((and (assq k rary-panel--values) same
                                               (or (memq (plist-get i :type) '(toggle field calendar))
                                                   (cl-member (alist-get k rary-panel--values)
                                                              (rary-panel--choices i)
                                                              :key (lambda (r) (plist-get r :value))
                                                              :test #'equal)))
                                          (alist-get k rary-panel--values))
                                         (t (rary-panel--initial i)))))
          rary-panel--spec spec
          rary-panel--items items
          rary-panel--scroll (cl-remove-if-not (lambda (c) (memq (car c) keys)) rary-panel--scroll)
          ;; A calendar of the old panel with the same key keeps its month, without :month.
          rary-panel--months (rary-panel--calendar-months items rary-panel--months)
          rary-panel--focus (if (memq rary-panel--focus (rary-panel--focusable))
                                rary-panel--focus
                              (or (plist-get spec :focus) (car (rary-panel--focusable)))))
    (unless (eq (plist-get (rary-panel--item (nth 1 rary-panel--edit)) :type) 'field)
      (rary-panel--drop-edit))
    (dolist (i items)
      (when (and (eq (plist-get i :type) 'choice) (rary-panel--index i))
        (rary-panel--scroll-to i (rary-panel--index i))))
    ;; The one-character hints of the buttons can change.
    (rary-panel--mode 1)
    (rary-panel--send)))

(defun rary-panel-set-banner (svg)
  "Change the banner of the panel that shows to the SVG document SVG.
SVG is a string, as :svg of :banner in `rary-show-panel'.  The banner
keeps its height, and the rest of the panel stays as it is: the focus,
the scroll and a field in edit.  The :banner of the spec (see
`rary-panel') gets SVG.  It is fast: call it at each image of an
animation.  Signal an error when no panel shows or the panel has no
banner.  Return nil when SVG cannot be read (the banner does not
draw), else t."
  (rary--check)
  (cl-check-type svg string)
  (unless rary-panel--spec
    (error "No panel shows"))
  (let ((banner (plist-get rary-panel--spec :banner)))
    (unless banner
      (error "The panel has no banner"))
    (setq rary-panel--spec (plist-put (copy-sequence rary-panel--spec) :banner
                                      (plist-put (copy-sequence banner) :svg svg))))
  (prog1 (rary-core-set-panel-banner rary--board svg)
    (rary--schedule)))

(defun rary-hide-panel ()
  "Close the panel with its fade out, and do not call its callback.
Do nothing when no panel shows."
  (rary--check)
  (when rary-panel--spec
    (rary-panel--close)))

(defun rary-panel ()
  "Return the SPEC of the panel that shows, or nil."
  (rary--check)
  rary-panel--spec)

(defun rary-panel-values ()
  "Return the alist (KEY . VALUE) of the panel that shows, or nil."
  (rary--check)
  (and rary-panel--spec (rary-panel--values)))

(defun rary-panel-edit (key)
  "Give the focus to the field KEY of the panel that shows, and edit it.
The panel body scrolls so that the field shows, then the minibuffer
edits the field as after a click on it.  Return when the edit ends.
Signal an error when no panel shows or the panel has no field KEY."
  (rary--check)
  (unless rary-panel--spec
    (error "No panel shows"))
  (unless (eq (plist-get (rary-panel--item key) :type) 'field)
    (error "The panel has no field %S" key))
  (setq rary-panel--focus key)
  (rary-panel--send)
  (rary-panel--reveal)
  (rary-panel--edit-field key))

;;; Pointer

(defun rary-panel--spot (px py)
  "Return the part of the panel at canvas pixel PX, PY as (PART N I).
PART is \"row\", \"chip\", \"toggle\", \"button\", \"\" (the rest
of the panel) or \"outside\".  Return nil when the last frame drew no
panel."
  (let* ((w (rary-pixel-to-world px py))
         (hit (rary-core-hit rary--board (car w) (cdr w) 0)))
    (and hit (equal (aref hit 0) "panel")
         (list (aref hit 1) (aref hit 2) (aref hit 3)))))

(defun rary-panel--element (part n i)
  "Return the element of `rary-hit' for the module hit PART N I.
See `rary-hit'."
  (let ((item (nth n rary-panel--items)))
    (cond ((or (not rary-panel--spec) (equal part "outside")) nil)
          ((equal part "") (list 'panel nil))
          ((equal part "banner") (list 'panel 'banner))
          ((equal part "button")
           (list 'panel 'button (plist-get (nth n (plist-get rary-panel--spec :buttons)) :key)))
          ((equal part "toggle") (list 'panel 'toggle (plist-get item :key)))
          ((equal part "field") (list 'panel 'field (plist-get item :key)))
          ((equal part "action") (list 'panel 'action (plist-get (nth i (plist-get item :buttons)) :key)))
          ((equal part "day")
           (list 'panel 'calendar (plist-get item :key)
                 (nth i (rary-panel--grid item (alist-get (plist-get item :key) rary-panel--months)))))
          ((equal part "nav") (list 'panel 'calendar (plist-get item :key) (if (= i 0) 'previous 'next)))
          (t (list 'panel (plist-get item :type) (plist-get item :key)
                   (plist-get (nth i (rary-panel--choices item)) :value))))))

(defun rary-panel--hover-fn (hit px py)
  "Show the hover look of the panel part or of the board title at PX, PY.
HIT is the element of `rary-hit'.  This is in `rary-hover-functions'."
  (let* ((spot (and rary-panel--spec px (rary-panel--spot px py)))
         (v (and spot (member (car spot) '("row" "chip" "toggle" "field" "button" "action" "day" "nav")) (vconcat spot))))
    (unless (equal v rary-panel--hover)
      (setq rary-panel--hover v)
      (rary-core-set-panel-hover rary--board v)
      (rary--schedule)))
  (let ((on (equal hit '(title))))
    (unless (eq on rary-panel--title-hover)
      (setq rary-panel--title-hover on)
      (rary-panel--send-title))))

(add-hook 'rary-hover-functions #'rary-panel--hover-fn)

(defun rary-panel--act (spot double)
  "Act on a click on the panel part SPOT, a list (PART N I).
DOUBLE non-nil: a double click; on a row it presses the primary button."
  (pcase spot
    ('nil nil)
    (`("outside" . ,_) (rary-panel--finish 'cancel))
    (`("row" ,n ,i)
     (let ((item (nth n rary-panel--items)))
       (setq rary-panel--focus (plist-get item :key))
       (unless (rary-panel--set (plist-get item :key) (plist-get (nth i (plist-get item :rows)) :value))
         (rary-panel--send))
       (when (and double rary-panel--spec (rary-panel--primary))
         (rary-panel--press (rary-panel--primary)))))
    (`("chip" ,n ,i)
     (let ((item (nth n rary-panel--items)))
       (setq rary-panel--focus (plist-get item :key))
       (unless (rary-panel--set (plist-get item :key) (plist-get (nth i (plist-get item :options)) :value))
         (rary-panel--send))))
    (`("toggle" ,n ,_)
     (let ((key (plist-get (nth n rary-panel--items) :key)))
       (setq rary-panel--focus key)
       (rary-panel--set key (not (alist-get key rary-panel--values)))))
    (`("day" ,n ,i)
     (let* ((item (nth n rary-panel--items))
            (key (plist-get item :key)))
       (setq rary-panel--focus key)
       (unless (rary-panel--set key (nth i (rary-panel--grid item (alist-get key rary-panel--months))))
         (rary-panel--send))
       (when (and double rary-panel--spec (rary-panel--primary))
         (rary-panel--press (rary-panel--primary)))))
    (`("nav" ,n ,i)
     ;; The month changes, the value stays.
     (let ((key (plist-get (nth n rary-panel--items) :key)))
       (setq rary-panel--focus key)
       (pcase-let ((`(,y ,m) (alist-get key rary-panel--months)))
         (rary-panel--show-month key (take 2 (rary-panel--date y (+ m (if (= i 0) -1 1)) 1))))))
    (`("field" ,n ,_)
     (rary-panel-edit (plist-get (nth n rary-panel--items) :key)))
    (`("button" ,n ,_)
     (rary-panel--press (plist-get (nth n (plist-get rary-panel--spec :buttons)) :key)))
    (`("action" ,n ,i)
     (rary-panel--action (plist-get (nth i (plist-get (nth n rary-panel--items) :buttons)) :key)))))

(defun rary-panel--action (key)
  "Call the callback of the panel with the item button KEY and the values.
The panel stays."
  (funcall rary-panel--callback key (rary-panel--values)))

(defun rary-panel--item-buttons ()
  "Return the buttons of the buttons items of the panel, in order."
  (cl-loop for i in rary-panel--items
           when (eq (plist-get i :type) 'buttons) append (plist-get i :buttons)))

(defun rary-panel-click (event)
  "Act on the panel part under the mouse press EVENT, after its release.
A click out of the panel cancels it.  A click on the action of the
toast presses it.  During the edit of a field, end the edit first."
  (interactive "e")
  ;; During an edit, the minibuffer is the current buffer.
  (with-current-buffer (if (minibufferp) (window-buffer (posn-window (event-start event))) (current-buffer))
    (if rary-panel--edit
        ;; The minibuffer is active: the click comes again after the edit.
        (progn (push event unread-command-events)
               (throw (car rary-panel--edit) '(click)))
      (let* ((xy (rary--event-xy event))
             (toast (rary-hit (car xy) (cdr xy)))
             (spot (and rary-panel--spec (rary-panel--spot (car xy) (cdr xy)))))
        ;; The release of the press.  It must not reach the board.
        (while (let ((ev (read-event)))
                 (and ev (or (mouse-movement-p ev)
                             (memq 'down (event-modifiers ev))))))
        (if (eq (car toast) 'toast)
            (when (cadr toast)
              (rary-toast--press))
          (rary-panel--act spot (memq 'double (event-modifiers event)))
          ;; An item at the edge of the body scrolls into view.
          (when (member (car spot) '("row" "chip" "toggle" "day" "nav"))
            (rary-panel--reveal)))))))

(defun rary-panel--scroll-list (item up)
  "Scroll the choice ITEM by one row, back with UP.
Return nil when it cannot scroll that way."
  (let* ((key (plist-get item :key))
         (n (length (plist-get item :rows)))
         (first (alist-get key rary-panel--scroll 0))
         (new (max 0 (min (- n rary-panel--max-rows) (+ first (if up -1 1))))))
    (unless (= new first)
      (setf (alist-get key rary-panel--scroll) new)
      (rary-panel--send))))

(defun rary-panel-wheel (event)
  "Scroll the panel under the wheel EVENT.
On a choice list that can still scroll that way, scroll the list by
one row.  Else scroll the body of the panel: by the pixel delta of a
touchpad at once, by `rary-panel--wheel-step' with a short glide for a
wheel notch.  Fast notches add up."
  (interactive "e")
  (let* ((xy (rary--event-xy event))
         (spot (and rary-panel--spec (rary-panel--spot (car xy) (cdr xy))))
         (item (and (equal (car spot) "row") (nth (nth 1 spot) rary-panel--items)))
         (up (memq (event-basic-type event) '(wheel-up mouse-4))))
    (unless (and item (rary-panel--scroll-list item up))
      (pcase (and spot (not (equal (car spot) "outside")) (rary-panel--body))
        (`(,_ ,max . ,_)
         (let* ((delta (nth 4 event))
                (touchpad (and (consp delta) (rary--touchpad-p)))
                (d (if touchpad (abs (cdr delta)) rary-panel--wheel-step)))
           (rary-panel--scroll-body (+ (rary-panel--base max) (if up (- d) d)) max
                                    (and (not touchpad) rary-panel--glide-time))))))))

;;; Keys

(defun rary-panel--focused ()
  "Return the focused item, or nil."
  (and rary-panel--focus (rary-panel--item rary-panel--focus)))

(defun rary-panel-next-item (&optional back)
  "Move the focus to the next item that takes the focus, or back with BACK."
  (interactive)
  (let* ((keys (rary-panel--focusable))
         (k (length keys)))
    (when keys
      (let ((pos (or (cl-position rary-panel--focus keys) -1)))
        (setq rary-panel--focus (nth (mod (+ pos (if back -1 1)) k) keys))
        (rary-panel--send)
        (rary-panel--reveal)))))

(defun rary-panel-previous-item ()
  "Move the focus to the previous item that takes the focus."
  (interactive)
  (rary-panel-next-item t))

(defun rary-panel--step (item delta)
  "Select the next enabled row or option of ITEM, DELTA away.
DELTA is 1 or -1.  Without a selection, select the first enabled one."
  (let* ((rows (rary-panel--choices item))
         (n (length rows))
         (i (rary-panel--index item))
         (j (if i (+ i delta) 0)))
    (while (and (>= j 0) (< j n) (plist-get (nth j rows) :disabled))
      (setq j (+ j (if i delta 1))))
    (when (and (>= j 0) (< j n))
      (rary-panel--set (plist-get item :key) (plist-get (nth j rows) :value)))))

(defun rary-panel-down (&optional up)
  "Select the next row of the focused choice list, or the previous with UP.
On a focused calendar, move its value one week later, or earlier with
UP.  On another item, move the focus to the next or previous item."
  (interactive)
  (let ((item (rary-panel--focused)))
    (pcase (plist-get item :type)
      ('choice (rary-panel--step item (if up -1 1))
               (rary-panel--reveal))
      ('calendar (rary-panel--calendar-move (if up -7 7)))
      (_ (rary-panel-next-item up)))))

(defun rary-panel-up ()
  "Select the previous row of the focused choice list."
  (interactive)
  (rary-panel-down t))

(defun rary-panel-right (&optional left)
  "Select the next option of the focused segmented control.
With LEFT, select the previous option.  On a focused calendar, move
its value one day later, or earlier with LEFT."
  (interactive)
  (let ((item (rary-panel--focused)))
    (pcase (plist-get item :type)
      ('chips (rary-panel--step item (if left -1 1))
              (rary-panel--reveal))
      ('calendar (rary-panel--calendar-move (if left -1 1))))))

(defun rary-panel-left ()
  "Select the previous option of the focused segmented control."
  (interactive)
  (rary-panel-right t))

(defun rary-panel-next-month (&optional back)
  "Move the value of the focused calendar one month later.
With BACK, move it one month earlier."
  (interactive)
  (rary-panel--calendar-move 0 (if back -1 1)))

(defun rary-panel-previous-month ()
  "Move the value of the focused calendar one month earlier."
  (interactive)
  (rary-panel-next-month t))

(defun rary-panel-today ()
  "Select :today, else today, in the focused calendar."
  (interactive)
  (let ((item (rary-panel--focused)))
    (when (eq (plist-get item :type) 'calendar)
      (rary-panel--set rary-panel--focus (rary-panel--today item))
      (rary-panel--reveal))))

(defun rary-panel-toggle ()
  "Turn the focused switch on or off."
  (interactive)
  (let ((item (rary-panel--focused)))
    (when (eq (plist-get item :type) 'toggle)
      (rary-panel--set rary-panel--focus (not (alist-get rary-panel--focus rary-panel--values)))
      (rary-panel--reveal))))

(defun rary-panel-digit ()
  "Select the row of the focused choice list that the digit key names."
  (interactive)
  (let* ((item (rary-panel--focused))
         (row (and (eq (plist-get item :type) 'choice)
                   (nth (- last-command-event ?1) (plist-get item :rows)))))
    (when (and row (not (plist-get row :disabled)))
      (rary-panel--set rary-panel--focus (plist-get row :value))
      (rary-panel--reveal))))

(defun rary-panel-accept ()
  "Press the primary button of the panel, or edit the focused field."
  (interactive)
  (if (eq (plist-get (rary-panel--focused) :type) 'field)
      (rary-panel--edit-field rary-panel--focus)
    (when-let* ((key (and rary-panel--spec (rary-panel--primary))))
      (rary-panel--press key))))

(defvar-local rary-panel--keys nil
  "The keys of the panel before `rary-panel-char' takes the printing characters.")

(defun rary-panel-char ()
  "Edit the focused field with the typed character as first input.
Without a focused field, run the panel command of that character."
  (interactive)
  (if (eq (plist-get (rary-panel--focused) :type) 'field)
      (rary-panel--edit-field rary-panel--focus (string last-command-event))
    (let ((command (lookup-key rary-panel--keys (vector last-command-event))))
      (when (commandp command)
        (call-interactively command)))))

(defun rary-panel-cancel ()
  "Close the panel and call its callback with `cancel'."
  (interactive)
  (when rary-panel--spec
    (rary-panel--finish 'cancel)))

(defun rary-panel-hint-key ()
  "Press the button whose one-character :hint is the key typed.
A button of a buttons item that is not disabled acts and the panel stays."
  (interactive)
  (let ((typed (lambda (b) (equal (plist-get b :hint) (string last-command-event)))))
    (if-let* ((b (cl-find-if typed (plist-get rary-panel--spec :buttons))))
        (rary-panel--press (plist-get b :key))
      (when-let* ((b (cl-find-if typed (rary-panel--item-buttons))))
        (unless (plist-get b :disabled)
          (rary-panel--action (plist-get b :key)))))))

(defvar-keymap rary-panel-map
  :doc "Keys of a board while a panel shows.
`rary-panel--mode' adds the keys of the board to it, bound to `ignore'."
  "<down-mouse-1>" #'rary-panel-click
  "<double-down-mouse-1>" #'rary-panel-click
  "<triple-down-mouse-1>" #'rary-panel-click
  "<mouse-1>" #'ignore
  "<double-mouse-1>" #'ignore
  "<triple-mouse-1>" #'ignore
  "<wheel-up>" #'rary-panel-wheel
  "<wheel-down>" #'rary-panel-wheel
  "<mouse-4>" #'rary-panel-wheel
  "<mouse-5>" #'rary-panel-wheel
  "TAB" #'rary-panel-next-item
  "<backtab>" #'rary-panel-previous-item
  "<down>" #'rary-panel-down
  "<up>" #'rary-panel-up
  "C-n" #'rary-panel-down
  "C-p" #'rary-panel-up
  "<right>" #'rary-panel-right
  "<left>" #'rary-panel-left
  "C-f" #'rary-panel-right
  "C-b" #'rary-panel-left
  "SPC" #'rary-panel-toggle
  "<prior>" #'rary-panel-previous-month
  "<next>" #'rary-panel-next-month
  "<home>" #'rary-panel-today
  "RET" #'rary-panel-accept
  "<return>" #'rary-panel-accept
  "<escape>" #'rary-panel-cancel
  "C-g" #'rary-panel-cancel
  "1" #'rary-panel-digit "2" #'rary-panel-digit "3" #'rary-panel-digit
  "4" #'rary-panel-digit "5" #'rary-panel-digit "6" #'rary-panel-digit
  "7" #'rary-panel-digit "8" #'rary-panel-digit "9" #'rary-panel-digit)

(defun rary-panel--shadow (map keymap &optional prefix)
  "Bind in MAP to `ignore' each key of KEYMAP that MAP does not bind.
PREFIX is the key of KEYMAP.  Prefix keys go down to their keys, so
that the other keys of a prefix (for example \\`C-x b') still work."
  (map-keymap
   (lambda (ev def)
     (unless (or (consp ev) (memq ev '(menu-bar tool-bar tab-bar)))
       (let ((key (vconcat prefix (vector ev))))
         (cond ((keymapp def) (rary-panel--shadow map def key))
               ;; A number: a prefix of KEY is not bound yet, or is a key
               ;; of the panel (then `define-key' signals an error).
               ((let ((b (lookup-key map key))) (or (null b) (numberp b)))
                (ignore-errors (define-key map key #'ignore)))))))
   keymap))

(define-minor-mode rary-panel--mode
  "Give the keys and the mouse of the board to the panel.
It is on while a panel shows and during its fade out.  The keys of the
board are bound to `ignore'; the other keys of Emacs still work."
  :lighter nil
  (setq-local minor-mode-overriding-map-alist
              (assq-delete-all 'rary-panel--mode minor-mode-overriding-map-alist))
  (when rary-panel--mode
    (let ((map (make-sparse-keymap)))
      (set-keymap-parent map rary-panel-map)
      ;; One-character hints of the buttons.
      (dolist (b (append (plist-get rary-panel--spec :buttons) (rary-panel--item-buttons)))
        (let ((h (plist-get b :hint)))
          (when (and h (= (length h) 1))
            (define-key map h #'rary-panel-hint-key))))
      ;; The :bind keys of the buttons.
      (dolist (b (plist-get rary-panel--spec :buttons))
        (when-let* ((k (plist-get b :bind)))
          (keymap-set map k (let ((key (plist-get b :key)))
                              (lambda () (interactive) (rary-panel--press key))))))
      (dolist (b (rary-panel--item-buttons))
        (when-let* ((k (plist-get b :bind)))
          (keymap-set map k (let ((key (plist-get b :key)))
                              (lambda ()
                                (interactive)
                                (unless (plist-get (cl-find key (rary-panel--item-buttons)
                                                            :key (lambda (b) (plist-get b :key)))
                                                   :disabled)
                                  (rary-panel--action key)))))))
      (when (current-local-map)
        (rary-panel--shadow map (current-local-map)))
      ;; A printing character on a focused field starts its edit.
      (when (cl-find 'field rary-panel--items :key (lambda (i) (plist-get i :type)))
        (setq-local rary-panel--keys (copy-keymap map))
        (dotimes (i 95)
          (define-key map (vector (+ 32 i)) #'rary-panel-char)))
      (push (cons 'rary-panel--mode map) minor-mode-overriding-map-alist))))

;;; Field edit

(defun rary-panel--edit-map (token completions &optional board list)
  "Return the minibuffer keys of the edit TOKEN of a field.
Without COMPLETIONS, `TAB' and `S-TAB' end the edit and move the focus.
LIST is the :list of the field, the key of a choice item of the panel
of BOARD, or nil: then the arrows select the rows of that list, and
`<escape>' and \\`C-g' close the panel."
  (let* ((map (make-sparse-keymap))
         (cancel (lambda () (interactive) (throw token (if list '(close) '(cancel))))))
    (define-key map (kbd "C-g") cancel)
    (define-key map (kbd "<escape>") cancel)
    (when list
      (dolist (k '(("<down>" . 1) ("C-n" . 1) ("<up>" . -1) ("C-p" . -1)))
        (define-key map (kbd (car k))
                    (lambda () (interactive)
                      (with-current-buffer board
                        (rary-panel--step (rary-panel--item list) (cdr k)))))))
    (unless completions
      (define-key map (kbd "TAB")
                  (lambda () (interactive) (throw token (list 'next (minibuffer-contents-no-properties)))))
      (define-key map (kbd "<backtab>")
                  (lambda () (interactive) (throw token (list 'back (minibuffer-contents-no-properties))))))
    map))

(defun rary-panel--mirror (board token)
  "Show the minibuffer text and caret in the field of the edit TOKEN of BOARD.
This is in the `post-command-hook' of the minibuffer.  When the edit
was dropped (the panel closed or lost the field), end the read."
  (let ((text (minibuffer-contents-no-properties))
        (caret (max 0 (- (point) (minibuffer-prompt-end))))
        (live (lambda () (and (buffer-live-p board)
                              (eq (car (buffer-local-value 'rary-panel--edit board)) token)))))
    (unless (funcall live)
      (throw token '(closed)))
    (with-current-buffer board
      (setq rary-panel--caret caret)
      ;; The callback can update the panel, or close it.
      (unless (rary-panel--set (nth 1 rary-panel--edit) text)
        (rary-panel--send)))
    (unless (funcall live)
      (throw token '(closed)))))

(defun rary-panel--drop-edit ()
  "End the edit of a field with no commit: the panel closed or lost the field.
The read of the minibuffer ends at the next command or timer."
  (when-let* ((token (car rary-panel--edit)))
    (setq rary-panel--edit nil)
    (run-at-time 0 nil (lambda ()
                         (when (eq (car token) 'edit)
                           (throw token '(closed)))))))

(defun rary-panel--edit-field (key &optional first)
  "Edit the field KEY in the minibuffer; the panel shows the text.
FIRST is a string after the value at the start, or nil.  Return when
the edit ends."
  (let* ((board (current-buffer))
         (item (rary-panel--item key))
         (old (alist-get key rary-panel--values))
         (completions (plist-get item :completions))
         (token (list 'edit))
         (map (rary-panel--edit-map token completions board (plist-get item :list)))
         (prompt (format "%s: " (or (plist-get item :prompt) (plist-get item :label) key)))
         (init (concat old first))
         (hist (plist-get item :history))
         (result nil))
    (setq rary-panel--edit (list token key old)
          rary-panel--focus key)
    (unwind-protect
        (setq result
              (catch token
                (condition-case nil
                    (minibuffer-with-setup-hook
                        (lambda ()
                          (use-local-map (make-composed-keymap map (current-local-map)))
                          ;; The command loop of the minibuffer runs it at its start too.
                          (add-hook 'post-command-hook
                                    (lambda () (rary-panel--mirror board token)) nil t))
                      (list 'commit
                            (if completions
                                (completing-read prompt completions nil nil init hist)
                              (read-from-minibuffer prompt init nil nil hist))))
                  (quit '(cancel)))))
      (setcar token 'done))
    (when (buffer-live-p board)
      (with-current-buffer board
        (when (eq (car rary-panel--edit) token)
          (setq rary-panel--edit nil)
          (pcase result
            ('(cancel) (unless (rary-panel--set key old) (rary-panel--send)))
            ('(close) (rary-panel--finish 'cancel))
            (`(,how ,text)
             (unless (rary-panel--set key text) (rary-panel--send))
             (pcase how
               ('next (rary-panel-next-item))
               ('back (rary-panel-previous-item))
               ('commit (when (and (plist-get item :submit) rary-panel--spec (rary-panel--primary))
                          (rary-panel--press (rary-panel--primary))))))
            (_ (rary-panel--send))))))))

;;; Board title

(defun rary-panel--send-title ()
  "Send the board title and its hover look to the module, and redraw."
  (when rary--board
    (pcase-let ((`(,title ,subtitle ,icon) rary-panel--title))
      (prog1 (rary-core-set-board-title
              rary--board (and title (vector title (or subtitle "") icon rary-panel--title-hover)))
        (rary--schedule)))))

(defun rary-set-board-title (title &optional subtitle icon)
  "Show a pill with TITLE at the top left of the canvas.
SUBTITLE is a dim text after the title, for example \"12 cards\", or
nil.  ICON is an absolute SVG or PNG file name, drawn in the title
color, or nil.  The title has an ellipsis after 360 logical pixels.
The pill has the look of the toolbar.  A toolbar at the top left puts
the pill at its right, and the pill never covers a toolbar at the top
right.  A click on the pill runs `rary-board-title-functions' with the
event; `rary-hit' gives (title) on it.  Nil TITLE removes the pill.
Return nil when ICON cannot be read, else t."
  (rary--check)
  (unless (and (string-or-null-p title) (string-or-null-p subtitle) (string-or-null-p icon))
    (error "Bad board title, need TITLE SUBTITLE ICON as strings or nil: %S"
           (list title subtitle icon)))
  (setq rary-panel--title (and title (list title subtitle icon)))
  (rary-panel--send-title))

;;; Empty hint

(defun rary-panel--send-hint ()
  "Send the empty hint at its opacity to the module, and redraw."
  (pcase-let ((`(,title ,text ,keys) rary-panel--hint))
    (rary-core-set-empty-hint
     rary--board
     (and rary-panel--hint (> rary-panel--hint-alpha 0)
          (vector title (or text "")
                  (vconcat (mapcar (lambda (k) (vector (car k) (cdr k))) keys))
                  rary-panel--hint-alpha)))
    (rary--schedule)))

(defun rary-panel--hint-sync ()
  "Fade the empty hint in when the board has no node, else out.
This is in `rary--before-redraw-hook'.  It starts a fade only when the
state changes."
  (let ((on (and rary-panel--hint (zerop (hash-table-count rary--nodes)) t)))
    (unless (eq on rary-panel--hint-on)
      (setq rary-panel--hint-on on)
      (let ((buffer (current-buffer))
            (start (float-time))
            (from rary-panel--hint-alpha)
            (time (if on rary-panel--hint-in rary-panel--hint-out)))
        (rary--animate
         'rary-panel-hint
         (lambda (now)
           (when now
             (let* ((u (if (= now 1.0e+INF) 1.0 (min 1.0 (/ (- now start) time))))
                    (p (rary--ease-out u)))
               (with-current-buffer buffer
                 (setq rary-panel--hint-alpha (if on (+ from (* (- 1.0 from) p)) (* from (- 1.0 p))))
                 (rary-panel--send-hint))
               (< u 1.0)))))))))

(defun rary-set-empty-hint (title text keys)
  "Show a centered hint on the canvas while the board has no node.
TITLE is a string (semibold, 20 points), TEXT a string (dim, it wraps
at 420 logical pixels) or nil, KEYS a list of (KEY . LABEL) strings,
shown as key caps in one row.  The hint fades in when the board has
no node and out when a node comes (0.18 s and 0.14 s).  Nil TITLE
removes the hint."
  (rary--check)
  (unless (and (string-or-null-p title) (string-or-null-p text) (proper-list-p keys)
               (cl-every (lambda (k) (and (consp k) (stringp (car k)) (stringp (cdr k)))) keys))
    (error "Bad empty hint, need TITLE TEXT ((KEY . LABEL) ...): %S" (list title text keys)))
  (setq rary-panel--hint (and title (list title text keys)))
  (if (not title)
      (progn (rary-stop-animation 'rary-panel-hint)
             (setq rary-panel--hint-on nil rary-panel--hint-alpha 0.0))
    (add-hook 'rary--before-redraw-hook #'rary-panel--hint-sync nil t))
  (rary-panel--send-hint)
  (rary-panel--hint-sync))

;;; Toast

(defconst rary-toast--in 0.18 "Seconds of the fade in of a toast.")
(defconst rary-toast--out 0.15 "Seconds of the fade out of a toast.")
(defconst rary-toast--rise 8.0 "Logical pixels of the rise of a toast that comes.")
(defconst rary-toast--linger 2.0
  "Seconds that a toast stays at least after the pointer leaves it.")

(defvar-local rary-toast--props nil
  "PROPS of the toast that shows, with its TEXT as :text, or nil.")
(defvar-local rary-toast--timer nil "Timer that hides the toast, or nil.")
(defvar-local rary-toast--left nil
  "Seconds that the toast still shows while the pointer is on it, or nil.")
(defvar-local rary-toast--hover nil
  "Where the pointer is on the toast: nil, `toast' or `action'.")
(defvar-local rary-toast--alpha 0.0 "Opacity of the toast in the module.")

(defun rary-toast--vector (props)
  "Return the module vector of the toast PROPS, with its text as :text."
  (vector (plist-get props :text) (or (plist-get props :image) (plist-get props :icon))
          (plist-get props :action) (plist-get props :hint)
          (and (plist-get props :image) t)))

(defun rary-toast--look (rise)
  "Send the hover look, the opacity and RISE of the toast, and redraw."
  (rary-core-set-toast-look rary--board (eq rary-toast--hover 'action) rary-toast--alpha rise)
  (rary--schedule))

(defun rary-toast--motion (in)
  "Fade the toast in (IN non-nil, with a rise) or out on the animation clock.
At the end of the fade out, remove the toast from the module."
  (let ((buffer (current-buffer))
        (start (float-time))
        (from rary-toast--alpha)
        (time (if in rary-toast--in rary-toast--out)))
    (rary--animate
     'rary-toast
     (lambda (now)
       (when now
         (let* ((u (if (= now 1.0e+INF) 1.0 (min 1.0 (/ (- now start) time))))
                (p (rary--ease-out u)))
           (with-current-buffer buffer
             (if in
                 (progn (setq rary-toast--alpha (+ from (* (- 1.0 from) p)))
                        (rary-toast--look (* rary-toast--rise (- 1.0 p))))
               (setq rary-toast--alpha (* from (- 1.0 p)))
               (rary-toast--look 0.0)
               (when (>= u 1.0)
                 (rary-core-set-toast rary--board nil))))
           (< u 1.0)))))))

(defun rary-toast--cancel-timer ()
  "Cancel the timer of the toast."
  (when rary-toast--timer
    (cancel-timer rary-toast--timer)
    (setq rary-toast--timer nil)))

(defun rary-toast--arm (seconds)
  "Hide the toast that shows in SECONDS."
  (rary-toast--cancel-timer)
  (setq rary-toast--left nil
        rary-toast--timer (run-with-timer seconds nil #'rary-toast--expire
                                          (current-buffer) rary-toast--props)))

(defun rary-toast--expire (buffer props)
  "Hide the toast of BUFFER when it is still the toast PROPS."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq rary-toast--timer nil)
      (when (eq rary-toast--props props)
        (rary-hide-toast)))))

(defun rary-toast--hover-fn (hit _px _py)
  "Show the hover look of the toast action, and stop the timer on the toast.
HIT is the element of `rary-hit'.  When the pointer leaves the toast,
the toast stays `rary-toast--linger' seconds more at least.  This is in
`rary-hover-functions'."
  (let ((at (and rary-toast--props (eq (car hit) 'toast) (if (cadr hit) 'action 'toast))))
    (unless (eq at rary-toast--hover)
      (let ((was rary-toast--hover))
        (setq rary-toast--hover at)
        (when rary-toast--props
          (rary-toast--look 0.0))
        (cond ((and at (not was) rary-toast--timer)
               (setq rary-toast--left (max 0.0 (- (timer-until rary-toast--timer (current-time)))))
               (rary-toast--cancel-timer))
              ((and was (not at) rary-toast--left)
               (rary-toast--arm (max rary-toast--left rary-toast--linger))))))))

(add-hook 'rary-hover-functions #'rary-toast--hover-fn)

(defun rary-toast--press ()
  "Hide the toast and call its :callback in the board buffer."
  (when-let* ((props rary-toast--props))
    (rary-hide-toast)
    (when-let* ((f (plist-get props :callback)))
      (funcall f))))

(defun rary-show-toast (text &rest props)
  "Show a toast with TEXT at the bottom center of the current board.
A toast is a one-line message, 480 logical pixels wide at most, with
an ellipsis, above the board and the panels: an inverse dark surface
in a light theme, a raised dark surface with light text in a dark one.
PROPS is a plist:

- :action, the label of a text button at the right, or nil.  A click
  on it hides the toast and calls :callback with no argument in the
  board buffer.
- :hint, a dim text after the action label, for example \"C-/\".  It
  is shown only, it is not a key.
- :callback, a function or nil.
- :timeout, the seconds before the toast hides (default 6), or nil:
  then the toast stays until `rary-hide-toast' or a new toast.  The
  pointer on the toast stops the timer; when it leaves, the toast stays
  2 seconds more at least.
- :icon, an absolute SVG or PNG file name drawn before the text in
  the text color, or nil.
- :image, an absolute SVG, PNG, JPEG or GIF file name, or nil: an icon
  in the colors of the image, in place of :icon (it wins when both are
  set).  A file that cannot be read shows no icon.

The toast fades in with a rise of 8 pixels.  A new toast replaces the
toast that shows, with no call of its callback.  A bad argument
signals an error and changes nothing.  Return t."
  (rary--check)
  (rary-panel--plist props '(:action :hint :callback :timeout :icon :image) "toast")
  (rary-panel--need (stringp text) "toast text" text)
  (dolist (k '(:action :hint :icon))
    (rary-panel--need (string-or-null-p (plist-get props k)) (format "toast %s" k) props))
  (let ((f (plist-get props :image)))
    (rary-panel--need (or (null f) (rary--image-file-p f))
                      "toast :image (an absolute file name of an SVG, PNG, JPEG or GIF image)" props))
  (let ((f (plist-get props :callback)))
    (rary-panel--need (or (null f) (functionp f)) "toast :callback" f))
  (let ((timeout (if (plist-member props :timeout) (plist-get props :timeout) 6)))
    (rary-panel--need (or (null timeout) (and (numberp timeout) (> timeout 0)))
                      "toast :timeout (seconds or nil)" timeout)
    (let ((shown (and rary-toast--props (> rary-toast--alpha 0))))
      (rary-toast--cancel-timer)
      (setq rary-toast--props (cons :text (cons text props)))
      (rary-core-set-toast rary--board (rary-toast--vector rary-toast--props))
      (add-hook 'kill-buffer-hook #'rary-toast--cancel-timer nil t)
      (if shown
          (progn (rary--stop 'rary-toast)
                 (setq rary-toast--alpha 1.0)
                 (rary-toast--look 0.0))
        (setq rary-toast--alpha 0.0)
        (rary-toast--look rary-toast--rise)
        (rary-toast--motion t))
      (when timeout
        (if rary-toast--hover
            (setq rary-toast--left timeout)
          (rary-toast--arm timeout)))))
  t)

(defun rary-hide-toast ()
  "Hide the toast of the current board with its fade out.
Do not call its callback.  Do nothing when no toast shows."
  (rary--check)
  (when rary-toast--props
    (rary-toast--cancel-timer)
    (setq rary-toast--props nil rary-toast--left nil)
    (rary-toast--motion nil)))

;;; Module reload

(defun rary-panel--reloaded ()
  "Send the panel, the board title, the empty hint and the toast again.
This is in `rary-module-reloaded-hook': the board is new."
  (setq rary-panel--hover nil)
  (when rary-panel--spec
    (rary-panel--send)
    (rary-core-set-panel-fade rary--board rary-panel--alpha 0.0))
  (rary-panel--send-title)
  (when rary-panel--hint
    (rary-panel--send-hint))
  (when rary-toast--props
    (rary-core-set-toast rary--board (rary-toast--vector rary-toast--props))
    (rary-toast--look 0.0)))

(add-hook 'rary-module-reloaded-hook #'rary-panel--reloaded)

(provide 'rary-panel)
;;; rary-panel.el ends here
