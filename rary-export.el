;;; rary-export.el --- Export a rary board as PNG, SVG and an HTML viewer  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Export the board of the current buffer for people without Emacs.
;; The module draws the board without its UI (no background pattern,
;; selection, hover, minimap, toolbar, panel): see `rary-core-export'.
;;
;; - `rary-export-box' writes a world box to a PNG or an SVG file.
;; - `rary-export-frames' writes the whole board and each frame
;;   (node of kind `frame') to a PNG and an SVG file, and the whole
;;   board to a single HTML file: the inline SVG, pan and zoom with the
;;   mouse, and a list of the frames to jump to.
;;
;; The export uses the theme of the board.  The viewer can also hold the
;; board in several themes to switch between on the page
;; (`rary-export-html-themes'); a client can add CSS and scripts to its
;; head (`rary-export-html-style', `rary-export-html-head').  Links in
;; the card text are not links in the files.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'rary)

(declare-function rary-core-export "rary-core" (board path format x y w h scale))
(declare-function rary-core-set-theme "rary-core" (board theme))

(defcustom rary-export-margin 32
  "Space around the exported box, in world units."
  :type 'number
  :group 'rary)

(defcustom rary-export-scale 2
  "Pixels per world unit of an exported PNG."
  :type 'number
  :group 'rary)

(defcustom rary-export-html-style nil
  "Extra CSS for the head of the HTML viewer of `rary-export-frames'.
Nil adds nothing.  A string is inserted as is, a function is called
with no arguments in the board buffer and returns the string or nil;
it may look at the board, for example `rary-dark-p'.  The CSS goes into
a style element after the viewer's own, so its rules win over those
with the same selectors: html and body (the page and its font), #side
(the list of frames), #side h1 (the title), #side a and #side a.on
(the entries and the one shown), #side a .prefix (the bold title
prefix of a frame, see `rary-node'), #side a .after-prefix (the dimmed
title after it), #side p (the help text) and #view
(the area of the board, whose background is the board's).  It must
not load anything from the network for the file to stay
self-contained."
  :type '(choice (const :tag "None" nil)
                 (string :tag "CSS")
                 (function :tag "Function returning CSS"))
  :group 'rary)

(defcustom rary-export-html-head nil
  "Extra HTML for the head of the HTML viewer of `rary-export-frames'.
Nil adds nothing.  A string is inserted as is, a function is called
with no arguments in the board buffer and returns the string or nil.
It goes at the end of the head, after the style of
`rary-export-html-style': for example a script that calls
`rary.setTheme' (see `rary-export-html-themes') when the reader picks
a light or dark page.  The viewer's own script runs at the end of the
body, so the object `rary' is there when the page has loaded
\(DOMContentLoaded).  It must not load anything from the network for
the file to stay self-contained."
  :type '(choice (const :tag "None" nil)
                 (string :tag "HTML")
                 (function :tag "Function returning HTML"))
  :group 'rary)

(defcustom rary-export-html-themes nil
  "Themes the HTML viewer of `rary-export-frames' can show the board in.
Nil (the default): the viewer has the board in its own look, as
board.svg.  Else a list of (NAME . THEME): NAME a string of letters,
digits and hyphens, THEME a theme vector (see `rary-theme') or a
function called with no arguments in the board buffer that returns
one.  The viewer then holds one SVG of the board per theme, drawn in
that theme (with the color of `rary-set-background' in its tone for
the theme), and shows the first.  On the page,
`rary.setTheme(NAME)' shows another, `rary.theme()' gives the one
shown and `rary.themes' all names; a change sends the event
`rary-theme' to the document, its detail the name.  The ids in each
SVG start with its NAME, so the SVGs don't share them.  Each theme
adds an SVG of the board's size to the file.  board.svg and the PNG
files keep the board's own look."
  :type '(choice (const :tag "The board's look" nil)
                 (alist :key-type (string :tag "Name")
                        :value-type (choice (sexp :tag "Theme vector")
                                            (function :tag "Function returning one"))))
  :group 'rary)

(defconst rary-export--frame-title 40
  "Height above a frame that its title takes, in world units.
Four times PAD in src/render.rs.")

(defun rary-export--node-box (node)
  "Return the world box (X0 Y0 X1 Y1) of NODE with its frame title."
  (let ((x (rary-node-x node)) (y (rary-node-y node)))
    (list x
          (if (eq (rary-node-kind node) 'frame) (- y rary-export--frame-title) y)
          (+ x (rary-node-w node))
          (+ y (rary-node-h node)))))

(defun rary-export--box (nodes)
  "Return the world box (X Y W H) of NODES with `rary-export-margin'."
  (let ((boxes (mapcar #'rary-export--node-box nodes))
        (m rary-export-margin))
    (unless boxes
      (user-error "No nodes to export"))
    (let ((x0 (apply #'min (mapcar #'car boxes)))
          (y0 (apply #'min (mapcar #'cadr boxes)))
          (x1 (apply #'max (mapcar #'caddr boxes)))
          (y1 (apply #'max (mapcar #'cadddr boxes))))
      (list (- x0 m) (- y0 m) (+ (- x1 x0) (* 2 m)) (+ (- y1 y0) (* 2 m))))))

(defun rary-export-box (file format box &optional scale)
  "Write the world BOX (X Y W H) of the current board to FILE.
FORMAT is `png' or `svg'.  SCALE is the pixels per world unit of a
PNG, default `rary-export-scale'.  Return the image size (W . H)."
  (rary--check)
  (pcase-let ((`(,x ,y ,w ,h) box))
    (rary-core-export rary--board (expand-file-name file) (symbol-name format)
                      x y w h (float (or scale rary-export-scale)))))

(defun rary-export--slug (title)
  "Return TITLE as a short file name part."
  (let ((s (downcase (replace-regexp-in-string "[^[:alnum:]]+" "-" (or title "")))))
    (setq s (string-trim s "-+" "-+"))
    (if (> (length s) 40) (string-trim-right (substring s 0 40) "-+") s)))

(defun rary-export--frames ()
  "Return the frame nodes of the current board, top to bottom, left to right."
  (sort (seq-filter (lambda (n) (eq (rary-node-kind n) 'frame)) (rary-nodes))
        (lambda (a b)
          (if (= (rary-node-y a) (rary-node-y b))
              (< (rary-node-x a) (rary-node-x b))
            (< (rary-node-y a) (rary-node-y b))))))

;;;###autoload
(defun rary-export-frames (dir &optional scale)
  "Export the current board and each of its frames to DIR.
Write board.png, board.svg, frame-N-TITLE.png and .svg for each frame,
and board.html, a single file with the board's SVG, pan and zoom and a
list of the frames.  SCALE is the pixels per world unit of the PNG
files, default `rary-export-scale'.  Return the list of files written."
  (interactive
   (list (read-directory-name "Export to directory: ")
         (read-number "PNG scale: " rary-export-scale)))
  (rary--check)
  (make-directory dir t)
  (let* ((scale (or scale rary-export-scale))
         (board (rary-export--box (rary-nodes)))
         (files nil)
         (frames nil)
         (n 0))
    (cl-flet ((both (name box)
                (dolist (fmt '(png svg))
                  (let ((f (expand-file-name (format "%s.%s" name fmt) dir)))
                    (rary-export-box f fmt box scale)
                    (push f files)))))
      (both "board" board)
      (dolist (fr (rary-export--frames))
        (let* ((box (rary-export--box (list fr)))
               (name (format "frame-%d-%s" (cl-incf n) (rary-export--slug (rary-node-title fr)))))
          (both name box)
          ;; The box in the units of board.svg.
          (push `((title . ,(or (rary-node-title fr) name))
                  (prefix . ,(rary-node-title-prefix fr))
                  (x . ,(- (nth 0 box) (nth 0 board)))
                  (y . ,(- (nth 1 box) (nth 1 board)))
                  (w . ,(nth 2 box))
                  (h . ,(nth 3 box)))
                frames))))
    (let ((html (expand-file-name "board.html" dir)))
      (rary-export--html html (expand-file-name "board.svg" dir) (nreverse frames)
                         (or (and buffer-file-name (file-name-base buffer-file-name))
                             (buffer-name)))
      (push html files))
    (setq files (nreverse files))
    (when (called-interactively-p 'interactive)
      (message "Wrote %d files to %s" (length files) dir))
    files))

(defconst rary-export--html-head "<!DOCTYPE html>
<html lang=\"en\">
<head>
<meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<title>%s</title>
<style>
html, body { margin: 0; height: 100%%; overflow: hidden; font: 14px system-ui, sans-serif; }
body { display: flex; background: %s; }
#side { width: 240px; flex: none; overflow-y: auto; background: #fff; border-right: 1px solid #ddd; padding: 12px 0; box-sizing: border-box; }
#side h1 { font-size: 14px; margin: 0 16px 8px; color: #333; }
#side a { display: block; padding: 6px 16px; color: #2563eb; text-decoration: none; cursor: pointer; line-height: 1.3; }
#side a:hover, #side a.on { background: #eff6ff; }
#side a .prefix { font-weight: bold; }
#side a .after-prefix { opacity: 0.55; }
#side p { margin: 16px 16px 0; color: #777; font-size: 12px; line-height: 1.4; }
#view { flex: 1; position: relative; cursor: grab; touch-action: none; }
#view.drag { cursor: grabbing; }
.rary-board { position: absolute; inset: 0; width: 100%%; height: 100%%; }
.rary-board[hidden] { display: none; }
</style>
%s</head>
<body>
<nav id=\"side\"></nav>
<div id=\"view\">
"
  "Start of the HTML viewer, before the SVG: the title, the background and
the head of `rary-export-html-style' and `rary-export-html-head'.")

(defconst rary-export--html-tail "
</div>
<script>
(function () {
  var title = %s, frames = %s;
  var svgs = Array.prototype.slice.call(document.querySelectorAll('svg.rary-board'));
  var svg = svgs[0], view = document.getElementById('view');
  var side = document.getElementById('side');
  var W = svg.viewBox.baseVal.width, H = svg.viewBox.baseVal.height;
  svgs.forEach(function (s) {
    s.removeAttribute('width'); s.removeAttribute('height');
    s.setAttribute('preserveAspectRatio', 'xMidYMid meet');
  });
  var vb = {x: 0, y: 0, w: W, h: H};
  function apply() {
    var v = vb.x + ' ' + vb.y + ' ' + vb.w + ' ' + vb.h;
    svgs.forEach(function (s) { s.setAttribute('viewBox', v); });
  }
  // One SVG per theme of rary-export-html-themes, the first shown.
  var shown = svg.getAttribute('data-theme');
  window.rary = {
    themes: svgs.map(function (s) { return s.getAttribute('data-theme'); }).filter(Boolean),
    theme: function () { return shown; },
    setTheme: function (name) {
      var next = svgs.filter(function (s) { return s.getAttribute('data-theme') === name; })[0];
      if (!next || name === shown) return;
      svgs.forEach(function (s) { if (s === next) s.removeAttribute('hidden'); else s.setAttribute('hidden', ''); });
      document.body.style.background = next.getAttribute('data-background');
      shown = name;
      document.dispatchEvent(new CustomEvent('rary-theme', {detail: name}));
    }
  };
  // The visible box keeps the aspect of the view, so that a pixel is square.
  function show(x, y, w, h, nopad) {
    var r = view.clientWidth / view.clientHeight, pad = nopad ? 0 : 0.02 * Math.max(w, h);
    x -= pad; y -= pad; w += 2 * pad; h += 2 * pad;
    if (w / h < r) { var nw = h * r; x -= (nw - w) / 2; w = nw; }
    else { var nh = w / r; y -= (nh - h) / 2; h = nh; }
    vb = {x: x, y: y, w: w, h: h}; apply();
  }
  // Board units per screen pixel.
  function unit() { return vb.w / view.clientWidth; }
  view.addEventListener('wheel', function (e) {
    e.preventDefault();
    var k = Math.exp((e.deltaMode ? e.deltaY * 16 : e.deltaY) * 0.0015);
    var nw = Math.min(Math.max(vb.w * k, 50), W * 20); k = nw / vb.w;
    var r = view.getBoundingClientRect(), u = unit();
    var px = vb.x + (e.clientX - r.left) * u, py = vb.y + (e.clientY - r.top) * u;
    vb = {x: px - (px - vb.x) * k, y: py - (py - vb.y) * k, w: vb.w * k, h: vb.h * k}; apply();
  }, {passive: false});
  var drag = null;
  view.addEventListener('pointerdown', function (e) {
    drag = {x: e.clientX, y: e.clientY}; view.setPointerCapture(e.pointerId); view.classList.add('drag');
  });
  view.addEventListener('pointermove', function (e) {
    if (!drag) return;
    var u = unit();
    vb.x -= (e.clientX - drag.x) * u; vb.y -= (e.clientY - drag.y) * u;
    drag = {x: e.clientX, y: e.clientY}; apply();
  });
  function end() { drag = null; view.classList.remove('drag'); }
  view.addEventListener('pointerup', end); view.addEventListener('pointercancel', end);
  var h1 = document.createElement('h1'); h1.textContent = title; side.appendChild(h1);
  var links = [];
  function link(text, box, prefix) {
    var a = document.createElement('a');
    if (prefix) {
      var s = document.createElement('span'); s.className = 'prefix'; s.textContent = prefix;
      var t = document.createElement('span'); t.className = 'after-prefix'; t.textContent = text;
      a.appendChild(s); a.appendChild(document.createTextNode(' ')); a.appendChild(t);
    } else {
      a.appendChild(document.createTextNode(text));
    }
    a.onclick = function () { links.forEach(function (l) { l.classList.remove('on'); }); a.classList.add('on'); show(box.x, box.y, box.w, box.h); };
    side.appendChild(a); links.push(a); return a;
  }
  var whole = link('Whole board', {x: 0, y: 0, w: W, h: H});
  frames.forEach(function (f) { link(f.title, f, f.prefix); });
  var p = document.createElement('p');
  p.textContent = 'Wheel: zoom. Drag: move. 0: whole board.';
  side.appendChild(p);
  document.addEventListener('keydown', function (e) { if (e.key === '0') whole.onclick(); });
  window.addEventListener('resize', function () { show(vb.x, vb.y, vb.w, vb.h, true); });
  whole.onclick();
})();
</script>
</body>
</html>
"
  "End of the HTML viewer, after the SVG: the title and the frames as JSON.")

(defun rary-export--html (file svg-file frames title)
  "Write FILE, an HTML viewer of SVG-FILE with FRAMES and TITLE.
With `rary-export-html-themes', the viewer holds an SVG per theme in
place of SVG-FILE, of the same box."
  (let* ((themes (rary-export--themes))
         (svgs (if themes
                   (rary-export--theme-svgs themes (rary-export--box (rary-nodes)))
                 (list (list nil (aref (rary--look-theme) 0)
                             (rary-export--svg-text svg-file nil)))))
         ;; Called in the board buffer.
         (style (rary-export--style))
         (head (concat (if style (format "<style>\n%s\n</style>\n" style) "")
                       (rary-export--head))))
    (with-temp-file file
      (insert (format rary-export--html-head (rary-export--escape title)
                      (format "#%06x" (nth 1 (car svgs))) head))
      (let ((first t))
        (pcase-dolist (`(,name ,background ,text) svgs)
          (insert (rary-export--svg-open text name background (not first)))
          (setq first nil)))
      (insert (format rary-export--html-tail (json-encode title)
                      (json-encode (vconcat frames)))))))

(defun rary-export--svg-text (svg-file prefix)
  "Return the text of SVG-FILE without its XML declaration, its ids
starting with PREFIX and a hyphen when PREFIX is non-nil."
  (with-temp-buffer
    (insert-file-contents svg-file)
    (goto-char (point-min))
    (when (looking-at "<\\?xml[^>]*>\n?")
      (replace-match ""))
    (when prefix
      (goto-char (point-min))
      (while (re-search-forward
              "\\([[:space:]]id=\"\\|href=\"#\\|url(#\\)\\([^\")]+\\)" nil t)
        (replace-match (concat "\\1" prefix "-\\2") t)))
    (buffer-string)))

(defun rary-export--svg-open (text name background hidden)
  "Return the SVG TEXT with the attributes of the viewer on its root:
the class rary-board, the id board (board-NAME for a theme NAME), the
theme NAME and its BACKGROUND, an integer #xRRGGBB, and hidden when
HIDDEN is non-nil."
  (if (string-match "<svg " text)
      (replace-match
       (concat "<svg id=\"board" (if name (concat "-" name) "") "\" class=\"rary-board\""
               (if name (format " data-theme=\"%s\" data-background=\"#%06x\"" name background) "")
               (if hidden " hidden" "")
               " ")
       t t text)
    text))

(defun rary-export--themes ()
  "Return `rary-export-html-themes' as a list of (NAME . VECTOR).
A name other than letters, digits and hyphens is an error."
  (mapcar (lambda (entry)
            (let ((name (car entry)) (theme (cdr entry)))
              (unless (and (stringp name) (string-match-p "\\`[[:alnum:]-]+\\'" name))
                (user-error "Not a theme name of letters, digits and hyphens: %S" name))
              (cons name (if (functionp theme) (funcall theme) theme))))
          rary-export-html-themes))

(defun rary-export--theme-svgs (themes box)
  "Return a list of (NAME BACKGROUND TEXT), the SVG TEXT of the world BOX
drawn in each theme of THEMES, a list of (NAME . VECTOR), with the ids
of each starting with NAME.  The board keeps its theme."
  (let ((tmp (make-temp-file "rary-export" nil ".svg")))
    (unwind-protect
        (mapcar (pcase-lambda (`(,name . ,vector))
                  (let ((v (copy-sequence vector)))
                    (when rary--background-color
                      (aset v 0 (rary--background-tone rary--background-color (rary-dark-p v))))
                    (rary-core-set-theme rary--board v)
                    (rary-export-box tmp 'svg box)
                    (list name (aref v 0) (rary-export--svg-text tmp name))))
                themes)
      (rary-core-set-theme rary--board (rary--look-theme))
      (delete-file tmp))))

(defun rary-export--head ()
  "Return the HTML of `rary-export-html-head' for the current board, or nil."
  (let ((html (if (functionp rary-export-html-head)
                  (funcall rary-export-html-head)
                rary-export-html-head)))
    (and html (not (string-empty-p html)) html)))

(defun rary-export--style ()
  "Return the CSS of `rary-export-html-style' for the current board, or nil."
  (let ((css (if (functionp rary-export-html-style)
                 (funcall rary-export-html-style)
               rary-export-html-style)))
    (when (and css (not (string-empty-p css)))
      ;; The CSS must not end the style element early.
      (replace-regexp-in-string "</\\(style\\)" "<\\\\/\\1" css t))))

(defun rary-export--escape (s)
  "Return S with the HTML special characters as entities."
  (replace-regexp-in-string
   "[&<>\"]" (lambda (c) (pcase c ("&" "&amp;") ("<" "&lt;") (">" "&gt;") (_ "&quot;")))
   s t t))

(provide 'rary-export)

;;; rary-export.el ends here
