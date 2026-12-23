;;; rary-file.el --- Board files for rary  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.  See the file LICENSE.

;;; Commentary:

;; A board file has the extension .rary.  It is JSON with one node or
;; one edge on each line, so that a git diff shows the changed nodes:
;;
;;   {"rary": 1,
;;    "view": {"x":0.0,"y":0.0,"zoom":1.0},
;;    "nodes": [
;;     {"id":"n1","x":0,"y":0,"w":220,"h":110,"title":"A"},
;;     {"id":"n2","x":300,"y":0,"w":220,"h":110,"format":"org","text":"* B"}],
;;    "edges": [
;;     {"id":"e1","from":"n1","to":"n2"}]}
;;
;; The optional object "board" keeps the board settings that are not
;; the default: "appearance" ("light" or "dark"), "background" (a
;; color) and "pattern" ("grid", "cross", "lines" or "none"), for
;; example {"appearance":"dark","pattern":"grid"}.  It is after "view".
;;
;; Nodes are in z-order (the top node last).  A key with its default
;; value is not written.  The node data is a JSON object.  Its values
;; can be strings, numbers, t, plists with keyword keys and lists or
;; vectors of these.  A list whose first element is a keyword is a
;; plist and becomes an object.  Other lists and vectors become arrays.
;; A key with the value nil is not written, and nil in a list becomes
;; an empty array.  On load, an object becomes a plist and an array
;; becomes a list (so nil comes back for an empty array).
;;
;; `find-file' opens a board file in `rary-file-mode'.  The standard
;; file commands save it, write it to another file and revert it.
;;
;; Lisp API: `rary-file-write' and `rary-file-read'.

;;; Code:

