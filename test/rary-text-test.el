;;; rary-text-test.el --- Tests for rary-text  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run in batch: no board is shown.  The Org ID locations go to a
;; temporary file, not to the user directory.

;;; Code:

(require 'ert)
(require 'rary-text)

(setq org-id-locations-file (make-temp-file "rary-text-test-ids-"))

(defmacro rary-text-test--with-board (&rest body)
  "Run BODY in a new board buffer, then kill the buffer."
  (declare (indent 0))
  `(let ((buf (rary-board-create "*rary-text-test*")))
     (unwind-protect
         (with-current-buffer buf ,@body)
       (kill-buffer buf))))

(defun rary-text-test--valid-p (markup)
  "Return non-nil when MARKUP is valid Pango markup for the converter.
Tags must be known, balanced and properly nested.  An <img .../>
element of an image is empty.  The only entities are &amp; &lt; and
&gt;, and &quot; in an attribute.  No other < > or & is allowed."
  (let ((stack nil) (pos 0) (ok t))
    (setq markup (replace-regexp-in-string
                  "<img\\(?: [a-z]+=\"\\(?:[^\"<>&]\\|&\\(?:amp\\|lt\\|gt\\|quot\\);\\)*\"\\)+/>" "\uFFFC" markup t t))
    (while (and ok (string-match "<\\(/?\\)\\([a-z]+\\)\\([^<>]*\\)>\\|&\\([a-z]+\\);\\|[<>&]"
                                 markup pos))
      (setq pos (match-end 0))
      (cond ((match-beginning 2)
             (let ((tag (match-string 2 markup)))
               (setq ok (member tag '("b" "i" "u" "s" "tt" "span")))
               (if (equal (match-string 1 markup) "/")
                   (setq ok (and ok (equal (pop stack) tag)))
                 (push tag stack))))
            ((match-beginning 4)
             (setq ok (member (match-string 4 markup) '("amp" "lt" "gt"))))
            (t (setq ok nil))))
    (and ok (null stack))))

(defun rary-text-test--plain (markup)
  "Return the plain text of MARKUP: no tags, entities decoded.
An image element is one U+FFFC character, as in the module."
  (replace-regexp-in-string
   "&\\(amp\\|lt\\|gt\\);" (lambda (m) (pcase m ("&amp;" "&") ("&lt;" "<") (_ ">")))
   (replace-regexp-in-string "<[^>]*>" ""
                             (replace-regexp-in-string "<img [^>]*/>" "\uFFFC" markup t t))
   t t))

(defun rary-text-test--both (string)
  "Return the Org and Markdown markup of STRING, checked valid."
  (let ((org (rary-text-org-to-markup string))
        (md (rary-text-markdown-to-markup string)))
    (should (rary-text-test--valid-p org))
    (should (rary-text-test--valid-p md))
    (list org md)))

(ert-deftest rary-text-test-org-constructs ()
  (let ((m (rary-text-org-to-markup rary-text--demo-org)))
    (should (rary-text-test--valid-p m))
    (should (string-prefix-p "<span><b>Org node</b></span>\n" m))
    (should (string-match-p "<span><b><span foreground=\"#[0-9a-f]+\"[^>]*>TODO</span> Plan the board</b></span> <span [^>]+>:work:demo:</span>" m))
    (should (string-match-p "<span><b><span [^>]+>DONE</span> Lists</b>" m))
    (dolist (s '("<b>bold</b>" "<i>italic</i>" "<u>underline</u>" "<s>strike</s>"
                 "<tt>code</tt>" "<tt>verbatim</tt>" "a &lt; b &amp; c &gt; d"
                 "\n\u2022 first item\n  \u2022 nested item\n1. numbered\n"
                 "\u2022 \u2610 open box" "\u2022 \u2611 done box" "\u2022 \u2612 partial box"
                 "underline=\"single\">Org site</span>"
                 "underline=\"single\">file:/etc/hostname</span>"
                 "underline=\"single\">https://gnu.org</span>"
                 "<tt> (message \"&lt;not run&gt;\" *no* /emphasis/) </tt>"
                 "<tt> fixed width line </tt>" "<i>A quote in italic.</i>"
                 "<tt>|------+-----|</tt>" "<tt>| foo  |  12 |</tt>"
                 "\u2500\u2500\u2500\u2500"))
      (should (string-search s m)))
    ;; Hidden lines.
    (dolist (s '("options" "comment" "SCHEDULED" "PROPERTIES" "CUSTOM_ID" ":END:" "begin_src"
                 "end_src" "begin_quote" "#+" "**" "\n-----"))
      (should-not (string-search s m)))
    ;; A code block has a background.
    (should (string-match-p "<span background=\"#[0-9a-f]\\{6\\}\"><tt> (message" m))))

(ert-deftest rary-text-test-markdown-constructs ()
  (let ((m (rary-text-markdown-to-markup rary-text--demo-md)))
    (should (rary-text-test--valid-p m))
    (should (string-prefix-p "<span><b>Markdown node</b></span>\n" m))
    (should (string-search "<span><b>Lists</b></span>" m))
    (dolist (s '("<b>bold</b>, <b>bold</b>, <i>italic</i>, <i>italic</i>, <s>strike</s> and <tt>code</tt>"
                 "snake_case_name, 2 * 3 * 4."
                 "\u2022 first item\n  \u2022 nested item\n1. numbered"
                 "\u2022 \u2610 open box" "\u2022 \u2611 done box"
                 "underline=\"single\">Markdown</span>" "underline=\"single\">https://gnu.org</span>"
                 "logo.png\" alt=\"logo\"/>"
                 "<tt> print(\"&lt;not run&gt;\", **kwargs) </tt>" "<i>A quote in italic.</i>"
                 "<tt>| Name        | Qty |</tt>\n<tt>|-------------|-----|</tt>\n<tt>| foo         | 12  |</tt>\n<tt>| longer name | 3   |</tt>"
                 "\u2500\u2500\u2500\u2500"))
      (should (string-search s m)))
    (dolist (s '("```" "python" "![" "](" "&gt; A quote" "***" "## "))
      (should-not (string-search s m)))))

(ert-deftest rary-text-test-headings-and-lines ()
  (should (equal (rary-text-org-to-markup "*** Third\n**** Fourth")
                 "<span><b>Third</b></span>\n<span><b>Fourth</b></span>"))
  (should (equal (rary-text-markdown-to-markup "### Third ###")
                 "<span><b>Third</b></span>"))
  ;; Lines stay lines, blank lines stay, leading and trailing blank lines go.
  (should (equal (rary-text-org-to-markup "\n\none\ntwo\n\nthree\n\n")
                 "one\ntwo\n\nthree"))
  (should (equal (rary-text-markdown-to-markup "---\n- - -\n___")
                 (let ((r (concat "<span foreground=\"#8a94a6\" weight=\"normal\">"
                                  (make-string 24 ?\u2500) "</span>")))
                   (string-join (list r r r) "\n"))))
  ;; A drawer without its :END: line is text.  A comment block is hidden.
  (should (equal (rary-text-org-to-markup ":NOTE:\ntext") ":NOTE:\ntext"))
  (should (equal (rary-text-org-to-markup "#+begin_comment\nhidden\n#+end_comment\nshown")
                 "shown"))
  (should (equal (rary-text-org-to-markup "#+BEGIN_CENTER\nmiddle\n#+END_CENTER") "middle"))
  (let ((org-todo-keywords-1 '("WAIT")))
    (should (string-search ">WAIT</span> Later" (rary-text-org-to-markup "* WAIT Later"))))
  ;; Lowercase "todo" is not a keyword.
  (should (equal (rary-text-org-to-markup "* todo list")
                 "<span><b>todo list</b></span>")))

(defface rary-text-test-code '((t :family "Iosevka" :height 0.9))
  "Code face of `rary-text-test-code-faces'."
  :group 'rary)

(defface rary-text-test-inline '((t :family "Fira Mono"))
  "Inline code face of `rary-text-test-code-faces'."
  :group 'rary)

(ert-deftest rary-text-test-code-faces ()
  (let ((text "Run ~make~ in:\n| a | b |\n#+begin_src sh\nls\n#+end_src"))
    (unwind-protect
        (progn
          (setq rary-text-code-face 'rary-text-test-code)
          (let ((m (rary-text-org-to-markup text)))
            (should (rary-text-test--valid-p m))
            (should-not (string-search "<tt>" m))
            ;; Inline code, the table and the block: the face's family at its height.
            (should (string-search "Run <span font_family=\"Iosevka\" size=\"90%\">make</span> in:" m))
            (should (string-search "<span font_family=\"Iosevka\" size=\"90%\">| a | b |</span>" m))
            (should (string-match-p "<span background=\"#[0-9a-f]+\"><span font_family=\"Iosevka\" size=\"90%\"> ls </span></span>" m)))
          (setq rary-text-inline-code-face 'rary-text-test-inline)
          (let ((m (rary-text-markdown-to-markup "Run `make` in:\n```\nls\n```")))
            (should (string-search "Run <span font_family=\"Fira Mono\">make</span> in:" m))
            (should (string-search "<span font_family=\"Iosevka\" size=\"90%\"> ls </span>" m))))
      (setq rary-text-code-face nil
            rary-text-inline-code-face nil))
    (should (string-search "Run <tt>make</tt> in:" (rary-text-org-to-markup text)))))

(ert-deftest rary-text-test-escaping ()
  (pcase-let ((`(,org ,md) (rary-text-test--both "a < b & c > d")))
    (should (equal org "a &lt; b &amp; c &gt; d"))
    (should (equal md "a &lt; b &amp; c &gt; d")))
  (should (equal (rary-text-org-to-markup "~<x>&~") "<tt>&lt;x&gt;&amp;</tt>"))
  (should (equal (rary-text-markdown-to-markup "`<x>&`") "<tt>&lt;x&gt;&amp;</tt>"))
  (should (equal (rary-text-markdown-to-markup "<b>raw</b>") "&lt;b&gt;raw&lt;/b&gt;"))
  (should (equal (rary-text-org-to-markup "a\1b") "a\uFFFDb"))
  (should (equal (rary-text-org-to-markup "a\r\nb") "a\nb")))

(ert-deftest rary-text-test-bad-input ()
  (dolist (s '("" "*bold" "**x" "*a /b* c/" "~<code" "=a <b=" "[[broken" "[[a][b" "[x](y" "`code"
               "#+begin_src\n<x & y" "```\n<x &" "~~~js\n*a*" ":PROPERTIES:\nno end" "|a|b|\n|-|"
               "* " "- [ ]" "*a *b* c*" "**a *b** c*" "_a *b_ c*" "<https://x" "[[*h][<x>]]"
               "\\*not*" "* TODO" "#+title:" "|" "-" "1." ">"))
    (rary-text-test--both s))
  (should (equal (rary-text-org-to-markup "") ""))
  (should (equal (rary-text-org-to-markup "*bold") "*bold"))
  (should (equal (rary-text-markdown-to-markup "**x") "**x"))
  ;; Random text made of syntax characters is always valid.
  (let ((chars "*/_+~=[]()<>&`#|:-!\" \n\tab1."))
    (random "rary-text")
    (dotimes (_ 300)
      (rary-text-test--both
       (apply #'string (cl-loop repeat (random 40)
                                collect (aref chars (random (length chars)))))))))

(ert-deftest rary-text-test-emphasis-rules ()
  (pcase-let ((`(,org ,md) (rary-text-test--both "a*b*c and 2 * 3 * 4 and x/usr/bin/y")))
    (should (equal org "a*b*c and 2 * 3 * 4 and x/usr/bin/y"))
    (should (equal md "a*b*c and 2 * 3 * 4 and x/usr/bin/y")))
  (should (equal (rary-text-org-to-markup "a *b* c") "a <b>b</b> c"))
  (should (equal (rary-text-org-to-markup "(*b*), /i/.") "(<b>b</b>), <i>i</i>."))
  (should (equal (rary-text-org-to-markup "*bold /it/ x*") "<b>bold <i>it</i> x</b>"))
  (should (equal (rary-text-org-to-markup "~*a*~ =/b/=") "<tt>*a*</tt> <tt>/b/</tt>"))
  (should (equal (rary-text-markdown-to-markup "`**a**`") "<tt>**a**</tt>"))
  (should (equal (rary-text-markdown-to-markup "snake_case_name") "snake_case_name"))
  (should (equal (rary-text-markdown-to-markup "**b *i* x**") "<b>b <i>i</i> x</b>"))
  ;; No emphasis or link inside a code block.
  (should-not (string-search "<b>" (rary-text-org-to-markup "#+begin_src\n*a* [[x]]\n#+end_src")))
  (should-not (string-search "underline" (rary-text-markdown-to-markup "```\n[a](b) **c**\n```"))))

(ert-deftest rary-text-test-link-positions ()
  (dolist (case '((org "* Head\nSee [[https://a.org][Site]], [[id:abc]] and https://c.d/x."
                       (("Site" "https://a.org") ("id:abc" "id:abc") ("https://c.d/x" "https://c.d/x")))
                  (markdown "# Head\nSee [Site](https://a.org), ![Pic](p.png) and <mailto:a@b.c>."
                            ;; An image is not a link: it shows one character.
                            (("Site" "https://a.org") ("mailto:a@b.c" "mailto:a@b.c")))))
    (pcase-let* ((`(,syntax ,text ,expected) case)
                 (plain (rary-text-test--plain (car (rary-text--convert text syntax))))
                 (links (rary-text-links text syntax)))
      (should (= (length links) (length expected)))
      (cl-loop for (start end target) in links
               for (shown want) in expected
               do (should (equal (substring plain start end) shown))
               do (should (equal target want)))))
  (should-not (rary-text-links "[[x]]" 'plain)))

(ert-deftest rary-text-test-export-snippets ()
  ;; Valid Pango markup goes into the output as it is.
  (should (equal (rary-text-org-to-markup
                  "A @@pango:<span foreground=\"#ff0000\" weight=\"bold\">TODO</span>@@ card")
                 "A <span foreground=\"#ff0000\" weight=\"bold\">TODO</span> card"))
  (should (equal (rary-text-org-to-markup "* Head @@pango:<i>x</i>@@")
                 "<span><b>Head <i>x</i></b></span>"))
  (should (equal (rary-text-org-to-markup "@@pango:<span color='red' size=\"small\">r</span>@@")
                 "<span color='red' size=\"small\">r</span>"))
  ;; Not valid, another backend, another case of the backend: dropped.
  (dolist (s '("<b>x" "<b>x</i>" "x</b>" "<img src=\"a.png\"/>" "<b/>" "<b class=\"c\">x</b>"
               "<span foo=\"1\">x</span>" "<span color=\"#12\">x</span>"
               "<span color=\"nocolor\">x</span>" "<span weight=\"bold\" weight=\"bold\">x</span>"
               "<span weight=bold>x</span>" "a & b" "&nbsp;" "&#0;" "a\1b"))
    (should (equal (rary-text-org-to-markup (format "a @@pango:%s@@ b" s)) "a  b")))
  (should (equal (rary-text-org-to-markup "a @@html:<b>x</b>@@ @@PANGO:<b>x</b>@@ b") "a   b"))
  ;; No closing @@: text.
  (should (equal (rary-text-org-to-markup "a @@pango:<b>x</b>") "a @@pango:&lt;b&gt;x&lt;/b&gt;"))
  ;; Markdown has no export snippets.
  (should (equal (rary-text-markdown-to-markup "@@pango:<b>x</b>@@")
                 "@@pango:&lt;b&gt;x&lt;/b&gt;@@"))
  ;; A snippet counts the characters that it shows: the link after it
  ;; keeps its place in the plain text.
  (let* ((text "@@pango:<b>x &amp; &lt;</b>@@ [[https://a.org][Site]] @@pango:<i>é</i>@@ [[b][B]]")
         (plain (rary-text-test--plain (car (rary-text--convert text 'org))))
         (links (rary-text-links text 'org)))
    (should (equal (mapcar (lambda (l) (substring plain (nth 0 l) (nth 1 l))) links)
                   '("Site" "B")))
    (should (equal (car links) '(6 10 "https://a.org"))))
  (should (= (rary-text--pango-length "<span font=\"Sans 9\">a&apos;b</span>&quot;&#38;&#x3c;") 6)))

(ert-deftest rary-text-test-todo-keyword-faces ()
  (let ((org-todo-keyword-faces '(("WAIT" . "#aa00ff")
                                  ("NEXT" :foreground "#112233" :weight bold)
                                  ("HOLD" . rary-text-test-hold)
                                  ("KILL" :inherit rary-text-test-hold)
                                  ("ODD" . (:background "#000000"))))
        (org-todo-keywords-1 '("WAIT" "NEXT" "HOLD" "KILL" "ODD")))
    (make-face 'rary-text-test-hold)
    (set-face-attribute 'rary-text-test-hold nil :foreground "#00aa00")
    (clrhash rary-text--todo-tags)
    (unwind-protect
        (progn
          ;; A color string, a face plist, a face, a plist that inherits a face.
          (should (string-match-p "\\`<span foreground=\"#aa00ff\"[^>]*>WAIT</span>\\'"
                                  (rary-text-todo-markup "WAIT")))
          (should (equal (rary-text-todo-markup "NEXT")
                         "<span foreground=\"#112233\" weight=\"bold\">NEXT</span>"))
          (should (equal (rary-text-todo-markup "HOLD") "<span foreground=\"#00aa00\">HOLD</span>"))
          (should (equal (rary-text-todo-markup "KILL") "<span foreground=\"#00aa00\">KILL</span>"))
          ;; Without a foreground in the face: the color of `org-todo'.
          (should (string-match-p (regexp-quote (substring (rary-text-todo-markup "TODO") 0 25))
                                  (rary-text-todo-markup "ODD")))
          (should (string-search "<span foreground=\"#112233\" weight=\"bold\">NEXT</span> Go"
                                 (rary-text-org-to-markup "* NEXT Go")))
          ;; A change of `org-todo-keyword-faces' gives a new tag.
          (let ((org-todo-keyword-faces '(("NEXT" . "#445566"))))
            (should (string-search "\"#445566\"" (rary-text-todo-markup "NEXT"))))
          ;; A theme change clears the tags.
          (rary-text--theme-changed)
          (should (= (hash-table-count rary-text--todo-tags) 0)))
      (clrhash rary-text--todo-tags))))

(ert-deftest rary-text-test-refused-links ()
  (dolist (target '("elisp:(kill-emacs)" "shell:rm -rf /tmp/x" "foo:bar" "help:car"))
    (should-error (rary-text-follow target) :type 'user-error))
  ;; Internal links need a node with a source.
  (should-error (rary-text-follow "*Heading") :type 'user-error)
  (rary-text-test--with-board
    (rary-add-node :id "a" :format 'org :text "[[elisp:(kill-emacs)][x]]")
    (rary-select '("a"))
    (should-error (rary-text-follow-link) :type 'user-error)))

(ert-deftest rary-text-test-link-functions ()
  (let* ((seen nil)
         (rary-text-link-functions
          (list (lambda (target _node) (when (string-prefix-p "foo:" target)
                                         (setq seen target))))))
    (should (rary-text-follow "foo:bar"))
    (should (equal seen "foo:bar"))
    ;; A link that no function follows keeps the built-in rules.
    (should-error (rary-text-follow "help:car") :type 'user-error)))

(ert-deftest rary-text-test-file-link ()
  (let* ((dir (make-temp-file "rary-text-test-" t))
         (file (expand-file-name "target.txt" dir)))
    (unwind-protect
        (progn
          (write-region "hello" nil file)
          (save-window-excursion
            (let ((default-directory (file-name-as-directory dir)))
              (rary-text-follow "file:target.txt"))
            (should (equal (buffer-file-name) file))
            (kill-buffer)))
      (delete-directory dir t))))

;; The sync runs on a timer: a slow machine needs more than a fixed delay.
(defun rary-text-test--wait-for (pred)
  "Run timers until PRED returns non-nil, at most 10 seconds."
  (let ((end (+ (float-time) 10)))
    (while (and (not (funcall pred)) (< (float-time) end))
      (accept-process-output nil 0.05))))

(defun rary-text-test--org-file (dir)
  "Write a test Org file in DIR and return its name."
  (let ((file (expand-file-name "notes.org" dir)))
    (write-region "* TODO First heading :tag:
Body line.
** Child
Child text.
* Second
Other text.
" nil file)
    file))

(ert-deftest rary-text-test-references ()
  (let* ((dir (make-temp-file "rary-text-test-" t))
         (org (rary-text-test--org-file dir))
         (md (expand-file-name "page.md" dir))
         (txt (expand-file-name "page.txt" dir))
         src)
    (unwind-protect
        (rary-text-test--with-board
          (write-region "# Page\ntext" nil md)
          (write-region "plain" nil txt)
          (setq src (find-file-noselect org))
          (let* ((marker (with-current-buffer src (goto-char (point-min)) (point-marker)))
                 (id (rary-text-add-ref-node "org-id" marker :id "h" :x 0 :y 0))
                 (node (rary-node id))
                 (data (rary-node-data node)))
            (should (equal id "h"))
            (should (equal (plist-get data :ref-type) "org-id"))
            (should (stringp (plist-get data :ref)))
            (should (equal (expand-file-name (plist-get data :ref-file)) org))
            ;; The ID is made in the buffer, the file is not saved.
            (should (buffer-modified-p src))
            (should (equal (rary-node-title node) "First heading"))
            (should (eq (rary-node-format node) 'org))
            (should (string-match-p "\\`:PROPERTIES:\n:ID: +.+\n:END:\nBody line.\n\\*\\* Child\nChild text.\n\\'"
                                    (rary-node-text node)))
            (should (string-search "<b>Child</b>" (rary-text-format node)))
            ;; An edit of the live buffer, then a refresh.
            (with-current-buffer src
              (goto-char (point-min))
              (search-forward "Body line.")
              (insert " More.")
              (save-buffer))
            (rary-text-refresh)
            (should (string-search "Body line. More." (rary-node-text (rary-node "h"))))
            ;; From the file on disk, without a live buffer: no new buffer stays.
            (kill-buffer src)
            (with-temp-file org
              (insert-file-contents org)
              (search-forward "More.")
              (insert " Disk."))
            (rary-text-refresh)
            (should (string-search "More. Disk." (rary-node-text (rary-node "h"))))
            (should-not (find-buffer-visiting org))
            ;; A missing file keeps the cache and marks the node.
            (let ((cache (rary-node-text (rary-node "h"))))
              (delete-file org)
              (rary-text-refresh)
              (should (equal (rary-node-text (rary-node "h")) cache))
              (should (member "h" rary-text--missing))
              (should (string-search "Source missing" (rary-text-format (rary-node "h")))))
            ;; Detach: the node owns its text.
            (rary-text-detach "h")
            (should-not (plist-get (rary-node-data (rary-node "h")) :ref-type))
            (should-not (member "h" rary-text--missing))
            (should-not (string-search "Source missing" (rary-text-format (rary-node "h")))))
          ;; File nodes.
          (let ((node (rary-node (rary-text-add-ref-node "file" md :x 0 :y 0))))
            (should (equal (rary-node-title node) "page.md"))
            (should (eq (rary-node-format node) 'markdown))
            (should (equal (rary-node-text node) "# Page\ntext"))
            (should (equal (plist-get (rary-node-data node) :ref-type) "file")))
          (should (eq (rary-node-format (rary-node (rary-text-add-ref-node "file" txt :x 0 :y 0)))
                      'plain))
          (should-error (rary-text-add-ref-node "file" (expand-file-name "none.md" dir))
                        :type 'user-error))
      (when (buffer-live-p src)
        (with-current-buffer src (set-buffer-modified-p nil))
        (kill-buffer src))
      (delete-directory dir t))))

(ert-deftest rary-text-test-watch-only-for-references ()
  "Only a node with a reference, or a delete when a buffer is watched, arms the watch."
  (rary-text-test--with-board
    (let ((rary-text--watched nil))
      (when rary-text--watch-timer
        (cancel-timer rary-text--watch-timer)
        (setq rary-text--watch-timer nil))
      (rary-add-node :id "a")
      (rary-delete-node "a")
      (should-not rary-text--watch-timer)
      (rary-add-node :id "r" :data '(:ref-type "file" :ref "/tmp/none.md"))
      (should rary-text--watch-timer)
      (cancel-timer rary-text--watch-timer)
      (setq rary-text--watch-timer nil
            rary-text--watched (list (current-buffer)))
      (rary-delete-node "r")
      (should rary-text--watch-timer)
      (cancel-timer rary-text--watch-timer)
      (setq rary-text--watch-timer nil))))

(ert-deftest rary-text-test-live-sync ()
  (let* ((dir (make-temp-file "rary-text-test-" t))
         (md (expand-file-name "live.md" dir))
         src)
    (unwind-protect
        (rary-text-test--with-board
          (write-region "one" nil md)
          (setq src (find-file-noselect md))
          (rary-text-add-ref-node "file" md :id "f" :x 0 :y 0)
          (rary-text--watch)
          (should (memq src rary-text--watched))
          (with-current-buffer src
            (goto-char (point-max))
            (insert " two"))
          (rary-text-test--wait-for
           (lambda () (equal (rary-node-text (rary-node "f")) "one two")))
          (should (equal (rary-node-text (rary-node "f")) "one two"))
          ;; No board references the buffer: the hooks go.
          (rary-delete-node "f")
          (rary-text--watch)
          (should-not (memq src rary-text--watched))
          (should-not (memq #'rary-text--source-changed
                            (buffer-local-value 'after-change-functions src))))
      (when (buffer-live-p src)
        (with-current-buffer src (set-buffer-modified-p nil))
        (kill-buffer src))
      (delete-directory dir t))))

(ert-deftest rary-text-test-edit-owned ()
  (let ((rary-text-edit-display 'window))
    (rary-text-test--with-board
      (rary-add-node :id "a" :format 'org :text "old")
      (let ((board (current-buffer))
            (ed (rary-text-edit "a")))
        (should (buffer-live-p ed))
        (with-current-buffer ed
          (should (derived-mode-p 'org-mode))
          (should rary-text-edit-mode)
          (should (equal (buffer-string) "old")))
        ;; A second activation selects the same editor.
        (with-current-buffer board
          (should (eq (rary-text-edit "a") ed)))
        (with-current-buffer ed
          (erase-buffer)
          (insert "new *text*")
          (rary-text-edit-finish))
        (should-not (buffer-live-p ed))
        (with-current-buffer board
          (should (equal (rary-node-text (rary-node "a")) "new *text*"))
          ;; Cancel keeps the node text.
          (setq ed (rary-text-edit "a"))
          (with-current-buffer ed
            (insert "dropped")
            (rary-text-edit-abort))
          (should-not (buffer-live-p ed))
          (should (equal (rary-node-text (rary-node "a")) "new *text*"))
          ;; A deleted node: the save reports it and the editor stays.
          (setq ed (rary-text-edit "a"))
          (rary-delete-node "a")
          (with-current-buffer ed
            (should-error (rary-text-edit-finish) :type 'user-error))
          (should (buffer-live-p ed))
          (with-current-buffer ed (rary-text-edit-abort))
          ;; Other formats have no editor.
          (rary-add-node :id "x" :format 'image)
          (should-not (rary-text-edit "x")))))))

(ert-deftest rary-text-test-edit-reference ()
  (let* ((rary-text-edit-display 'window)
         (dir (make-temp-file "rary-text-test-" t))
         (org (rary-text-test--org-file dir))
         src)
    (unwind-protect
        (rary-text-test--with-board
          (setq src (find-file-noselect org))
          (rary-text-add-ref-node "org-id" (with-current-buffer src (point-min-marker)) :id "h")
          (let ((ed (rary-text-edit "h")))
            (with-current-buffer ed
              (should (eq (buffer-base-buffer) src))
              (should (string-prefix-p "* TODO First heading" (buffer-string)))
              (should-not (string-search "Second" (buffer-string)))
              (goto-char (point-max))
              (insert "Added line.\n")
              (rary-text-edit-finish))
            (should-not (buffer-live-p ed))
            (should-not (buffer-modified-p src))
            (should (string-search "Added line." (with-temp-buffer
                                                   (insert-file-contents org)
                                                   (buffer-string))))
            (should (string-search "Added line." (rary-node-text (rary-node "h"))))))
      (when (buffer-live-p src)
        (kill-buffer src))
      (delete-directory dir t))))

(defun rary-text-test--keys (menu)
  "Return the item keys of MENU in order."
  (mapcar #'car (cl-remove-if-not #'consp (cdr menu))))

(ert-deftest rary-text-test-context-menu ()
  (let* ((dir (make-temp-file "rary-text-test-" t))
         (md (expand-file-name "page.md" dir))
         (rary--clipboard nil))
    (unwind-protect
        (rary-text-test--with-board
          (write-region "# Page" nil md)
          (rary-add-node :id "a" :format 'org :text "text")
          (rary-text-add-ref-node "file" md :id "f" :x 0 :y 300)
          (rary-select '("a"))
          (let ((keys (rary-text-test--keys (rary-context-menu '(node "a" body) 0 0))))
            (should (equal (seq-take keys 4)
                           '(rary-text-edit rary-text-edit-side rary-text-edit-bottom rename)))
            (should (equal (last keys 2) '(raise rary-text-fit)))
            (should-not (memq 'rary-text-visit-source keys)))
          (rary-select '("f"))
          (should (equal (last (rary-text-test--keys (rary-context-menu '(node "f" body) 0 300)) 4)
                         '(raise rary-text-fit rary-text-visit-source rary-text-detach)))
          ;; Two selected nodes: no editor item is active.
          (rary-select '("a" "f"))
          (should-not (plist-get (nthcdr 3 (cdr (assq 'rary-text-edit
                                                      (rary-context-menu '(node "a" body) 0 0))))
                                 :enable))
          (should (equal (seq-take (rary-text-test--keys (rary-context-menu nil 0 0)) 5)
                         '(new-node paste paste-text rary-text-add-org-heading
                                    rary-text-add-file)))
          ;; The title of a node with a source comes from the source.
          (rary-select '("f"))
          (should-error (call-interactively #'rary-rename) :type 'user-error))
      (delete-directory dir t))))

(ert-deftest rary-text-test-edit-side-window ()
  (let ((rary-text-edit-display 'child-frame))
    (rary-text-test--with-board
      (rary-add-node :id "a" :format 'org :text "one")
      (rary-add-node :id "b" :format 'org :text "two")
      (switch-to-buffer (current-buffer))
      (rary-select '("a"))
      (let* ((board (current-buffer))
             (ed (rary-text-edit-side))
             (win (get-buffer-window ed)))
        (should (eq (window-parameter win 'window-side) 'right))
        (should (eq (selected-window) win))
        ;; The next node uses the same side window.
        (with-current-buffer board
          (let ((ed2 (rary-text-edit "b" 'side-window)))
            (should (eq (window-buffer win) ed2))
            (with-current-buffer ed2
              (goto-char (point-max))
              (insert " more")
              (rary-text-edit-finish))))
        (should-not (window-live-p win))
        (with-current-buffer board
          (should (equal (rary-node-text (rary-node "b")) "two more")))
        (kill-buffer ed)))))

(ert-deftest rary-text-test-paste-reference ()
  (let* ((dir (make-temp-file "rary-text-test-" t))
         (md (expand-file-name "live.md" dir))
         (rary--clipboard nil)
         (interprogram-cut-function nil)
         src)
    (unwind-protect
        (rary-text-test--with-board
          (write-region "one" nil md)
          (setq src (find-file-noselect md))
          (rary-text-add-ref-node "file" md :id "f" :x 0 :y 0)
          (rary-select '("f"))
          (let ((copy (car (rary-duplicate))))
            (should (equal (rary-node-data (rary-node copy)) (rary-node-data (rary-node "f"))))
            (rary-text--watch)
            (with-current-buffer src
              (goto-char (point-max))
              (insert " two"))
            ;; The sync runs on a timer: wait for it, at most 10 s (slow CI).
            (let ((end (+ (float-time) 10)))
              (while (and (not (and (equal (rary-node-text (rary-node "f")) "one two")
                                    (equal (rary-node-text (rary-node copy)) "one two")))
                          (< (float-time) end))
                (accept-process-output nil 0.05)))
            (should (equal (rary-node-text (rary-node "f")) "one two"))
            (should (equal (rary-node-text (rary-node copy)) "one two"))))
      (when (buffer-live-p src)
        (with-current-buffer src (set-buffer-modified-p nil))
        (kill-buffer src))
      (delete-directory dir t))))

(ert-deftest rary-text-test-default-format ()
  (let ((rary-text-edit-display 'window))
    (rary-text-test--with-board
      (should (eq rary-default-format 'org))
      (let ((id (rary-new-node 0 0)))
        (should (eq (rary-node-format (rary-node id)) 'org))
        (let ((ed (rary-text-edit id)))
          (with-current-buffer ed
            (should (derived-mode-p 'org-mode))
            (rary-text-edit-abort))))
      (let ((kill-ring '("pasted *text*")))
        (should (eq (rary-node-format (rary-node (rary-paste-text 0 0))) 'org)))
      ;; The Lisp API keeps its default.
      (should (eq (rary-node-format (rary-node (rary-add-node))) 'plain))
      (let* ((rary-default-format 'plain)
             (id (rary-new-node 0 0))
             (ed (rary-text-edit id)))
        (should (eq (rary-node-format (rary-node id)) 'plain))
        (with-current-buffer ed
          (should (derived-mode-p 'text-mode))
          (should-not (derived-mode-p 'org-mode))
          (rary-text-edit-abort))))))

(ert-deftest rary-text-test-ctrl-c-ctrl-c ()
  (let ((rary-text-edit-display 'window)
        (text "Intro\n- [ ] task\n| a | b |\n|-|-|\n* Head :tag:\n#+TITLE: T
#+begin_src emacs-lisp\n(+ 1 2)\n#+end_src\n#+CALL: f()\nEnd\n"))
    (rary-text-test--with-board
      (rary-add-node :id "a" :format 'org :text text)
      (rary-add-node :id "p" :format 'plain :text "- [ ] task")
      (let ((ed (rary-text-edit "a")))
        (with-current-buffer ed
          (cl-flet ((at (s) (goto-char (point-min)) (search-forward s) (rary-text--org-action-p)))
            (should (at "[ ]"))
            (should (at "| a"))
            (should (at "Head"))
            (should (at "#+begin_src"))
            (should (at "#+CALL"))
            ;; A keyword line saves: there Org restarts the major mode.
            (should-not (at "#+TITLE"))
            (should-not (at "#+end_src"))
            (should-not (at "Intro"))
            (should-not (at "End")))
          ;; On a check box, the Org action runs and the editor stays.
          (goto-char (point-min))
          (search-forward "[ ]")
          (rary-text-edit-ctrl-c-ctrl-c)
          (should (string-search "- [X] task" (buffer-string)))
          ;; In a table, the table is aligned and the editor stays.
          (goto-char (point-min))
          (search-forward "| a")
          (rary-text-edit-ctrl-c-ctrl-c)
          (should (string-search "|---+---|" (buffer-string)))
          ;; C-x C-s saves and the editor stays.
          (rary-text-edit-save)
          (should (buffer-live-p ed))
          ;; Elsewhere, C-c C-c saves and closes.
          (goto-char (point-min))
          (rary-text-edit-ctrl-c-ctrl-c))
        (should-not (buffer-live-p ed))
        (should (string-search "- [X] task" (rary-node-text (rary-node "a")))))
      ;; A plain node opens in Text mode: C-c C-c always saves and closes.
      (let ((ed (rary-text-edit "p")))
        (with-current-buffer ed
          (should-not (derived-mode-p 'org-mode))
          (search-forward "[ ]")
          (should-not (rary-text--org-action-p))
          (rary-text-edit-ctrl-c-ctrl-c))
        (should-not (buffer-live-p ed))))))

(ert-deftest rary-text-test-beside ()
  ;; Board window 1000 x 800, gap 16.
  (let ((box '(0 0 1000 800)))
    ;; At the right, the top at the top of the node.
    (should (equal (rary-text--beside '(100 100 300 200) '(300 . 200) box 16) '(316 100 300 200)))
    ;; No room at the right: at the left.
    (should (equal (rary-text--beside '(600 100 800 200) '(300 . 200) box 16) '(284 100 300 200)))
    ;; No room at the sides: below, the left at the left of the node.
    (should (equal (rary-text--beside '(300 100 700 200) '(400 . 300) box 16) '(300 216 400 300)))
    ;; No room below: above.
    (should (equal (rary-text--beside '(300 500 700 700) '(400 . 300) box 16) '(300 184 400 300)))
    ;; No room around the node: over it.
    (should (equal (rary-text--beside '(100 100 900 700) '(400 . 300) box 16) '(100 100 400 300)))
    ;; The frame stays in the window.
    (should (equal (rary-text--beside '(100 700 300 780) '(300 . 200) box 16) '(316 600 300 200)))
    ;; The full size fits on no side: at the side with more room, narrower.
    (should (equal (rary-text--beside '(250 100 620 600) '(500 . 300) box 16) '(636 100 364 300)))
    (should (equal (rary-text--beside '(450 100 600 600) '(500 . 300) box 16) '(0 100 434 300)))
    ;; Too narrow at the sides: below or above, lower.
    (should (equal (rary-text--beside '(100 300 900 500) '(500 . 300) box 16) '(100 516 500 284)))
    ;; Too little room on all sides: over the node.
    (should (equal (rary-text--beside '(200 200 850 600) '(500 . 300) box 16) '(200 200 500 300))))
  ;; A new card at the center of a board window of 1240 x 740 pixels.
  (should (equal (rary-text--beside '(521 310 741 430) '(520 . 320) '(22 0 1240 740) 16)
                 '(757 310 483 320))))

(ert-deftest rary-text-test-side-width ()
  "The side window is a third of the frame, or wider for `rary-text-edit-width'."
  (with-temp-buffer
    (should (= (rary-text--side-width (current-buffer)) 0.33))
    ;; Half of the frame with the fringes.
    (setq rary-text-edit-width (- (/ (frame-inner-width) 2) 40))
    (should (< 0.49 (rary-text--side-width (current-buffer)) 0.51))
    (setq rary-text-edit-width (* 10 (frame-inner-width)))
    (should (= (rary-text--side-width (current-buffer)) 0.75))))

(ert-deftest rary-text-test-edit-cycle ()
  ;; Batch has no child frame: test the side windows.  The child frame
  ;; is checked on a graphic display.
  (let* ((rary-text-edit-display 'side-window)
         (rary-text--edit-place nil)
         (places nil)
         (rary-text-edit-place-functions (list (lambda (p) (push p places)))))
    (rary-text-test--with-board
      (rary-add-node :id "a" :format 'org :text "one")
      (switch-to-buffer (current-buffer))
      (delete-other-windows)
      (let* ((board (current-buffer))
             (ed (rary-text-edit "a"))
             (side (lambda () (window-parameter (get-buffer-window ed) 'window-side))))
        (with-current-buffer ed
          (let ((header (rary-text-test--header ed)))
            (should (string-match-p "\\` Save  Cancel  .*To bottom  .* Wrap   Edit: a\\'"
                                    (substring-no-properties header)))
            (should (equal (get-text-property 2 'help-echo header)
                           "Save the text and close the editor (C-c C-c)")))
          (should (eq (key-binding (kbd "C-c C-d")) #'rary-text-edit-cycle-display))
          (goto-char (point-max))
          (undo-boundary)
          (insert " two")
          (should (eq (funcall side) 'right))
          (should (eq (rary-text--place) 'side-window))
          ;; A side window is not fixed: the user can drag its divider.
          (should-not (window-size-fixed-p (get-buffer-window ed) t))
          (rary-text-edit-cycle-display)
          (should (eq (selected-window) (get-buffer-window ed)))
          (should (eq (funcall side) 'bottom))
          (should (eq rary-text--edit-place 'bottom-window))
          (should (equal places '(bottom-window)))
          (should-not (window-size-fixed-p (get-buffer-window ed)))
          ;; Only one window shows the editor.
          (should (= (length (get-buffer-window-list ed nil t)) 1))
          (rary-text-edit-to-side)
          (should (eq (funcall side) 'right))
          (rary-text-edit-to-bottom)
          ;; Same buffer, same text, same undo history, same point.
          (should (equal (buffer-string) "one two"))
          (should (= (point) (point-max)))
          (undo-boundary)
          (let ((last-command nil))
            (undo))
          (should (equal (buffer-string) "one"))
          (insert " three"))
        ;; The next editor opens at the place of the last move.
        (with-current-buffer board
          (rary-add-node :id "b" :format 'org :text "b")
          (let ((ed2 (rary-text-edit "b")))
            (should (eq (window-parameter (get-buffer-window ed2) 'window-side) 'bottom))
            (with-current-buffer ed2 (rary-text-edit-abort))))
        ;; Save closes the bottom window.
        (with-current-buffer ed
          (let ((win (get-buffer-window ed)))
            (rary-text-edit-finish)
            (should-not (window-live-p win))))
        (should-not (buffer-live-p ed))
        (should (eq (selected-window) (get-buffer-window board)))
        (should (equal (rary-node-text (rary-node "a")) "one three"))
        ;; Cancel after a cycle to the right closes the right window.
        (setq ed (rary-text-edit "a"))
        (with-current-buffer ed
          (rary-text-edit-cycle-display)
          (rary-text-edit-cycle-display)
          (should (eq (rary-text--place) 'side-window))
          (let ((win (get-buffer-window ed)))
            (rary-text-edit-abort)
            (should-not (window-live-p win))))
        (should-not (buffer-live-p ed))
        (should (= (length (window-list)) 1))))))

;; `format-mode-line' gives "" in batch.
(defun rary-text-test--header (buffer)
  "Return the header line string of the editor BUFFER."
  (with-current-buffer buffer
    (eval (cadr header-line-format) t)))

(defun rary-text-test--click (label)
  "Click the header line button LABEL of the editor in the selected window."
  (let* ((header (rary-text-test--header (window-buffer)))
         (map (get-text-property (string-search (concat label " ") header) 'keymap header))
         (event (list 'mouse-1 (list (selected-window) 'header-line '(0 . 0) 0))))
    (should (eq (keymap-lookup map "<header-line> <down-mouse-1>") #'ignore))
    (should (eq (keymap-lookup map "<header-line> <drag-mouse-1>") #'ignore))
    (funcall (keymap-lookup map "<header-line> <mouse-1>") event)))

(ert-deftest rary-text-test-header-buttons ()
  (let ((rary-text-edit-display 'side-window)
        (rary-text--edit-place nil))
    (rary-text-test--with-board
      (rary-add-node :id "a" :format 'org :text "- [ ] box")
      (switch-to-buffer (current-buffer))
      (delete-other-windows)
      (let ((board (current-buffer))
            (ed (rary-text-edit "a")))
        ;; Move: the next place.  The click selects the editor window first.
        (select-window (get-buffer-window board))
        (select-window (get-buffer-window ed))
        ;; The button names the next place.
        (rary-text-test--click "To bottom")
        (should (eq (window-parameter (get-buffer-window ed) 'window-side) 'bottom))
        (should (string-search "To float" (rary-text-test--header ed)))
        ;; Save on an Org check box saves: the button never runs the Org action.
        (with-current-buffer ed
          (goto-char (point-max))
          (insert " done")
          (goto-char 4))
        (rary-text-test--click "Save")
        (should-not (buffer-live-p ed))
        (should (equal (rary-node-text (rary-node "a")) "- [ ] box done"))
        ;; Cancel drops the change and closes the window.
        (setq ed (rary-text-edit "a"))
        (with-current-buffer ed (insert "dropped "))
        (let ((win (get-buffer-window ed)))
          (select-window win)
          ;; Cancel asks before it drops changed text.
          (cl-letf (((symbol-function 'y-or-n-p) #'ignore))
            (should-error (rary-text-test--click "Cancel") :type 'user-error))
          (should (buffer-live-p ed))
          (cl-letf (((symbol-function 'y-or-n-p) #'always))
            (rary-text-test--click "Cancel"))
          (should-not (window-live-p win)))
        (should-not (buffer-live-p ed))
        (should (equal (rary-node-text (rary-node "a")) "- [ ] box done"))))))

(ert-deftest rary-text-test-click-outside ()
  ;; Batch has no child frame: the selected frame stands for it.
  (let ((rary-text-edit-display 'side-window)
        (rary-text--edit-place nil))
    (rary-text-test--with-board
      (rary-add-node :id "a" :format 'org :text "one")
      (switch-to-buffer (current-buffer))
      (delete-other-windows)
      (let* ((board (current-buffer))
             (bwin (get-buffer-window board))
             (ed (rary-text-edit "a"))
             (press (lambda (win)
                      (let ((last-input-event (list 'down-mouse-1 (list win 1 '(5 . 5) 0))))
                        (rary-text--click-outside)))))
        (with-current-buffer ed (goto-char (point-max)) (insert " two"))
        ;; A side window editor stays open after a press on the board.
        (funcall press bwin)
        (should (buffer-live-p ed))
        (cl-letf (((symbol-function 'delete-frame) #'ignore))
          (with-current-buffer ed
            (setq rary-text--edit-frame (selected-frame)))
          ;; A press in the editor itself keeps it.
          (funcall press (get-buffer-window ed))
          (should (buffer-live-p ed))
          ;; A press on the board saves and closes a child frame editor.
          (funcall press bwin))
        (should-not (buffer-live-p ed))
        (should (equal (rary-node-text (rary-node "a")) "one two"))))))

;; Batch has no child frame: a child frame display falls back to a window.
(ert-deftest rary-text-test-edit-entry ()
  (let* ((rary-text-edit-display 'side-window)
         (rary-text--edit-place nil)
         (dir (make-temp-file "rary-text-test-" t))
         (org (rary-text-test--org-file dir))
         (closed nil)
         (rary-text-edit-closed-functions (list (lambda (base) (push base closed))))
         (src (find-file-noselect org))
         (marker (with-current-buffer src
                   (goto-char (point-min))
                   (search-forward "Body line.")
                   (point-marker)))
         (disk (lambda () (with-temp-buffer (insert-file-contents org) (buffer-string)))))
    (unwind-protect
        (rary-text-test--with-board
          (rary-add-node :id "a" :format 'org :text "node")
          (switch-to-buffer (current-buffer))
          (delete-other-windows)
          (let ((board (current-buffer))
                (ed (rary-text-edit-entry marker nil nil "a")))
            (with-current-buffer ed
              (should rary-text-edit-mode)
              (should (derived-mode-p 'org-mode))
              (should (eq (buffer-base-buffer) src))
              (should (eq (window-parameter (get-buffer-window ed) 'window-side) 'right))
              ;; Narrowed to the subtree of the heading, without the
              ;; newline before the next heading, as org-narrow-to-subtree.
              (should (buffer-narrowed-p))
              (should (string-prefix-p "* TODO First heading" (buffer-string)))
              (should (string-suffix-p "Child text." (buffer-string)))
              (should (string-search "Child text." (buffer-string)))
              (should-not (string-search "Second" (buffer-string)))
              (should (string-match-p " Save  Cancel  .*To bottom  .* Wrap   Edit: First heading\\'"
                                      (substring-no-properties (rary-text-test--header ed)))))
            (with-current-buffer src
              (should-not (buffer-narrowed-p)))
            (with-current-buffer board
              ;; The node NODE-ID keeps its own editor.
              (let ((node-ed (rary-text-edit "a")))
                (should-not (eq node-ed ed))
                (with-current-buffer node-ed (rary-text-edit-abort)))
              ;; A second call on the same heading gives the same editor.
              (should (eq (rary-text-edit-entry (with-current-buffer src (point-min-marker))) ed))
              (should (eq (window-parameter (get-buffer-window ed) 'window-side) 'right)))
            (should (equal closed '(nil)))
            ;; C-c C-d moves the editor.
            (with-current-buffer ed
              (rary-text-edit-cycle-display)
              (should (eq (window-parameter (get-buffer-window ed) 'window-side) 'bottom))
              ;; Save writes the file, changes no node and closes.
              ;; Text typed at the end stays in the subtree: the next
              ;; heading keeps its line.
              (goto-char (point-max))
              (insert "\nSaved line.")
              (rary-text-edit-finish))
            (should-not (buffer-live-p ed))
            (should (equal closed (list src nil)))
            (should-not (buffer-modified-p src))
            (should (string-search "Child text.\nSaved line.\n* Second\n" (funcall disk)))
            (should (equal (rary-node-text (rary-node "a")) "node"))
            ;; Cancel closes; the Org buffer keeps the change, the file not.
            (with-current-buffer board
              (setq ed (rary-text-edit-entry marker 'child-frame "Task")))
            (with-current-buffer ed
              (should (get-buffer-window ed))
              (should-not rary-text--edit-frame)
              (should (string-search "Edit: Task" (rary-text-test--header ed)))
              (goto-char (point-max))
              (insert "\nKept line.")
              (rary-text-edit-abort))
            (should-not (buffer-live-p ed))
            (should (= (length closed) 3))
            (should (buffer-modified-p src))
            (should (string-search "Kept line." (with-current-buffer src (buffer-string))))
            (should-not (string-search "Kept line." (funcall disk)))
            ;; A press on the board saves and closes a child frame editor.
            (with-current-buffer board
              (setq ed (rary-text-edit-entry marker)))
            (cl-letf (((symbol-function 'delete-frame) #'ignore))
              (with-current-buffer ed
                (setq rary-text--edit-frame (selected-frame)))
              (let ((last-input-event
                     (list 'down-mouse-1 (list (get-buffer-window board) 1 '(5 . 5) 0))))
                (rary-text--click-outside)))
            (should-not (buffer-live-p ed))
            (should (= (length closed) 4))
            (should (string-search "Kept line." (funcall disk)))
            ;; A kill of the editor buffer also runs the hook.
            (with-current-buffer board
              (setq ed (rary-text-edit-entry marker)))
            (kill-buffer ed)
            (should (equal closed (list src src src src nil)))))
      (with-current-buffer src (set-buffer-modified-p nil))
      (kill-buffer src)
      (delete-directory dir t))))

;; A heading parse in an Org buffer must not change its keywords.
(ert-deftest rary-text-test-todo-keywords-kept ()
  (with-temp-buffer
    (setq-local org-todo-keywords-1 (list "TODO" "NEXT" "DONE"))
    (should (equal (rary-text--split-heading "NEXT Task") '("NEXT" "Task" nil)))
    (should (equal org-todo-keywords-1 '("TODO" "NEXT" "DONE")))))

(ert-deftest rary-text-test-view-functions ()
  (let* ((file (make-temp-file "rary-view-" nil ".org" "text\n"))
         (rary-text-view-functions
          (list (cons "upper" (lambda (src) (cons (upcase (car src)) (cdr src)))))))
    (unwind-protect
        (rary-text-test--with-board
          (let ((id (rary-text-add-ref-node "file" file :data '(:view "upper"))))
            (should (equal (rary-node-title (rary-node id))
                           (upcase (file-name-nondirectory file))))
            ;; An unknown view shows the source as it is.
            (rary-update-node id :data (plist-put (copy-sequence (rary-node-data (rary-node id)))
                                                  :view "other"))
            (rary-text-refresh)
            (should (equal (rary-node-title (rary-node id)) (file-name-nondirectory file)))))
      (delete-file file))))

;;; Major mode change and wrap

(defun rary-text-test--editor-on-p (ed title)
  "Return non-nil when ED is a working editor with TITLE in its header line."
  (with-current-buffer ed
    (and rary-text-edit-mode
         (eq (key-binding (kbd "C-c C-c")) #'rary-text-edit-ctrl-c-ctrl-c)
         (eq (key-binding (kbd "C-c C-k")) #'rary-text-edit-abort)
         (eq (key-binding (kbd "C-c C-d")) #'rary-text-edit-cycle-display)
         (eq (key-binding (kbd "C-c C-x w")) #'rary-text-edit-toggle-wrap)
         (memq #'rary-text--edit-killed kill-buffer-hook)
         (string-match-p (concat "\\` Save  Cancel .* Wrap   Edit: " (regexp-quote title) "\\'")
                         (substring-no-properties (rary-text-test--header ed))))))

(ert-deftest rary-text-test-edit-mode-change ()
  (let ((rary-text-edit-display 'window)
        (rary-text-edit-wrap t)
        (closed 0))
    (rary-text-test--with-board
      (rary-add-node :id "a" :format 'plain :title "Note" :text "one")
      (let ((board (current-buffer))
            (ed (rary-text-edit "a"))
            (rary-text-edit-closed-functions (list (lambda (_) (cl-incf closed)))))
        (should (rary-text-test--editor-on-p ed "Note"))
        (with-current-buffer ed
          (should (derived-mode-p 'text-mode))
          ;; The wrap state goes through each mode change.
          (rary-text-edit-toggle-wrap)
          (should-not visual-line-mode)
          (org-mode)
          (should (derived-mode-p 'org-mode))
          (should (rary-text-test--editor-on-p ed "Note"))
          (should-not visual-line-mode)
          (should (eq rary-text--edit-board board))
          (should (equal rary-text--edit-id "a"))
          (rary-text-edit-toggle-wrap)
          (if (fboundp 'markdown-mode) (markdown-mode) (text-mode))
          (should (rary-text-test--editor-on-p ed "Note"))
          (should visual-line-mode)
          (normal-mode)
          (should (rary-text-test--editor-on-p ed "Note"))
          (should visual-line-mode)
          ;; The keys and the save still work.
          (goto-char (point-max))
          (insert " two")
          (funcall (key-binding (kbd "C-c C-c"))))
        (should-not (buffer-live-p ed))
        (should (= closed 1))
        (should (equal (rary-node-text (rary-node "a")) "one two"))))))

;; A client adds to the header line of an editor, and keeps it after a mode change.
(ert-deftest rary-text-test-edit-functions ()
  (let* ((rary-text-edit-display 'window)
         (calls nil)
         (rary-text-edit-functions
          (list (lambda (ed id)
                  (push (list ed id (current-buffer)) calls)
                  (setq header-line-format (list "Extra " header-line-format))))))
    (rary-text-test--with-board
      (rary-add-node :id "a" :format 'plain :title "Note" :text "one")
      (let ((ed (rary-text-edit "a"))
            (head '("Extra " (:eval (rary-text--header rary-text--edit-title)))))
        ;; One call, in the editor, with the board and the ID already set.
        (should (equal calls (list (list ed "a" ed))))
        (with-current-buffer ed
          (should (equal rary-text--edit-id "a"))
          (should (equal header-line-format head))
          ;; A major mode change sets the header line of rary again, then calls the hook.
          (org-mode)
          (should (= (length calls) 2))
          (should (equal header-line-format head)))
        ;; An open editor that is selected again is not new: no call.
        (should (eq (rary-text-edit "a") ed))
        (should (= (length calls) 2))
        (with-current-buffer ed (rary-text-edit-abort))))))

(ert-deftest rary-text-test-edit-wrap ()
  (let ((rary-text-edit-display 'side-window)
        (rary-text--edit-place nil))
    (rary-text-test--with-board
      (rary-add-node :id "a" :format 'org :text (make-string 300 ?x))
      (rary-add-node :id "m" :format 'markdown :text "long line")
      (switch-to-buffer (current-buffer))
      (delete-other-windows)
      (let* ((rary-text-edit-wrap t)
             (ed (rary-text-edit "a"))
             (check (lambda () (substring-no-properties
                                (rary-text--check (buffer-local-value 'visual-line-mode ed))))))
        ;; On by default.
        (should (buffer-local-value 'visual-line-mode ed))
        (should (string-search (concat (funcall check) " Wrap") (rary-text-test--header ed)))
        (let* ((header (rary-text-test--header ed))
               (pos (string-search " Wrap" header)))
          (should (equal (get-text-property pos 'help-echo header)
                         "Do not wrap long lines (C-c C-x w)"))
          ;; A flat button, as the other buttons.
          (should (eq (get-text-property pos 'face header) 'rary-text-button)))
        ;; A click on the check box turns the wrap off and the header shows it.
        (select-window (get-buffer-window ed))
        (rary-text-test--click "Wrap")
        (should-not (buffer-local-value 'visual-line-mode ed))
        (should (member (funcall check) '("[ ]" "\N{BALLOT BOX}")))
        (should (string-search (concat (funcall check) " Wrap") (rary-text-test--header ed)))
        (should (string-search "Wrap long lines at the window edge"
                               (get-text-property (string-search " Wrap" (rary-text-test--header ed))
                                                  'help-echo (rary-text-test--header ed))))
        ;; The key turns it on again.  The text never changes.
        (with-current-buffer ed
          (funcall (key-binding (kbd "C-c C-x w")))
          (should visual-line-mode)
          (should (equal (buffer-string) (make-string 300 ?x)))
          (should-not (buffer-modified-p))
          (rary-text-edit-abort)))
      ;; Also on for a Markdown node.
      (with-current-buffer (let ((rary-text-edit-wrap t)) (rary-text-edit "m"))
        (should visual-line-mode)
        (rary-text-edit-abort))
      ;; The option off: a new editor does not wrap.
      (let* ((rary-text-edit-wrap nil)
             (ed (rary-text-edit "a")))
        (with-current-buffer ed
          (should-not visual-line-mode)
          (should (member (rary-text--check nil) '("[ ]" "\N{BALLOT BOX}")))
          (rary-text-edit-abort))))))

(ert-deftest rary-text-test-edit-reference-mode-change ()
  (let* ((rary-text-edit-display 'window)
         (dir (make-temp-file "rary-text-test-" t))
         (org (rary-text-test--org-file dir))
         src)
    (unwind-protect
        (rary-text-test--with-board
          (setq src (find-file-noselect org))
          (rary-text-add-ref-node "org-id" (with-current-buffer src (point-min-marker))
                                  :id "h" :title "First")
          (let ((ed (rary-text-edit "h"))
                (narrowed (lambda (ed)
                            (with-current-buffer ed
                              (and (buffer-narrowed-p)
                                   (string-prefix-p "* TODO First heading" (buffer-string))
                                   (not (string-search "Second" (buffer-string))))))))
            (with-current-buffer ed
              (dolist (mode '(text-mode org-mode normal-mode))
                (funcall mode)
                (should (rary-text-test--editor-on-p ed "First"))
                (should (funcall narrowed ed))
                (should rary-text--edit-ref)
                (should (memq #'rary-text--source-changed after-change-functions))))
            ;; The file changes on disk after the subtree, then a revert:
            ;; the revert of an indirect buffer reverts its base buffer.
            ;; Save first: the revert drops the unsaved ID of the heading.
            (with-current-buffer src (save-buffer))
            (with-temp-buffer
              (insert-file-contents org)
              (goto-char (point-max))
              (insert "* Third\n")
              (write-region nil nil org))
            (with-current-buffer ed
              (revert-buffer t t)
              (should (rary-text-test--editor-on-p ed "First"))
              (should (funcall narrowed ed))
              ;; The sync still runs from the editor.
              (goto-char (point-max))
              (insert "\nSynced line."))
            (rary-text-test--wait-for
             (lambda () (string-search "Synced line." (rary-node-text (rary-node "h")))))
            (should (string-search "Synced line." (rary-node-text (rary-node "h"))))
            (with-current-buffer ed
              (rary-text-edit-finish))
            (should-not (buffer-live-p ed))
            (should (string-search "Synced line.\n* Second" (with-temp-buffer
                                                               (insert-file-contents org)
                                                               (buffer-string))))))
      (when (buffer-live-p src)
        (with-current-buffer src (set-buffer-modified-p nil))
        (kill-buffer src))
      (delete-directory dir t))))

(ert-deftest rary-text-test-revert-keeps-the-heading ()
  (let* ((rary-text-edit-display 'window)
         (dir (make-temp-file "rary-text-test-" t))
         (org (expand-file-name "notes.org" dir))
         (text (lambda (ed) (with-current-buffer ed (buffer-string))))
         src)
    (write-region "* First\n:PROPERTIES:\n:ID: rary-test-first\n:END:\nBody.\n** Child\nChild text.\n* Second\nOther.\n* Third\nLast.\n"
                  nil org nil 'silent)
    (unwind-protect
        (rary-text-test--with-board
          (setq src (find-file-noselect org))
          (rary-text-add-ref-node "org-id" (with-current-buffer src (point-min-marker))
                                  :id "h" :title "First")
          (let ((ed (rary-text-edit "h"))
                (entry (rary-text-edit-entry (with-current-buffer src
                                               (save-excursion (goto-char (point-min))
                                                               (re-search-forward "^\\* Second")
                                                               (point-marker)))
                                             'window)))
            (should (equal (funcall text entry) "* Second\nOther."))
            ;; The subtree gets shorter on disk, and a new heading comes first.
            (write-region "* Zero\n* First renamed\n:PROPERTIES:\n:ID: rary-test-first\n:END:\nNew.\n* Second\nOther text.\n* Third\nLast.\n"
                          nil org nil 'silent)
            (with-current-buffer ed (revert-buffer t t))
            (should (equal (funcall text ed) "* First renamed\n:PROPERTIES:\n:ID: rary-test-first\n:END:\nNew."))
            ;; An entry editor without an ID finds its heading line again.
            (should (equal (funcall text entry) "* Second\nOther text."))
            (should (equal (with-current-buffer entry
                             (marker-position rary-text--edit-entry))
                           (with-current-buffer src (save-excursion (goto-char (point-min))
                                                                    (re-search-forward "^\\* Second")
                                                                    (line-beginning-position)))))
            ;; A revert from the source buffer works too.
            (write-region "* First renamed\n:PROPERTIES:\n:ID: rary-test-first\n:END:\nNew.\n** Kid\n* Second\nOther text.\n"
                          nil org nil 'silent)
            (with-current-buffer src (revert-buffer t t))
            (should (equal (funcall text ed) "* First renamed\n:PROPERTIES:\n:ID: rary-test-first\n:END:\nNew.\n** Kid"))
            (should (equal (funcall text entry) "* Second\nOther text.\n"))
            (dolist (b (list ed entry))
              (with-current-buffer b (rary-text-edit-abort)))))
      (when (buffer-live-p src)
        (with-current-buffer src (set-buffer-modified-p nil))
        (kill-buffer src))
      (delete-directory dir t))))

(ert-deftest rary-text-test-header-labels ()
  "`rary-text-edit-labels' gives the labels and the tooltips of the header."
  (with-temp-buffer
    (setq rary-text-edit-labels '(("Save" . "Enregistrer") ("Edit: " . "Section : ")
                                  ("Close the editor without a save" . "Fermer sans enregistrer")))
    (let ((head (rary-text--header "a")))
      (should (string-search "Enregistrer" head))
      (should-not (string-search "Save" head))
      (should (string-search "Section : a" head))
      (should (string-search "Cancel" head))
      (should (string-prefix-p "Fermer sans enregistrer"
                               (get-text-property (string-search "Cancel" head) 'help-echo head))))))

(provide 'rary-text-test)
;;; rary-text-test.el ends here
