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
;; The export uses the theme of the board.  Links in the card text are
;; not links in the files.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'rary)

(declare-function rary-core-export "rary-core" (board path format x y w h scale))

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
(the entries and the one shown), #side p (the help text) and #view
(the area of the board, whose background is the board's).  It must
not load anything from the network for the file to stay
self-contained."
  :type '(choice (const :tag "None" nil)
                 (string :tag "CSS")
                 (function :tag "Function returning CSS"))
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
#side p { margin: 16px 16px 0; color: #777; font-size: 12px; line-height: 1.4; }
#view { flex: 1; position: relative; cursor: grab; touch-action: none; }
#view.drag { cursor: grabbing; }
#board { position: absolute; inset: 0; width: 100%%; height: 100%%; }
</style>
%s</head>
<body>
<nav id=\"side\"></nav>
<div id=\"view\">
"
  "Start of the HTML viewer, before the SVG: the title, the background and
the style of `rary-export-html-style'.")

(defconst rary-export--html-tail "
</div>
<script>
(function () {
  var title = %s, frames = %s;
  var svg = document.getElementById('board'), view = document.getElementById('view');
  var side = document.getElementById('side');
  var W = svg.viewBox.baseVal.width, H = svg.viewBox.baseVal.height;
  svg.removeAttribute('width'); svg.removeAttribute('height');
  svg.setAttribute('preserveAspectRatio', 'xMidYMid meet');
  var vb = {x: 0, y: 0, w: W, h: H};
  function apply() { svg.setAttribute('viewBox', vb.x + ' ' + vb.y + ' ' + vb.w + ' ' + vb.h); }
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
  function link(text, box) {
    var a = document.createElement('a'); a.textContent = text;
    a.onclick = function () { links.forEach(function (l) { l.classList.remove('on'); }); a.classList.add('on'); show(box.x, box.y, box.w, box.h); };
    side.appendChild(a); links.push(a); return a;
  }
  var whole = link('Whole board', {x: 0, y: 0, w: W, h: H});
  frames.forEach(function (f) { link(f.title, f); });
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
  "Write FILE, an HTML viewer of SVG-FILE with FRAMES and TITLE."
  (let ((svg (with-temp-buffer
               (insert-file-contents svg-file)
               (goto-char (point-min))
               (when (looking-at "<\\?xml[^>]*>\n?")
                 (replace-match ""))
               (when (re-search-forward "<svg " nil t)
                 (replace-match "<svg id=\"board\" "))
               (buffer-string)))
        (background (format "#%06x" (aref (rary--look-theme) 0)))
        (style (rary-export--style)))
    (with-temp-file file
      (insert (format rary-export--html-head (rary-export--escape title) background
                      (if style (format "<style>\n%s\n</style>\n" style) "")))
      (insert svg)
      (insert (format rary-export--html-tail (json-encode title)
                      (json-encode (vconcat frames)))))))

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
