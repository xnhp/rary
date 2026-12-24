;;; rary-text.el --- Org and Markdown nodes for rary boards  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.  See the file LICENSE.

;;; Commentary:

;; Org and Markdown as node content.  The notes stay in Org or
;; Markdown, the board adds the spatial layout.
;;
;; - The formats `org' and `markdown' show rendered text.  One
;;   line-based converter makes Pango markup for the two syntaxes.
;; - Links in a node are clickable (`rary-node-click-functions') and
;;   `rary-text-follow-link' follows them from the keyboard.
;; - A double click or RET opens an editor next to the node, in a child
;;   frame.  C-c C-d moves it to a side window at the right or at the
;;   bottom of the frame.
;; - A node can reference a source: an Org heading by ID, or a file.
;;   The source stays the source of truth.  The node text is a cache.
;;   The board follows the changes of the source buffers.
;;
;; Entry points: `rary-text-demo', `rary-text-add-org-heading',
;; `rary-text-add-file', `rary-text-send-heading-to-board'.

;;; Code:

(require 'cl-lib)
(require 'color)
(require 'rary)
(require 'org)
(require 'org-id)
(require 'url-util)
(require 'rary-image)

(defvar rary-node-click-functions)
(declare-function rary-core-text-index-at "rary-core" (board id x y))

;;; Options

(defcustom rary-text-edit-display 'child-frame
  "How to show the editor of a node.
`child-frame' shows it in a child frame next to the node when there is
room in the board window, else over it.
`side-window' shows it in a side window at the right of the frame,
`bottom-window' in a side window at the bottom of the frame; the next
editor uses the same side window.  `window' shows it in a normal
window.  Without a graphic display, a child frame is a window.
\\<rary-text-edit-mode-map>\\[rary-text-edit-cycle-display] in an editor moves it to the next place, and the next
editors of the session open at that place."
  :type '(choice (const child-frame) (const side-window) (const bottom-window)
                 (const window))
  :group 'rary)

(defcustom rary-text-edit-min-size '(520 . 320)
  "Smallest size (WIDTH . HEIGHT) of the editor child frame, in pixels.
The child frame has the size of the node on the screen, at least this
size, and at most the size of the parent frame.  Next to its node, it
can be narrower or lower to fit: see `rary-text--beside'."
  :type '(cons natnum natnum)
  :group 'rary)

(defcustom rary-text-edit-wrap t
  "Non-nil means that a new editor wraps long lines at the window edge.
The wrap is `visual-line-mode': it changes the display, never the text.
The Wrap check box in the header line of an editor, or
\\<rary-text-edit-mode-map>\\[rary-text-edit-toggle-wrap], turns it on or off in that editor."
  :type 'boolean
  :group 'rary)

(defcustom rary-text-code-face nil
  "Face whose family code blocks and tables of the nodes use.
Nil is Pango's monospace family.  A relative height of the face, such
as 0.9, scales the code against the text around it.  Inline code and
verbatim text use `rary-text-inline-code-face' when it is set.  The
face is the same on all boards.  Setting the option, also to the same
face after a change of the face's attributes, draws the boards again."
  :type '(choice (const :tag "Monospace" nil) face)
  :group 'rary)

(defcustom rary-text-inline-code-face nil
  "Face whose family inline code and verbatim text of the nodes use.
Nil is `rary-text-code-face'.  As with that option, a relative height
scales the code against the text around it, and setting the option
draws the boards again."
  :type '(choice (const :tag "As code blocks" nil) face)
  :group 'rary)

(defvar rary-text--edit-place nil
  "Place of the next editor that the user chose in an editor, or nil.
`rary-text-edit-cycle-display' and the commands `rary-text-edit-to-...'
set it.  Nil means `rary-text-edit-display'.")

(defvar rary-text-edit-place-functions nil
  "Functions to call when the user moves an editor to a new place.
Each function gets one argument: the new place, a value of
`rary-text-edit-display'.  A client can save it and set
`rary-text--edit-place' in the next session.")

;;; Colors

(defvar rary-text--colors nil
  "Plist of the markup tags that carry colors, or nil before the first use.
`rary-text--colors' computes it from the faces.")

(defconst rary-text--fallback-colors
  '(:link "#2563eb" :code "#eceff3" :todo "#dc2626" :done "#16a34a" :dim "#8a94a6")
  "Colors when there is no graphic display or a face has no color.")

(defun rary-text--face-color (face attr fallback)
  "Return the color ATTR of FACE as #rrggbb, or FALLBACK."
  (let* ((name (and (display-graphic-p) (face-attribute face attr nil t)))
         (rgb (and (stringp name) (color-name-to-rgb name))))
    (if rgb (apply #'color-rgb-to-hex (append rgb '(2))) fallback)))

(defun rary-text--code-background ()
  "Return the background of code.
Use the `org-block' face, else a derivation of the `default' face."
  (let ((fb (plist-get rary-text--fallback-colors :code)))
    (or (let ((c (rary-text--face-color 'org-block :background nil)))
          (and c (not (equal c (rary-text--face-color 'default :background nil))) c))
        (let ((bg (rary-text--face-color 'default :background nil)))
          (cond ((null bg) fb)
                ((color-dark-p (color-name-to-rgb bg)) (color-lighten-name bg 12))
                (t (color-darken-name bg 7)))))))

(defun rary-text--mono-tags (face)
  "Return (OPEN . CLOSE), the markup around code in the family of FACE.
A relative height of FACE scales the code.  Without FACE or a family of
it, the markup is Pango's monospace family."
  (let ((family (and face (facep face) (face-attribute face :family nil t)))
        (height (and face (facep face) (face-attribute face :height nil nil))))
    (if (not (stringp family))
        '("<tt>" . "</tt>")
      (cons (concat "<span" (rary-text--xml-attr "font_family" family)
                    (and (floatp height) (/= height 1.0)
                         (format " size=\"%d%%\"" (round (* 100 height))))
                    ">")
            "</span>"))))

(defun rary-text--colors ()
  "Return the color and font tags, and compute them when needed.
The keys :mono, :inline and :code open code in a table, inline code and
a code block on its background; the same keys with -end close them."
  (or rary-text--colors
      (let ((fb rary-text--fallback-colors)
            (mono (rary-text--mono-tags rary-text-code-face))
            (inline (rary-text--mono-tags (or rary-text-inline-code-face rary-text-code-face))))
        (setq rary-text--colors
              (list :link (format "<span foreground=\"%s\" underline=\"single\">"
                                  (rary-text--face-color 'link :foreground (plist-get fb :link)))
                    :code (format "<span background=\"%s\">%s" (rary-text--code-background) (car mono))
                    :code-end (concat (cdr mono) "</span>")
                    :mono (car mono) :mono-end (cdr mono)
                    :inline (car inline) :inline-end (cdr inline)
                    :dim (format "<span foreground=\"%s\" weight=\"normal\">"
                                 (rary-text--face-color 'shadow :foreground (plist-get fb :dim))))))))

(defvar rary-text--todo-tags (make-hash-table :test #'equal)
  "Opening tags of TODO keywords by (KEYWORD FACE).
`rary-text--theme-changed' clears it.")

(defun rary-text--face-attr (face attr)
  "Return the attribute ATTR of FACE after its inheritance, or nil.
FACE is a face symbol, a face plist or a list of them, as the values
of `org-todo-keyword-faces'.  The first face in a list that has ATTR
gives it."
  (cond ((null face) nil)
        ((symbolp face)
         (and (facep face)
              (let ((v (face-attribute face attr nil t)))
                (and (not (eq v 'unspecified)) v))))
        ((keywordp (car-safe face))
         (let ((v (plist-get face attr)))
           (if (and v (not (eq v 'unspecified)))
               v
             (rary-text--face-attr (plist-get face :inherit) attr))))
        ((consp face) (cl-some (lambda (f) (rary-text--face-attr f attr)) face))))

(defun rary-text--hex (color)
  "Return COLOR as #rrggbb, or nil.
A #rrggbb COLOR needs no graphic display, a color name does."
  (cond ((not (stringp color)) nil)
        ((string-match-p "\\`#[[:xdigit:]]\\{6\\}\\'" color) (downcase color))
        ((display-graphic-p)
         (let ((rgb (color-name-to-rgb color)))
           (and rgb (apply #'color-rgb-to-hex (append rgb '(2))))))))

(defun rary-text--todo-tag (keyword)
  "Return the opening span tag of the TODO KEYWORD of a heading.
The face is the one of Org, `org-get-todo-face', which honours
`org-todo-keyword-faces'.  The tag has its foreground and, when the
face is bold, a bold weight.  Without a color in the face, the color
of `org-todo' or `org-done' as before."
  (let* ((done (member keyword (cons "DONE" (bound-and-true-p org-done-keywords))))
         (face (if (fboundp 'org-get-todo-face) (org-get-todo-face keyword) 'org-todo))
         ;; Out of an Org buffer, `org-done-keywords' is empty.
         (face (if (and done (eq face 'org-todo)) 'org-done face))
         (key (list keyword face)))
    (or (gethash key rary-text--todo-tags)
        (puthash
         key
         (let* ((k (if done :done :todo))
                (fg (or (rary-text--hex (rary-text--face-attr face :foreground))
                        (rary-text--face-color (if done 'org-done 'org-todo) :foreground
                                               (plist-get rary-text--fallback-colors k))))
                (weight (rary-text--face-attr face :weight)))
           (format "<span foreground=\"%s\"%s>" fg
                   (if (memq weight '(semi-bold bold extra-bold ultra-bold heavy black))
                       " weight=\"bold\""
                     "")))
         rary-text--todo-tags))))

(defun rary-text-todo-markup (keyword)
  "Return the Pango markup of the TODO KEYWORD in the color of Org.
Org headings of org nodes show their keyword so.  A client can put it
into an Org text with an export snippet @@pango:MARKUP@@."
  (concat (rary-text--todo-tag keyword) (rary-text--escape keyword) "</span>"))

;;; Converter state (bound by `rary-text--convert')

(defvar rary-text--syntax nil "The syntax of the conversion: `org' or `markdown'.")
(defvar rary-text--inline-re nil "The inline regexp of the syntax.")
(defvar rary-text--markers nil "The emphasis markers of the syntax.")
(defvar rary-text--out nil "The markup pieces in reverse order.")
(defvar rary-text--pos 0 "The count of plain characters in the output.")
(defvar rary-text--links nil "The links (START END TARGET) in reverse order.")
(defvar rary-text--sep nil
  "Newlines to put before the next output, or nil before the first output.")
(defvar rary-text--base nil
  "Directory of the relative image names, or nil for `default-directory'.")
(defvar rary-text--line 0 "Index of the line that the converter handles.")
(defvar rary-text--image-attr nil
  "Cons (LINE . PLIST) of the Org keyword lines before line LINE.
PLIST has :width and :caption for an image on that line.")

(defun rary-text--escape (s)
  "Return S with &, < and > escaped.
Replace the control characters that Pango markup refuses with U+FFFD."
  (if (string-match-p "[&<>\0-\b\v\f\016-\037]" s)
      (replace-regexp-in-string
       "[&<>\0-\b\v\f\016-\037]"
       (lambda (c) (pcase c ("&" "&amp;") ("<" "&lt;") (">" "&gt;") (_ "\uFFFD")))
       s t t)
    s))

(defun rary-text--push (markup n)
  "Push MARKUP that shows N plain characters.  Put the pending newlines first."
  (if (not rary-text--sep)
      (setq rary-text--sep 0)
    (when (> rary-text--sep 0)
      (push (make-string rary-text--sep ?\n) rary-text--out)
      (cl-incf rary-text--pos rary-text--sep)
      (setq rary-text--sep 0)))
  (push markup rary-text--out)
  (cl-incf rary-text--pos n))

(defun rary-text--put (s)
  "Put the source text S, escaped."
  (unless (equal s "")
    (rary-text--push (rary-text--escape s) (length s))))

(defun rary-text--tag (tag)
  "Put the markup TAG."
  (rary-text--push tag 0))

(defun rary-text--eol ()
  "End the output line.  Do nothing before the first output."
  (when rary-text--sep
    (cl-incf rary-text--sep)))

(defun rary-text--color (key)
  "Return the color tag KEY of `rary-text--colors'."
  (plist-get (rary-text--colors) key))

;;; Inline syntax

(defconst rary-text--pre "\\(?:^\\|[-[:space:](\"'{]\\)"
  "Characters before an emphasis marker (the Org rule).")

(defconst rary-text--body "\\(?5:[^[:space:]]\\|[^[:space:]].*?[^[:space:]]\\)\\4"
  "Emphasis body and closing marker.")

(defconst rary-text--post "\\(?:$\\|[][[:space:].,:!?;'\")}-]\\)"
  "Characters after an emphasis marker (the Org rule).")

(defconst rary-text--url
  "\\(?3:\\(?:https?\\|mailto\\|file\\):[^][[:space:]<>\"'()]*[^][[:space:]<>\"'().,;:!?]\\)"
  "Plain URL.  The last character is not a punctuation mark.")

(defun rary-text--link (target text)
  "Put a link to TARGET that shows TEXT, and record its position."
  (rary-text--tag (rary-text--color :link))
  (let ((start rary-text--pos))
    (rary-text--put text)
    (push (list start rary-text--pos target) rary-text--links))
  (rary-text--tag "</span>"))

(defun rary-text--xml-attr (name value)
  "Return the markup attribute NAME with the string VALUE, escaped."
  (format " %s=\"%s\"" name (string-replace "\"" "&quot;" (rary-text--escape value))))

(defun rary-text--image-link-p (target)
  "Return non-nil when the Org link TARGET is an image.
A file link (file:, ./, ../, / or ~/) or a web link is an image when
its name has the extension of an image."
  (and (string-match-p "\\`\\(?:file:\\|\\.\\.?/\\|/\\|~/\\|https?://\\)" target)
       (rary-image-p (replace-regexp-in-string "::.*\\'" "" target))))

(defun rary-text--image-file (target)
  "Return the file name of the image link TARGET, or nil for a remote link.
Remove the prefix file: and an Org search option.  Decode the %
escapes of a Markdown link."
  (unless (and (string-match "\\`\\([[:alpha:]][[:alnum:]+.-]*\\):" target)
               (not (equal (downcase (match-string 1 target)) "file")))
    (let ((name (replace-regexp-in-string "\\`file:\\(?://\\)?\\|::.*\\'" "" target)))
      (if (and (eq rary-text--syntax 'markdown) (string-search "%" name))
          (decode-coding-string (url-unhex-string name) 'utf-8)
        name))))

(defun rary-text--image (target caption)
  "Put the image of the link TARGET with CAPTION (a string or nil).
A local image is an <img src/> element with the absolute file name.  A
remote image (http, https or another scheme) is an <img remote/>
element with the host name: the module never reads it.  The element
shows one character.  The Org keyword lines before the line give a
width and a caption."
  (let* ((attr (and (eql (car rary-text--image-attr) rary-text--line)
                    (cdr rary-text--image-attr)))
         (file (rary-text--image-file target))
         (caption (if (member caption '(nil "")) (plist-get attr :caption) caption)))
    (rary-text--push
     (concat "<img"
             (if file
                 (rary-text--xml-attr "src" (expand-file-name file (or rary-text--base default-directory)))
               (rary-text--xml-attr "remote" (if (string-match "\\`[^:]+://\\(?:[^/@]*@\\)?\\([^/:?#]+\\)" target)
                                                 (match-string 1 target)
                                               (car (split-string target ":")))))
             (and (plist-get attr :width) (format " width=\"%d\"" (plist-get attr :width)))
             (and caption (not (equal caption "")) (rary-text--xml-attr "alt" caption))
             "/>")
     1)))

;;; Export snippets

(defconst rary-text--pango-entity
  "&\\(?:#\\([0-9]+\\)\\|#x\\([[:xdigit:]]+\\)\\|\\(amp\\|lt\\|gt\\|quot\\|apos\\)\\);"
  "An entity of Pango markup.  Groups: 1 decimal, 2 hex, 3 name.")

(defconst rary-text--pango-values
  (let ((color "#\\(?:[[:xdigit:]]\\{3\\}\\|[[:xdigit:]]\\{6\\}\\|[[:xdigit:]]\\{12\\}\\)\\|[[:alnum:]]+")
        (bool "true\\|false")
        (alpha "[0-9]+%?"))
    `((("font" "font_desc" "font_family" "face") . ".*")
      (("size" "font_size")
       . ,(concat "[0-9]+\\|[0-9]+\\(?:\\.[0-9]+\\)?pt\\|xx-small\\|x-small\\|small\\|medium"
                  "\\|large\\|x-large\\|xx-large\\|smaller\\|larger"))
      (("style" "font_style") . "normal\\|oblique\\|italic")
      (("weight" "font_weight")
       . "[0-9]+\\|thin\\|ultralight\\|light\\|semilight\\|book\\|normal\\|medium\\|semibold\\|bold\\|ultrabold\\|heavy\\|ultraheavy")
      (("variant" "font_variant") . "normal\\|small-caps")
      (("stretch" "font_stretch")
       . "ultracondensed\\|extracondensed\\|condensed\\|semicondensed\\|normal\\|semiexpanded\\|expanded\\|extraexpanded\\|ultraexpanded")
      (("foreground" "fgcolor" "color" "background" "bgcolor"
        "underline_color" "strikethrough_color" "overline_color")
       . ,color)
      (("alpha" "fgalpha" "bgalpha") . ,alpha)
      (("underline") . "none\\|single\\|double\\|low\\|error")
      (("overline") . "none\\|single")
      (("strikethrough" "fallback" "allow_breaks" "insert_hyphens") . ,bool)
      (("rise" "letter_spacing") . "-?[0-9]+")
      (("lang") . "[[:alpha:]][[:alnum:]_-]*")))
  "The span attributes that `rary-text--pango-length' accepts.
Each element is (NAMES . VALUE-REGEXP).")

(defun rary-text--pango-decode (s)
  "Return S with its entities decoded, or nil when one is not valid.
A character reference must be a character of XML."
  (let ((ok t))
    (setq s (replace-regexp-in-string
             "&[^;]*;?"
             (lambda (m)
               (save-match-data
               (if (not (string-match (concat "\\`" rary-text--pango-entity "\\'") m))
                   (progn (setq ok nil) "")
                 (let ((c (cond ((match-beginning 1) (string-to-number (match-string 1 m)))
                                ((match-beginning 2) (string-to-number (match-string 2 m) 16)))))
                   (cond ((null c)
                          (pcase (match-string 3 m)
                            ("amp" "&") ("lt" "<") ("gt" ">") ("quot" "\"") (_ "'")))
                         ((or (memq c '(9 10 13))
                              (<= #x20 c #xd7ff) (<= #xe000 c #xfffd) (<= #x10000 c #x10ffff))
                          (string c))
                         (t (setq ok nil) ""))))))
             s t t))
    (and ok s)))

(defun rary-text--pango-attrs-p (attrs)
  "Return non-nil when ATTRS, the text after the name of a span tag, are valid."
  (let ((pos 0) (seen nil) (ok t))
    (while (and ok (< pos (length attrs)))
      (if (not (string-match "[ \t\n]+\\([a-z_]+\\)=\\(?:\"\\([^\"<]*\\)\"\\|'\\([^'<]*\\)'\\)\\|[ \t\n]+\\'"
                             attrs pos))
          (setq ok nil)
        (setq ok (= (match-beginning 0) pos)
              pos (match-end 0))
        (when (and ok (match-beginning 1))
          (let* ((name (match-string 1 attrs))
                 (value (rary-text--pango-decode (or (match-string 2 attrs) (match-string 3 attrs))))
                 (re (cl-loop for (names . re) in rary-text--pango-values
                              when (member name names) return re))
                 (case-fold-search nil))
            (setq ok (and value re (not (member name seen))
                          (string-match-p (concat "\\`\\(?:" re "\\)\\'") value)
                          ;; A color name must be one that Pango knows.
                          (or (not (string-match-p "color\\|ground\\'" name))
                              (string-prefix-p "#" value)
                              (member-ignore-case value (bound-and-true-p x-colors)))))
            (push name seen)))))
    ok))

(defun rary-text--pango-length (markup)
  "Return the count of characters that the Pango MARKUP shows, or nil.
Nil when MARKUP is not valid by a conservative check: the tags are b,
big, i, s, small, sub, sup, tt, u and span, balanced and nested, only
span has attributes, from `rary-text--pango-values', each once; the
entities are those of XML; text has no < and no control character."
  (let ((pos 0) (n 0) (stack nil) (ok t) (case-fold-search nil))
    (while (and ok (< pos (length markup)))
      (cond
       ((eq (string-match "<\\(/?\\)\\([a-z]+\\)\\([^<>]*\\)>" markup pos) pos)
        (let ((close (equal (match-string 1 markup) "/"))
              (tag (match-string 2 markup))
              (attrs (match-string 3 markup)))
          (setq pos (match-end 0)
                ok (and (member tag '("b" "big" "i" "s" "small" "sub" "sup" "tt" "u" "span"))
                        (if close
                            (and (string-match-p "\\`[ \t\n]*\\'" attrs)
                                 (equal (pop stack) tag))
                          (push tag stack)
                          (if (equal tag "span")
                              (rary-text--pango-attrs-p attrs)
                            (string-match-p "\\`[ \t\n]*\\'" attrs)))))))
       ((eq (string-match "[^<]+" markup pos) pos)
        (let ((text (rary-text--pango-decode (match-string 0 markup))))
          (setq pos (match-end 0)
                ok (and text (not (string-match-p "[\0-\b\v\f\016-\037]" text))))
          (when ok (cl-incf n (length text)))))
       (t (setq ok nil))))
    (and ok (null stack) n)))

(defun rary-text--snippet (backend value)
  "Put the Org export snippet @@BACKEND:VALUE@@.
Pass VALUE as it is for the backend pango when it is valid Pango
markup.  Drop the snippet otherwise, as the Org export drops the
snippets of other backends."
  (when (equal backend "pango")
    (let ((n (rary-text--pango-length value)))
      (when (and n (not (equal value "")))
        (rary-text--push value n)))))

(defun rary-text--marker-tag (tag)
  "Return the markup of TAG of an emphasis marker: a string, or a key of
`rary-text--colors'."
  (if (keywordp tag) (rary-text--color tag) tag))

(defun rary-text--inline (s)
  "Put the line S with its inline markup.
Groups of the inline regexp: 1 link target, 2 link text, 3 plain URL,
4 emphasis marker, 5 emphasis body, 7 code span, 8 image mark, 9 image
title, 10 backend and 11 value of an Org export snippet."
  (let ((start 0))
    (while (string-match rary-text--inline-re s start)
      (let ((beg (match-beginning 0))
            (end (match-end 0))
            (target (let ((target (match-string 1 s)))
                      (if (and target (eq rary-text--syntax 'org)) (org-link-unescape target) target)))
            (text (match-string 2 s))
            (url (match-string 3 s))
            (marker (match-string 4 s))
            (marker-beg (match-beginning 4))
            (body (match-string 5 s))
            (body-end (match-end 5))
            (code (match-string 7 s))
            (image (match-string 8 s))
            (title (match-string 9 s))
            (backend (match-string 10 s))
            (value (match-string 11 s)))
        (if marker
            (let ((m (assoc marker rary-text--markers)))
              (rary-text--put (substring s start marker-beg))
              (rary-text--tag (rary-text--marker-tag (nth 1 m)))
              (if (nth 3 m) (rary-text--put body) (rary-text--inline body))
              (rary-text--tag (rary-text--marker-tag (nth 2 m)))
              ;; Continue at the character after the marker, so that it
              ;; can be the boundary before the next marker.
              (setq start (+ body-end (length marker))))
          (rary-text--put (substring s start beg))
          (cond (backend (rary-text--snippet backend value))
                (code (rary-text--tag (rary-text--color :inline)) (rary-text--put code)
                      (rary-text--tag (rary-text--color :inline-end)))
                (url (rary-text--link url url))
                (image (rary-text--image target (if (member text '(nil "")) title text)))
                ((and (eq rary-text--syntax 'org) (rary-text--image-link-p target))
                 (rary-text--image target text))
                (t (rary-text--link target (if (member text '(nil "")) target text))))
          (setq start end))))
    (rary-text--put (substring s start))))

;;; Line handlers
;;
;; A handler gets the LINE (with its match data), the vector LINES
;; and the index I.  It returns the index of the next line, or nil for
;; I + 1.

(defun rary-text--para (line &rest _)
  "Put LINE as paragraph text."
  (rary-text--inline line)
  (rary-text--eol)
  nil)

(defun rary-text--italic (line)
  "Put LINE as italic paragraph text."
  (rary-text--tag "<i>")
  (rary-text--inline line)
  (rary-text--tag "</i>")
  (rary-text--eol))

(defvar rary-text--todo-cache nil "Cons (KEYWORDS . REGEXP) of `rary-text--todo-re'.")

(defun rary-text--todo-re ()
  "Return the regexp of a TODO keyword at the start of a heading."
  (let ((kws (bound-and-true-p org-todo-keywords-1)))
    (unless (and rary-text--todo-cache (eq (car rary-text--todo-cache) kws))
      (setq rary-text--todo-cache
            (cons kws (concat "\\`" (regexp-opt (delete-dups (append '("TODO" "DONE") kws nil)) t)
                              "\\(?: +\\|\\'\\)"))))
    (cdr rary-text--todo-cache)))

(defun rary-text--split-heading (text)
  "Return (TODO TITLE TAGS) of TEXT, an Org heading without its stars."
  (let (todo tags)
    (when (string-match "[ \t]+\\(:[[:alnum:]_@#%:]+:\\)[ \t]*\\'" text)
      (setq tags (match-string 1 text)
            text (substring text 0 (match-beginning 0))))
    (let ((case-fold-search nil))
      (when (string-match (rary-text--todo-re) text)
        (setq todo (match-string 1 text)
              text (substring text (match-end 0)))))
    (list todo (string-trim-right text) tags)))

(defun rary-text--heading (text)
  "Put a heading with TEXT.  Org TEXT can have a TODO keyword and tags.
Headings of all levels are bold at the size of the text: a heading is
no larger than the title of its node."
  (pcase-let ((`(,todo ,title ,tags) (if (eq rary-text--syntax 'org)
                                         (rary-text--split-heading text)
                                       (list nil text nil))))
    (rary-text--tag "<span><b>")
    (when todo
      (rary-text--tag (rary-text--todo-tag todo))
      (rary-text--put todo)
      (rary-text--tag "</span>")
      (unless (equal title "") (rary-text--put " ")))
    (rary-text--inline title)
    (rary-text--tag "</b></span>")
    (when tags
      (rary-text--put " ")
      (rary-text--tag (rary-text--color :dim))
      (rary-text--put tags)
      (rary-text--tag "</span>"))
    (rary-text--eol)))

(defun rary-text--h-image-attr (line lines i)
  "Handle an Org #+attr_org: or #+caption: LINE at I in LINES: hide it.
Keep its width or its caption for an image on the next line that is
not a keyword line.  Group 1 is the value."
  (let ((value (string-trim (match-string 1 line)))
        (next (or (rary-text--find "^[ \t]*\\(?:[^# \t]\\|#[^+]\\|$\\)" lines (1+ i)) -1)))
    (unless (eql (car rary-text--image-attr) next)
      (setq rary-text--image-attr (list next)))
    (setcdr rary-text--image-attr
            (if (string-match-p "\\`[ \t]*#\\+caption:" line)
                (plist-put (cdr rary-text--image-attr) :caption value)
              (if (string-match ":width[ \t]+\\([0-9]+\\)" value)
                  (plist-put (cdr rary-text--image-attr) :width
                             (string-to-number (match-string 1 value)))
                (cdr rary-text--image-attr))))
    nil))

(defun rary-text--h-heading (line &rest _)
  "Handle a heading LINE: group 1 is the stars or hashes, group 2 the text."
  (rary-text--heading (or (match-string 2 line) ""))
  nil)

(defun rary-text--h-title (line &rest _)
  "Handle a #+title: LINE: show its value as a heading."
  (rary-text--heading (match-string 1 line))
  nil)

(defun rary-text--code (lines)
  "Put LINES as a code block: monospace on a background, never interpreted.
Pad the lines to the same width, so that the background is a rectangle."
  (let* ((lines (mapcar (lambda (l) (string-replace "\t" "        " l)) lines))
         (width (apply #'max 0 (mapcar #'string-width lines))))
    (dolist (l lines)
      (rary-text--tag (rary-text--color :code))
      (rary-text--put (concat " " l (make-string (- width (string-width l)) ?\s) " "))
      (rary-text--tag (rary-text--color :code-end))
      (rary-text--eol))))

(defun rary-text--collect (re lines i)
  "Return the index of the first line from I in LINES that does not match RE."
  (while (and (< i (length lines)) (string-match-p re (aref lines i)))
    (cl-incf i))
  i)

(defun rary-text--find (re lines i)
  "Return the index of the first line from I in LINES that matches RE, or nil."
  (cl-loop for j from i below (length lines)
           when (string-match-p re (aref lines j)) return j))

(defun rary-text--h-block (line lines i)
  "Handle an Org #+begin_ LINE at I in LINES: group 1 is the block name."
  (let* ((name (downcase (match-string 1 line)))
         (end (or (rary-text--find (concat "^[ \t]*#\\+end_" (regexp-quote name)
                                           "\\(?:[ \t]\\|$\\)")
                                   lines (1+ i))
                  (length lines)))
         (body (append (substring lines (1+ i) end) nil)))
    (pcase name
      ((or "src" "example" "export") (rary-text--code body))
      ((or "quote" "verse") (mapc #'rary-text--italic body))
      ("comment" nil)
      ;; Other blocks: hide the begin and end lines, show the content.
      (_ (setq end i)))
    (1+ end)))

(defun rary-text--h-fence (line lines i)
  "Handle a Markdown fence LINE at I in LINES: group 1 is the fence."
  (let* ((fence (match-string 1 line))
         (end (or (rary-text--find (concat "^[ \t]*" (regexp-quote fence)
                                           (regexp-quote (substring fence 0 1)) "*[ \t]*$")
                                   lines (1+ i))
                  (length lines))))
    (rary-text--code (append (substring lines (1+ i) end) nil))
    (1+ end)))

(defun rary-text--h-fixed (_line lines i)
  "Handle the Org fixed-width lines (\": \") from I in LINES."
  (let ((end (rary-text--collect "^[ \t]*:\\(?: \\|$\\)" lines i)))
    (rary-text--code (mapcar (lambda (l) (replace-regexp-in-string "\\`[ \t]*: ?" "" l))
                             (substring lines i end)))
    end))

(defun rary-text--h-drawer (line lines i)
  "Handle an Org drawer start LINE at I in LINES: hide the drawer.
A drawer without its :END: line before the next heading is text."
  (let ((end (cl-loop for j from (1+ i) below (length lines)
                      for l = (aref lines j)
                      until (string-match-p "^\\*+ " l)
                      when (string-match-p "^[ \t]*:END:[ \t]*$" l) return j)))
    (cond ((string-match-p "\\`[ \t]*:END:" line) nil)
          (end (1+ end))
          (t (rary-text--para line)))))

(defun rary-text--table-cells (line)
  "Return the trimmed cells of the Markdown table LINE."
  (mapcar #'string-trim
          (split-string (string-trim line "[ \t]*|?" "|?[ \t]*") "|")))

(defun rary-text--h-table (_line lines i)
  "Handle the table lines from I in LINES.
Org tables stay as typed.  Markdown tables are aligned."
  (let* ((end (rary-text--collect "^[ \t]*|" lines i))
         (rows (append (substring lines i end) nil)))
    (if (eq rary-text--syntax 'org)
        (setq rows (mapcar #'string-trim-left rows))
      (let* ((cells (mapcar #'rary-text--table-cells rows))
             (sep-p (lambda (row) (cl-every (lambda (c) (string-match-p "\\`:?-+:?\\'" c)) row)))
             (widths (make-list (apply #'max (mapcar #'length cells)) 1)))
        (dolist (row cells)
          (unless (funcall sep-p row)
            (cl-loop for c in row for cell on widths
                     do (setcar cell (max (car cell) (string-width c))))))
        (setq rows
              (mapcar (lambda (row)
                        (if (funcall sep-p row)
                            (concat "|" (mapconcat (lambda (w) (make-string (+ w 2) ?-)) widths "|")
                                    "|")
                          (concat "| "
                                  (mapconcat (lambda (w)
                                               (let ((c (or (pop row) "")))
                                                 (concat c (make-string (- w (string-width c)) ?\s))))
                                             widths " | ")
                                  " |")))
                      cells))))
    (dolist (r rows)
      (rary-text--tag (rary-text--color :mono))
      (rary-text--put r)
      (rary-text--tag (rary-text--color :mono-end))
      (rary-text--eol))
    end))

(defun rary-text--h-rule (&rest _)
  "Put a horizontal rule."
  (rary-text--tag (rary-text--color :dim))
  (rary-text--put (make-string 24 ?\u2500))
  (rary-text--tag "</span>")
  (rary-text--eol)
  nil)

(defun rary-text--h-quote (line &rest _)
  "Handle a Markdown quote LINE: group 1 is the text."
  (rary-text--italic (match-string 1 line))
  nil)

(defun rary-text--h-item (line &rest _)
  "Handle a list item LINE.
Groups: 1 indentation, 2 bullet, 3 checkbox state, 4 text."
  (let ((indent (match-string 1 line))
        (bullet (match-string 2 line))
        (box (match-string 3 line))
        (text (match-string 4 line)))
    (rary-text--put (concat indent
                            (if (string-match-p "[0-9]" bullet) bullet "\u2022")
                            " "
                            (pcase box
                              ('nil "")
                              (" " "\u2610 ")
                              ("-" "\u2612 ")
                              (_ "\u2611 "))))
    (rary-text--para text)))

;;; Syntaxes

(defconst rary-text--item-re
  "^\\([ \t]*\\)\\([-+*]\\|[0-9]+[.)]\\)\\(?:[ \t]+\\|$\\)\\(?:\\[\\([ xX-]\\)\\][ \t]*\\)?\\(.*\\)$"
  "List item.  Groups: 1 indentation, 2 bullet, 3 checkbox state, 4 text.")

(defconst rary-text--syntaxes
  `((org
     ;; The link target can have the escapes of `org-link-escape'.
     :inline ,(concat "@@\\(?10:[-A-Za-z0-9]+\\):\\(?11:.*?\\)@@"
                      "\\|\\[\\[\\(?1:\\(?:[^][\\]\\|\\\\\\(?:\\\\\\\\\\)*[][]\\|\\\\+[^][]\\)+\\)\\]\\(?:\\[\\(?2:[^]]+\\)\\]\\)?\\]"
                      "\\|" rary-text--url
                      "\\|" rary-text--pre "\\(?4:[*/_+~=]\\)" rary-text--body rary-text--post)
     :markers (("*" "<b>" "</b>") ("/" "<i>" "</i>") ("_" "<u>" "</u>") ("+" "<s>" "</s>")
               ("~" :inline :inline-end t) ("=" :inline :inline-end t))
     :lines (("^\\(\\*+\\) \\(.*\\)$" . rary-text--h-heading)
             ("^[ \t]*\\(?:SCHEDULED\\|DEADLINE\\|CLOSED\\):" . ignore)
             ("^[ \t]*:[[:alnum:]_-]+:[ \t]*$" . rary-text--h-drawer)
             ("^[ \t]*#\\+begin_\\([[:alnum:]_-]+\\)" . rary-text--h-block)
             ("^[ \t]*#\\+title:[ \t]*\\(.*\\)$" . rary-text--h-title)
             ("^[ \t]*#\\+\\(?:attr_org\\|caption\\):\\(.*\\)$" . rary-text--h-image-attr)
             ("^[ \t]*#\\+" . ignore)
             ("^[ \t]*#\\(?: \\|$\\)" . ignore)
             ("^[ \t]*:\\(?: \\|$\\)" . rary-text--h-fixed)
             ("^[ \t]*|" . rary-text--h-table)
             ("^[ \t]*-\\{5,\\}[ \t]*$" . rary-text--h-rule)
             (,rary-text--item-re . rary-text--h-item)))
    (markdown
     :inline ,(concat "\\(?6:`+\\)\\(?7:.+?\\)\\6"
                      "\\|\\(?8:!\\)?\\[\\(?2:[^]]*\\)\\](\\(?1:[^)[:space:]]+\\)"
                      "\\(?:[ \t]+\"\\(?9:[^\"]*\\)\"\\)?)"
                      "\\|<\\(?3:[[:alpha:]][[:alnum:]+.-]*:[^>[:space:]]+\\)>"
                      "\\|" rary-text--url
                      "\\|" rary-text--pre "\\(?4:\\*\\*\\|__\\|~~\\|\\*\\|_\\)"
                      rary-text--body rary-text--post)
     :markers (("**" "<b>" "</b>") ("__" "<b>" "</b>") ("*" "<i>" "</i>") ("_" "<i>" "</i>")
               ("~~" "<s>" "</s>"))
     :lines (("^[ \t]*\\(```+\\|~~~+\\)" . rary-text--h-fence)
             ("^ \\{0,3\\}\\(#\\{1,6\\}\\)[ \t]+\\(.*?\\)\\(?:[ \t]+#+\\)?[ \t]*$"
              . rary-text--h-heading)
             ("^[ \t]*|" . rary-text--h-table)
             ("^ \\{0,3\\}\\([-*_]\\)\\(?:[ \t]*\\1\\)\\{2,\\}[ \t]*$" . rary-text--h-rule)
             ("^[ \t]*>[ \t]?\\(.*\\)$" . rary-text--h-quote)
             (,rary-text--item-re . rary-text--h-item))))
  "Per syntax: the inline regexp, the emphasis markers and the line rules.
A marker is (MARKER OPEN CLOSE VERBATIM); OPEN and CLOSE are markup or
keys of `rary-text--colors'.  A line rule is (REGEXP .
HANDLER); the first rule that matches a line handles it.  A line that
no rule matches is paragraph text.")

(defun rary-text--convert (string syntax &optional base)
  "Convert STRING in SYNTAX (`org' or `markdown') to (MARKUP . LINKS).
LINKS is a list of (START END TARGET), positions in the plain text.
BASE is the directory of the relative image names, nil for
`default-directory'."
  (let* ((rules (alist-get syntax rary-text--syntaxes))
         (rary-text--base base)
         (rary-text--line 0)
         (rary-text--image-attr nil)
         (rary-text--syntax syntax)
         (rary-text--inline-re (plist-get rules :inline))
         (rary-text--markers (plist-get rules :markers))
         (rary-text--out nil)
         (rary-text--pos 0)
         (rary-text--links nil)
         (rary-text--sep nil)
         (case-fold-search t)
         (line-rules (plist-get rules :lines))
         (lines (vconcat (split-string string "\r?\n")))
         (i 0))
    (while (< i (length lines))
      (let ((line (aref lines i)))
        (setq rary-text--line i)
        (setq i (or (if (string-match-p "\\`[ \t]*\\'" line)
                        (progn (rary-text--eol) nil)
                      (cl-loop for (re . fn) in line-rules
                               when (string-match re line) return (funcall fn line lines i)
                               finally return (rary-text--para line)))
                    (1+ i)))))
    (cons (apply #'concat (nreverse rary-text--out)) (nreverse rary-text--links))))

(defvar rary-text--cache (make-hash-table :test #'equal)
  "Conversions by (TEXT FORMAT BASE).  `rary-text--colors' changes clear it.")

(defun rary-text--convert-cached (string syntax &optional base)
  "Return `rary-text--convert' of STRING, SYNTAX and BASE from a cache."
  (let ((key (list string syntax base)))
    (or (gethash key rary-text--cache)
        (progn
          ;; ponytail: the cache drops all entries at 2000, an LRU if boards get larger.
          (when (> (hash-table-count rary-text--cache) 2000)
            (clrhash rary-text--cache))
          (puthash key (rary-text--convert string syntax base) rary-text--cache)))))

;;;###autoload
(defun rary-text-org-to-markup (string)
  "Return the Org text STRING as Pango markup."
  (car (rary-text--convert string 'org)))

;;;###autoload
(defun rary-text-markdown-to-markup (string)
  "Return the Markdown text STRING as Pango markup."
  (car (rary-text--convert string 'markdown)))

(defun rary-text-links (string format)
  "Return the links of STRING in FORMAT (`org' or `markdown').
Each link is (START END TARGET).  START and END are character positions
in the plain text of the body, the index space of `rary-core-text-index-at'."
  (and (memq format '(org markdown))
       (cdr (rary-text--convert-cached string format))))

;;; Format functions

(defvar-local rary-text--missing nil
  "IDs of the nodes of this board whose source is missing.")

(defconst rary-text--missing-line "Source missing"
  "First body line of a node whose source is missing.")

(defun rary-text--render (node)
  "Return (MARKUP . LINKS) of NODE.  Mark a node whose source is missing.
A node in another format has no links."
  (let ((r (if (memq (rary-node-format node) '(org markdown))
               (rary-text--convert-cached (or (rary-node-text node) "") (rary-node-format node)
                                          (rary-text--base-dir node))
             (list (rary-format-plain node)))))
    (if (not (member (rary-node-id node) rary-text--missing))
        r
      (let ((n (1+ (length rary-text--missing-line))))
        (cons (concat (rary-text--color :dim) "<i>" rary-text--missing-line "</i></span>\n"
                      (car r))
              (mapcar (lambda (l) (list (+ n (nth 0 l)) (+ n (nth 1 l)) (nth 2 l))) (cdr r)))))))

(defun rary-text-format (node)
  "Return the body of NODE, in format `org' or `markdown', as Pango markup."
  (car (rary-text--render node)))

(setf (alist-get 'org rary-format-functions) #'rary-text-format
      (alist-get 'markdown rary-format-functions) #'rary-text-format)

(defun rary-text--boards ()
  "Return the live board buffers."
  (cl-remove-if-not (lambda (b) (provided-mode-derived-p
                                 (buffer-local-value 'major-mode b) 'rary-mode))
                    (buffer-list)))

(defun rary-text--theme-changed (&rest _)
  "Compute the colors again and send the nodes of all boards again."
  (setq rary-text--colors nil)
  (clrhash rary-text--todo-tags)
  (clrhash rary-text--cache)
  (dolist (b (rary-text--boards))
    (with-current-buffer b
      (when rary--board
        (rary--sync)))))

(add-hook 'enable-theme-functions #'rary-text--theme-changed)
(add-hook 'disable-theme-functions #'rary-text--theme-changed)

(defun rary-text--code-face-changed (symbol value op _where)
  "Send the nodes of all boards again with VALUE, the new SYMBOL.
A variable watcher of the code face options: OP is the operation.  It
runs before the change, so it binds SYMBOL to VALUE while it sends."
  (when (eq op 'set)
    (cl-progv (list symbol) (list value)
      (rary-text--theme-changed))))

(dolist (option '(rary-text-code-face rary-text-inline-code-face))
  (add-variable-watcher option #'rary-text--code-face-changed))

;;; Selection helper

(defun rary-text--selected ()
  "Return the single selected node, or signal a `user-error'."
  (let ((ids (rary-selected-nodes)))
    (unless (and ids (null (cdr ids)))
      (user-error "Select one node"))
    (rary-node (car ids))))

;;; References

(defun rary-text--file-format (file)
  "Return the node format for FILE from its extension."
  (pcase (file-name-extension file)
    ("org" 'org)
    ((or "md" "markdown") 'markdown)
    (_ 'plain)))

(defun rary-text--file-name (file)
  "Return FILE relative to `default-directory' when it is in it, else absolute."
  (if (file-in-directory-p file default-directory)
      (file-relative-name file)
    (abbreviate-file-name (expand-file-name file))))

(defun rary-text--ref-file (node)
  "Return the absolute source file of NODE, or nil when NODE has no reference."
  (let ((data (rary-node-data node)))
    (pcase (plist-get data :ref-type)
      ("file" (expand-file-name (plist-get data :ref)))
      ("org-id" (and (plist-get data :ref-file) (expand-file-name (plist-get data :ref-file)))))))

(defun rary-text--base-dir (node)
  "Return the directory of the relative image names in the text of NODE.
It is the directory of the source file of NODE, else `default-directory',
the directory of the board file."
  (if-let* ((file (rary-text--ref-file node)))
      (file-name-directory file)
    default-directory))

(defun rary-text--in-file (file fn)
  "Call FN in a buffer with the text of FILE at point min, and return its value.
Use the live buffer of FILE (with its unsaved text) when there is one,
else a temporary buffer.  Return nil when FILE cannot be read."
  (if-let* ((buf (find-buffer-visiting file)))
      (with-current-buffer buf
        (save-excursion
          (save-restriction
            (widen)
            (goto-char (point-min))
            (funcall fn))))
    (when (file-readable-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (funcall fn)))))

(defun rary-text--subtree (id)
  "Find the Org heading with ID in the current buffer from point.
Return (TITLE TEXT START END) or nil.  TEXT is the subtree without the
heading line.  START and END are the bounds of the subtree."
  (let ((case-fold-search t))
    (when (and (re-search-forward (format "^[ \t]*:ID:[ \t]+%s[ \t]*$" (regexp-quote id)) nil t)
               (re-search-backward "^\\(\\*+\\) \\(.*\\)$" nil t))
      (let* ((start (point))
             (level (length (match-string 1)))
             (title (nth 1 (rary-text--split-heading (match-string-no-properties 2))))
             (beg (min (point-max) (1+ (line-end-position))))
             (end (save-excursion
                    (goto-char beg)
                    (if (re-search-forward (format "^\\*\\{1,%d\\} " level) nil t)
                        (match-beginning 0)
                      (point-max)))))
        (list title (buffer-substring-no-properties beg end) start end)))))

(defun rary-text--read (data)
  "Read the source of the reference DATA.
Return (TITLE TEXT FORMAT DATA) or nil when the source is missing.  The
returned DATA has a new :ref-file when the Org ID moved to another file."
  (let ((ref (plist-get data :ref)))
    (pcase (plist-get data :ref-type)
      ("file"
       (let ((file (expand-file-name ref)))
         (when-let* ((text (rary-text--in-file
                            file (lambda () (buffer-substring-no-properties (point-min) (point-max))))))
           (list (file-name-nondirectory file) text (rary-text--file-format file) data))))
      ("org-id"
       (let* ((hint (and (plist-get data :ref-file) (expand-file-name (plist-get data :ref-file))))
              (found (and hint (rary-text--in-file hint (lambda () (rary-text--subtree ref)))))
              (file hint))
         (unless found
           (setq file (org-id-find-id-file ref))
           (setq found (and file (not (equal file hint))
                            (rary-text--in-file file (lambda () (rary-text--subtree ref))))))
         (when found
           (list (nth 0 found) (nth 1 found) 'org
                 (if (equal file hint)
                     data
                   (plist-put (copy-sequence data) :ref-file (rary-text--file-name file))))))))))

(defvar rary-text-view-functions nil
  "Alist (VIEW . FUNCTION) of the node views of client packages.
A referenced node with the string VIEW as :view in its data shows its
source through FUNCTION.  FUNCTION takes the read result (TITLE TEXT
FORMAT DATA) of `rary-text--read' and returns a new result of the same
form.  A view that is not in the alist shows the source as it is.")

(defun rary-text--source (data)
  "Read the source of the reference DATA through the view of DATA.
Return (TITLE TEXT FORMAT DATA), or nil when the source is missing."
  (let ((src (rary-text--read data))
        (view (cdr (assoc (plist-get data :view) rary-text-view-functions))))
    (if (and src view) (funcall view src) src)))

(defun rary-text--refresh-node (node)
  "Read the source of NODE again and update NODE.
Return non-nil when the source exists.  A missing source keeps the text."
  (let* ((id (rary-node-id node))
         (src (rary-text--source (rary-node-data node)))
         (was-missing (member id rary-text--missing))
         ;; A refresh is not a user action.
         (rary-inhibit-undo t))
    (if (not src)
        (unless was-missing
          (push id rary-text--missing)
          (rary-update-node id))
      (pcase-let ((`(,title ,text ,format ,data) src))
        (setq rary-text--missing (delete id rary-text--missing))
        (unless (and (not was-missing)
                     (equal title (rary-node-title node)) (equal text (rary-node-text node))
                     (eq format (rary-node-format node)) (equal data (rary-node-data node)))
          (rary-update-node id :title title :text text :format format :data data)))
      t)))

(defun rary-text--ref-nodes ()
  "Return the nodes of the current board that have a reference."
  (cl-remove-if-not (lambda (n) (plist-get (rary-node-data n) :ref-type)) (rary-nodes)))

;;;###autoload
(defun rary-text-refresh ()
  "Read all the referenced sources of the board again."
  (interactive)
  (let* ((nodes (rary-text--ref-nodes))
         (missing (cl-count-if-not #'rary-text--refresh-node nodes)))
    (rary-text--schedule-watch)
    (message "Read %d sources%s" (length nodes)
             (if (> missing 0) (format ", %d missing" missing) ""))))

(defun rary-text--view-center (w h)
  "Return (X Y) to put a node of size W, H at the center of the view."
  (let ((c (rary-pixel-to-world (/ (rary--width) 2.0) (/ (rary--height) 2.0))))
    (list (- (car c) (/ w 2.0)) (- (cdr c) (/ h 2.0)))))

(defun rary-text--marker-ref (marker)
  "Return the reference data of the Org heading at MARKER.
Make an ID when the heading has none, and tell the user."
  (let (id file)
    (with-current-buffer (marker-buffer marker)
      (unless (buffer-file-name (buffer-base-buffer))
        (user-error "The heading is not in a file"))
      (save-excursion
        (goto-char marker)
        (org-back-to-heading t)
        (unless (org-id-get)
          (message "Made an ID for the heading; save %s to keep it" (buffer-name)))
        (setq id (org-id-get-create)
              file (buffer-file-name (buffer-base-buffer)))))
    (list :ref-type "org-id" :ref id :ref-file (rary-text--file-name file))))

(defun rary-text-add-ref-node (type ref &rest plist)
  "Add a node that references a source and return its ID.
TYPE is \"org-id\" or \"file\".  For \"org-id\", REF is a marker on
an Org heading (it gets an ID when it has none) or an ID string.  For
\"file\", REF is a file name.  PLIST passes on to `rary-add-node'.
Defaults: size 300 x 220, at the center of the view."
  (let* ((data (append (pcase type
                         ("org-id" (if (markerp ref)
                                       (rary-text--marker-ref ref)
                                     (list :ref-type "org-id" :ref ref)))
                         ("file" (list :ref-type "file" :ref (rary-text--file-name ref)))
                         (_ (error "Unknown reference type: %S" type)))
                       ;; The caller data can give a :ref-file hint.
                       (plist-get plist :data)))
         (src (or (rary-text--source data) (user-error "Source not found: %s" ref)))
         (w (or (plist-get plist :w) 300))
         (h (or (plist-get plist :h) 220))
         (xy (if (plist-member plist :x)
                 (list (plist-get plist :x) (or (plist-get plist :y) 0))
               (rary-text--view-center w h))))
    (prog1 (apply #'rary-add-node
                  :x (car xy) :y (cadr xy) :w w :h h
                  :title (nth 0 src) :text (nth 1 src) :format (nth 2 src) :data (nth 3 src)
                  (org-plist-delete plist :data))
      (rary-text--schedule-watch))))

(defun rary-text--org-headings (file)
  "Return an alist (OUTLINE-PATH . MARKER) of the headings of the Org FILE."
  (with-current-buffer (find-file-noselect file)
    (org-with-wide-buffer
     (org-map-entries (lambda ()
                        (cons (org-format-outline-path (org-get-outline-path t t) nil nil "/")
                              (point-marker)))))))

;;;###autoload
(defun rary-text-add-org-heading (&optional x y)
  "Add a node that references an Org heading, at X, Y.
Ask for an Org file, then for a heading.  Without X and Y, put the
node at the center of the view."
  (interactive)
  (rary--check)
  (let* ((file (read-file-name "Org file: " nil nil t))
         (heads (or (rary-text--org-headings file) (user-error "No heading in %s" file)))
         (head (completing-read "Heading: " heads nil t)))
    (apply #'rary-text-add-ref-node "org-id" (cdr (assoc head heads)) (and x (list :x x :y y)))))

;;;###autoload
(defun rary-text-add-file (file &optional x y)
  "Add a node that references FILE, at X, Y (default: the center of the view)."
  (interactive (progn (rary--check) (list (read-file-name "File: " nil nil t))))
  (apply #'rary-text-add-ref-node "file" file (and x (list :x x :y y))))

;;;###autoload
(defun rary-text-send-heading-to-board ()
  "Add a node for the Org heading at point to a live board.
Ask for the board when there are several."
  (interactive)
  (unless (derived-mode-p 'org-mode)
    (user-error "Not an Org buffer"))
  (let* ((boards (or (rary-text--boards) (user-error "No live board")))
         (board (if (cdr boards)
                    (get-buffer (completing-read "Board: " (mapcar #'buffer-name boards) nil t))
                  (car boards)))
         (marker (save-excursion (org-back-to-heading t) (point-marker))))
    (with-current-buffer board
      (rary-text-add-ref-node "org-id" marker))
    (message "Added the heading to %s" (buffer-name board))))

;;;###autoload
(defun rary-text-visit-source ()
  "Show the source heading or file of the selected node in another window."
  (interactive)
  (let* ((node (rary-text--selected))
         (data (rary-node-data node))
         (file (or (rary-text--ref-file node) (user-error "The node has no source"))))
    (unless (or (find-buffer-visiting file) (file-exists-p file))
      (user-error "Source missing: %s" file))
    (find-file-other-window file)
    (when (equal (plist-get data :ref-type) "org-id")
      (widen)
      (let ((pos (save-excursion (goto-char (point-min))
                                 (nth 2 (rary-text--subtree (plist-get data :ref))))))
        (unless pos
          (user-error "ID not found in %s" file))
        (goto-char pos)
        (org-fold-show-context)))))

(defun rary-text-detach (id)
  "Turn node ID into a node that owns its text: drop its reference."
  (interactive (list (rary-node-id (rary-text--selected))))
  (let ((data (rary-node-data (or (rary-node id) (error "Unknown node ID: %S" id)))))
    (setq rary-text--missing (delete id rary-text--missing))
    (rary-update-node id :data (cl-loop for (k v) on data by #'cddr
                                        unless (memq k '(:ref-type :ref :ref-file))
                                        nconc (list k v)))
    (rary-text--schedule-watch)))

;;; Live sync

(defvar rary-text--timer nil "Timer of the next sync, or nil.")
(defvar rary-text--dirty nil "Source buffers that changed since the last sync.")
(defvar rary-text--watched nil "Source buffers with the sync hooks.")
(defvar rary-text--watch-timer nil "Timer of the next `rary-text--watch', or nil.")

(defun rary-text--source-changed (&rest _)
  "Mark the source buffer as changed.  Sync 0.4 s after the last change."
  (cl-pushnew (or (buffer-base-buffer) (current-buffer)) rary-text--dirty)
  (when rary-text--timer
    (cancel-timer rary-text--timer))
  (setq rary-text--timer (run-with-timer 0.4 nil #'rary-text--sync)))

(defun rary-text--sync ()
  "Refresh the nodes whose source buffer changed."
  (setq rary-text--timer nil)
  (let ((bufs (cl-remove-if-not #'buffer-live-p rary-text--dirty)))
    (setq rary-text--dirty nil)
    (dolist (board (rary-text--boards))
      (with-current-buffer board
        (dolist (node (rary-text--ref-nodes))
          (let ((file (rary-text--ref-file node)))
            (when (and file (memq (find-buffer-visiting file) bufs))
              (rary-text--refresh-node node))))))))

(defun rary-text--watch ()
  "Put the sync hooks in the source buffers of the live boards, and only there."
  (setq rary-text--watch-timer nil)
  (let (bufs)
    (dolist (board (rary-text--boards))
      (with-current-buffer board
        (dolist (node (rary-text--ref-nodes))
          (when-let* ((file (rary-text--ref-file node))
                      (buf (find-buffer-visiting file)))
            (cl-pushnew buf bufs)))))
    (dolist (b rary-text--watched)
      (when (and (buffer-live-p b) (not (memq b bufs)))
        (with-current-buffer b
          (remove-hook 'after-change-functions #'rary-text--source-changed t)
          (remove-hook 'after-save-hook #'rary-text--source-changed t))))
    (dolist (b bufs)
      (with-current-buffer b
        (add-hook 'after-change-functions #'rary-text--source-changed nil t)
        (add-hook 'after-save-hook #'rary-text--source-changed nil t)))
    (setq rary-text--watched bufs)))

(defun rary-text--schedule-watch (&rest _)
  "Run `rary-text--watch' once, soon."
  (unless rary-text--watch-timer
    (setq rary-text--watch-timer (run-with-timer 0 nil #'rary-text--watch))))

(defun rary-text--model-changed (op type id)
  "Update the watched buffers after the change OP of element ID of TYPE.
Only the add of a node with a reference, or the delete of a node when a
buffer is watched, can change them."
  (when (and (eq type 'node)
             (pcase op
               ('add (when-let* ((node (gethash id rary--nodes)))
                       (plist-get (rary-node-data node) :ref-type)))
               ('delete rary-text--watched)))
    (rary-text--schedule-watch)))

(defun rary-text--board-setup ()
  "Update the watched buffers when the board in the current buffer dies."
  (add-hook 'kill-buffer-hook #'rary-text--schedule-watch nil t))

(add-hook 'rary-change-functions #'rary-text--model-changed)
(add-hook 'rary-mode-hook #'rary-text--board-setup)
(add-hook 'find-file-hook #'rary-text--schedule-watch)

;;; Links

(defun rary-text--search-in (file target)
  "Show FILE in another window and search the internal link TARGET in it."
  (find-file-other-window file)
  (widen)
  (if (derived-mode-p 'org-mode)
      (org-link-search target)
    (goto-char (point-min))
    (unless (re-search-forward
             (concat "^#+[ \t]+" (replace-regexp-in-string
                                  "-" "[- ]" (regexp-quote (string-remove-prefix "#" target))))
             nil t)
      (user-error "No heading for %s" target))
    (beginning-of-line)))

(defvar rary-text-link-functions nil
  "Functions that can follow a link before the built-in link types.
Each function gets TARGET and NODE (or nil) and returns non-nil when it
followed TARGET.  A client adds its own link type here, for example
toko.el its toko: links.")

(defun rary-text-follow (target &optional node)
  "Follow the link TARGET of NODE.
A function of `rary-text-link-functions' can follow TARGET first.
Web and mail links use `browse-url'.  File links and paths open the
file (relative to the source file of NODE when it has one).  Org id:
links go to the heading.  Internal links search the source of NODE.
Signal a `user-error' for any other link type: it never runs."
  (let* ((src (and node (rary-text--ref-file node)))
         (dir (if src (file-name-directory src) default-directory))
         (format (and node (rary-node-format node)))
         (scheme "\\`[[:alpha:]][[:alnum:]+.-]*:"))
    (cond
     ((run-hook-with-args-until-success 'rary-text-link-functions target node))
     ((string-match-p "\\`\\(?:https?\\|mailto\\):" target)
      (browse-url target))
     ((string-match "\\`id:\\(.+\\)" target)
      (let* ((id (match-string 1 target))
             (m (or (and src (file-exists-p src) (org-id-find-id-in-file id src t))
                    (org-id-find id t)
                    (user-error "ID not found: %s" id))))
        (pop-to-buffer (marker-buffer m))
        (widen)
        (goto-char m)
        (org-fold-show-context)))
     ((string-match "\\`file:\\(.*?\\)\\(?:::\\(.+\\)\\)?\\'" target)
      (let ((search (match-string 2 target)))
        (find-file-other-window (expand-file-name (match-string 1 target) dir))
        (when (and search (derived-mode-p 'org-mode))
          (org-link-search search))))
     ((or (string-match-p "\\`\\(?:/\\|\\./\\|\\.\\./\\|~\\)" target)
          (and (eq format 'markdown) (not (string-match-p scheme target))
               (not (string-prefix-p "#" target))))
      (find-file-other-window (expand-file-name (replace-regexp-in-string "#.*" "" target) dir)))
     ((or (string-match-p "\\`[*#]" target)
          (and (eq format 'org) (not (string-match-p scheme target))))
      (unless src
        (user-error "Internal link in a node without a source: %s" target))
      (rary-text--search-in src target))
     (t (user-error "Link type not allowed: %s" target)))))

(defun rary-text--link-at (node x y)
  "Return the link target at the world point X, Y of NODE, or nil."
  (when-let* (((memq (rary-node-format node) '(org markdown)))
              (i (rary-core-text-index-at rary--board (rary-node-id node) x y))
              (link (cl-find-if (lambda (l) (and (<= (nth 0 l) i) (< i (nth 1 l))))
                                (cdr (rary-text--render node)))))
    (nth 2 link)))

(defun rary-text--click (id x y)
  "Follow the link under the world point X, Y of node ID.
Return non-nil when there was a link."
  (when-let* ((node (rary-node id))
              (target (rary-text--link-at node x y)))
    ;; The caller (`rary-mouse-down') goes on in the board buffer.
    (save-current-buffer
      (rary-text-follow target node))
    t))

(add-hook 'rary-node-click-functions #'rary-text--click)

(defun rary-text-follow-link ()
  "Follow a link of the selected node.  Ask which one when there are several."
  (interactive)
  (let* ((node (rary-text--selected))
         (targets (or (delete-dups (mapcar (lambda (l) (nth 2 l)) (cdr (rary-text--render node))))
                      (user-error "No link in this node"))))
    (rary-text-follow (if (cdr targets) (completing-read "Link: " targets nil t) (car targets))
                      node)))

;;; Editing

(defvar-local rary-text--edit-board nil "Board buffer of the node of this editor.")
(defvar-local rary-text--edit-id nil
  "ID of the node of this editor.
For an Org entry editor, the node that the child frame is over, or nil.")
(defvar-local rary-text--edit-ref nil "Non-nil when this editor shows the source of the node.")
(defvar-local rary-text--edit-entry nil
  "Marker on the Org heading of an entry editor, or nil for a node editor.
`rary-text-edit-entry' opens an entry editor.")
(defvar-local rary-text--edit-frame nil "Child frame of this editor, or nil.")
(defvar-local rary-text--edit-close-function #'rary-text-edit-finish
  "Function that `rary-text--click-outside' calls to close this child frame.
A buffer that is not a node editor, for example a live node in focus,
sets it.")
(defvar-local rary-text--edit-title nil
  "Title of this editor in the header line.
Nil in a buffer that is not an editor.")

(defvar-local rary-text-edit-width nil
  "Width in pixels that the text of this editor needs, or nil.
A function of `rary-text-edit-functions' can set it, for example for a
wide table.  The child frame and the side window at the right get at
least this text width when the frame has room for it.")
(put 'rary-text-edit-width 'permanent-local t)

(defvar-local rary-text--edit-wrap nil
  "Non-nil when this editor wraps long lines.
`rary-text--edit-keep-wrap' records it before a major mode change.")

;; A major mode change (M-x org-mode, `normal-mode', a revert) kills the
;; local variables of the buffer.  These ones stay, and
;; `rary-text--edit-restore' turns the editor on again.
(dolist (var '(rary-text--edit-board rary-text--edit-id rary-text--edit-ref
               rary-text--edit-entry rary-text--edit-frame
               rary-text--edit-close-function rary-text--edit-title
               rary-text--edit-wrap))
  (put var 'permanent-local t))

(defvar rary-text-edit-closed-functions nil
  "Functions to call when an editor closes.
Each function gets one argument: the base buffer of the editor (the
source buffer of a referenced node or of an Org entry), or nil for a
node that owns its text.  The call is in the editor buffer, before it
is killed.  All closes call it: save, cancel, a press outside the child
frame, a kill of the buffer.")

(defvar rary-text-edit-functions nil
  "Functions to call when an editor turns on.
Each function gets two arguments: the editor buffer and the ID of its
node (nil for an editor of `rary-text-edit-entry' without a node).  The
call is in the editor buffer, after rary sets its header line.  It
runs when `rary-text-edit' or `rary-text-edit-entry' makes a new
editor, and again after a major mode change in an editor (for example
\[org-mode]), which sets the header line again.  A function can add to
`header-line-format' here.")

(defvar-keymap rary-text-edit-mode-map
  "C-c C-c" #'rary-text-edit-ctrl-c-ctrl-c
  "C-c C-k" #'rary-text-edit-abort
  "C-c C-d" #'rary-text-edit-cycle-display
  ;; Org and Markdown use C-c C-x for their toggles; C-c C-x w is free in both.
  "C-c C-x w" #'rary-text-edit-toggle-wrap
  ;; C-c C-x i is free in Org and in Markdown mode too.
  "C-c C-x i" #'rary-image-edit-insert
  "C-y" #'rary-image-edit-yank
  "C-x C-s" #'rary-text-edit-save)

(define-minor-mode rary-text-edit-mode
  "Minor mode of the editor of a rary node.
The header line has the buttons Save, Cancel and Move, and the Wrap
check box.  The editor stays on after a change of the major mode.
\\{rary-text-edit-mode-map}"
  :lighter nil)

(defface rary-text-button
  '((t :inherit variable-pitch :box (:line-width (6 . 5) :style flat-button)))
  "Face of a button in the header line of an editor.
The box has the color of the background: it is a padding.  Under the
mouse, the button and its padding get the face `header-line-highlight'."
  :group 'rary)

(defun rary-text--button (label command help &optional key-command)
  "Return LABEL as a header line button that runs COMMAND on a click.
HELP is the tooltip.  The tooltip also shows the key of KEY-COMMAND
\(default COMMAND).  A press on the button does not start a drag of
the child frame, and a drag that starts on the button does nothing."
  (let ((map (make-sparse-keymap))
        (key (where-is-internal (or key-command command) rary-text-edit-mode-map t)))
    (keymap-set map "<header-line> <down-mouse-1>" #'ignore)
    ;; Else an unbound drag event falls back to the click.
    (keymap-set map "<header-line> <drag-mouse-1>" #'ignore)
    (keymap-set map "<header-line> <mouse-1>"
                (lambda (event)
                  (interactive "e")
                  ;; A click on a header line does not select its window.
                  (select-window (posn-window (event-start event)))
                  (call-interactively command)))
    (propertize label
                'face 'rary-text-button
                'mouse-face 'header-line-highlight
                'help-echo (if key (format "%s (%s)" help (key-description key)) help)
                'keymap map)))

(defun rary-text--icon (char label)
  "Return LABEL with the icon CHAR before it when the display can show CHAR."
  (if (char-displayable-p char) (format "%c %s" char label) label))

(defun rary-text--check (on)
  "Return a check box that is checked when ON is non-nil.
Use the ballot box characters when the display can show them."
  (let ((char (if on ?\N{BALLOT BOX WITH CHECK} ?\N{BALLOT BOX})))
    (cond ((char-displayable-p char) (string char))
          (on "[x]")
          (t "[ ]"))))

(defvar-local rary-text-edit-labels nil
  "Alist (TEXT . LABEL) of the texts of the header line of an editor.
TEXT is an English text of `rary-text--header', for example \"Save\",
\" Wrap\" or \"Edit: \", and also the tooltips.  LABEL replaces it.
A client sets it in its editors, for example from
`rary-text-edit-functions', to show its own language.")
(put 'rary-text-edit-labels 'permanent-local t)

(defun rary-text--label (text)
  "Return the label of TEXT in `rary-text-edit-labels', else TEXT."
  (or (cdr (assoc text rary-text-edit-labels)) text))

(defun rary-text--header (title)
  "Return the header line of an editor of the node with TITLE.
The buttons come first: a narrow window cuts the end.  The title
part is the handle to move the child frame."
  (concat " "
          ;; The button always saves, also on an Org check box.
          (rary-text--button (rary-text--label "Save") #'rary-text-edit-finish
                             (rary-text--label "Save the text and close the editor")
                             #'rary-text-edit-ctrl-c-ctrl-c)
          "  "
          (rary-text--button (rary-text--label "Cancel") #'rary-text-edit-abort
                             (rary-text--label "Close the editor without a save"))
          "  "
          (if (ignore-errors (rary-image--text-target))
              (concat (rary-text--button (concat (rary-image-icon) (rary-text--label "Image"))
                                         #'rary-image-edit-insert
                                         (rary-text--label "Insert an image file at point"))
                      "  ")
            "")
          ;; The label names the place that a click gives.
          (pcase (rary-text--next-place)
            ('side-window (rary-text--button (rary-text--icon ?\N{SQUARE WITH RIGHT HALF BLACK} (rary-text--label "To right"))
                                             #'rary-text-edit-cycle-display
                                             (rary-text--label "Move the editor to a side window at the right")))
            ('bottom-window (rary-text--button (rary-text--icon ?\N{SQUARE WITH BOTTOM HALF BLACK} (rary-text--label "To bottom"))
                                               #'rary-text-edit-cycle-display
                                               (rary-text--label "Move the editor to a side window at the bottom")))
            (_ (rary-text--button (rary-text--icon ?\N{WHITE SQUARE WITH ROUNDED CORNERS} (rary-text--label "To float"))
                                  #'rary-text-edit-cycle-display
                                  (rary-text--label "Move the editor to a floating frame next to the node"))))
          "  "
          (rary-text--button (concat (rary-text--check visual-line-mode) (rary-text--label " Wrap"))
                             #'rary-text-edit-toggle-wrap
                             (if visual-line-mode
                                 (rary-text--label "Do not wrap long lines")
                               (rary-text--label "Wrap long lines at the window edge")))
          "   "
          (propertize (concat (rary-text--label "Edit: ") (string-replace "%" "%%" title))
                      'face '(:inherit (variable-pitch shadow)))))

(defun rary-text--editor (board id)
  "Return the live editor of node ID of BOARD, or nil.
An Org entry editor is not the editor of a node."
  (cl-find-if (lambda (b) (and (eq (buffer-local-value 'rary-text--edit-board b) board)
                               (equal (buffer-local-value 'rary-text--edit-id b) id)
                               (not (buffer-local-value 'rary-text--edit-entry b))))
              (buffer-list)))

(defun rary-text--entry-editor (board base start)
  "Return the live entry editor of BOARD on the heading at START of BASE, or nil."
  (cl-find-if (lambda (b) (let ((m (buffer-local-value 'rary-text--edit-entry b)))
                            (and m (eq (buffer-local-value 'rary-text--edit-board b) board)
                                 (eq (marker-buffer m) base) (= m start))))
              (buffer-list)))

(defun rary-text--narrow-end (end)
  "Return the end of the narrowing of a subtree that stops at END.
END is the start of the next heading or `point-max'.  Before a heading,
the newline that ends the subtree stays out, as in
`org-narrow-to-subtree': text that you type at the end of the editor
goes on the last line of the subtree, not on the line of the next
heading."
  (if (and (< end (point-max)) (> end (point-min)) (eq (char-before end) ?\n))
      (1- end)
    end))

(defun rary-text--source-editor (base name &optional start end)
  "Return a new editor buffer: an indirect buffer of BASE, named from NAME.
Narrow it to START END when START is non-nil.  END is the start of the
next heading: see `rary-text--narrow-end'."
  ;; An indirect buffer: one editor per node, the source buffer keeps
  ;; its own window state, and closing kills only the view.
  (let ((buf (make-indirect-buffer base (generate-new-buffer-name name) t)))
    (with-current-buffer buf
      (when start
        (save-restriction
          (widen)
          (setq end (rary-text--narrow-end end)))
        (narrow-to-region start end)
        (goto-char start))
      (setq rary-text--edit-ref t))
    buf))

(defun rary-text--edit-setup (buf title)
  "Turn on the editor mode in BUF, with TITLE in the header line.  Return BUF.
The wrap of long lines follows `rary-text-edit-wrap'."
  (with-current-buffer buf
    (setq rary-text--edit-title title
          rary-text--edit-wrap rary-text-edit-wrap)
    (rary-text--edit-restore)
    (add-hook 'change-major-mode-hook #'rary-text--edit-keep-wrap nil t)
    (add-hook 'kill-buffer-hook #'rary-text--edit-killed nil t))
  buf)

(defun rary-text--edit-restore ()
  "Turn on the editor in the current buffer when it is an editor.
This sets the minor mode, the header line and the wrap.  It is in
`after-change-major-mode-hook': a major mode change kills them, and
the permanent local variables of the editor tell what to set again."
  (when rary-text--edit-title
    (rary-text-edit-mode 1)
    ;; Computed at each display: the Move button names its next place.
    (setq header-line-format '(:eval (rary-text--header rary-text--edit-title)))
    (visual-line-mode (if rary-text--edit-wrap 1 -1))
    ;; A new editor gets its board later: `rary-text--edit-opened' runs the hook.
    (when rary-text--edit-board
      (rary-text--edit-opened))))

(defun rary-text--edit-opened ()
  "Run `rary-text-edit-functions' in the current editor."
  (run-hook-with-args 'rary-text-edit-functions (current-buffer) rary-text--edit-id))

(add-hook 'after-change-major-mode-hook #'rary-text--edit-restore)

;; A revert replaces the text of the base buffer, and the narrowing of an
;; editor follows the replaced text: it can move to another heading.
(defvar-local rary-text--edit-heading nil
  "In a heading editor, during a revert: (ID LINE START) of its heading.
ID is the Org ID of the heading or nil, LINE the heading line, START its
position.")
(put 'rary-text--edit-heading 'permanent-local t)

(defun rary-text--heading-editors ()
  "Return the narrowed heading editors of the base of the current buffer."
  (let ((base (or (buffer-base-buffer) (current-buffer))))
    (cl-remove-if-not (lambda (b) (and (eq (buffer-base-buffer b) base)
                                       (buffer-local-value 'rary-text--edit-title b)
                                       (with-current-buffer b (buffer-narrowed-p))))
                      (buffer-list))))

(defun rary-text--before-revert ()
  "Record the heading of each heading editor of the current buffer.
This is in `before-revert-hook'."
  (dolist (ed (rary-text--heading-editors))
    (with-current-buffer ed
      (save-excursion
        (goto-char (point-min))
        (let ((line (buffer-substring-no-properties (point) (line-end-position))))
          (setq rary-text--edit-heading
                (list (and (re-search-forward "^[ \t]*:ID:[ \t]+\\(\\S-+\\)[ \t]*$"
                                              (save-excursion
                                                (forward-line 1)
                                                (if (re-search-forward "^\\*+ " nil t)
                                                    (match-beginning 0)
                                                  (point-max)))
                                              t)
                           (match-string-no-properties 1))
                      line
                      (point-min))))))))

(defun rary-text--after-revert ()
  "Narrow each heading editor of the current buffer to its heading again.
Find the heading by its Org ID, else by its heading line, the nearest
one to the old place.  This is in `after-revert-hook'."
  (let ((base (or (buffer-base-buffer) (current-buffer))))
    (dolist (ed (rary-text--heading-editors))
      (pcase-let ((`(,id ,line ,old) (buffer-local-value 'rary-text--edit-heading ed)))
        (with-current-buffer ed
          (setq rary-text--edit-heading nil))
        (when-let* ((line)
                    (bounds
                     (with-current-buffer base
                       (save-excursion
                         (save-restriction
                           (widen)
                           (when-let* ((start
                                        (or (and id (progn (goto-char (point-min))
                                                           (nth 2 (rary-text--subtree id))))
                                            (let* ((re (concat "^" (regexp-quote line) "$"))
                                                   (after (progn (goto-char (min old (point-max)))
                                                                 (and (re-search-forward re nil t)
                                                                      (match-beginning 0))))
                                                   (before (progn (goto-char (min old (point-max)))
                                                                  (end-of-line)
                                                                  (and (re-search-backward re nil t)
                                                                       (point)))))
                                              (if (and after before)
                                                  (if (< (- after old) (- old before)) after before)
                                                (or after before))))))
                             (goto-char start)
                             (let ((level (and (looking-at "\\*+") (- (match-end 0) (match-beginning 0)))))
                               (forward-line 1)
                               (cons start (if (and level (re-search-forward
                                                           (format "^\\*\\{1,%d\\} " level) nil t))
                                               (match-beginning 0)
                                             (point-max))))))))))
          (with-current-buffer ed
            (widen)
            (narrow-to-region (car bounds) (rary-text--narrow-end (cdr bounds)))
            (when (markerp rary-text--edit-entry)
              (set-marker rary-text--edit-entry (car bounds)))))))))

(add-hook 'before-revert-hook #'rary-text--before-revert)
(add-hook 'after-revert-hook #'rary-text--after-revert)

(defun rary-text--edit-keep-wrap ()
  "Record the wrap of the editor before a major mode change kills it.
This is in `change-major-mode-hook' of the editor."
  (setq rary-text--edit-wrap visual-line-mode))

(defun rary-text-edit-toggle-wrap ()
  "Turn the wrap of long lines in the editor on or off.
The wrap is `visual-line-mode': it breaks the display of a long line
at the window edge, and it never changes the text."
  (interactive)
  (rary-text--edit-check)
  (visual-line-mode 'toggle))

;; These functions stay in the local hooks after a major mode change.
(dolist (fn '(rary-text--edit-keep-wrap rary-text--edit-killed rary-text--source-changed))
  (put fn 'permanent-local-hook t))

(defun rary-text--edit-buffer (node)
  "Make the editor buffer of NODE in the current board and return it."
  (let* ((data (rary-node-data node))
         (type (plist-get data :ref-type))
         (name (format "*rary-edit: %s*" (or (rary-node-title node) (rary-node-id node))))
         buf)
    (if (not type)
        (progn
          (setq buf (generate-new-buffer name))
          (with-current-buffer buf
            (insert (or (rary-node-text node) ""))
            (pcase (rary-node-format node)
              ('org (org-mode))
              ('markdown (if (fboundp 'markdown-mode) (markdown-mode) (text-mode)))
              (_ (text-mode)))
            (set-buffer-modified-p nil)
            (goto-char (point-min))))
      (let* ((file (rary-text--ref-file node))
             (base (find-file-noselect file))
             (bounds (and (equal type "org-id")
                          (or (with-current-buffer base
                                (save-excursion
                                  (save-restriction
                                    (widen)
                                    (goto-char (point-min))
                                    (rary-text--subtree (plist-get data :ref)))))
                              (user-error "ID not found in %s" file)))))
        (setq buf (rary-text--source-editor base name (nth 2 bounds) (nth 3 bounds)))
        (with-current-buffer buf
          (add-hook 'after-change-functions #'rary-text--source-changed nil t))
        (rary-text--schedule-watch)))
    (rary-text--edit-setup buf (or (rary-node-title node) (rary-node-id node)))))

(defconst rary-text--beside-min '(360 . 200)
  "Smallest size (WIDTH . HEIGHT) of a frame next to its node, in pixels.
When a frame of full size has no room next to its node,
`rary-text--beside' makes it narrower or lower, down to this size.")

(defun rary-text--beside (node-box size box gap)
  "Return the place (X Y WIDTH HEIGHT) of a frame of SIZE next to NODE-BOX.
NODE-BOX and BOX are (LEFT TOP RIGHT BOTTOM), SIZE is (WIDTH . HEIGHT),
all in pixels.  BOX is the room for the frame.  The frame goes GAP
pixels at the right of the node if it fits in BOX, else at the left,
else below, else above.  At the right or the left, its top is at the
top of the node; below or above, its left is at the left of the node.
When the frame fits on no side, it goes at the right or the left, on
the side with more room, with the width of that room if it is at
least the width of `rary-text--beside-min'.  Else it goes below or
above in the same way, with a lower height.  Else it goes over the
node, with SIZE.  Then the position moves into BOX."
  (pcase-let* ((`(,l ,top ,r ,b) node-box)
               (`(,bl ,bt ,br ,bb) box)
               (`(,w . ,h) size)
               (wide (<= w (- br bl)))
               (high (<= h (- bb bt)))
               (right (- br r gap))
               (left (- l gap bl))
               (below (- bb b gap))
               (above (- top gap bt))
               (`(,x ,y ,w ,h)
                (cond ((and high (<= w right)) (list (+ r gap) top w h))
                      ((and high (<= w left)) (list (- l gap w) top w h))
                      ((and wide (<= h below)) (list l (+ b gap) w h))
                      ((and wide (<= h above)) (list l (- top gap h) w h))
                      ((and high (>= (max right left) (car rary-text--beside-min)))
                       (if (>= right left)
                           (list (+ r gap) top right h)
                         (list bl top left h)))
                      ((and wide (>= (max below above) (cdr rary-text--beside-min)))
                       (if (>= below above)
                           (list l (+ b gap) w below)
                         (list l bt w above)))
                      (t (list l top w h)))))
    (list (max bl (min x (- br w)))
          (max bt (min y (- bb h)))
          w h)))

(defun rary-text--child-frame (buf node)
  "Show BUF in a child frame next to NODE of the current board, and return it.
The frame goes next to the node when there is room in the board window,
narrower or lower when it must, else over the node: see
`rary-text--beside'.  When NODE is nil, put the
child frame at the center of the board window."
  (let* ((win (or (get-buffer-window nil) (error "The board has no window")))
         (parent (window-frame win))
         (view (rary-view))
         ;; Frame positions are in logical pixels.
         (s (nth 2 view))
         (edges (window-inside-pixel-edges win))
         ;; Room for the border, the fringes and the header line.
         (pw (- (frame-pixel-width parent) 48))
         (ph (- (frame-pixel-height parent) 64))
         (w (min pw (max (car rary-text-edit-min-size) (if node (round (* (rary-node-w node) s)) 0)
                         (or (buffer-local-value 'rary-text-edit-width buf) 0))))
         (h (min ph (max (cdr rary-text-edit-min-size) (if node (round (* (rary-node-h node) s)) 0))))
         (pos (if node
                  (let ((x (+ (nth 0 edges) (round (* (- (rary-node-x node) (nth 0 view)) s))))
                        (y (+ (nth 1 edges) (round (* (- (rary-node-y node) (nth 1 view)) s)))))
                    (rary-text--beside
                     (list x y
                           (+ x (round (* (rary-node-w node) s)))
                           (+ y (round (* (rary-node-h node) s))))
                     ;; The outer size has the same room as PW and PH.
                     (cons (+ w 48) (+ h 64)) edges 16))
                (list (/ (- (+ (nth 0 edges) (nth 2 edges)) w) 2)
                      (/ (- (+ (nth 1 edges) (nth 3 edges)) h) 2)
                      (+ w 48) (+ h 64))))
         (x (nth 0 pos))
         (y (nth 1 pos))
         (w (- (nth 2 pos) 48))
         (h (- (nth 3 pos) 64))
         (frame (make-frame
                 `((parent-frame . ,parent)
                   (minibuffer . ,(minibuffer-window parent))
                   (left . ,(max 0 (min x (- pw w))))
                   (top . ,(max 0 (min y (- ph h))))
                   (width . (text-pixels . ,w))
                   (height . (text-pixels . ,h))
                   ;; A drag of the border resizes the frame, a drag of
                   ;; the header line moves it.
                   (child-frame-border-width . 6)
                   (drag-internal-border . t)
                   (drag-with-header-line . t)
                   (undecorated . t)
                   (no-other-frame . t)
                   (unsplittable . t)
                   (menu-bar-lines . 0)
                   (tool-bar-lines . 0)
                   (tab-bar-lines . 0)
                   (vertical-scroll-bars . nil)
                   (horizontal-scroll-bars . nil)
                   (desktop-dont-save . t))))
         (fwin (frame-root-window frame)))
    (set-face-background 'child-frame-border
                         (rary-text--face-color 'shadow :foreground "#8a94a6") frame)
    (set-window-buffer fwin buf)
    (set-window-dedicated-p fwin t)
    (set-window-parameter fwin 'mode-line-format 'none)
    (select-frame-set-input-focus frame)
    frame))

(defun rary-text--side-width (buf)
  "Return the width of the side window at the right for the editor BUF.
It is a third of the frame, or the width of `rary-text-edit-width' of
BUF and the fringes, up to three quarters of the frame."
  (let ((need (buffer-local-value 'rary-text-edit-width buf)))
    (max 0.33 (if need (min 0.75 (/ (+ need 40.0) (frame-inner-width))) 0))))

(defun rary-text--show (buf node display)
  "Show the editor BUF of NODE as DISPLAY says, and give it the focus.
DISPLAY is a value of `rary-text-edit-display'.  NODE can be nil: then
a child frame is at the center of the board window.  An editor that is
visible already keeps its place.  Call this in the board buffer."
  (let ((frame (buffer-local-value 'rary-text--edit-frame buf)))
    (cond ((frame-live-p frame) (select-frame-set-input-focus frame))
          ((get-buffer-window buf) (select-window (get-buffer-window buf)))
          ((eq display 'side-window)
           (select-window (display-buffer-in-side-window
                           buf `((side . right) (slot . 0)
                                 (window-width . ,(rary-text--side-width buf))))))
          ((eq display 'bottom-window)
           (select-window (display-buffer-in-side-window
                           buf '((side . bottom) (slot . 0) (window-height . 0.35)))))
          ((and (eq display 'child-frame) (display-graphic-p))
           (condition-case err
               (let ((frame (rary-text--child-frame buf node)))
                 (with-current-buffer buf
                   (setq rary-text--edit-frame frame)))
             (error
              (message "No child frame (%s); use a window" (error-message-string err))
              (pop-to-buffer buf))))
          (t (pop-to-buffer buf)))))

(defun rary-text-edit (id &optional display)
  "Open the editor of node ID, in format `org', `markdown' or `plain'.
DISPLAY overrides `rary-text-edit-display'.  Select the editor when it
is already open.  Do nothing for other formats.  Return the editor."
  (interactive (list (rary-node-id (rary-text--selected))))
  (let ((node (or (rary-node id) (error "Unknown node ID: %S" id)))
        (board (current-buffer)))
    (when (memq (rary-node-format node) '(org markdown plain))
      (let ((buf (rary-text--editor board id)))
        (unless buf
          (setq buf (rary-text--edit-buffer node))
          (with-current-buffer buf
            (setq rary-text--edit-board board
                  rary-text--edit-id id)
            (rary-text--edit-opened)))
        ;; The caller keeps its current buffer; the editor gets the focus.
        (save-current-buffer
          (rary-text--show buf node (or display rary-text--edit-place rary-text-edit-display)))
        buf))))

(defun rary-text--entry-bounds (base marker)
  "Return (START END TITLE) of the Org subtree at MARKER in BASE.
MARKER is on the heading or in its subtree."
  (with-current-buffer base
    (org-with-wide-buffer
     (goto-char marker)
     (org-back-to-heading t)
     (list (point)
           (save-excursion (org-end-of-subtree t t) (point))
           (org-get-heading t t t t)))))

;;;###autoload
(defun rary-text-edit-entry (marker &optional display title node-id)
  "Open the editor of the Org heading at MARKER, and return the editor.
Call this in a board buffer.  MARKER is on the heading or in its
subtree.  The editor is an indirect buffer of the Org buffer, narrowed
to the subtree, as for a node that references a heading.  DISPLAY
overrides `rary-text-edit-display'.  TITLE is the text of the header
line, by default the heading title.  The child frame is next to the
node NODE-ID, or at the center of the board window when NODE-ID is nil.
The editor does not change a node, and the board does not follow the
Org buffer: see `rary-text-edit-closed-functions'.  Select the editor
when it is already open on the heading for this board."
  (let* ((board (current-buffer))
         (mbuf (or (marker-buffer marker) (error "The marker points nowhere")))
         (base (or (buffer-base-buffer mbuf) mbuf)))
    (unless (buffer-file-name base)
      (user-error "The heading is not in a file"))
    (pcase-let* ((`(,start ,end ,heading) (rary-text--entry-bounds base marker))
                 (title (or title heading))
                 (buf (rary-text--entry-editor board base start)))
      (unless buf
        (setq buf (rary-text--edit-setup
                   (rary-text--source-editor base (format "*rary-edit: %s*" title) start end)
                   title))
        (with-current-buffer buf
          (setq rary-text--edit-board board
                rary-text--edit-id node-id
                rary-text--edit-entry (set-marker (make-marker) start base))
          (rary-text--edit-opened)))
      ;; The caller keeps its current buffer; the editor gets the focus.
      (save-current-buffer
        (rary-text--show buf (and node-id (rary-node node-id))
                         (or display rary-text--edit-place rary-text-edit-display)))
      buf)))

(defun rary-text-edit-side ()
  "Open the editor of the selected node in the side window."
  (interactive)
  (rary-text-edit (rary-node-id (rary-text--selected)) 'side-window))

(defun rary-text-edit-bottom ()
  "Open the editor of the selected node in the side window at the bottom."
  (interactive)
  (rary-text-edit (rary-node-id (rary-text--selected)) 'bottom-window))

(add-hook 'rary-node-activate-functions #'rary-text-edit)

(defun rary-text--edit-check ()
  "Signal a `user-error' when the current buffer is not a node editor."
  (unless rary-text-edit-mode
    (user-error "Not a rary node editor")))

(defun rary-text-edit-save ()
  "Save the editor: update the node text, or save the source file.
An Org entry editor only saves the file: it changes no node."
  (interactive)
  (rary-text--edit-check)
  (let ((board rary-text--edit-board)
        (id rary-text--edit-id)
        (grow rary-image--edit-grow)
        (text (buffer-substring-no-properties (point-min) (point-max))))
    (when rary-text--edit-ref
      (with-current-buffer (buffer-base-buffer)
        (save-buffer)))
    (unless rary-text--edit-entry
      (unless (and (buffer-live-p board) (with-current-buffer board (rary-node id)))
        (user-error "Node %s is not on the board any more%s" id
                    (if rary-text--edit-ref " (the source file is saved)" "")))
      (with-current-buffer board
        (if rary-text--edit-ref
            (rary-text--refresh-node (rary-node id))
          (rary-update-node id :text text))
        ;; After an image insert, the node grows to show the image.
        (when grow
          (rary-image--grow id)))
      (setq rary-image--edit-grow nil)
      (unless rary-text--edit-ref
        (set-buffer-modified-p nil)))))

(defun rary-text--delete-frame ()
  "Delete the child frame of the editor in the current buffer."
  (when (frame-live-p rary-text--edit-frame)
    (let ((frame rary-text--edit-frame))
      (setq rary-text--edit-frame nil)
      (delete-frame frame))))

(defun rary-text--edit-killed ()
  "Clean up the editor in the current buffer and run the close hook.
The hook is `rary-text-edit-closed-functions'.  This function is in
`kill-buffer-hook' of the editor."
  (rary-text--delete-frame)
  (when rary-text--edit-entry
    (set-marker rary-text--edit-entry nil))
  ;; An error of a client function must not stop the kill.
  (with-demoted-errors "rary-text-edit-closed-functions: %S"
    (run-hook-with-args 'rary-text-edit-closed-functions (buffer-base-buffer))))

(defun rary-text--hide (buf)
  "Delete the child frame and the windows of the editor BUF.  Keep BUF."
  (with-current-buffer buf
    (rary-text--delete-frame))
  (dolist (w (get-buffer-window-list buf nil t))
    ;; A side window can show an older editor: delete it.
    (if (window-parameter w 'window-side)
        (delete-window w)
      (quit-window nil w))))

(defun rary-text--focus-board ()
  "Select the window of the board of the editor in the current buffer."
  (let ((win (and (buffer-live-p rary-text--edit-board)
                  (get-buffer-window rary-text--edit-board t))))
    (when (window-live-p win)
      (when (display-graphic-p (window-frame win))
        (select-frame-set-input-focus (window-frame win)))
      (select-window win))))

(defun rary-text--close ()
  "Close the editor in the current buffer and give the focus to the board."
  (let ((buf (current-buffer)))
    (rary-text--hide buf)
    (rary-text--focus-board)
    (when (buffer-live-p buf)
      (with-current-buffer buf
        ;; Killing an indirect buffer keeps the edits in the source
        ;; buffer.  It shares the modified flag with the source buffer:
        ;; keep the flag, so that the unsaved edits stay visible.
        (unless rary-text--edit-ref
          (set-buffer-modified-p nil))
        (kill-buffer buf)))))

(defun rary-text--place ()
  "Return the place of the editor in the current buffer.
The value is `child-frame', `side-window', `bottom-window' or `window'."
  (if (frame-live-p rary-text--edit-frame)
      'child-frame
    (pcase (window-parameter (get-buffer-window nil t) 'window-side)
      ('right 'side-window)
      ('bottom 'bottom-window)
      (_ 'window))))

(defun rary-text--next-place ()
  "Return the place that `rary-text-edit-cycle-display' gives now."
  (pcase (rary-text--place)
    ('side-window 'bottom-window)
    ('bottom-window 'child-frame)
    (_ 'side-window)))

(defun rary-text--move (place)
  "Show the editor in the current buffer at PLACE.
PLACE is a value of `rary-text-edit-display'.  The editor keeps its
buffer, so the text, the undo history and point stay.  The next
editors of the session open at PLACE."
  (rary-text--edit-check)
  (let* ((buf (current-buffer))
         (board rary-text--edit-board)
         (id rary-text--edit-id)
         (node (and (buffer-live-p board) id (with-current-buffer board (rary-node id))))
         (pt (point)))
    ;; An entry editor without its node goes to the center of the board.
    (unless (or node rary-text--edit-entry)
      (user-error "Node %s is not on the board any more" id))
    (unless (buffer-live-p board)
      (user-error "The board is closed"))
    (setq rary-text--edit-place place)
    (run-hook-with-args 'rary-text-edit-place-functions place)
    ;; The editor stays the current buffer.
    (save-current-buffer
      (rary-text--hide buf)
      (rary-text--focus-board)
      (set-buffer board)
      (rary-text--show buf node place))
    (set-window-point (get-buffer-window buf t) pt)))

(defun rary-text-edit-cycle-display ()
  "Move the editor to its next place.
The places are: child frame, side window at the right, side window at
the bottom, then child frame again.  See `rary-text--move'."
  (interactive)
  (rary-text--edit-check)
  (rary-text--move (rary-text--next-place)))

(defun rary-text--click-outside ()
  "Save and close the child frame editors of a board that gets a mouse press.
This is in `pre-command-hook'.  A side window editor stays open.  When
the save fails, the editor stays open and a message says why."
  (when (and (mouse-event-p last-input-event)
             (memq 'down (event-modifiers last-input-event)))
    (let ((win (posn-window (event-start last-input-event))))
      (when (windowp win)
        (dolist (b (buffer-list))
          (when (and (eq (buffer-local-value 'rary-text--edit-board b) (window-buffer win))
                     (frame-live-p (buffer-local-value 'rary-text--edit-frame b)))
            (with-current-buffer b
              ;; An error here would remove the function from the hook.
              (condition-case err
                  (funcall rary-text--edit-close-function)
                (error (message "%s" (error-message-string err)))))))))))

(add-hook 'pre-command-hook #'rary-text--click-outside)

(defun rary-text-edit-to-side ()
  "Move the editor to the side window at the right of the frame."
  (interactive)
  (rary-text--move 'side-window))

(defun rary-text-edit-to-bottom ()
  "Move the editor to the side window at the bottom of the frame."
  (interactive)
  (rary-text--move 'bottom-window))

(defun rary-text-edit-to-frame ()
  "Move the editor to a child frame next to its node or over it."
  (interactive)
  (rary-text--move 'child-frame))

(defun rary-text-edit-finish ()
  "Save the editor and close it."
  (interactive)
  (rary-text-edit-save)
  (rary-text--close))

(defun rary-text--org-action-p ()
  "Return non-nil when \\`C-c C-c' at point has an Org action.
This is true in Org mode on a check box item, in a table, on a heading
with tags, and on a #+BEGIN_SRC, #+CALL or #+TBLFM line.  Other \"#+\"
lines are not in the list: there \\`C-c C-c' only restarts Org mode,
and a save is more useful."
  (and (derived-mode-p 'org-mode)
       (or (org-at-item-checkbox-p)
           (org-at-table-p)
           (and (org-at-heading-p) (org-get-tags nil t))
           (save-excursion
             (beginning-of-line)
             (let ((case-fold-search t))
               (looking-at-p "[ \t]*#\\+\\(?:begin_src\\|call\\|tblfm\\):?\\_>"))))))

(defun rary-text-edit-ctrl-c-ctrl-c ()
  "Run the Org action at point, or save the editor and close it.
On a check box, a table, a heading with tags, or a #+BEGIN_SRC,
#+CALL or #+TBLFM line of an Org editor, run `org-ctrl-c-ctrl-c'.
Everywhere else, run `rary-text-edit-finish'.  \\`C-x C-s' always
saves without a close."
  (interactive)
  (if (rary-text--org-action-p)
      (org-ctrl-c-ctrl-c)
    (rary-text-edit-finish)))

(defun rary-text-edit-abort (&optional confirm)
  "Close the editor without a save.
Owned text: drop the changes.  A source buffer (of a referenced node
or of an Org entry) keeps its changes: a later save writes them.
With CONFIRM non-nil (always for an interactive call), ask before
changed owned text is dropped."
  (interactive (list t))
  (rary-text--edit-check)
  (when (and confirm (not rary-text--edit-ref) (buffer-modified-p)
             (not (y-or-n-p "Drop the changes of this node? ")))
    (user-error "The editor stays open"))
  (rary-text--close))

(defun rary-text-fit ()
  "Set the height of the selected nodes to the height that their text needs."
  (interactive)
  (mapc #'rary-node-fit-height (rary-selected-nodes)))

(keymap-set rary-mode-map "C-c C-o" #'rary-text-follow-link)
(keymap-set rary-mode-map "C-c C-f" #'rary-text-fit)
(keymap-set rary-mode-map "C-c C-j" #'rary-text-visit-source)
(keymap-set rary-mode-map "g" #'rary-text-refresh)
(keymap-set rary-mode-map "o" #'rary-text-edit-side)

(defun rary-text--rename (id)
  "Refuse to rename node ID when its title comes from its source."
  (when (plist-get (rary-node-data (rary-node id)) :ref-type)
    (user-error "%s" (substitute-command-keys
                      "The title comes from the source: edit the source \
(\\<rary-mode-map>\\[rary-text-visit-source]), or detach the node first"))))

(add-hook 'rary-rename-functions #'rary-text--rename)

(defun rary-text--context-menu (menu hit x y)
  "Add the Org and Markdown items to the context MENU of HIT at X, Y.
A function of `rary-context-menu-functions'."
  (pcase hit
    (`(node ,id . ,_)
     (let ((node (rary-node id))
           (one (= (length (rary-selected-nodes)) 1)))
       ;; `define-key' puts an item first: add them in reverse order.
       (define-key menu [rary-text-edit-bottom]
         `(menu-item "Edit at the bottom" rary-text-edit-bottom :enable ,one))
       (define-key menu [rary-text-edit-side]
         `(menu-item "Edit in side window" rary-text-edit-side :enable ,one))
       (define-key menu [rary-text-edit] `(menu-item "Edit" rary-text-edit :enable ,one :keys "RET"))
       (when-let* ((target (rary-text--link-at node x y)))
         (define-key menu [rary-text-follow]
           `(menu-item "Follow link" ,(lambda () (interactive) (rary-text-follow target node)))))
       (define-key-after menu [rary-text-fit] '(menu-item "Fit height to text" rary-text-fit)
         'raise)
       (when (plist-get (rary-node-data node) :ref-type)
         (define-key-after menu [rary-text-visit-source]
           `(menu-item "Visit source" rary-text-visit-source :enable ,one) 'rary-text-fit)
         (define-key-after menu [rary-text-detach]
           `(menu-item "Detach from source" rary-text-detach :enable ,one)
           'rary-text-visit-source))))
    ('nil
     (define-key-after menu [rary-text-add-org-heading]
       `(menu-item "Add Org heading here..."
                   ,(lambda () (interactive) (rary-text-add-org-heading x y)))
       'paste-text)
     (define-key-after menu [rary-text-add-file]
       `(menu-item "Add file here..."
                   ,(lambda () (interactive)
                      (rary-text-add-file (read-file-name "File: " nil nil t) x y)))
       'rary-text-add-org-heading)))
  menu)

(add-hook 'rary-context-menu-functions #'rary-text--context-menu)

;;; Demo

(defconst rary-text--demo-org
  "#+title: Org node
#+options: toc:nil
# A comment line: hidden.
* TODO Plan the board :work:demo:
SCHEDULED: <2026-12-01 Tue>
:PROPERTIES:
:CUSTOM_ID: plan
:END:
Text with *bold*, /italic/, _underline_, +strike+, ~code~ and =verbatim=.
Not emphasis: a*b*c, 2 * 3 * 4, x/usr/bin/y.
Escaped: a < b & c > d.
** DONE Lists
- first item
  + nested item
1. numbered
- [ ] open box
- [X] done box
- [-] partial box
** Links
[[https://orgmode.org][Org site]], [[file:/etc/hostname]], https://gnu.org
#+begin_src emacs-lisp
(message \"<not run>\" *no* /emphasis/)
#+end_src
: fixed width line
#+begin_quote
A quote in italic.
#+end_quote
| Name | Qty |
|------+-----|
| foo  |  12 |
-----
Last line."
  "Org text of the demo: every supported construct.")

(defconst rary-text--demo-md
  "# Markdown node
Text with **bold**, __bold__, *italic*, _italic_, ~~strike~~ and `code`.
Not emphasis: snake_case_name, 2 * 3 * 4.
## Lists
- first item
  * nested item
1. numbered
- [ ] open box
- [x] done box
## Links
[Markdown](https://commonmark.org), <https://gnu.org>, ![logo](logo.png)
```python
print(\"<not run>\", **kwargs)
```
> A quote in italic.

| Name | Qty |
|---|---|
| foo | 12 |
| longer name | 3 |
***
Last line."
  "Markdown text of the demo: every supported construct.")

;;;###autoload
(defun rary-text-demo ()
  "Show a board with Org and Markdown nodes in the buffer *rary-text-demo*.
Two nodes own their text.  Two nodes reference temporary files."
  (interactive)
  (when-let* ((old (get-buffer "*rary-text-demo*")))
    (kill-buffer old))
  (let* ((org-file (make-temp-file "rary-demo-" nil ".org"
                                   "* Source notes
:PROPERTIES:
:ID: rary-demo-heading
:END:
This node shows an Org heading of a file.
- Edit the file: the node follows.
- See [[file:/etc/hostname][a file link]].
** Child heading
Child text with ~code~.
* Other heading
Not in the node.
"))
         (md-file (make-temp-file "rary-demo-" nil ".md"
                                  "# Markdown file
This node shows a whole `.md` file.

- one
- two
"))
         (buf (rary-board-create "*rary-text-demo*")))
    (switch-to-buffer buf)
    (rary--fit (selected-window))
    (rary-add-node :id "org" :x 0 :y 0 :w 420 :title "Owned Org" :format 'org
                   :text rary-text--demo-org)
    (rary-add-node :id "md" :x 460 :y 0 :w 420 :title "Owned Markdown" :format 'markdown
                   :text rary-text--demo-md)
    (rary-text-add-ref-node "org-id" "rary-demo-heading" :id "ref-org" :x 920 :y 0 :w 400
                            :data (list :ref-file org-file))
    (rary-text-add-ref-node "file" md-file :id "ref-md" :x 920 :y 420 :w 400)
    (dolist (id '("org" "md" "ref-org" "ref-md"))
      (rary-node-fit-height id))
    (rary-add-edge "org" "ref-org")
    (rary-add-edge "md" "ref-md")
    (rary-fit-view)
    buf))

;; A board read from a file shows the current text of its sources.
(add-hook 'rary-file-after-load-hook #'rary-text-refresh)

(provide 'rary-text)
;;; rary-text.el ends here
