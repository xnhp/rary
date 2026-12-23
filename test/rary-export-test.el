;;; rary-export-test.el --- Tests for rary-export  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run with `make test'.

;;; Code:

(require 'ert)
(require 'rary)
(require 'rary-group)
(require 'rary-export)

(defun rary-export-test--png-size (file)
  "Return the size (W . H) in the header of the PNG FILE."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file nil 16 24)
    (let ((b (append (buffer-string) nil)))
      (cl-flet ((int (l) (seq-reduce (lambda (acc x) (+ (* acc 256) x)) l 0)))
        (cons (int (seq-take b 4)) (int (seq-drop b 4)))))))

(ert-deftest rary-export-frames-writes-board-frames-and-html ()
  "The board and each frame get a PNG and an SVG of their box, and the HTML lists the frames."
  (let ((buf (rary-board-create "*rary-export-test*"))
        (dir (make-temp-file "rary-export" t))
        (rary-export-margin 10))
    (unwind-protect
        (with-current-buffer buf
          (let ((a (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50 :title "A"))
                (b (rary-add-node :id "b" :x 200 :y 0 :w 100 :h 50 :title "B")))
            (rary-add-edge a b :label "to b")
            (rary-group (list a) "Group <A>")
            (let ((files (mapcar #'file-name-nondirectory (rary-export-frames dir 2))))
              (should (equal (sort files #'string<)
                             (sort (list "board.png" "board.svg" "board.html"
                                         (concat "frame-1-group-a.png") "frame-1-group-a.svg")
                                   #'string<)))
              ;; The PNG has 2 pixels per world unit of the box with its margin.
              (let ((box (rary-export--box (rary-nodes))))
                (should (equal (rary-export-test--png-size (expand-file-name "board.png" dir))
                               (cons (* 2 (nth 2 box)) (* 2 (nth 3 box))))))
              (with-temp-buffer
                (insert-file-contents (expand-file-name "board.html" dir))
                (should (search-forward "<svg id=\"board\"" nil t))
                (should (search-forward "\"title\":\"Group <A>\"" nil t))
                (should-not (search-forward "<?xml" nil t))))))
      (kill-buffer buf)
      (delete-directory dir t))))

(ert-deftest rary-export-html-shows-the-title-prefix ()
  "A frame with a title prefix has it in the list of the HTML viewer."
  (let ((buf (rary-board-create "*rary-export-test*"))
        (dir (make-temp-file "rary-export" t)))
    (unwind-protect
        (with-current-buffer buf
          (rary-add-node :id "f" :kind 'frame :w 200 :h 100 :title "Disposal" :title-prefix "silver-crow")
          (rary-add-node :id "g" :kind 'frame :y 300 :w 200 :h 100 :title "Plain")
          (rary-export-frames dir 1)
          (should (file-exists-p (expand-file-name "frame-1-disposal.png" dir)))
          (with-temp-buffer
            (insert-file-contents (expand-file-name "board.html" dir))
            (should (search-forward "{\"title\":\"Disposal\",\"prefix\":\"silver-crow\"" nil t))
            (should (search-forward "{\"title\":\"Plain\",\"prefix\":null" nil t))
            (should (search-forward "link(f.title, f, f.prefix)" nil t))))
      (kill-buffer buf)
      (delete-directory dir t))))

(ert-deftest rary-export-box-checks-the-format ()
  "An unknown format is an error of the module."
  (let ((buf (rary-board-create "*rary-export-test*")))
    (unwind-protect
        (with-current-buffer buf
          (should-error (rary-export-box "/tmp/x.gif" 'gif '(0 0 10 10))))
      (kill-buffer buf))))

(ert-deftest rary-export-html-style-goes-into-the-head ()
  "The CSS of `rary-export-html-style', a string or a function called in
the board buffer, follows the viewer's own style in the head; a closing
style tag in it does not end the element."
  (let ((buf (rary-board-create "*rary-export-test*"))
        (dir (make-temp-file "rary-export" t)))
    (unwind-protect
        (with-current-buffer buf
          (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50 :title "A")
          (cl-flet ((head (style)
                      (let ((rary-export-html-style style))
                        (rary-export-frames dir 1)
                        (with-temp-buffer
                          (insert-file-contents (expand-file-name "board.html" dir))
                          (buffer-substring (point-min) (search-forward "</head>"))))))
            (should-not (string-match-p "#side { color: red" (head nil)))
            (let ((head (head "#side { color: red; }")))
              (should (string-match-p "</style>\n<style>\n#side { color: red; }\n</style>\n</head>" head)))
            (let ((head (head (lambda () (format "/* %s */ a { content: \"</style>\" }" (buffer-name))))))
              (should (string-match-p "/\\* \\*rary-export-test\\* \\*/" head))
              (should-not (string-match-p "\"</style>" head)))))
      (kill-buffer buf)
      (delete-directory dir t))))