(require 'cl-lib)
(require 'rary)

(defvar rary-file-after-load-hook nil
  "Normal hook run in the board buffer after `rary-file-read' fills it.")

(defconst rary-file--version 1 "Version of the board file format.")

(defvar rary-file-before-write-functions nil
  "Functions called with the absolute FILE name before `rary-file-write'.
They run in the board buffer, before the board becomes text.")

(defvar-local rary-file--file nil
  "The board file that this buffer read or saved last, or nil.
At a `write-file', `rary-file-before-write-functions' can compare it
with the new file.")
(put 'rary-file--file 'permanent-local t)

(defvar rary-file--directory nil
  "Directory of the board file that is written or read, or nil.
An image file in it or below it is saved with a relative name.")

(defun rary-file--image-out (file)
  "Return the image FILE name for a board file: relative in `rary-file--directory'."
  (if (and rary-file--directory (file-name-absolute-p file)
           (file-in-directory-p file rary-file--directory))
      (file-relative-name file rary-file--directory)
    file))

;;; Write

(defun rary-file--value (v id key)
  "Return the JSON form of the data value V of node or edge ID.
KEY is the plist key of V.  Signal a `user-error' when V cannot be saved."
  (cond ((or (stringp v) (integerp v) (eq v t)) v)
        ((and (floatp v) (not (isnan v)) (/= (abs v) 1.0e+INF)) v)
        ((and (consp v) (keywordp (car v))) (rary-file--plist v id key))
        ((or (vectorp v) (proper-list-p v))
         (vconcat (mapcar (lambda (e) (rary-file--value e id key)) v)))
        (t (user-error "Cannot save %s, key %s: %S" id key v))))

(defun rary-file--plist (plist id key)
  "Return PLIST without its nil values and with JSON values.
PLIST is the value of KEY in the data of ID."
  (unless (and (proper-list-p plist) (cl-evenp (length plist)))
    (user-error "Cannot save %s, key %s: not a plist: %S" id key plist))
  (cl-loop for (k v) on plist by #'cddr
           unless (keywordp k) do (user-error "Cannot save %s, key %s: %S is not a keyword" id key k)
           when v nconc (list k (rary-file--value v id k))))

(defun rary-file--style-json (style)
  "Return the node STYLE as a plist for JSON: names as strings, no nil value."
  (cl-loop for (key val) on style by #'cddr
           when val nconc (list key (if (and (symbolp val) (not (eq val t))) (symbol-name val) val))))

(defun rary-file--style (obj file what)
  "Return the node style of the parsed JSON object OBJ, or nil.
Signal a `user-error' that names FILE and WHAT when OBJ is not a valid
style (see `rary--style-p')."
  (let ((style (cl-loop for (key val) on obj by #'cddr
                        for vals = (alist-get key rary--style-values)
                        nconc (list key (if (and vals (stringp val))
                                            (or (cl-find val vals :key #'symbol-name :test #'equal)
                                                (user-error "%s: %s: bad style value for %s: %S"
                                                            file what (substring (symbol-name key) 1) val))
                                          val)))))
    (unless (rary--style-p style)
      (user-error "%s: %s: bad style: %S" file what obj))
    style))

(defun rary-file--node-json (n)
  "Return node N as a JSON string.  Omit the keys with default values."
  (let ((data (rary-file--plist (rary-node-data n) (format "node %s" (rary-node-id n)) :data)))
    (json-serialize
     (append (list :id (rary-node-id n) :x (rary-node-x n) :y (rary-node-y n)
                   :w (rary-node-w n) :h (rary-node-h n))
             (and (rary-node-title n) (list :title (rary-node-title n)))
             (and (rary-node-text n) (list :text (rary-node-text n)))
             (unless (memq (rary-node-format n) '(nil plain))
               (list :format (symbol-name (rary-node-format n))))
             (unless (memq (rary-node-kind n) '(nil card))
               (list :kind (symbol-name (rary-node-kind n))))
             (and (rary-node-color n) (list :color (rary-node-color n)))
             (and (rary-node-image n) (list :image (rary-file--image-out (rary-node-image n))))
             (and (rary-node-tint n) (list :tint (rary-node-tint n)))
             (and (rary-node-flip n) (list :flip t))
             (and (rary-node-frames n)
                  (list :frames (vconcat (mapcar #'rary-file--image-out (rary-node-frames n)))))
             (and (rary-node-fps n) (list :fps (rary-node-fps n)))
             (and (rary-node-phase n) (list :phase (rary-node-phase n)))
             (and (rary-node-style n) (list :style (rary-file--style-json (rary-node-style n))))
             (and (rary-node-footer n) (list :footer (rary-node-footer n)))
             (and (rary-node-title-prefix n) (list :title-prefix (rary-node-title-prefix n)))
             (and data (list :data data))))))

(defun rary-file--edge-json (e)
  "Return edge E as a JSON string.  Omit the keys with default values."
  (let ((data (rary-file--plist (rary-edge-data e) (format "edge %s" (rary-edge-id e)) :data)))
    (json-serialize
     (append (list :id (rary-edge-id e) :from (rary-edge-from e) :to (rary-edge-to e))
             (unless (member (rary-edge-label e) '(nil "")) (list :label (rary-edge-label e)))
             (unless (memq (rary-edge-kind e) '(nil arrow))
               (list :kind (symbol-name (rary-edge-kind e))))
             (and (rary-edge-color e) (list :color (rary-edge-color e)))
             (and data (list :data data))))))

(defun rary-file--board-json ()
  "Return the settings of the board that are not the default, a plist or nil."
  (pcase-let ((`(:color ,color :pattern ,pattern) (rary-background)))
    (append (unless (eq (rary-appearance) 'auto)
              (list :appearance (symbol-name (rary-appearance))))
            (and color (list :background color))
            (unless (eq pattern 'dots) (list :pattern (symbol-name pattern))))))

(defun rary-file--lines (items)
  "Return the JSON strings ITEMS as array elements, one on each line."
  (mapconcat (lambda (s) (concat "\n  " s)) items ","))

(defun rary-file--text ()
  "Return the current board as the text of a board file.
The text is a unibyte UTF-8 string, like the result of `json-serialize'."
  (pcase-let ((`(,x ,y ,zoom) (rary-view))
              (board (rary-file--board-json)))
    (concat (format "{\"rary\": %d,\n \"view\": " rary-file--version)
            (json-serialize (list :x x :y y :zoom zoom))
            (if board (concat ",\n \"board\": " (json-serialize board)) "")
            ",\n \"nodes\": [" (rary-file--lines (mapcar #'rary-file--node-json (rary-nodes)))
            "],\n \"edges\": [" (rary-file--lines (mapcar #'rary-file--edge-json (rary-edges)))
            "]}\n")))

(defun rary-file-write (file)
  "Write the current board to FILE as a board file.
Write a temporary file in the same directory, then rename it to FILE:
FILE is never partly written.  Keep the modes of FILE when it exists.
Signal a `user-error' before any write when a data value cannot be saved.
An image file in the directory of FILE, or below it, is saved with a
name relative to that directory."
  (rary--check)
  (run-hook-with-args 'rary-file-before-write-functions (expand-file-name file))
  (let* ((file (file-truename (expand-file-name file)))
         (text (let ((rary-file--directory (file-name-directory file)))
                 (rary-file--text)))
         (tmp (make-temp-file (expand-file-name ".rary-" (file-name-directory file)))))
    (unwind-protect
        (let ((coding-system-for-write 'no-conversion))
          (write-region text nil tmp nil 'silent)
          (set-file-modes tmp (or (file-modes file) (logand #o666 (default-file-modes))))
          (rename-file tmp file t))
      (when (file-exists-p tmp)
        (delete-file tmp)))))

;;; Read

(defun rary-file--object-p (v)
  "Return non-nil when V is a parsed JSON object with keys."
  (and (consp v) (keywordp (car v))))

(defconst rary-file--node-spec
  '((:id rary--id-p t) (:x numberp t) (:y numberp t) (:w numberp t) (:h numberp t)
    (:title stringp) (:text stringp) (:format stringp) (:kind stringp)
    (:color rary--color-p) (:image stringp) (:tint rary--color-p) (:flip booleanp)
    (:data rary-file--object-p) (:frames rary--files-p) (:fps rary--fps-p) (:phase rary--phase-p)
    (:style rary-file--object-p) (:footer stringp) (:title-prefix stringp))
  "Keys of a node object: (KEY PREDICATE REQUIRED).")

(defconst rary-file--edge-spec
  '((:id rary--id-p t) (:from rary--id-p t) (:to rary--id-p t)
    (:label stringp) (:kind stringp) (:color rary--color-p) (:data rary-file--object-p))
  "Keys of an edge object: (KEY PREDICATE REQUIRED).")

(defun rary-file--appearance-p (v)
  "Return non-nil when V is the name of an appearance of a board file."
  (member v '("auto" "light" "dark")))

(defun rary-file--pattern-p (v)
  "Return non-nil when V is the name of a background pattern."
  (member v (mapcar #'symbol-name rary--patterns)))

(defconst rary-file--board-spec
  '((:appearance rary-file--appearance-p) (:background rary--color-p)
    (:pattern rary-file--pattern-p))
  "Keys of the board object: (KEY PREDICATE REQUIRED).")

(defconst rary-file--view-spec
  '((:x numberp t) (:y numberp t) (:zoom numberp t))
  "Keys of the view object: (KEY PREDICATE REQUIRED).")

(defun rary-file--check (obj spec what file)
  "Signal a `user-error' when OBJ does not match SPEC.
WHAT names OBJ in the message, FILE is the board file.  A key with
the value null is a missing key."
  (unless (rary-file--object-p obj)
    (user-error "%s: %s is not a JSON object" file what))
  (pcase-dolist (`(,key ,pred ,required) spec)
    (let ((v (plist-get obj key)))
      (cond ((and (null v) required)
             (user-error "%s: %s has no key %s" file what (substring (symbol-name key) 1)))
            ((and v (not (funcall pred v)))
             (user-error "%s: %s: bad value for %s: %S"
                         file what (substring (symbol-name key) 1) v))))))

(defun rary-file--list (json key file)
  "Return the array KEY of JSON, a list, or signal a `user-error' (FILE)."
  (let ((v (plist-get json key)))
    (if (proper-list-p v) v
      (user-error "%s: %s is not an array" file (substring (symbol-name key) 1)))))

(defun rary-file--parse (file)
  "Read the board file FILE and return (VIEW NODES EDGES BOARD).
VIEW is (X Y ZOOM).  NODES is a list of argument lists for
`rary-add-node', EDGES for `rary-add-edge'.  BOARD is the plist
\(:appearance A :background COLOR :pattern P) of the board settings,
with the defaults for the keys that the file does not have.  An empty
file is an empty board.  Drop the edges to unknown nodes with a
warning.  Signal a `user-error' when FILE is not a valid board file."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8))
      (insert-file-contents file))
    (goto-char (point-min))
    (skip-chars-forward " \t\r\n")
    (if (eobp)
        (list '(0 0 1) nil nil (rary-file--board nil))
      (let ((json (condition-case err
                      (json-parse-buffer :object-type 'plist :array-type 'list
                                         :null-object nil :false-object nil)
                    (json-error (user-error "%s: not valid JSON (%s)"
                                            file (error-message-string err)))))
            (ids (make-hash-table :test #'equal))
            ;; A relative image name is relative to the board file.
            (dir (file-name-directory (expand-file-name file)))
            (edge-ids (make-hash-table :test #'equal))
            nodes edges dropped)
        (skip-chars-forward " \t\r\n")
        (let ((version (and (rary-file--object-p json) (plist-get json :rary))))
          (unless (and (eobp) (natnump version) (> version 0))
            (user-error "%s: not a rary board file" file))
          (when (> version rary-file--version)
            (user-error "%s: board file version %d; update rary to open it" file version)))
        (when (plist-get json :view)
          (rary-file--check (plist-get json :view) rary-file--view-spec "the view" file))
        (when (plist-get json :board)
          (rary-file--check (plist-get json :board) rary-file--board-spec "the board" file))
        (cl-loop for n in (rary-file--list json :nodes file) for i from 1 do
                 (rary-file--check n rary-file--node-spec (format "node %d" i) file)
                 (let ((id (plist-get n :id)))
                   (when (gethash id ids)
                     (user-error "%s: two nodes have the ID %s" file id))
                   (puthash id t ids)
                   (push (list :id id :x (plist-get n :x) :y (plist-get n :y)
                               :w (plist-get n :w) :h (plist-get n :h)
                               :title (plist-get n :title) :text (plist-get n :text)
                               :format (intern (or (plist-get n :format) "plain"))
                               :kind (intern (or (plist-get n :kind) "card"))
                               :color (plist-get n :color)
                               :image (and (plist-get n :image)
                                           (expand-file-name (plist-get n :image) dir))
                               :frames (mapcar (lambda (f) (expand-file-name f dir))
                                               (plist-get n :frames))
                               :fps (plist-get n :fps) :phase (plist-get n :phase)
                               :tint (plist-get n :tint) :flip (plist-get n :flip)
                               :style (rary-file--style (plist-get n :style) file (format "node %d" i))
                               :footer (plist-get n :footer)
                               :title-prefix (plist-get n :title-prefix)
                               :data (plist-get n :data))
                         nodes)))
        (cl-loop for e in (rary-file--list json :edges file) for i from 1 do
                 (rary-file--check e rary-file--edge-spec (format "edge %d" i) file)
                 (let ((id (plist-get e :id)))
                   (when (gethash id edge-ids)
                     (user-error "%s: two edges have the ID %s" file id))
                   (puthash id t edge-ids)
                   (if (not (and (gethash (plist-get e :from) ids) (gethash (plist-get e :to) ids)))
                       (push id dropped)
                     (push (list (plist-get e :from) (plist-get e :to) :id id
                                 :label (plist-get e :label)
                                 :kind (intern (or (plist-get e :kind) "arrow"))
                                 :color (plist-get e :color)
                                 :data (plist-get e :data))
                           edges))))
        (when dropped
          (display-warning 'rary (format "%s: dropped the edges to unknown nodes: %s"
                                         file (string-join (nreverse dropped) ", "))))
        (list (let ((v (plist-get json :view)))
                (if v (list (plist-get v :x) (plist-get v :y) (plist-get v :zoom)) '(0 0 1)))
              (nreverse nodes) (nreverse edges) (rary-file--board (plist-get json :board)))))))

(defun rary-file--board (json)
  "Return the board settings of the parsed board object JSON, a plist.
A missing key gives its default."
  (list :appearance (intern (or (plist-get json :appearance) "auto"))
        :background (plist-get json :background)
        :pattern (intern (or (plist-get json :pattern) "dots"))))

(defun rary-file-read (file)
  "Replace the content of the current board with the board file FILE.
Restore the view and the board settings of the file and empty the
undo stacks.  Run `rary-file-after-load-hook' at the end.  When FILE
is not a valid board file, signal a `user-error' and do not change
the board."
  (rary--check)
  (pcase-let ((`(,view ,nodes ,edges ,board) (rary-file--parse file)))
    (let ((rary--bulk t))
      (rary-clear)
      (dolist (n nodes)
        (apply #'rary-add-node n))
      (dolist (e edges)
        (apply #'rary-add-edge e)))
    (rary--sync)
    (let ((rary-inhibit-undo t))
      (rary-set-appearance (plist-get board :appearance))
      (rary-set-background :color (plist-get board :background) :pattern (plist-get board :pattern)))
    (apply #'rary-set-view view)
    (run-hooks 'rary-file-after-load-hook)))

;;; Buffers that visit a board file

(defun rary-file--setup ()
  "Turn auto-save off and set the revert function.
`set-visited-file-name' changes both, so `write-file' calls this again."
  (setq buffer-auto-save-file-name nil)
  (setq-local revert-buffer-function #'rary-file--revert))

(defun rary-file--changed (&rest _)
  "Mark the buffer modified.
This is in `rary-change-functions' and `rary-board-changed-hook'."
  (unless (buffer-modified-p)
    (set-buffer-modified-p t)))

(defun rary-file--save ()
  "Save the board to the visited file.  This is in `write-contents-functions'.
Make a backup as for a normal file.  Return t: the file is written."
  ;; The write replaces the file by a rename, so a copy as backup
  ;; keeps the modes of the file for the write.
  (let ((backup-by-copying t))
    (backup-buffer))
  (rary-file-write buffer-file-name)
  (setq rary-file--file buffer-file-name)
  (set-visited-file-modtime)
  (set-buffer-modified-p nil)
  ;; `write-file' makes the buffer writable.
  (setq buffer-read-only t)
  (message "Wrote %s" buffer-file-name)
  t)

(defun rary-file--revert (&optional _ignore-auto noconfirm)
  "Read the visited board file again.  This is the `revert-buffer-function'.
Ask first, unless NOCONFIRM is non-nil."
  (when (or noconfirm (yes-or-no-p (format "Revert buffer from file %s? " buffer-file-name)))
    (rary-file-read buffer-file-name)
    (setq rary-file--file buffer-file-name)
    (set-visited-file-modtime)
    (set-buffer-modified-p nil)))

(defun rary-file--visit ()
  "Fill the board from the visited file, when it exists.
When the file cannot be read as a board, show it as JSON text with
the error message: a save then cannot replace it with a board."
  (condition-case err
      (progn
        (when (file-exists-p buffer-file-name)
          (rary-file-read buffer-file-name)
          (setq rary-file--file buffer-file-name))
        (set-buffer-modified-p nil))
    (error
     (js-json-mode)
     (let ((inhibit-read-only t))
       (insert-file-contents buffer-file-name nil nil nil t))
     (setq buffer-undo-list nil)
     (set-buffer-modified-p nil)
     (message "%s" (error-message-string err)))))

;;;###autoload
(define-derived-mode rary-file-mode rary-mode "Rary"
  "Major mode for a buffer that visits a board file (extension .rary).
`find-file' opens the file as a board; a new file is an empty board.
The standard file commands work: \\[save-buffer] saves the board,
\\[write-file] saves it to another file and \\[revert-buffer] reads
the file again.  A model change marks the buffer modified, a view
change does not, but a save keeps the current view.  The first save
makes a backup file as for a normal file.  Auto-save is off.

\\{rary-file-mode-map}"
  :after-hook (when buffer-file-name (rary-file--visit))
  (setq-local require-final-newline nil)
  (setq buffer-undo-list t)
  (rary-file--setup)
  (add-hook 'write-contents-functions #'rary-file--save nil t)
  (add-hook 'rary-change-functions #'rary-file--changed nil t)
  (add-hook 'rary-board-changed-hook #'rary-file--changed nil t)
  (add-hook 'after-set-visited-file-name-hook #'rary-file--setup nil t))

;; Like `special-mode': a new file name does not change the mode.
(put 'rary-file-mode 'mode-class 'special)

;;;###autoload
(add-to-list 'auto-mode-alist '("\\.rary\\'" . rary-file-mode))

(provide 'rary-file)
;;; rary-file.el ends here