(ert-deftest rary-export-html-head-goes-into-the-head ()
  "The HTML of `rary-export-html-head', a string or a function called in
the board buffer, ends the head, after the style."
  (let ((buf (rary-board-create "*rary-export-test*"))
        (dir (make-temp-file "rary-export" t)))
    (unwind-protect
        (with-current-buffer buf
          (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50 :title "A")
          (let ((rary-export-html-style "#side { color: red; }")
                (rary-export-html-head (lambda () (format "<script>/* %s */</script>\n" (buffer-name)))))
            (rary-export-frames dir 1))
          (with-temp-buffer
            (insert-file-contents (expand-file-name "board.html" dir))
            (should (search-forward (concat "#side { color: red; }\n</style>\n"
                                            "<script>/* *rary-export-test* */</script>\n</head>")
                                    nil t))))
      (kill-buffer buf)
      (delete-directory dir t))))

(ert-deftest rary-export-html-themes-hold-an-svg-per-theme ()
  "With `rary-export-html-themes', board.html holds the board once per
theme, drawn in it, the ids of each starting with its name and all but
the first hidden, and the page script can switch them.  board.svg and
the board itself keep the board's theme."
  (let ((buf (rary-board-create "*rary-export-test*"))
        (dir (make-temp-file "rary-export" t))
        (light (rary-theme-from-colors "#fafafa" "#202020" "#808080" "#c0d0e0" "Sans 10"))
        (dark (rary-theme-from-colors "#101010" "#e0e0e0" "#808080" "#304050" "Sans 10")))
    (unwind-protect
        (with-current-buffer buf
          (let ((a (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 50 :title "A"))
                (b (rary-add-node :id "b" :x 200 :y 0 :w 100 :h 50 :title "B")))
            (rary-add-edge a b :label "to b"))
          (rary-export-frames dir 1)
          (let ((plain (with-temp-buffer
                         (insert-file-contents (expand-file-name "board.svg" dir))
                         (buffer-string))))
            (let ((rary-export-html-themes `(("paper" . ,light) ("night" . ,(lambda () dark)))))
              (rary-export-frames dir 1))
            (should (equal (with-temp-buffer
                             (insert-file-contents (expand-file-name "board.svg" dir))
                             (buffer-string))
                           plain))
            ;; The board is back in its theme: a new export draws as before.
            (let ((again (expand-file-name "again.svg" dir)))
              (rary-export-box again 'svg (rary-export--box (rary-nodes)))
              (should (equal (with-temp-buffer (insert-file-contents again) (buffer-string)) plain))))
          (with-temp-buffer
            (insert-file-contents (expand-file-name "board.html" dir))
            (let ((html (buffer-string)))
              (should (string-match-p "body { display: flex; background: #fafafa; }" html))
              (should (string-match-p (concat "<svg id=\"board-paper\" class=\"rary-board\" data-theme=\"paper\""
                                              " data-background=\"#fafafa\" ")
                                      html))
              (should (string-match-p (concat "<svg id=\"board-night\" class=\"rary-board\" data-theme=\"night\""
                                              " data-background=\"#101010\" hidden ")
                                      html))
              (should (= 2 (1- (length (split-string html "<svg ")))))
              ;; Every id is a theme's, and each reference points into the same theme.
              (let ((start (string-search "<svg " html))
                    (end (string-search "</div>\n<script>" html)))
                (while (and (string-match "[[:space:]]id=\"\\([^\"]+\\)\"" html start)
                            (< (match-beginning 0) end))
                  (should (string-match-p "\\`\\(board-\\)?\\(paper\\|night\\)\\(-\\|\\'\\)" (match-string 1 html)))
                  (setq start (match-end 0))))
              (should (string-match-p "href=\"#paper-" html))
              (should (string-match-p "href=\"#night-" html))
              (should-not (string-match-p "href=\"#[^pn]\\|url(#[^pn]" html))
              (should (string-match-p "setTheme: function (name)" html))))
          (let ((rary-export-html-themes '(("no good" . [0 0 0 0 0 0 0 "Sans 10"]))))
            (should-error (rary-export-frames dir 1) :type 'user-error)))
      (kill-buffer buf)
      (delete-directory dir t))))

(ert-deftest rary-theme-from-colors-derives-the-vector ()
  "The theme vector keeps the four colors given and moves the fill away
from the background, lighter on a dark one and darker on a light one."
  (let ((dark (rary-theme-from-colors "#202020" "#e0e0e0" "#808080" "#304050" "Sans 12"))
        (light (rary-theme-from-colors "#f8f8f8" "#202020" "#808080" "#c0d0e0" "Sans 12")))
    (should (= (aref dark 0) #x202020))
    (should (= (aref dark 3) #xe0e0e0))
    (should (= (aref dark 5) #x808080))
    (should (equal (aref dark 7) "Sans 12"))
    (should (> (aref dark 1) (aref dark 0)))
    (should (< (aref light 1) (aref light 0)))))

(provide 'rary-export-test)

;;; rary-export-test.el ends here
