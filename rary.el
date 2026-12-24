;;; rary.el --- Node canvas boards drawn by a Rust module  -*- lexical-binding: t; -*-

;; Author: Donovan Ratefison
;; Version: 0.3.1
;; Package-Requires: ((emacs "32"))
;; Keywords: outlines, hypermedia
;; URL: https://github.com/donovan-ratefison/rary
;; SPDX-License-Identifier: GPL-3.0-or-later

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.  See the file LICENSE.

;;; Commentary:

;; Emacs 32 only.  A board is a buffer in `rary-mode'.  The Elisp side
;; owns the model: nodes, edges, selection and view.  The dynamic
;; module `rary-core' keeps a copy of the scene, draws it into a canvas
;; image and answers geometry questions (docs/module-api.md).  The ELK
;; layouts of rary-elk.el are in a second module, `rary-elk-core'.
;;
;; A mutation updates the model and the module, and schedules one
;; redraw with a zero-delay timer.  `rary-redraw' draws at once.
;;
;; Entry points: `rary-board-create', `rary-demo' and `rary-bench'.

;;; Code:

(require 'cl-lib)
(require 'color)
(require 'rary-motion)

;;; Module

(defconst rary--directory
  (file-name-directory (or load-file-name buffer-file-name default-directory))
  "Directory of the rary package.  `rary-build-module' builds the module there.")

(defvar rary--module-error
  (condition-case err
      (progn (require 'rary-core) nil)
    (file-missing "it is not built")
    (error (error-message-string err)))
  "Nil when the module `rary-core' is loaded, else the reason why not.")

(defun rary--file-hash (file)
  "Return the SHA-256 checksum of the content of FILE."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (secure-hash 'sha256 (current-buffer))))

(defun rary--feature-file-hash (feature)
  "Return the SHA-256 checksum of the file that provided FEATURE, or nil."
  (when-let* ((file (cl-loop for (file . items) in load-history
                             when (and (stringp file) (member `(provide . ,feature) items))
                             return file)))
    (ignore-errors (rary--file-hash file))))

(defvar rary--module-hash
  (unless rary--module-error
    (rary--feature-file-hash 'rary-core))
  "SHA-256 checksum of the module library that is loaded now, or nil.
`rary-reload-module' compares a library with it.")

(defconst rary--elk-module "rary-elk-core"
  "Name of the second module, with the ELK layouts of rary-elk.el.
It is the feature that the module provides and the base name of its
file in the package directory.  rary-elk.el loads it on first use, so
rary-core builds, links and loads without the large ELK crate.")

(defvar rary--elk-module-hash nil
  "SHA-256 checksum of the ELK module library that is loaded now, or nil.
`rary-reload-module' compares a library with it.")

(declare-function rary-core-board-create "rary-core" ())
(declare-function rary-core-board-free "rary-core" (board))
(declare-function rary-core-set-nodes "rary-core" (board nodes))
(declare-function rary-core-set-exact-colors "rary-core" (board flag))
(declare-function rary-core-set-edges "rary-core" (board edges))
(declare-function rary-core-put-node "rary-core" (board node))
(declare-function rary-core-set-node-style "rary-core" (board id style))
(declare-function rary-core-remove-node "rary-core" (board id))
(declare-function rary-core-move-node "rary-core" (board id x y))
(declare-function rary-core-raise-node "rary-core" (board id))
(declare-function rary-core-put-edge "rary-core" (board edge))
(declare-function rary-core-remove-edge "rary-core" (board id))
(declare-function rary-core-set-selection "rary-core" (board node-ids edge-ids))
(declare-function rary-core-set-overlay "rary-core" (board rect line))
(declare-function rary-core-set-theme "rary-core" (board theme))
(declare-function rary-core-render "rary-core" (board canvas width height view-x view-y zoom))
(declare-function rary-core-render-partial "rary-core" (board canvas width height view-x view-y zoom))
(declare-function rary-core-set-dirty-overlay "rary-core" (board flag))
(declare-function rary-core-hit "rary-core" (board x y tolerance))
(declare-function rary-core-text-height "rary-core" (board id))
(declare-function rary-core-text-index-at "rary-core" (board id x y))
(declare-function rary-core-set-pixel-scale "rary-core" (board scale))
(declare-function rary-core-set-time "rary-core" (board seconds))
(declare-function rary-core-set-minimap "rary-core" (board flag))
(declare-function rary-core-minimap-hit "rary-core" (board px py))
(declare-function rary-core-set-node-opacity "rary-core" (board id alpha))
(declare-function rary-core-set-node-box "rary-core" (board id x y w h))
(declare-function rary-core-bounds "rary-core" (board))
(declare-function rary-core-set-node-image "rary-core" (board id file tint flip))
(declare-function rary-core-set-node-frames "rary-core" (board id files fps phase))
(declare-function rary-core-animated-visible-p "rary-core" (board))
(declare-function rary-core-set-backdrop "rary-core" (board rects))
(declare-function rary-core-set-hud "rary-core" (board items))
(declare-function rary-core-set-decor "rary-core" (board items))
(declare-function rary-core-set-popover "rary-core" (board popover))
(declare-function rary-core-set-popover-hover "rary-core" (board key))
(declare-function rary-core-set-caption-style "rary-core" (board style))
(declare-function rary-core-set-hud-style "rary-core" (board outline width))
(declare-function rary-core-set-image-label-style "rary-core" (board style))
(declare-function rary-core-set-text-min-px "rary-core" (board px))
(declare-function rary-core-layout-start "rary-core" (board nodes links params))
(declare-function rary-core-layout-step "rary-core" (board n))
(declare-function rary-core-layout-stop "rary-core" (board end))
(declare-function rary-core-set-edge-side "rary-core" (board id sides))
(declare-function rary-core-edge-ends "rary-core" (board from to sides))
(declare-function rary-core-set-link "rary-core" (board link))
(declare-function rary-core-set-flow-style "rary-core" (board style))
(declare-function rary-core-put-nodes "rary-core" (board nodes))
(declare-function rary-core-remove-nodes "rary-core" (board ids))
(declare-function rary-core-set-toolbar "rary-core" (board toolbar))
(declare-function rary-core-set-toolbar-hover "rary-core" (board key))
(declare-function rary-core-set-pattern "rary-core" (board pattern))
(declare-function rary-core-set-edge-color "rary-core" (board id color))
(declare-function rary-core-set-edge-fx "rary-core" (board id prop value))
(declare-function rary-fx-crossfade "rary-fx" ())
(declare-function rary-panel--element "rary-panel" (part n i))
(declare-function rary-toast--press "rary-panel" ())

(defun rary--require-module ()
  "Signal a `user-error' when Emacs or the module cannot draw a board."
  (unless (and (fboundp 'canvas-refresh) (image-type-available-p 'canvas))
    (user-error "rary needs Emacs 32 built with canvas support"))
  (when rary--module-error
    (user-error "Cannot load the rary-core module: %s.  Run M-x rary-build-module \
(it needs cargo) or M-x rary-install-module (it downloads a prebuilt module)"
                rary--module-error)))

;;;###autoload
(defun rary-build-module ()
  "Build the modules `rary-core' and `rary-elk-core' with cargo, then load them.
Run \"cargo build --release --workspace\" in the package directory
and show the output in a compilation buffer.  When the build succeeds,
copy the libraries to rary-core and rary-elk-core in the package
directory and load rary-core.  When a module is loaded already, reload
it with `rary-reload-module'.  rary-elk.el loads the ELK module
rary-elk-core on first use."
  (interactive)
  (unless (executable-find "cargo")
    (user-error "No cargo in the path.  Install Rust from https://rustup.rs and the \
system packages (Debian: libcairo2-dev libpango1.0-dev pkg-config)"))
  (let ((default-directory rary--directory))
    ;; `compile' would change `compile-command' and ask to save buffers.
    (with-current-buffer (compilation-start "cargo build --release --workspace")
      (add-hook 'compilation-finish-functions #'rary--build-finished nil t))))

(defun rary--build-finished (_buffer status)
  "Install and load the module when the build STATUS is a success."
  (if (not (string-prefix-p "finished" status))
      (message "The rary-core build failed; see the compilation buffer")
    (let ((dest (rary--install-module-file (rary--cargo-library))))
      (rary--reload-installed-elk
       (rary--install-module-file (rary--cargo-library "rary_elk_core") rary--elk-module))
      (if (featurep 'rary-core)
          (rary--reload-installed dest "Built")
        (load dest nil t)
        (setq rary--module-error nil
              rary--module-hash (rary--file-hash dest))
        (message "Built and loaded %s" dest)))))

(defun rary--cargo-library (&optional crate)
  "Return the file name of the library that cargo builds in the package directory.
CRATE is the library name of the crate: \"rary_core\" (the default) or
\"rary_elk_core\", the ELK module."
  (let ((default-directory rary--directory))
    (expand-file-name
     (concat "release/lib" (or crate "rary_core") (if (eq system-type 'darwin) ".dylib" ".so"))
     (or (getenv "CARGO_TARGET_DIR") "target"))))

(defun rary--default-library (crate name)
  "Return the library that cargo built for CRATE, else the module file NAME.
CRATE is as in `rary--cargo-library', NAME is the base name of the
module file in the package directory."
  (let ((built (rary--cargo-library crate)))
    (if (file-exists-p built)
        built
      (expand-file-name (concat name module-file-suffix) rary--directory))))

(defun rary--reload-installed (file verb)
  "Reload the module from FILE, just installed.  VERB starts the messages.
When the reload fails, tell to restart Emacs."
  (condition-case err
      (unless (rary-reload-module file)
        (message "%s %s; it is the module loaded now" verb file))
    (error
     (message "%s %s; cannot reload it (%s): restart Emacs to use it"
              verb file (error-message-string err)))))

(defun rary--reload-installed-elk (file)
  "Reload the ELK module from FILE, just installed, when it is loaded.
When the reload fails, tell to restart Emacs."
  (condition-case err
      (rary--reload-elk-module file)
    (error
     (message "Cannot reload the ELK module from %s (%s): restart Emacs to use it"
              file (error-message-string err)))))

(defun rary--install-module-file (file &optional name)
  "Copy the module library FILE to NAME in the package directory.
NAME defaults to rary-core.  Replace the old file in one step.  Return
the new file name."
  (let* ((dest (expand-file-name (concat (or name "rary-core") module-file-suffix)
                                 rary--directory))
         (tmp (concat dest ".tmp")))
    (copy-file file tmp t)
    (rename-file tmp dest t)
    dest))

(declare-function lm-version "lisp-mnt" (&optional file))

(defconst rary-version
  (progn (require 'lisp-mnt)
         (lm-version (expand-file-name "rary.el" rary--directory)))
  "Version of rary, from the Version header of rary.el.")

(defvar rary-module-release-url
  "https://github.com/donovan-ratefison/rary/releases/download/v%s/"
  "URL of the release files.  %s is the package version.")

(defun rary--download (url)
  "Return the content of URL as a unibyte string.
Signal a `user-error' when the download fails."
  (let ((buf (condition-case err (url-retrieve-synchronously url t t 60)
               (error (user-error "Cannot download %s: %s" url (error-message-string err))))))
    (unless buf
      (user-error "Cannot download %s" url))
    (unwind-protect
        (with-current-buffer buf
          (let ((status (bound-and-true-p url-http-response-status)))
            (when (and status (/= status 200))
              (user-error "Cannot download %s: HTTP status %s" url status)))
          ;; A file URL also starts with a header block.
          (goto-char (or (bound-and-true-p url-http-end-of-headers) (point-min)))
          (unless (re-search-forward "^\r?$" nil t)
            (user-error "Cannot download %s: no header block" url))
          (buffer-substring-no-properties (1+ (point)) (point-max)))
      (kill-buffer buf))))

;;;###autoload
(defun rary--download-module (module &optional optional)
  "Download the prebuilt MODULE of the package version and check it.
MODULE is rary-core or rary-elk-core.  Return the library as a unibyte
string.  Signal a `user-error' when the release has no such module or
the checksum does not match.  With OPTIONAL, return nil when the
release has no such module."
  (let* ((version rary-version)
         (name (format "%s-%s-linux-gnu.so" module
                       (car (split-string system-configuration "-"))))
         (url (concat (format rary-module-release-url version) name))
         (data (condition-case err
                   (rary--download url)
                 (user-error
                  (unless optional
                    (user-error "%s.  The release v%s has no module %s yet.  Run M-x rary-build-module"
                                (error-message-string err) version name)))))
         (sum (and data (car (split-string (rary--download (concat url ".sha256")))))))
    (when (and data (not (equal (secure-hash 'sha256 data) (downcase (or sum "")))))
      (user-error "The checksum of %s does not match.  The module is not installed" url))
    data))

;;;###autoload
(defun rary-install-module ()
  "Download the prebuilt modules for this platform, then load them.
Get the libraries of `rary-core' and of the ELK module `rary-elk-core'
and their SHA-256 checksums from the release of the package version at
`rary-module-release-url'.  Check the checksums, then install the
libraries in the package directory and load rary-core, or reload the
loaded modules with `rary-reload-module'.  rary-elk.el loads the ELK
module on first use.  A release without the ELK module (0.3.1 and older)
installs rary-core alone.  Only GNU/Linux has prebuilt modules.
`rary-build-module' builds the modules from the source."
  (interactive)
  (unless (eq system-type 'gnu/linux)
    (user-error "No prebuilt module for %s.  Run M-x rary-build-module" system-type))
  (require 'url)
  (let* ((data (rary--download-module "rary-core"))
         (elk (rary--download-module rary--elk-module t))
         (tmp (make-temp-file "rary-core" nil ".so")))
    (unwind-protect
        (let ((coding-system-for-write 'no-conversion)
              dest)
          (if (not elk)
              (message "The release v%s has no ELK module: run M-x rary-build-module for the ELK layouts"
                       rary-version)
            (write-region elk nil tmp nil 'silent)
            (rary--reload-installed-elk (rary--install-module-file tmp rary--elk-module)))
          (write-region data nil tmp nil 'silent)
          (setq dest (rary--install-module-file tmp))
          (if (featurep 'rary-core)
              (rary--reload-installed dest "Installed")
            (load dest nil t)
            (setq rary--module-error nil
                  rary--module-hash (rary--file-hash dest))
            (message "Installed and loaded %s" dest)))
      (delete-file tmp))))

;;; Keys held down

(declare-function rary-core-key-tracking-start "rary-core" ())
(declare-function rary-core-key-tracking-stop "rary-core" ())
(declare-function rary-core-keys-down "rary-core" ())

(defvar rary-key-tracking-p nil
  "Non-nil when rary follows the keys held down.
See `rary-key-tracking-start'.")

(defvar rary--key-clients 0
  "The count of clients of `rary-key-tracking-start'.")

(defun rary-key-tracking-start ()
  "Start to follow the keys held down, for `rary-keys-down'.
Emacs gives no key release to Lisp: a game reads the keys held down
here.  Each call adds a client.  `rary-key-tracking-stop' removes a
client, and the last client stops the tracking.  Only a frame of the
pure GTK interface (pgtk) can follow the keys.
Return non-nil when the tracking is on.  Else return nil and add no
client."
  ;; An X Emacs reads the X key events itself: GTK sees no key there.
  (when (and (eq window-system 'pgtk)
             (fboundp 'rary-core-key-tracking-start)
             (rary-core-key-tracking-start))
    (cl-incf rary--key-clients)
    (setq rary-key-tracking-p t)))

(defun rary-key-tracking-stop ()
  "Remove a client of `rary-key-tracking-start'.
The last client stops the tracking and empties the set of keys."
  (when (> rary--key-clients 0)
    (cl-decf rary--key-clients)
    (when (= rary--key-clients 0)
      (rary-core-key-tracking-stop)
      (setq rary-key-tracking-p nil))))

(defun rary-keys-down ()
  "Return the names of the keys held down now, a list of strings.
The order is not defined.  The names are GDK key names, with letters
in lower case: \"Right\", \"space\", \"f\", \"Control_L\".  When Emacs
loses the focus, the set is empty.  Return nil when the tracking is
off (see `rary-key-tracking-start')."
  (and rary-key-tracking-p (rary-core-keys-down)))

(defun rary-key-down-p (name)
  "Return non-nil when the key NAME is held down.
NAME is a GDK key name as in `rary-keys-down', for example \"Left\"."
  (member name (rary-keys-down)))

;;; Data

(cl-defstruct rary-node
  "A node of a board.
ID is a string.  X, Y, W and H are world units.  TITLE is plain text.
TEXT is the body source and FORMAT names its format (see
`rary-format-functions').  KIND is `card', `text', `frame', `image' or
`caption'.  A `caption' shows only its text, centered in its box with
no margin.  The pointer, the selection, the keyboard navigation, the
layout and the minimap skip it.
COLOR is an integer #xRRGGBB or nil for the theme: the text color of a
`caption'.  IMAGE is the
absolute file name of an SVG, PNG, JPEG or GIF file, or nil.  Only a node of kind
`image' draws its image, with its title below it.  TINT is a color or
nil: with a color, the image is filled with it.  FLIP non-nil draws a
horizontal mirror of the image.  FRAMES is a list of image files,
or nil: an `image' node with two or more frames shows them in turn,
FPS images per second (more than 0, at most 30, nil for 8), with the
clock offset PHASE in seconds (nil for 0), see `rary-ambient-fps'.
Without IMAGE, the first frame is the still image.  TINT and FLIP
apply to the frames.  DATA is a free plist for client applications;
the framework does not read it.  STYLE is nil or a plist that changes
the look of a `card' (see `rary--style-p' for the keys).  FOOTER is nil
or a one line string: a small dim text at the bottom of a `card' or a
`text' node, under the text.  A long footer ends with an ellipsis.
TITLE-PREFIX is nil or a one line string that a `card', a `text' node or
a `frame' shows before its title, on the same line, for example the
name under which the node is known elsewhere.  The prefix takes the
bold look of a title, and the title after it is in a dimmer color than
the body text, the regular weight and a smaller size, and wraps to a
second line, which ends with an ellipsis when it is too long.  The `image' and `caption'
nodes do not show it."
  id x y w h title text format kind color image tint flip data frames fps phase style footer
  title-prefix)

(cl-defstruct rary-edge
  "An edge of a board, from node FROM to node TO (IDs).
LABEL is plain text.  KIND is `arrow', `line', `dashed', `flow' (an
arrow with dashes that move from FROM to TO, see `rary-animate' and
`rary-flow-style') or `step' (an arrow on a rounded orthogonal path).
DATA is a free plist for client applications; the framework reads only
its keys :from-side, the side of FROM where the edge starts (\"left\",
\"right\", \"top\" or \"bottom\"), and :to-side, the side of TO
where it ends (the same names).  Without them, the edge uses the facing
sides.  With one of them, the other end takes its side that faces the
anchor of the given side.
COLOR is an integer #xRRGGBB or nil for the edge color of the theme.
A color with too little contrast on the board draws in a tone of
the same hue (see `rary-exact-colors')."
  id from to label kind data color)

;;; Options and hooks

(defgroup rary nil
  "Node canvas boards."
  :group 'applications)

(defcustom rary-theme-function #'rary-theme
  "Function that returns the theme vector for the module.
See `rary-theme' for the format."
  :type 'function)

(defcustom rary-text-face 'default
  "Face whose family and height the cards use for their title and text.
The body of a node with a title is at 0.9 of this size, the size of the
title after a title prefix.  Code (inline code, code blocks and tables)
is in the family of `rary-text-code-face', and live nodes stay in a
monospace font.  A client can set it in a board buffer, for example
\(setq-local rary-text-face \='variable-pitch).  A change draws the
board again with the new font.  The heights of the nodes do not
change: `rary-node-fit-height' gives the new height of a node."
  :type 'face)

(defvar rary-format-functions '((plain . rary-format-plain))
  "Alist (FORMAT . FUNCTION).
FUNCTION takes a node and returns its body as a Pango markup string.
A node with an unknown format uses `plain'.")

(defvar rary-change-functions nil
  "Functions called after each model change, with OP, TYPE and ID.
OP is `add', `update' or `delete'.  TYPE is `node' or `edge'.  For
`rary-add-nodes' and `rary-delete-nodes', OP is `add-many' or
`delete-many' and ID is the list of IDs.  See also
`rary-inhibit-change-hooks'.")

(defvar rary-inhibit-change-hooks nil
  "When non-nil, model changes do not run `rary-change-functions'.
Bind it around changes that no other package must see, for example a
game that moves a player node at each frame.  It applies to the node
and edge functions (add, update, move, raise and delete, one or many)
and to `rary-clear'.  The changes still draw and still record undo.
A node or an edge that goes then has no ghost of `rary-fx'.")

(defvar rary-selection-changed-hook nil
  "Normal hook run after the selection changes.")

(defvar rary-view-changed-hook nil
  "Normal hook run before a redraw when the view moved or zoomed.
A pan, a glide, a zoom and `rary-set-view' all run it, once per
frame.  `rary-view' gives the new view.  A change that the hook makes,
for example `rary-set-hud', draws in the same frame.")

(defvar-local rary--hooked-view nil
  "The view (X Y ZOOM) of the last run of `rary-view-changed-hook'.")

(defvar rary-node-activate-functions nil
  "Functions called with a node ID by the command `rary-activate'.")

(defvar rary-inhibit-undo nil
  "When non-nil, model changes are not recorded as undo steps.
Bind it around a change that does not come from the user, for example
a refresh from an external source.")

(defvar rary-node-click-functions nil
  "Functions called with ID, X and Y after a plain click on node ID.
X and Y are the world coordinates of the click.  The hook runs only
when node ID was already the single selected node before the click,
so the first click selects the node and the second click acts.")

(defvar rary-background-click-functions nil
  "Functions called with X and Y after a plain click on the background.
X and Y are the world coordinates of the click.  A plain click is a
press and a release of mouse-1 on an empty place of the board, without
a drag.  The hook runs after the click clears the selection.  A press
of the second click of a double click does not run it.")

(defvar rary-context-menu-functions nil
  "Functions that change the context menu of a board.
`rary-context-menu' calls each function with MENU, HIT, X and Y and
uses its value as the new menu.  MENU is a keymap, HIT is the element
under the pointer as `rary-hit' returns it (nil for the background,
and (edge ID) on a grab handle of the edge), X and Y are the world
point of the click.  A function adds items with `define-key' or
`define-key-after' and returns MENU.")

(defvar rary-rename-functions nil
  "Functions called with a node ID by the command `rary-rename'.
They run before the command reads the new title.  A function signals
a `user-error' to refuse the rename.")

(defvar rary-hover-functions nil
  "Functions called with HIT, PX and PY when the element under the pointer changes.
HIT is the new element as `rary-hit' returns it: (node ID PART),
\(edge ID), (edge ID END) on a grab handle of a selected edge,
\(popover ID KEY), (toolbar KEY), or an element of the
panel such as (panel banner) on its banner.  HIT is nil for the
background, the minimap and when the pointer is not on the canvas.  A
new PART of the same node is a change.  PX and PY are the canvas pixel
of the pointer, or nil when the pointer is not on the canvas.  The
functions run in the board buffer.  The board tracks the pointer only
when this hook is not empty or the board has a toolbar.  See `rary-hovered'.")

(defvar rary-popover-functions nil
  "Functions called with ID and KEY after a click on a popover button.
ID is the node ID of the popover and KEY the symbol of the button.
The click is a press and a release without a drag.  The functions
run in the board buffer, in the undo step of the click.  See
`rary-show-popover'.")

(defvar rary-toolbar-functions nil
  "Functions called with KEY after a click on a toolbar button.
KEY is the symbol of the button.  A button in the state `off' does
not run them.  The click is a press and a release without a drag.  The
functions run in the board buffer, in the undo step of the click.  See
`rary-set-toolbar'.")

(defvar rary-board-title-functions nil
  "Functions called with the mouse EVENT after a click on the board title.
The click is a press and a release without a drag.  EVENT is the
press.  See `rary-set-board-title'.")

(defvar rary--before-redraw-hook nil
  "Normal hook run in the board buffer at the start of `rary-redraw'.
`rary-set-empty-hint' uses it to see if the board has nodes.")

(defvar rary-node-enter-functions nil
  "Functions called with the list of node IDs that a user action added.
The user actions are a new node, a paste, a duplicate, a paste of
text, the undo of a delete and the new nodes of `rary-live' and
`rary-org' commands.  The first function that returns non-nil shows
the nodes.  When no function does, the nodes fade in.  The functions
run in the board buffer.")

(defvar rary-delete-functions nil
  "Functions called with TYPE and ID before node or edge ID leaves the board.
TYPE is `node' or `edge'.  The element is still in the model and in
the module.  `rary-delete-node' deletes the edges of a node before the
node.  The functions run in the board buffer.")

(defvar rary-pointer-move-functions nil
  "Functions called with PX and PY at each pointer move on the canvas.
PX and PY are the canvas pixel of the pointer.  The functions run in
the board buffer, only while `rary-hover-functions' is not empty and
no drag runs.  Keep them fast: they run at each move.")

(defvar rary-drop-functions nil
  "Functions called with the list of node IDs at the end of a node drag.
The IDs are the nodes that the drag moved.  The hook runs only when
the nodes moved, after the last move, in the undo step of the drag.")

(defvar rary-drag-functions nil
  "Functions called with the list of moved node IDs during a node drag.
They run after each move of the nodes, before the draw.  Keep them
fast: they run at each pointer move.")

(defvar rary-members-functions nil
  "Functions called with a list of node IDs, that return other node IDs.
Each function returns the nodes that go with the nodes IDS, for
example the members of a group.  A node drag and `rary-nudge' move
these nodes too, a copy of the selection takes them too, and
`rary-layout' moves a frame and the nodes that go with it as one block.")

(defvar rary-paste-functions nil
  "Functions called after a paste with an alist (OLD-ID . NEW-ID).
The alist maps each copied node ID to the ID of its new node.  The
functions run in the undo step of the paste, after the new edges.")

(defvar rary-delete-selection-functions nil
  "Functions called by `rary-delete-selection' before the delete.
Each function gets CONFIRM, non-nil for an interactive call.  The
functions run after the confirmation, in the undo step of the delete.
A function can change the selection, for example to add the members
of a group.")

(defvar rary-action-bar-functions nil
  "Functions called with ID and KEY after a click on an action bar button.
ID is the node of the action bar and KEY the symbol of the button.
The functions run in the board buffer, in the undo step of the click.
See `rary-actions'.")

(defcustom rary-colors
  '(("Blue" . #xdbeafe) ("Green" . #xdcfce7) ("Yellow" . #xfef3c7) ("Pink" . #xfce7f3)
    ("Purple" . #xede9fe) ("Orange" . #xffedd5) ("Red" . #xfee2e2) ("Gray" . #xe5e7eb))
  "Node fill colors for `rary-set-color' and the context menu.
An alist (NAME . COLOR), COLOR is an integer #xRRGGBB."
  :type '(alist :key-type string :value-type natnum))

(defcustom rary-exact-colors nil
  "Non-nil means that cards and edges show their colors as they are.
Nil means that in a dark theme a card with a color shows a dark tone
of the same hue, so that light colors do not shine on a dark board.
An edge color with too little contrast on the board (for example a
light fill of `rary-colors' on a light board) shows a tone of the
same hue with a contrast of 3 to 6.5.  The stored color does not
change.  Set it before the board shows, or reload the theme."
  :type 'boolean)

(defcustom rary-full-redraw nil
  "Non-nil means that each frame draws the whole board.
Nil means that a frame with the same view and canvas size as the last
frame draws only the parts of the board that changed (the module
finds them), and the other pixels stay.  Set it to t to compare the
two ways."
  :type 'boolean)

(defcustom rary-show-dirty nil
  "Non-nil means that each frame shows the parts of the board that it drew.
A frame that draws only some parts paints them in a translucent color.
A frame that draws the whole board paints a border around the canvas.
This is a debug aid: see `rary-full-redraw'."
  :type 'boolean)

(defcustom rary-appearance-button t
  "Non-nil means that boards show the appearance button.
The button is a round button with a sun or a moon at the top right of
the board.  A click switches the board between the light and the dark
appearance (see `rary-toggle-appearance').  When the board has a
toolbar of `rary-set-toolbar', the button is at the end of that
toolbar.  After a change, call `rary-refresh-theme' in the open
boards, or set it with `setq-local' in the body of a mode derived from
`rary-mode'."
  :type 'boolean)

(defcustom rary-background-colors
  '(("Paper" #xf7f5f0 #x1f1e1b) ("Slate" #xf1f4f8 #x181b21) ("Sage" #xf0f4f0 #x181c19)
    ("Lavender" #xf4f3f9 #x1c1b22) ("Rose" #xf8f2f2 #x1f1a1b))
  "Background tints of the context menu and of `rary-set-background'.
A list of (NAME LIGHT DARK): LIGHT is the color on a light board and
DARK the color on a dark board, integers #xRRGGBB.  A board with one
of these colors shows the color of its appearance."
  :type '(repeat (list string natnum natnum)))

(defcustom rary-animate t
  "Non-nil means that boards animate.
The animations are the dashes of `flow' edges, the frames of the
animated images, the view moves of `rary-animate-view', the fades of
`rary-fade-node' and the motion of `rary-layout'.  Nil turns them all
off: each animated change jumps to its end state at once, and an
animated image shows its first frame."
  :type 'boolean)

(defcustom rary-ambient-fps 12
  "Largest frame rate of the clock for the animated images of a board.
A board with an animated `image' node in its view (see the slot FRAMES
of `rary-node') and with no other animation draws at the least common
multiple of the images per second of its animated nodes, at most this
rate.  The clock stops when the frame of the board does not have the
focus.  0 turns the animated images off: they show their image at the
time of the last draw."
  :type 'natnum)

(defcustom rary-snap t
  "Non-nil means that the drag and the resize of nodes snap.
A dragged group snaps to the edges and the centers of the visible
nodes and to equal gaps between them, and thin guides show it.  A
resize snaps the right and the bottom edges.  Alt (Meta) held at the
press turns the snap off for one drag."
  :type 'boolean)

(defcustom rary-snap-grid nil
  "Grid size in world units for the drag and the resize of nodes, or nil.
With a number, the top left of the node under the pointer snaps to
the multiples of it, in place of the snap to other nodes.  A resize
snaps the right and the bottom edges to the grid.  The background
dots are 24 world units apart.  Alt (Meta) held at the press turns
the grid off for one drag."
  :type '(choice (const :tag "No grid" nil) number))

(defface rary-guide
  '((((background dark)) :foreground "#f06595")
    (t :foreground "#d6336c"))
  "Face of the drag guides: the foreground is the color of the guide
lines, of their end ticks and of the gap labels.  The defaults have a
contrast of 4.5 or more with a white and with a black background.")

(defcustom rary-default-edge-kind 'arrow
  "Kind of the edges that the user adds: a link drag, `rary-link',
a Ctrl release on the background and `rary-link-new-node'.  Set it
with `setq-local' for one board.  `rary-add-edge' keeps `arrow' as
its default."
  :type '(choice (const arrow) (const line) (const dashed) (const flow) (const step)))

(defcustom rary-edge-ports t
  "Non-nil: a link drag pins the ends of the new edge to ports.
A drag from a port that is not on the side that faces the target keeps
that side as :from-side in the edge data, and a release near a port of
the target (12 logical pixels or less) ends the edge on that port and
keeps its side as :to-side; the ports of the target show during the
drag.  Elsewhere on the target, the edge ends on the side that faces
its source, with no :to-side.  The drag of the grab handle of an end
of a selected edge to a card pins that end in the same way.  Nil: a
new edge keeps no side and uses the facing sides, and an end that
moves loses its side.  The edges that have the keys keep
them and draw with them, whatever the value."
  :type 'boolean)

(defcustom rary-flow-style 'dashes
  "Look of the `flow' edges: `dashes' that move from the source to the
target, or `pulse', a short bright segment in the selection color that
goes from the source to the target again and again.  After a `setq',
call `rary-refresh-theme' in the open boards."
  :type '(choice (const dashes) (const pulse))
  :set (lambda (sym val)
         (set-default sym val)
         (when (fboundp 'rary--theme-changed)
           (rary--theme-changed))))

(defcustom rary-minimap nil
  "Non-nil means that a new board shows the minimap.
`rary-toggle-minimap' shows or hides the minimap of one board."
  :type 'boolean)

(defcustom rary-undo-limit 200
  "Maximum number of undo steps of a board."
  :type 'natnum)

(defcustom rary-echo-selection t
  "Non-nil means that the echo area tells the selected node.
When the selection changes to one node, the echo area shows its title,
or the first line of its text when it has no title.  For two or more
nodes, it shows \"N selected\".  A screen reader such as Emacspeak
reads the echo area, so a user can follow the selection without the
image.  The text does not go to the *Messages* buffer.  `rary-search'
and a drag show no echo."
  :type 'boolean)

(defcustom rary-new-node-function #'rary-new-node-default
  "Function that adds a new node and returns its ID.
`rary-new-node' calls it with the world point X, Y for the node.
Change it to change what a new node is."
  :type 'function)

(defcustom rary-default-format 'org
  "Format of the nodes that the user makes.
`rary-new-node-default', `rary-paste-text' and `rary-demo' use it.
`rary-add-node' without :format still makes a `plain' node.  The
formats `org' and `markdown' come from `rary-text', which a board
loads when it first shows such a node."
  :type '(choice (const org) (const markdown) (const plain)))

(defvar rary-bench-output "bench-emacs.txt"
  "File for the results of `rary-bench'.
A relative name is relative to `default-directory' when the bench starts.")

(defvar rary-bench-exit nil
  "When non-nil, `rary-bench' kills Emacs at the end.")

;;; Board state (buffer-local)

(defvar-local rary--board nil "Module board handle.")
(defvar-local rary--canvas nil "Canvas image spec.  The same list for the life of the board.")
(defvar-local rary--nodes nil "Hash table from ID to node.")
(defvar-local rary--order nil "Nodes in reverse z-order: the top node first.")
(defvar-local rary--edges nil "Hash table from ID to edge.")
(defvar-local rary--selected-nodes nil "Selected node IDs.")
(defvar-local rary--selected-edges nil "Selected edge IDs.")
(defvar-local rary--view-x 0.0 "World x at the left edge of the canvas.")
(defvar-local rary--view-y 0.0 "World y at the top edge of the canvas.")
(defvar-local rary--zoom 1.0 "Zoom of the user: screen pixels per world unit at scale 1.")
(defvar-local rary--scale 1.0
  "Scale factor of the screen.  The module gets the zoom multiplied by it.")
(defvar-local rary--counter 0 "Counter for generated IDs.")
(defvar-local rary--timer nil "Pending redraw timer, or nil.")
(defvar-local rary--dirty nil "Non-nil when the board needs a redraw.")
(defvar-local rary--undo nil
  "Undo steps, the newest first.
A step is a list of entries, the newest first.  An entry is a list
\(FUNCTION . ARGS): `apply' on it reverts one change.")
(defvar-local rary--redo nil "Redo steps, the newest first.  Same format as `rary--undo'.")
(defvar-local rary--step nil "Functions of the step that is open.")
(defvar-local rary--depth 0 "Depth of the open `rary-undo-group' forms.")
(defvar-local rary--moved nil "Hash table of the node IDs moved in the open step.")
(defvar-local rary--anims nil
  "Running animations, an alist (KEY . FUNCTION).  See `rary--animate'.")
(defvar-local rary--anim-timer nil "Timer of the next animation frame, or nil.")
(defvar-local rary--last-render nil
  "The canvas size and the view (WIDTH HEIGHT X Y ZOOM) of the last draw.
A draw with the same values can be partial: see `rary-full-redraw'.")
(defvar-local rary--dirty-overlay nil
  "The value of `rary-show-dirty' that the module has.")
(defvar-local rary--view-goal nil
  "Target view (X Y ZOOM) of the last view animation.
`rary-set-view' sets it to nil.")
(defvar-local rary--minimap nil "Non-nil when the board shows the minimap.")
(defvar-local rary--backdrop nil "Rectangles of `rary-set-backdrop'.")
(defvar-local rary--hud nil "Texts of `rary-set-hud'.")
(defvar-local rary--hud-style nil "List (OUTLINE WIDTH) of `rary-set-hud-style', or nil.")
(defvar-local rary--image-label-style nil "Plist of `rary-set-image-label-style', or nil.")
(defvar-local rary--caption-style nil "Plist of `rary-set-caption-style', or nil.")
(defvar-local rary--text-min-px nil "Value of `rary-set-text-min-px', or nil.")
(defvar-local rary--decor nil "Items of `rary-set-decor'.")
(defvar-local rary--opacity nil
  "Hash table from node ID to the end opacity of its last `rary-fade-node', or nil.")
(defvar-local rary--popover nil "Node ID of the popover, or nil.")
(defvar-local rary--popover-vector nil "Module vector of the popover, or nil.")
(defvar-local rary--popover-hover nil "Key of the hovered popover button, or nil.")
(defvar-local rary--toolbar nil "List (PLACE BUTTONS) of `rary-set-toolbar', or nil.")
(defvar-local rary--toolbar-hover nil "Key of the hovered toolbar button, or nil.")
(defvar-local rary--hovered nil "Element under the pointer.  See `rary-hovered'.")
(defvar-local rary--hover-timer nil
  "Timer that checks the pointer while an element is hovered, or nil.")
(defvar-local rary--guides nil
  "Drag guides on the screen, a list of (KEY ALPHA GUIDE).
GUIDE is a value of `rary-motion-guides', KEY its identity and ALPHA
its opacity from 0.0 to 1.0.  See `rary--guides-step'.")
(defvar-local rary--guide-colors nil
  "Colors (GUIDE . BACKGROUND) of the drag guides.  See `rary--guide-colors'.")
(defvar-local rary--pinch-scale nil "Scale of the last pinch event, or nil.")
(defvar-local rary--appearance 'auto
  "Appearance of the board: `auto', `light' or `dark'.  See `rary-set-appearance'.")
(defvar-local rary--background-color nil
  "Background color of `rary-set-background', or nil for the theme color.")
(defvar-local rary--pattern 'dots
  "Background pattern of `rary-set-background'.")

(defvar rary-board-changed-hook nil
  "Normal hook run after a change of the board settings.
The settings are the appearance (`rary-set-appearance') and the
background (`rary-set-background').  The hook runs in the board
buffer.  `rary-file-mode' uses it to mark the buffer modified.")

(defvar rary-appearance-changed-hook nil
  "Normal hook run after a change of the light or dark look of a board.
It runs in the board buffer when `rary-dark-p' changes: after
`rary-set-appearance', `rary-toggle-appearance' (the sun and moon
button, the key \\`T'), and in the appearance `auto' after a change of
the Emacs theme.  A change that keeps the look (for example `auto' to
`light' in a light Emacs theme) does not run it.")

(defvar-local rary--dark 'unknown
  "The value of `rary-dark-p' at the last `rary-refresh-theme', or `unknown'.")

(defvar rary--bulk nil
  "When non-nil, mutations do not update the module and do not record undo.
Bind it around many mutations, then call `rary--sync'.")

(defvar rary--replaying nil
  "Non-nil while undo or redo runs a step.")

(defconst rary--default-theme
  [#xf6f7f9 #xffffff #xc5cbd6 #x1f2937 #x4b5563 #x8a94a6 #x2563eb "Sans 10"]
  "Theme vector when the faces have no colors (for example in batch).")

;; The text has a contrast of 4.5 or more on the fill and on the
;; background, the edge and the selection 3 or more on the background
;; (src/look_tests.rs checks it).
(defconst rary--light-theme
  [#xf5f6f8 #xffffff #xd6dae1 #x16181d #x4a5160 #x868e9c #x2f6fed nil]
  "Colors of the `light' appearance.  The font comes from the theme.")

(defconst rary--dark-theme
  [#x1b1c20 #x25272c #x3b3e46 #xececef #xa6abb5 #x6f7584 #x6d9bff nil]
  "Colors of the `dark' appearance.  The font comes from the theme.")

(defconst rary--patterns '(dots grid cross lines none)
  "Background patterns of `rary-set-background'.")

(defconst rary--appearance-key 'rary-appearance
  "Key of the appearance button in the toolbar.")

;;; Internals

(defun rary--check ()
  "Signal a `user-error' when the current buffer is not a board."
  (unless (derived-mode-p 'rary-mode)
    (user-error "Not a rary board: %s" (buffer-name))))

(defun rary--get-node (id)
  "Return node ID, or signal an error."
  (or (gethash id rary--nodes) (error "Unknown node ID: %S" id)))

(defun rary--get-edge (id)
  "Return edge ID, or signal an error."
  (or (gethash id rary--edges) (error "Unknown edge ID: %S" id)))

(defun rary--id-p (v)
  "Return non-nil when V is a valid ID (a non-empty string)."
  (and (stringp v) (> (length v) 0)))

(defun rary--color-p (v)
  "Return non-nil when V is nil or an integer #xRRGGBB."
  (or (null v) (and (natnump v) (<= v #xffffff))))

(defun rary--image-file-p (v)
  "Return non-nil when V is an absolute SVG, PNG, JPEG or GIF file name."
  (and (stringp v) (file-name-absolute-p v)
       (string-match-p "\\.\\(svg\\|png\\|jpe?g\\|gif\\)\\'" (downcase v))))

(defun rary--files-p (v)
  "Return non-nil when V is a list of strings."
  (and (proper-list-p v) (cl-every #'stringp v)))

(defun rary--fps-p (v)
  "Return non-nil when V is nil or a number more than 0 and at most 30."
  (or (null v) (and (numberp v) (> v 0) (<= v 30))))

(defun rary--phase-p (v)
  "Return non-nil when V is nil or a finite number."
  (or (null v) (and (numberp v) (= v v) (< (abs v) 1.0e+INF))))

(defconst rary--style-values
  '((:silhouette note bubble-left bubble-right letter ticket tab)
    (:outline rail dashed double)
    (:mark stamp sticker badge watermark)
    (:icon check lock hourglass exclamation question bot lightbulb star flag pin)
    (:surface tint lined grid hatched striped)
    (:presence faded struck raised flat))
  "Keys of a node style with a symbol value, and their values.")

(defun rary--style-color-p (v)
  "Return non-nil when V is nil, an integer #xRRGGBB or a string \"#RRGGBB\"."
  (or (rary--color-p v)
      (and (stringp v) (string-match-p "\\`#[[:xdigit:]]\\{6\\}\\'" v))))

(defun rary--style-p (v)
  "Return non-nil when V is nil or a node style.
A style is a plist with these keys, all optional:
- :silhouette `note', `bubble-left', `bubble-right', `letter', `ticket'
  or `tab';
- :outline `rail', `dashed' or `double';
- :halo, non-nil for a soft glow around the card;
- :mark `stamp', `sticker', `badge' or `watermark', with :icon `check',
  `lock', `hourglass', `exclamation', `question', `bot', `lightbulb',
  `star', `flag' or `pin';
- :label, a short string: the text of a badge in place of the icon, and
  the text of a tab;
- :surface `tint', `lined', `grid', `hatched' or `striped';
- :presence `faded', `struck', `raised' or `flat';
- :stack, an integer 2 or more: two sheets behind the card;
- :color, an integer #xRRGGBB or a string \"#RRGGBB\" (default: the
  node color, else the selection color of the theme).
A nil value is the same as no key."
  (or (null v)
      (and (proper-list-p v) (cl-evenp (length v))
           (cl-loop for (key val) on v by #'cddr
                    always (pcase key
                             (:halo t)
                             (:label (or (null val) (stringp val)))
                             (:stack (or (null val) (and (integerp val) (>= val 2))))
                             (:color (rary--style-color-p val))
                             (_ (let ((vals (alist-get key rary--style-values)))
                                  (and vals (or (null val) (memq val vals))))))))))

(defun rary--style-vector (style)
  "Return the module vector of the node STYLE, or nil for no style."
  (and style
       (let ((name (lambda (key) (let ((v (plist-get style key))) (and v (symbol-name v)))))
             (icon (plist-get style :icon))
             (color (plist-get style :color)))
         (vector (funcall name :silhouette) (funcall name :outline) (and (plist-get style :halo) t)
                 (funcall name :mark)
                 (and icon (expand-file-name (format "icons/marks/%s.svg" icon) rary--directory))
                 (plist-get style :label) (funcall name :surface) (funcall name :presence)
                 (plist-get style :stack)
                 (if (stringp color) (string-to-number (substring color 1) 16) color)))))

(defun rary--send-style (node)
  "Send the style of NODE to the module.
Do nothing when `rary--bulk' is non-nil."
  (rary--send #'rary-core-set-node-style (rary-node-id node) (rary--style-vector (rary-node-style node))))

(defconst rary--node-keys
  '((:x . numberp) (:y . numberp) (:w . numberp) (:h . numberp)
    (:title . string-or-null-p) (:text . string-or-null-p)
    (:format . symbolp) (:kind . symbolp) (:color . rary--color-p)
    (:image . string-or-null-p) (:tint . rary--color-p) (:flip . booleanp) (:data . listp)
    (:frames . rary--files-p) (:fps . rary--fps-p) (:phase . rary--phase-p)
    (:style . rary--style-p) (:footer . string-or-null-p) (:title-prefix . string-or-null-p))
  "Keys of `rary-update-node' with their predicates.")

(defconst rary--edge-keys
  '((:label . string-or-null-p) (:kind . symbolp) (:data . listp) (:color . rary--color-p))
  "Keys of `rary-update-edge' with their predicates.")

(defun rary--slot (key)
  "Return the slot name for KEY, a keyword."
  (or (get key 'rary--slot)
      (put key 'rary--slot (intern (substring (symbol-name key) 1)))))

(defun rary--offset (type key)
  "Return the index for `aref' of the slot of KEY in a struct of TYPE."
  (or (get key type)
      (put key type (cl-struct-slot-offset type (rary--slot key)))))

(defun rary--set (type obj keys plist &optional no-old)
  "Set the slots of OBJ, a struct of TYPE, from PLIST.
KEYS is an alist (KEY . PREDICATE).  Check all values before the first change.
Return the old values as a plist, or nil when NO-OLD is non-nil."
  (cl-loop for (key val) on plist by #'cddr
           for pred = (or (alist-get key keys) (error "Unknown key: %S" key))
           unless (funcall pred val) do (signal 'wrong-type-argument (list pred val key)))
  (cl-loop for (key val) on plist by #'cddr
           for i = (rary--offset type key)
           unless no-old nconc (list key (aref obj i))
           do (aset obj i val)))

(defun rary--plist (type obj keys)
  "Return the slots of OBJ, a struct of TYPE, as a plist.
KEYS is an alist (KEY . PREDICATE)."
  (cl-loop for (key) in keys
           nconc (list key (cl-struct-slot-value type (rary--slot key) obj))))

(defun rary--with-members (ids)
  "Return IDS and the node IDs that `rary-members-functions' adds to them.
The list has no duplicates."
  (if (not rary-members-functions)
      ids
    (let ((all (copy-sequence ids)))
      (run-hook-wrapped 'rary-members-functions
                        (lambda (fn) (setq all (append all (funcall fn ids))) nil))
      (delete-dups all))))

(defun rary-reserve-ids (n)
  "Make the IDs that the board generates use numbers greater than N.
A client calls it when it keeps nodes or edges out of the board (for
example in a database), so that a new ID does not take one of their IDs."
  (setq rary--counter (max rary--counter n)))

(defun rary--new-id (prefix table)
  "Return a new ID with PREFIX that is not a key of TABLE."
  (let (id)
    (while (gethash (setq id (format "%s%d" prefix (cl-incf rary--counter))) table))
    id))

(defun rary-format-plain (node)
  "Return the text of NODE as Pango markup: escape &, < and >."
  (replace-regexp-in-string
   "[&<>]" (lambda (c) (pcase c ("&" "&amp;") ("<" "&lt;") (_ "&gt;")))
   (or (rary-node-text node) "") t t))

(defun rary--node-vector (node)
  "Return the module vector of NODE.
It has an eleventh element, the title prefix, only when NODE has one."
  (let ((v (vector (rary-node-id node) (rary-node-x node) (rary-node-y node)
                   (rary-node-w node) (rary-node-h node) (or (rary-node-title node) "")
                   (funcall (or (alist-get (rary-node-format node) rary-format-functions)
                                ;; `rary-text' gives `org' and `markdown': load it once.
                                (and (require 'rary-text nil t)
                                     (alist-get (rary-node-format node) rary-format-functions))
                                #'rary-format-plain)
                            node)
                   (symbol-name (rary-node-kind node)) (rary-node-color node)
                   (or (rary-node-footer node) ""))))
    (if (rary-node-title-prefix node)
        (vconcat v (list (rary-node-title-prefix node)))
      v)))

(defun rary--edge-vector (edge)
  "Return the module vector of EDGE."
  (vector (rary-edge-id edge) (rary-edge-from edge) (rary-edge-to edge)
          (or (rary-edge-label edge) "") (symbol-name (rary-edge-kind edge))))

(defun rary--send (fn &rest args)
  "Call the module function FN with the board and ARGS.
Do nothing when `rary--bulk' is non-nil."
  (unless rary--bulk
    (apply fn rary--board args)))

(defun rary--edge-side (edge key)
  "Return the side name of the data key KEY of EDGE, or nil.
KEY is :from-side or :to-side.  A value that is not a side name is no
side."
  (car (member (plist-get (rary-edge-data edge) key) '("left" "right" "top" "bottom"))))

(defun rary--send-side (edge)
  "Send the sides of EDGE, its data keys :from-side and :to-side, to the module.
Do nothing when `rary--bulk' is non-nil."
  (rary--send #'rary-core-set-edge-side (rary-edge-id edge)
              (vector (rary--edge-side edge :from-side) (rary--edge-side edge :to-side))))

(defun rary--send-edge-color (edge)
  "Send the color of EDGE to the module.
Do nothing when `rary--bulk' is non-nil."
  (rary--send #'rary-core-set-edge-color (rary-edge-id edge) (rary-edge-color edge)))

(defun rary--image-p (node)
  "Return non-nil when NODE has an image or frames."
  (or (rary-node-image node) (rary-node-frames node)))

(defun rary--send-image (node &optional clear)
  "Send the image, the tint, the flip and the frames of NODE to the module.
Without an image, the first frame is the image.  With CLEAR, send the
frames also when NODE has none: this removes the old frames.  With
`rary-animate' nil, the frames are only the first frame.  Do nothing
when `rary--bulk' is non-nil."
  (let ((id (rary-node-id node))
        (frames (rary-node-frames node)))
    (rary--send #'rary-core-set-node-image id (or (rary-node-image node) (car frames))
                (rary-node-tint node) (rary-node-flip node))
    (when (or frames clear)
      (rary--send #'rary-core-set-node-frames id
                  (vconcat (if rary-animate frames (take 1 frames)))
                  (or (rary-node-fps node) 8) (or (rary-node-phase node) 0)))))

(defun rary--sync ()
  "Send the whole model to the module."
  ;; The module puts the opacity of all the nodes back to 1.0.
  (setq rary--opacity nil)
  (rary-core-set-nodes rary--board (vconcat (mapcar #'rary--node-vector (rary-nodes))))
  ;; The module keeps the image and the frames of an ID that stays, but
  ;; a new ID needs them, and old frames must go.
  (let ((rary--bulk nil))
    (dolist (n (rary-nodes))
      (when (rary--image-p n)
        (rary--send-image n t))
      ;; The module keeps the style of an ID that stays: send nil too.
      (rary--send-style n)))
  (rary-core-set-edges rary--board (vconcat (mapcar #'rary--edge-vector (rary-edges))))
  (let ((rary--bulk nil))
    (dolist (e (rary-edges))
      (when (or (plist-get (rary-edge-data e) :from-side)
                (plist-get (rary-edge-data e) :to-side))
        (rary--send-side e))
      (when (rary-edge-color e)
        (rary--send-edge-color e))))
  (rary-core-set-selection rary--board (vconcat rary--selected-nodes)
                           (vconcat rary--selected-edges))
  (rary--schedule)
  (rary--clock))

(defvar rary--in-tick nil
  "The board buffer while `rary--tick' runs its animations and draws, else nil.
The tick draws this board after the animations.")

(defun rary--schedule ()
  "Mark the board dirty and start one redraw timer if none is pending.
In `rary--tick', no timer: the tick draws after the animations."
  (setq rary--dirty t)
  (unless (or rary--timer (eq rary--in-tick (current-buffer)))
    (setq rary--timer (run-with-timer 0 nil #'rary--timer-redraw (current-buffer)))))

(defun rary--timer-redraw (buffer)
  "Redraw the board in BUFFER if it is live and dirty."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq rary--timer nil)
      (when rary--dirty
        (rary-redraw)))))

(defun rary--changed (op type id)
  "Schedule a redraw and run `rary-change-functions' with OP, TYPE and ID."
  (rary--schedule)
  (unless rary-inhibit-change-hooks
    (run-hook-with-args 'rary-change-functions op type id)))

(defun rary--set-selection (nodes edges)
  "Set the selection to the ID lists NODES and EDGES.
Run `rary-selection-changed-hook' when the selection changes."
  (unless (and (equal nodes rary--selected-nodes) (equal edges rary--selected-edges))
    (setq rary--selected-nodes nodes
          rary--selected-edges edges)
    (rary--send #'rary-core-set-selection (vconcat nodes) (vconcat edges))
    (rary--schedule)
    (run-hooks 'rary-selection-changed-hook)))

(defun rary--width ()
  "Return the canvas width in pixels."
  (plist-get (cdr rary--canvas) :data-width))

(defun rary--height ()
  "Return the canvas height in pixels."
  (plist-get (cdr rary--canvas) :data-height))

(defun rary--free ()
  "Cancel the timers and free the module board."
  (dolist (timer (list rary--timer rary--anim-timer rary--hover-timer))
    (when timer
      (cancel-timer timer)))
  (setq rary--timer nil rary--anim-timer nil rary--hover-timer nil rary--anims nil)
  (when rary--board
    (rary-core-board-free rary--board)
    (setq rary--board nil)))

(defface rary--edge-glyph '((t :height 1))
  "Face of the truncation glyph of a board, a space of about 1 pixel.
With no right fringe, Emacs keeps the width of the truncation glyph
free at the right side of each line, so this glyph keeps that space
small.  See `rary--fit'.")

(defun rary--edge (window)
  "Return the free logical pixels at the right side of the canvas in WINDOW.
Emacs keeps the width of the truncation glyph free (see
`rary--edge-glyph'), and the default face fills the line after its
last glyph only when there is a gap: the canvas leaves one more pixel
for that fill.  The fill has the background color of the board (see
`rary--remap-background').  Zero on a text terminal."
  (if (display-graphic-p (window-frame window))
      (1+ (string-pixel-width (propertize " " 'face 'rary--edge-glyph)))
    0))

(defun rary--fit (window)
  "Resize the canvas to the body of WINDOW and draw when the size changed.
The canvas has one pixel for each screen pixel: its size is the body
size (less `rary--edge' at the right side) times the scale factor of
the frame, and its :scale shows it at that size."
  (with-current-buffer (window-buffer window)
    (let* ((scale (frame-scale-factor (window-frame window)))
           (w (round (* scale (- (window-body-width window t) (rary--edge window)))))
           (h (round (* scale (window-body-height window t))))
           (plist (cdr rary--canvas)))
      (when (and (> w 0) (> h 0)
                 (not (and (eql w (rary--width)) (eql h (rary--height))
                           (= scale rary--scale))))
        (setq rary--scale scale)
        (rary-core-set-pixel-scale rary--board scale)
        ;; The keys exist, so `plist-put' changes the spec in place.
        (plist-put plist :data-width w)
        (plist-put plist :data-height h)
        (plist-put plist :scale (/ 1.0 scale))
        (rary-redraw)))))

;;; Undo

(defun rary--reset-undo ()
  "Empty the undo and redo stacks."
  (setq rary--undo nil rary--redo nil rary--step nil))

(defun rary--record (entry &optional moved)
  "Record ENTRY, a list (FUNCTION . ARGS) that reverts the last change.
MOVED is the node ID for a move.  Record only the first move of a node
in a step: it has the start position.  Outside `rary-undo-group', the
change is one step.  In bulk mode, empty the stacks."
  (cond
   (rary--bulk (rary--reset-undo))
   (rary-inhibit-undo)
   (t
    (unless (and moved (gethash moved rary--moved))
      (when moved
        (puthash moved t rary--moved))
      (push entry rary--step))
    (when (zerop rary--depth)
      (rary--end-step)))))

(defun rary-record-undo (entry)
  "Record ENTRY, a list (FUNCTION . ARGS), as the undo of the last change.
Undo calls `apply' on ENTRY; redo records the entries that this call
records.  In `rary-undo-group', ENTRY joins the open step, else it is
one step.  With `rary-inhibit-undo' non-nil, do nothing."
  (rary--record entry))

(defun rary-last-undo-step ()
  "Return the last undo step of the board, or nil when there is none.
The step is an opaque object: compare it with `eq', for example to
know if a step is still the last one before a call of `rary-undo'."
  (car rary--undo))

(defun rary--end-step ()
  "Close the open step: push it on the undo stack and clear the redo stack.
During undo and redo, keep the step in `rary--step' for `rary--replay'."
  (clrhash rary--moved)
  (when (and rary--step (not rary--replaying))
    (setq rary--undo (ntake rary-undo-limit (cons rary--step rary--undo))
          rary--redo nil
          rary--step nil)))

(defun rary--grouped (fn)
  "Call FN and record all its changes as one step.  Return its value."
  (rary--check)
  (let ((buf (current-buffer)))
    (cl-incf rary--depth)
    (unwind-protect (funcall fn)
      (with-current-buffer buf
        (when (zerop (cl-decf rary--depth))
          (rary--end-step))))))

(defmacro rary-undo-group (&rest body)
  "Run BODY and record all its model changes as one undo step.
A group in a group joins the outer group.  Return the value of BODY."
  (declare (indent 0) (debug t))
  `(rary--grouped (lambda () ,@body)))

(defun rary--replay (step)
  "Apply the entries of STEP.  Return the step that reverts them."
  (let ((rary--replaying t))
    (rary-undo-group (mapc #'apply step)))
  (prog1 rary--step
    (setq rary--step nil)))

(defun rary-undo ()
  "Undo the last step of changes to the board.
Selection and view changes are not undo steps."
  (interactive)
  (rary--check)
  (unless rary--undo
    (user-error "No more undo steps"))
  (push (rary--replay (pop rary--undo)) rary--redo))

(defun rary-redo ()
  "Redo the last step that `rary-undo' reverted."
  (interactive)
  (rary--check)
  (unless rary--redo
    (user-error "No more redo steps"))
  (push (rary--replay (pop rary--redo)) rary--undo))

;;; Theme

(defun rary--color-rgb (name)
  "Return color NAME as a list (R G B) of numbers from 0.0 to 1.0.
An RGB spec such as \"#RRGGBB\" needs no display, unlike a color name:
without a graphic display `color-name-to-rgb' gives the nearest
terminal color."
  (if-let* ((values (color-values-from-color-spec name)))
      (mapcar (lambda (x) (/ x 65535.0)) values)
    (color-name-to-rgb name)))

(defun rary--rgb (name)
  "Return color NAME as an integer #xRRGGBB."
  (apply #'logior (cl-mapcar (lambda (c shift) (ash (round (* 255 c)) shift))
                             (rary--color-rgb name) '(16 8 0))))

(defun rary--lighten (name percent)
  "Return color NAME lighter by PERCENT, darker for a negative PERCENT.
As `color-lighten-name', also without a display for an RGB spec."
  (apply #'color-rgb-to-hex
         (apply #'color-hsl-to-rgb
                (apply #'color-lighten-hsl
                       (append (apply #'color-rgb-to-hsl (rary--color-rgb name))
                               (list percent))))))

(defun rary-theme-from-colors (background foreground shadow selection &optional font)
  "Return the theme vector for the module, made from four colors.
BACKGROUND and FOREGROUND are the colors of the page and its text,
SHADOW of muted text, SELECTION of a selection, each a color name or
\"#RRGGBB\"; RGB specs need no graphic display.  The other colors of
the vector are derived from them, as `rary-theme' does from the faces.
FONT is a font name such as \"Sans 10\"; nil is the family and height
of `rary-text-face'.  A client with colors of its own, such as a theme
in batch Emacs where the faces have none, can make the theme of its
boards with it."
  (let* ((dark (color-dark-p (rary--color-rgb background)))
         ;; AWAY moves a color away from the background, TOWARD moves it nearer.
         (away (lambda (c p) (rary--lighten c (if dark p (- p)))))
         (toward (lambda (c p) (rary--lighten c (if dark (- p) p)))))
    (vector (rary--rgb background)
            (rary--rgb (funcall away background (if dark 6 3)))
            (rary--rgb (funcall toward shadow 20))
            (rary--rgb foreground)
            (rary--rgb (funcall toward foreground 15))
            (rary--rgb shadow)
            (rary--rgb (funcall away selection (if dark 20 30)))
            (or font
                ;; A face such as `variable-pitch' gives no height: the
                ;; `default' face gives the missing values.
                (format "%s %g" (face-attribute rary-text-face :family nil 'default)
                        (/ (face-attribute rary-text-face :height nil 'default) 10.0))))))

(defun rary-theme ()
  "Return the theme vector for the module, made from the faces.
The vector is [BACKGROUND NODE-FILL NODE-BORDER TITLE TEXT EDGE SELECTION FONT].
The colors come from the `default', `shadow' and `region' faces (see
`rary-theme-from-colors').  The font is the family and height of the
face `rary-text-face'.  Without a graphic display, return the default
theme of the module."
  (if (not (display-graphic-p))
      rary--default-theme
    (let ((fg (face-foreground 'default nil t)))
      (rary-theme-from-colors
       (face-background 'default nil t)
       fg
       (or (face-foreground 'shadow nil t) fg)
       (or (face-background 'region nil t) (face-background 'highlight nil t) fg)))))

(declare-function rary-live--theme-changed "rary-live" (&rest _))

(defun rary--text-face-changed (_symbol value op where)
  "Draw the boards again with the font of VALUE, the new `rary-text-face'.
A variable watcher: OP is the operation and WHERE the buffer of a
local change, or nil for a change of the default value.  The watcher
runs before the change, so it binds the variable to VALUE while it
sends the theme: a client can fit the heights of its nodes at once."
  (when (eq op 'set)
    (let ((refresh
           (lambda ()
             (let ((rary-text-face value))
               (dolist (b (if where (list where) (buffer-list)))
                 (with-current-buffer b
                   (when (and (derived-mode-p 'rary-mode) rary--board)
                     (rary-refresh-theme))))
               ;; Live nodes measure the font again.
               (when (fboundp 'rary-live--theme-changed)
                 (rary-live--theme-changed))))))
      ;; In a buffer with no local value, `let' binds the default value.
      (if where
          (with-current-buffer where (funcall refresh))
        (with-temp-buffer (funcall refresh))))))

(add-variable-watcher 'rary-text-face #'rary--text-face-changed)

(declare-function face-remap-remove-relative "face-remap" (cookie))

(defvar-local rary--background-remap nil
  "Cookie of the remap of the default face background, or nil.")

(defun rary--remap-background (color)
  "Give the default face of the board buffer the background COLOR.
The few pixels at the right side of the canvas (see `rary--edge') and
an area that the canvas does not cover yet show this color."
  (when rary--background-remap
    (face-remap-remove-relative rary--background-remap))
  (setq rary--background-remap
        (face-remap-add-relative 'default :background (format "#%06x" color))))

(defun rary-refresh-theme ()
  "Send the theme of the board to the module and redraw.
The theme is the vector of `rary-theme-function', or a built-in
palette in the `light' and `dark' appearances (see
`rary-set-appearance').  Call it after a change of
`rary-theme-function', `rary-exact-colors', `rary-flow-style' or
`rary-appearance-button', for example a buffer-local theme function in
a mode derived from `rary-mode'.  Run `rary-appearance-changed-hook'
when the light or dark look changed."
  (interactive)
  (rary--check)
  (let ((theme (rary--look-theme)))
    (rary-core-set-theme rary--board theme)
    (rary--remap-background (aref theme 0)))
  (rary-core-set-exact-colors rary--board rary-exact-colors)
  (rary-core-set-flow-style rary--board (if (eq rary-flow-style 'pulse) "pulse" "dashes"))
  (rary-core-set-pattern rary--board (symbol-name rary--pattern))
  ;; The appearance button shows the other appearance.
  (rary--sync-toolbar)
  (rary--schedule)
  (let ((dark (and (rary-dark-p) t))
        (old rary--dark))
    (setq rary--dark dark)
    (unless (or (eq old 'unknown) (eq old dark))
      (run-hooks 'rary-appearance-changed-hook))))

(defalias 'rary--send-theme #'rary-refresh-theme)

(defun rary--theme-changed (&rest _)
  "Send the new theme to all boards."
  (dolist (buf (buffer-list))
    (with-current-buffer buf
      (when (and (derived-mode-p 'rary-mode) rary--board)
        (rary--send-theme)))))

;;; Appearance and background

(defun rary--luminance (c)
  "Return the relative luminance (WCAG) of the color C, an integer #xRRGGBB."
  (cl-loop for sh in '(16 8 0) for w in '(0.2126 0.7152 0.0722)
           sum (let ((v (/ (logand (ash c (- sh)) 255) 255.0)))
                 (* w (if (<= v 0.03928) (/ v 12.92) (expt (/ (+ v 0.055) 1.055) 2.4))))))

(defun rary--look-palette ()
  "Return the theme vector of the appearance of the board, a new vector.
In the appearance `auto', the vector of `rary-theme-function'.  In
`light' and `dark', the built-in palette with the font of that vector."
  (let* ((base (funcall rary-theme-function))
         (v (copy-sequence (pcase rary--appearance
                             ('light rary--light-theme)
                             ('dark rary--dark-theme)
                             (_ base)))))
    (aset v 7 (aref base 7))
    v))

(defun rary-dark-p (&optional palette)
  "Return non-nil when the current board has a dark look.
The look comes from the appearance of the board and the theme.  It is
dark when the background of PALETTE (a theme vector, default: the
palette of the board) has a relative luminance under 0.2, as in the
module.  The color of `rary-set-background' does not change the look."
  (< (rary--luminance (aref (or palette (rary--look-palette)) 0)) 0.2))

(defun rary--background-tone (color dark)
  "Return the background COLOR as it shows on a board with a DARK look.
A tint of `rary-background-colors' gives its color for the look.
Another color stays."
  (let ((tint (cl-find-if (lambda (e) (memql color (cdr e))) rary-background-colors)))
    (cond ((not tint) color)
          (dark (nth 2 tint))
          (t (nth 1 tint)))))

(defun rary--look-theme ()
  "Return the theme vector of the board for the module.
It is the palette of `rary--look-palette', with the background color
of `rary-set-background' when the board has one."
  (let ((v (rary--look-palette)))
    (when rary--background-color
      (aset v 0 (rary--background-tone rary--background-color (rary-dark-p v))))
    v))

(defun rary-appearance ()
  "Return the appearance of the board: `auto', `light' or `dark'."
  (rary--check)
  rary--appearance)

(defun rary-set-appearance (appearance)
  "Set the APPEARANCE of the board: `auto', `light' or `dark'.
`auto' follows the Emacs theme (`rary-theme-function').  `light' and
`dark' use built-in palettes, whatever the Emacs theme is.  The node
editor and the context menu keep the Emacs theme.  The board
crossfades to the new look (see `rary-fx').  The appearance is not an
undo step.  `rary-file-mode' saves it in the board file.
Interactively, read the appearance."
  (interactive (progn (rary--check)
                     (list (intern (completing-read "Appearance: " '("auto" "light" "dark")
                                                    nil t nil nil (symbol-name rary--appearance))))))
  (rary--check)
  (unless (memq appearance '(auto light dark))
    (error "Bad appearance, need auto, light or dark: %S" appearance))
  (unless (eq appearance rary--appearance)
    (when (fboundp 'rary-fx-crossfade)
      (rary-fx-crossfade))
    (setq rary--appearance appearance)
    (rary-refresh-theme)
    (run-hooks 'rary-board-changed-hook)))

(defun rary-toggle-appearance ()
  "Switch the board between the light and the dark appearance.
From `auto', go to the appearance that is not the look of the Emacs
theme.  `rary-set-appearance' goes back to `auto'."
  (interactive)
  (rary--check)
  (rary-set-appearance (if (rary-dark-p) 'light 'dark)))

(defun rary-background ()
  "Return the background of the board as a plist (:color COLOR :pattern PATTERN).
See `rary-set-background'."
  (rary--check)
  (list :color rary--background-color :pattern rary--pattern))

(cl-defun rary-set-background (&key (color nil color-p) (pattern nil pattern-p))
  "Set the background of the board.
COLOR is an integer #xRRGGBB, or nil for the background color of the
theme.  A tint of `rary-background-colors' shows its color for the
appearance of the board.  PATTERN is `dots' (nil is `dots'), `grid'
\(thin lines), `cross' (small plus marks), `lines' (horizontal lines)
or `none'.  The pattern follows the zoom: its spacing doubles when it
is too dense, and it fades at a small zoom.  A key that is not given
does not change.  A backdrop of `rary-set-backdrop' hides the pattern.
The change is one undo step.  `rary-file-mode' saves the background in
the board file."
  (rary--check)
  (unless (rary--color-p color)
    (signal 'wrong-type-argument (list 'rary--color-p color)))
  (unless (memq pattern (cons nil rary--patterns))
    (error "Bad pattern, need one of %S: %S" rary--patterns pattern))
  (let ((old (rary-background)))
    (when color-p
      (setq rary--background-color color))
    (when pattern-p
      (setq rary--pattern (or pattern 'dots)))
    (unless (equal old (rary-background))
      (rary--record (cons #'rary-set-background old))
      (rary-refresh-theme)
      (run-hooks 'rary-board-changed-hook))))

;;; Public API: boards and nodes

;;;###autoload
(defun rary-board-create (&optional name)
  "Make a new empty board buffer and return it.
The buffer name comes from NAME (default \"*rary*\") and is unique.
This function does not display the buffer."
  (rary--require-module)
  (let ((buf (generate-new-buffer (or name "*rary*"))))
    (with-current-buffer buf
      (rary-mode))
    buf))

(defun rary-add-node (&rest plist)
  "Add a node from PLIST and return its ID.
Keys: :id :x :y :w :h :title :text :format :kind :color :image :tint
:flip :data :frames :fps :phase :style :footer :title-prefix.  See
`rary-node' for the slots, and `rary--style-p' for the keys of :style.
Defaults: x 0, y 0, w 220, h 110, format `plain', kind `card'.
Without :id, make a new ID.  A duplicate ID signals an error."
  (rary--check)
  (let ((id (or (plist-get plist :id) (rary--new-id "n" rary--nodes)))
        (node (make-rary-node :x 0 :y 0 :w 220 :h 110 :format 'plain :kind 'card)))
    (when (gethash id rary--nodes)
      (error "Duplicate node ID: %S" id))
    (rary--set 'rary-node node (cons '(:id . rary--id-p) rary--node-keys) plist)
    (setf (rary-node-id node) id)
    (puthash id node rary--nodes)
    (push node rary--order)
    (rary--send #'rary-core-put-node (rary--node-vector node))
    (when (rary--image-p node)
      (rary--send-image node))
    (when (rary-node-style node)
      (rary--send-style node))
    (rary--record (list #'rary-delete-node id))
    (rary--changed 'add 'node id)
    id))

(defconst rary--box-keys '(:x :y :w :h :image :tint :flip :data :frames :fps :phase :style)
  "Keys of `rary-update-node' that do not change the node text.")

(defconst rary--box-formats '(plain org markdown)
  "Formats whose markup does not depend on the size of the node.")

(defun rary-update-node (id &rest plist)
  "Change node ID from PLIST.  Keys are those of `rary-add-node' except :id."
  (rary--check)
  (let* ((node (rary--get-node id))
         (had-image (rary--image-p node))
         (had-frames (rary-node-frames node))
         (undo (not (or rary--bulk rary-inhibit-undo)))
         (old (rary--set 'rary-node node rary--node-keys plist (not undo))))
    ;; A change of the box only: no new markup (see `rary--box-keys').
    (if (and (memq (rary-node-format node) rary--box-formats)
             (cl-loop for key in plist by #'cddr always (memq key rary--box-keys)))
        (rary--send #'rary-core-set-node-box id (rary-node-x node) (rary-node-y node)
                    (rary-node-w node) (rary-node-h node))
      (rary--send #'rary-core-put-node (rary--node-vector node)))
    (when (and (or had-image (rary--image-p node))
               (cl-loop for key in plist by #'cddr
                        thereis (memq key '(:image :tint :flip :frames :fps :phase))))
      (rary--send-image node had-frames))
    (when (plist-member plist :style)
      (rary--send-style node))
    ;; Without UNDO, `rary--record' only empties the stacks in bulk mode.
    (rary--record (and undo (cl-list* #'rary-update-node id old)))
    (rary--changed 'update 'node id)))

(defun rary-move-node (id x y)
  "Move node ID to world X, Y."
  (rary--check)
  (cl-check-type x number)
  (cl-check-type y number)
  (let* ((node (rary--get-node id))
         (ox (rary-node-x node))
         (oy (rary-node-y node)))
    (setf (rary-node-x node) x
          (rary-node-y node) y)
    (rary--send #'rary-core-move-node id x y)
    (rary--record (list #'rary-move-node id ox oy) id)
    (rary--changed 'update 'node id)))

(defun rary--move-z (id index)
  "Put node ID at INDEX in the z-order and record the change.
INDEX 0 is the top."
  (let* ((node (rary--get-node id))
         (old (cl-position node rary--order)))
    (setq rary--order (delq node rary--order))
    (if (zerop index)
        (progn (push node rary--order)
               (rary--send #'rary-core-raise-node id))
      (push node (cdr (nthcdr (1- (min index (length rary--order))) rary--order)))
      ;; The module has no call to put a node at an index.
      (rary--send #'rary-core-set-nodes
                  (vconcat (mapcar #'rary--node-vector (reverse rary--order)))))
    (rary--record (list #'rary--move-z id old))
    (rary--changed 'update 'node id)))

(defun rary-raise-node (id)
  "Move node ID to the top of the z-order."
  (rary--check)
  (rary--move-z id 0))

(defun rary--restore-node (id index &rest plist)
  "Add node ID from PLIST at INDEX in the z-order.  Undo of a delete."
  (apply #'rary-add-node :id id plist)
  (unless (zerop index)
    (rary--move-z id index))
  (rary--fade-in (list id)))

(defun rary-delete-node (id)
  "Delete node ID and its edges.
Undo puts the node back at its place in the z-order, with its edges."
  (rary--check)
  (let ((node (rary--get-node id)))
    (rary-undo-group
      (dolist (edge (rary-node-edges id))
        (rary-delete-edge (rary-edge-id edge)))
      (run-hook-with-args 'rary-delete-functions 'node id)
      (let ((plist (rary--plist 'rary-node node rary--node-keys))
            (index (cl-position node rary--order)))
        (remhash id rary--nodes)
        (when rary--opacity
          (remhash id rary--opacity))
        (setq rary--order (delq node rary--order))
        (rary--send #'rary-core-remove-node id)
        (rary--set-selection (remove id rary--selected-nodes) rary--selected-edges)
        (rary--record (cl-list* #'rary--restore-node id index plist))
        (rary--changed 'delete 'node id)))))

(defun rary-add-nodes (plists)
  "Add a node from each plist of PLISTS and return the list of their IDs.
Each plist has the keys of `rary-add-node'.  The nodes go on top in the
order of PLISTS.  A bad plist or a duplicate ID signals an error, and
no node is added then.  This is one call to the module and one undo
step.  `rary-change-functions' runs once, with the OP `add-many' and
the list of IDs.  Use it to add many nodes fast."
  (rary--check)
  (cl-check-type plists list)
  (let* ((keys (cons '(:id . rary--id-p) rary--node-keys))
         (new (make-hash-table :test #'equal :size (length plists)))
         (nodes (mapcar (lambda (plist)
                          (let ((id (or (plist-get plist :id) (rary--new-id "n" rary--nodes)))
                                (node (make-rary-node :x 0 :y 0 :w 220 :h 110
                                                      :format 'plain :kind 'card)))
                            (when (or (gethash id rary--nodes) (gethash id new))
                              (error "Duplicate node ID: %S" id))
                            (puthash id t new)
                            (rary--set 'rary-node node keys plist)
                            (setf (rary-node-id node) id)
                            node))
                        plists))
         (ids (mapcar #'rary-node-id nodes)))
    (dolist (node nodes)
      (puthash (rary-node-id node) node rary--nodes)
      (push node rary--order))
    (rary--send #'rary-core-put-nodes (vconcat (mapcar #'rary--node-vector nodes)))
    (dolist (node nodes)
      (when (rary--image-p node)
        (rary--send-image node))
      (when (rary-node-style node)
        (rary--send-style node)))
    (rary--record (list #'rary-delete-nodes ids))
    (rary--changed 'add-many 'node ids)
    ids))

(defun rary-delete-nodes (ids)
  "Delete the nodes IDS and their edges.
An unknown ID signals an error, and nothing is deleted then.  This is
one call to the module for the nodes and one undo step: undo puts the
nodes back at their places in the z-order, with their edges.
`rary-delete-functions' runs for each element.  `rary-change-functions'
runs once with the OP `delete-many', the TYPE `edge' and the list of
edge IDs when edges go, then once with `delete-many', `node' and the
list of node IDs."
  (rary--check)
  (cl-check-type ids list)
  (let ((set (make-hash-table :test #'equal :size (length ids))))
    (dolist (id ids)
      (rary--get-node id)
      (puthash id t set))
    (let* ((ids (delete-dups (copy-sequence ids)))
           (edges (cl-loop for e being the hash-values of rary--edges
                           when (or (gethash (rary-edge-from e) set) (gethash (rary-edge-to e) set))
                           collect e))
           (edge-ids (mapcar #'rary-edge-id edges))
           (gone (make-hash-table :test #'equal :size (length edges)))
           items)
      (dolist (e edges)
        (run-hook-with-args 'rary-delete-functions 'edge (rary-edge-id e))
        (puthash (rary-edge-id e) t gone))
      (dolist (id ids)
        (run-hook-with-args 'rary-delete-functions 'node id))
      ;; ITEMS: (INDEX ID . PLIST) of each node, the top node first.
      (cl-loop for node in rary--order for i from 0
               when (gethash (rary-node-id node) set)
               do (push (cl-list* i (rary-node-id node) (rary--plist 'rary-node node rary--node-keys))
                        items))
      (dolist (id ids)
        (remhash id rary--nodes)
        (when rary--opacity
          (remhash id rary--opacity)))
      (dolist (id edge-ids)
        (remhash id rary--edges)
        (rary--send #'rary-core-remove-edge id))
      (setq rary--order (cl-delete-if (lambda (n) (gethash (rary-node-id n) set)) rary--order))
      (rary--send #'rary-core-remove-nodes (vconcat ids))
      (rary--set-selection (cl-remove-if (lambda (id) (gethash id set)) rary--selected-nodes)
                           (cl-remove-if (lambda (id) (gethash id gone)) rary--selected-edges))
      (rary--record (list #'rary--restore-nodes (nreverse items)
                          (mapcar (lambda (e) (cl-list* (rary-edge-from e) (rary-edge-to e)
                                                        :id (rary-edge-id e)
                                                        (rary--plist 'rary-edge e rary--edge-keys)))
                                  edges)))
      (when edges
        (rary--changed 'delete-many 'edge edge-ids))
      (rary--changed 'delete-many 'node ids))))

(defun rary--restore-nodes (items edges)
  "Add the nodes ITEMS at their places in the z-order, then the EDGES.
Undo of `rary-delete-nodes'.  ITEMS is a list of (INDEX ID . PLIST),
the top node first, with INDEX 0 for the top.  EDGES is a list of
\(FROM TO . PLIST) for `rary-add-edge'."
  (rary-undo-group
    ;; The last added node is on top.
    (let ((ids (rary-add-nodes (mapcar (lambda (it) (cl-list* :id (cadr it) (cddr it)))
                                       (reverse items)))))
      (unless (cl-loop for it in items for i from 0 always (= (car it) i))
        ;; ponytail: one full send of the nodes, only when the nodes were not the top ones.
        (let ((back (mapcar (lambda (it) (cons (car it) (gethash (cadr it) rary--nodes))) items)))
          (setq rary--order (nthcdr (length items) rary--order))
          (pcase-dolist (`(,index . ,node) back)
            (if (zerop index)
                (push node rary--order)
              (push node (cdr (nthcdr (1- (min index (length rary--order))) rary--order)))))
          (rary--send #'rary-core-set-nodes
                      (vconcat (mapcar #'rary--node-vector (reverse rary--order))))))
      (dolist (e edges)
        (apply #'rary-add-edge e))
      (rary--fade-in ids))))

(defun rary-node (id)
  "Return node ID, or nil."
  (rary--check)
  (gethash id rary--nodes))

(defun rary-nodes ()
  "Return the list of nodes in z-order (the top node last)."
  (rary--check)
  (reverse rary--order))

;;; Public API: edges

(defun rary-add-edge (from to &rest plist)
  "Add an edge from node FROM to node TO and return its ID.
PLIST keys: :id :label :kind :data :color.  Default kind `arrow'.  FROM and TO
must exist.  Without :id, make a new ID.  A duplicate ID signals an error."
  (rary--check)
  (rary--get-node from)
  (rary--get-node to)
  (let ((id (or (plist-get plist :id) (rary--new-id "e" rary--edges)))
        (edge (make-rary-edge :from from :to to :kind 'arrow)))
    (when (gethash id rary--edges)
      (error "Duplicate edge ID: %S" id))
    (rary--set 'rary-edge edge (cons '(:id . rary--id-p) rary--edge-keys) plist)
    (setf (rary-edge-id edge) id)
    (puthash id edge rary--edges)
    (rary--send #'rary-core-put-edge (rary--edge-vector edge))
    (rary--send-side edge)
    (when (rary-edge-color edge)
      (rary--send-edge-color edge))
    (rary--record (list #'rary-delete-edge id))
    (rary--changed 'add 'edge id)
    (when (eq (rary-edge-kind edge) 'flow)
      (rary--clock))
    id))

(defun rary-update-edge (id &rest plist)
  "Change edge ID from PLIST.  Keys: :from :to :label :kind :data :color.
:from and :to move an end of the edge to another node, which must exist."
  (rary--check)
  (let* ((edge (rary--get-edge id))
         (old (progn
                (dolist (key '(:from :to))
                  (when (plist-member plist key)
                    (rary--get-node (plist-get plist key))))
                (rary--set 'rary-edge edge (append '((:from . rary--id-p) (:to . rary--id-p))
                                                   rary--edge-keys)
                           plist))))
    (rary--send #'rary-core-put-edge (rary--edge-vector edge))
    (rary--send-side edge)
    (rary--send-edge-color edge)
    (rary--record (cl-list* #'rary-update-edge id old))
    (rary--changed 'update 'edge id)
    (when (eq (rary-edge-kind edge) 'flow)
      (rary--clock))))

(defun rary-delete-edge (id)
  "Delete edge ID."
  (rary--check)
  (let* ((edge (rary--get-edge id))
         (from (rary-edge-from edge))
         (to (rary-edge-to edge))
         (plist (rary--plist 'rary-edge edge rary--edge-keys)))
    (run-hook-with-args 'rary-delete-functions 'edge id)
    (remhash id rary--edges)
    (rary--send #'rary-core-remove-edge id)
    (rary--set-selection rary--selected-nodes (remove id rary--selected-edges))
    (rary--record (cl-list* #'rary-add-edge from to :id id plist))
    (rary--changed 'delete 'edge id)))

(defun rary--edge-between (from to &optional except)
  "Return an edge from node FROM to node TO, or nil.
The edge with the ID EXCEPT does not count."
  (cl-loop for e being the hash-values of rary--edges
           thereis (and (equal (rary-edge-from e) from) (equal (rary-edge-to e) to)
                        (not (equal (rary-edge-id e) except)) e)))

(defun rary-edge (id)
  "Return edge ID, or nil."
  (rary--check)
  (gethash id rary--edges))

(defun rary-edges ()
  "Return the list of edges."
  (rary--check)
  (cl-loop for e being the hash-values of rary--edges collect e))

(defun rary-node-edges (node-id)
  "Return the list of edges from or to node NODE-ID."
  (rary--check)
  (rary--get-node node-id)
  (cl-loop for e being the hash-values of rary--edges
           when (or (equal (rary-edge-from e) node-id) (equal (rary-edge-to e) node-id))
           collect e))

(defun rary-clear ()
  "Remove all nodes and edges.  Empty the undo and redo stacks.
Keep the backdrop, the decor, the HUD and the popover: they are not nodes."
  (rary--check)
  (let ((edges (rary-edges))
        (nodes (rary-nodes)))
    (clrhash rary--edges)
    (clrhash rary--nodes)
    (setq rary--order nil rary--opacity nil)
    (rary--reset-undo)
    (rary--set-selection nil nil)
    (unless rary--bulk
      (rary--sync))
    (rary--schedule)
    (unless rary-inhibit-change-hooks
      (dolist (e edges)
        (run-hook-with-args 'rary-change-functions 'delete 'edge (rary-edge-id e)))
      (dolist (n nodes)
        (run-hook-with-args 'rary-change-functions 'delete 'node (rary-node-id n))))))

;;; Public API: backdrop and HUD

(defun rary-set-backdrop (rects)
  "Draw the rectangles RECTS below the edges and the nodes.
RECTS is a list of (X0 Y0 X1 Y1 TOP BOTTOM).  X0, Y0 and X1, Y1 are
world points.  The fill is a vertical gradient from the color TOP at
Y0 to the color BOTTOM at Y1.  The colors are integers #xRRGGBB.  The
rectangles draw in order, and the background dots do not draw.  Nil
removes the backdrop.  The backdrop is not an undo step and is not
saved.  `rary-clear' keeps it."
  (rary--check)
  (cl-check-type rects list)
  (dolist (r rects)
    (unless (and (eql (proper-list-p r) 6)
                 (cl-every #'numberp (take 4 r))
                 (cl-every (lambda (c) (and c (rary--color-p c))) (nthcdr 4 r)))
      (error "Bad backdrop rectangle, need (X0 Y0 X1 Y1 TOP BOTTOM): %S" r)))
  (rary-core-set-backdrop rary--board (vconcat (mapcar #'vconcat rects)))
  (setq rary--backdrop rects)
  (rary--schedule))

(defun rary-set-hud (items)
  "Show the texts ITEMS at fixed places on the canvas, above the scene.
ITEMS is a list of (TEXT FX PY ALIGN SIZE COLOR).  FX is the anchor x,
a fraction from 0.0 to 1.0 of the canvas width.  PY is the distance in
logical pixels from the top of the canvas to the top of the text.  A
negative PY is from the bottom of the canvas to the bottom of the
text.  ALIGN is `left', `center' or `right': the side of the text that
is on the anchor.  SIZE is the font size in points.  COLOR is an
integer #xRRGGBB, or nil for the title color of the theme.  The view
does not move the texts.  Nil removes them.  The HUD is not an undo
step and is not saved.  `rary-clear' keeps it.

An item can also be an image in its own colors:
\=(TEXT FX PY ALIGN SIZE COLOR :image FILE :size PX).  FILE is an
absolute SVG, PNG, JPEG or GIF file name.  The image fits in a square
of PX logical pixels (default 20) with its proportions, and has the
place of a text: FX, PY and ALIGN place it.  TEXT, SIZE and COLOR are
not used and can be nil.  A file that cannot be read shows nothing."
  (rary--check)
  (cl-check-type items list)
  (dolist (it items)
    (unless (pcase it
              (`(,text ,fx ,py ,align ,size ,color . ,props)
               (let ((image (plist-get props :image))
                     (px (plist-get props :size)))
                 (and (proper-list-p props) (cl-evenp (length props))
                      (cl-loop for k in props by #'cddr always (memq k '(:image :size)))
                      (numberp fx) (numberp py) (memq align '(left center right)) (rary--color-p color)
                      (if image
                          (and (rary--image-file-p image) (string-or-null-p text)
                               (or (null size) (numberp size))
                               (or (null px) (and (numberp px) (< 0 px) (<= px 1000))))
                        (and (stringp text) (numberp size) (not (plist-member props :size))))))))
      (error "Bad HUD item, need (TEXT FX PY ALIGN SIZE COLOR), or (TEXT FX PY ALIGN SIZE COLOR :image FILE :size PX) with an absolute SVG, PNG, JPEG or GIF file name and PX from 1 to 1000: %S" it)))
  (rary-core-set-hud rary--board (vconcat (mapcar #'rary--hud-vector items)))
  (setq rary--hud items)
  (rary--schedule))

(defun rary--hud-vector (item)
  "Return the module vector of the HUD ITEM (TEXT FX PY ALIGN SIZE COLOR . PROPS)."
  (pcase-let ((`(,text ,fx ,py ,align ,size ,color . ,props) item))
    (if-let* ((image (plist-get props :image)))
        (vector "" fx py (symbol-name align) (or (plist-get props :size) 20) color image)
      (vector text fx py (symbol-name align) size color))))

(defun rary-set-hud-style (outline width)
  "Set the outline of the HUD texts.
OUTLINE is an integer #xRRGGBB, or nil for no outline.  WIDTH is the
outline width in logical pixels, from 0 to 100, or nil for 3.  Without
a call, the outline is 3 pixels in the background color of the theme.
The style is not an undo step and is not saved."
  (rary--check)
  (unless (rary--color-p outline)
    (signal 'wrong-type-argument (list 'rary--color-p outline)))
  (unless (or (null width) (and (numberp width) (<= 0 width 100)))
    (error "Bad HUD outline width, need nil or 0 to 100: %S" width))
  (rary-core-set-hud-style rary--board outline width)
  (setq rary--hud-style (list outline width))
  (rary--schedule))

(defun rary-set-image-label-style (&rest plist)
  "Set the look of the labels of the nodes of kind `image'.
PLIST keys:
- :mode `pill' (default: the look of an edge label) or `text':
  semibold text with no pill.  A selected node keeps the color of
  its label in the `text' mode: its halo shows the selection.
- :color, the text color: an integer #xRRGGBB, or nil for the title
  color of the theme.
- :outline, an outline of 2 logical pixels: a color, or nil for no
  outline.
- :size, the font size in points (more than 0), or nil for the size of
  the theme font.  The label follows the zoom.
- :screen, non-nil for a label with a constant size on the screen: the
  size is in points on the screen, the zoom does not change it, and
  the label always shows as text.  Nil (default): the label follows the
  zoom.
:color, :outline and :size apply only to the `text' mode.  A missing
key has its default.  The style is not an undo step and is not saved."
  (rary--check)
  (cl-loop for (key val) on plist by #'cddr
           do (unless (pcase key
                        (:mode (memq val '(pill text)))
                        ((or :color :outline) (rary--color-p val))
                        (:size (or (null val) (and (numberp val) (> val 0) (<= val 1000))))
                        (:screen t))
                (error "Bad image label style %S: %S" key val)))
  (rary-core-set-image-label-style
   rary--board (vector (symbol-name (or (plist-get plist :mode) 'pill))
                       (plist-get plist :color) (plist-get plist :outline)
                       (plist-get plist :size) (and (plist-get plist :screen) t)))
  (setq rary--image-label-style (copy-sequence plist))
  (rary--schedule))

(defun rary-set-caption-style (&rest plist)
  "Set the look of the nodes of kind `caption'.
PLIST keys:
- :screen, non-nil for a text with a constant size on the screen: the
  text sizes of the markup are points on the screen, the zoom does not
  change them, and the text always shows.  The text stays centered on
  the box of the caption, and it wraps at the width W in logical
  pixels.  Nil (default): the text follows the zoom.
A missing key has its default.  The style is not an undo step and is
not saved."
  (rary--check)
  (cl-loop for (key _val) on plist by #'cddr
           do (unless (eq key :screen)
                (error "Bad caption style %S" key)))
  (when (cl-oddp (length plist))
    (error "Bad caption style, need KEY VALUE pairs: %S" plist))
  (rary-core-set-caption-style rary--board (vector (and (plist-get plist :screen) t)))
  (setq rary--caption-style (copy-sequence plist))
  (rary--schedule))

(defun rary-set-text-min-px (px)
  "Draw text smaller than PX logical pixels on the screen as bars.
PX is a number from 0 to 100.  The default is 7.  The value is not an
undo step and is not saved."
  (rary--check)
  (unless (and (numberp px) (<= 0 px 100))
    (error "Bad text size, need 0 to 100: %S" px))
  (rary-core-set-text-min-px rary--board px)
  (setq rary--text-min-px px)
  (rary--schedule))

;;; Public API: decor and popover

(defun rary--decor-vector (item)
  "Return the module vector of the decor ITEM, or signal an error.
The module checks the numbers."
  (pcase item
    ((and `(,layer ,kind ,coords ,fill ,parallax ,op)
          (guard (and (memq layer '(back front)) (memq kind '(rect ellipse path line))
                      (proper-list-p coords) (consp fill) (proper-list-p fill)
                      (memq op '(over saturation)))))
     (vector (symbol-name layer) (symbol-name kind) (vconcat coords)
             (vconcat (if (memq (car fill) '(linear radial))
                          (cons (symbol-name (car fill)) (cdr fill))
                        fill))
             parallax (symbol-name op)))
    (_ (error "Bad decor item, need (LAYER KIND COORDS FILL PARALLAX OP): %S" item))))

(defun rary-set-decor (items)
  "Draw the shapes ITEMS below the edges or above the nodes.
ITEMS is a list of (LAYER KIND COORDS FILL PARALLAX OP).  The items
draw in order.  They have no hit test and no selection.

LAYER is `back' (above the backdrop, below the edges and the nodes)
or `front' (above the nodes, below the popover, the HUD and the
minimap).

KIND and COORDS (a list of numbers, world units):
- `rect': (X0 Y0 X1 Y1 R), R is the corner radius (0 for square).
- `ellipse': (CX CY RX RY).
- `path': (X0 Y0 X1 Y1 X2 Y2 ...), a closed polygon of 3 points or more.
- `line': (X0 Y0 X1 Y1 WIDTH), WIDTH in logical pixels (the zoom does
  not change it).

FILL is (COLOR ALPHA), (linear X0 Y0 X1 Y1 COLOR0 ALPHA0 COLOR1
ALPHA1) from the world point X0, Y0 to X1, Y1, or (radial CX CY R
COLOR0 ALPHA0 COLOR1 ALPHA1) from the center to the radius R.  A
color is an integer #xRRGGBB, an alpha a number from 0.0 to 1.0.

PARALLAX is a number from 0.0 to 1.0.  At 1.0 the item follows the
world.  At P the item moves (1 - P) * VIEW-X world units more in x, so
it seems far: 0.5 moves at half the speed of the world in x.

OP is `over' (a normal fill) or `saturation': the item gives its
saturation to the pixels below it.  A gray item with OP `saturation'
in the front layer makes a part of the scene gray.

Nil removes the decor.  The decor is not an undo step and is not
saved.  `rary-clear' keeps it."
  (rary--check)
  (cl-check-type items list)
  (rary-core-set-decor rary--board (vconcat (mapcar #'rary--decor-vector items)))
  (setq rary--decor items)
  (rary--schedule))

(defun rary-show-popover (id title subtitle accent buttons)
  "Show a popover above node ID, or below it when there is no room above.
The popover is a card with a bar in the color ACCENT (an integer
#xRRGGBB), the bold TITLE, the SUBTITLE below it, and buttons at the
right.  TITLE and SUBTITLE are strings or nil.  BUTTONS is a list of
\(KEY . ICON-FILE) or (KEY ICON-FILE TIP): KEY is a symbol, ICON-FILE
the absolute name of an SVG or PNG file, drawn in the text color of
the theme.  TIP is a string: the button under the pointer gets a
stronger fill and shows TIP below the popover (above it when there is
no room below).  The popover has a constant size on the screen.  When
node ID does not exist, no popover shows.

A click on a button runs `rary-popover-functions' with ID and KEY.
`rary-hit' and `rary-hover-functions' give (popover ID KEY) on the
popover, with KEY nil outside the buttons.  Show the popover from a
function of `rary-hover-functions': it stays open while the pointer
goes from the node to the popover.

Return nil when an icon file cannot be read, else t."
  (rary--check)
  (unless (and (rary--id-p id) (string-or-null-p title) (string-or-null-p subtitle)
               accent (rary--color-p accent) (proper-list-p buttons)
               (cl-every (lambda (b)
                           (and (consp b) (car b) (symbolp (car b))
                                (or (stringp (cdr b))
                                    (and (proper-list-p b) (= (length b) 3)
                                         (stringp (nth 1 b)) (stringp (nth 2 b))))))
                         buttons))
    (error "Bad popover, need ID TITLE SUBTITLE ACCENT ((KEY . ICON-FILE) or (KEY ICON-FILE TIP)...): %S"
           (list id title subtitle accent buttons)))
  (let ((v (vector id (or title "") (or subtitle "") accent
                   (vconcat (mapcar (lambda (b)
                                      (if (stringp (cdr b))
                                          (vector (symbol-name (car b)) (cdr b))
                                        (vector (symbol-name (car b)) (nth 1 b) (nth 2 b))))
                                    buttons)))))
    (prog1 (rary-core-set-popover rary--board v)
      (setq rary--popover id
            rary--popover-vector v)
      (rary--schedule))))

(defun rary-hide-popover ()
  "Remove the popover.  Do nothing when there is no popover."
  (rary--check)
  (when rary--popover
    (rary-core-set-popover rary--board nil)
    (rary-core-set-popover-hover rary--board nil)
    (setq rary--popover nil rary--popover-vector nil rary--popover-hover nil)
    (rary--schedule)))

(defun rary-popover ()
  "Return the node ID of the popover, or nil."
  (rary--check)
  rary--popover)

;;; Public API: toolbar

(defconst rary--toolbar-places
  '(top-left top-right bottom-left bottom-right top bottom left right)
  "Places of `rary-set-toolbar'.")

(defconst rary--toolbar-keys '(:key :icon :tip :state :badge :progress :color :spin)
  "Keys of a toolbar button plist.")

(defun rary--toolbar-button (b)
  "Return the module vector of the toolbar button plist B, or signal an error."
  (let ((key (plist-get b :key))
        (icon (plist-get b :icon))
        (tip (plist-get b :tip))
        (state (or (plist-get b :state) 'normal))
        (badge (plist-get b :badge))
        (progress (plist-get b :progress))
        (color (plist-get b :color))
        (spin (plist-get b :spin)))
    (unless (and (proper-list-p b) (cl-evenp (length b))
                 (cl-loop for k in b by #'cddr always (memq k rary--toolbar-keys))
                 (symbolp key) (string-or-null-p icon) (string-or-null-p tip)
                 (memq state '(normal on off)) (string-or-null-p badge)
                 (or (null progress) (and (numberp progress) (<= 0 progress 1)))
                 (or (null color) (and (stringp color)
                                       (string-match-p "\\`#[[:xdigit:]]\\{6\\}\\'" color)))
                 (memq spin '(nil t)))
      (error "Bad toolbar button, need (:key SYM :icon FILE :tip STR :state normal|on|off \
:badge STR :progress NUM :color \"#RRGGBB\" :spin BOOL): %S" b))
    (vconcat (vector (if key (symbol-name key) "") icon (or tip "") (symbol-name state)
                     (or badge "") progress)
             (and (or color spin)
                  (vector (and color (string-to-number (substring color 1) 16)) spin)))))

(defun rary--send-toolbar (place buttons)
  "Check PLACE and BUTTONS, send them to the module and keep them.
Return nil when an icon file cannot be read, else t."
  (unless (and (memq place rary--toolbar-places) (proper-list-p buttons))
    (error "Bad toolbar, need PLACE in %S and a list of buttons: %S"
           rary--toolbar-places (list place buttons)))
  (mapc #'rary--toolbar-button buttons)
  (setq rary--toolbar (list place (copy-sequence buttons)))
  (prog1 (rary--sync-toolbar)
    (rary--clock)))

(defun rary--framework-buttons ()
  "Return the toolbar buttons of the framework, a list of plists.
The list has the appearance button when `rary-appearance-button' is
non-nil.  The button shows the appearance that a click gives."
  (when rary-appearance-button
    (let* ((dark (rary-dark-p))
           (key (where-is-internal #'rary-toggle-appearance nil t))
           (tip (if dark "Light appearance" "Dark appearance")))
      (list (list :key rary--appearance-key
                  :icon (expand-file-name (if dark "icons/sun.svg" "icons/moon.svg") rary--directory)
                  :tip (if key (format "%s (%s)" tip (key-description key)) tip))))))

(defun rary--sync-toolbar ()
  "Send the toolbar of `rary-set-toolbar' and the framework buttons to the module.
The framework buttons (`rary--framework-buttons') are a slot at the
end of the toolbar, after a separator, or a bar at the top right when
the board has no toolbar.  `rary-toolbar' gives only the buttons of
`rary-set-toolbar'.  Return nil when an icon file cannot be read, else t."
  (pcase-let* ((own (rary--framework-buttons))
               (`(,place ,buttons) rary--toolbar)
               (all (if (and buttons own) (append buttons '(nil) own) (or buttons own))))
    (prog1 (rary-core-set-toolbar
            rary--board (and (or place own)
                             (vector (symbol-name (or place 'top-right))
                                     (vconcat (mapcar #'rary--toolbar-button all)))))
      (rary--schedule))))

(defun rary-set-toolbar (place buttons)
  "Show a bar of buttons BUTTONS at the place PLACE of the canvas.
PLACE is `top-left', `top-right', `bottom-left', `bottom-right', `top'
or `bottom' (centered) for a row of buttons, or `left' or `right'
\(centered) for a column.  Nil PLACE removes the toolbar.

BUTTONS is a list of plists with the keys:
- :key, a symbol.  A plist without :key (for example nil) is a
  separator, a thin line.
- :icon, the absolute name of an SVG or PNG file, drawn in the text
  color of the theme, or nil.
- :tip, the text that shows next to the button under the pointer, for
  example \"Calendar (j)\", or nil.
- :state, `normal' (default), `on' (a pressed button with a light
  fill in the selection color) or `off' (gray, no click).
- :badge, a short string in a pill at the top right of the button,
  or nil.
- :progress, nil or a number from 0 to 1: a ring around the icon.
- :color, nil or a color \"#RRGGBB\": the color of the ring arc and
  of the badge in place of the selection color.
- :spin, nil or t.  With t, a quarter ring turns around the icon,
  once per second, clockwise, in place of :progress.  It turns on
  the animation clock of the board, as a flow edge: only while a
  window shows the board, `rary-animate' is non-nil and a frame of
  the board has the focus.  Else it stays still.

The toolbar has a constant size on the screen and is above all other
elements.  A click on a button runs `rary-toolbar-functions' with its
key, and changes neither the selection nor the view.  `rary-hit' and
`rary-hover-functions' give (toolbar KEY) on the toolbar, with KEY nil
outside the active buttons.  `rary-update-toolbar-button' changes one
button.  The toolbar is not an undo step and is not saved.
`rary-clear' keeps it.  The appearance button of
`rary-appearance-button' is at the end of the toolbar, after a
separator, with the key `rary-appearance': a click on it does not run
`rary-toolbar-functions'.

Return nil when an icon file cannot be read, else t."
  (rary--check)
  (if (null place)
      (progn (rary-core-set-toolbar-hover rary--board nil)
             (setq rary--toolbar nil rary--toolbar-hover nil)
             (rary--sync-toolbar)
             t)
    (rary--send-toolbar place buttons)))

(defun rary-update-toolbar-button (key &rest plist)
  "Change the toolbar button KEY with the keys and values of PLIST.
The keys are those of `rary-set-toolbar', except :key.  For example
\(rary-update-toolbar-button \='mail :badge \"4\").  An unknown KEY
signals an error.  Return nil when an icon file cannot be read, else t."
  (rary--check)
  (when (plist-member plist :key)
    (error "The key of a toolbar button does not change: %S" plist))
  (let ((old (cl-find key (cadr rary--toolbar) :key (lambda (b) (plist-get b :key)))))
    (unless (and key old)
      (error "No toolbar button %S" key))
    (let ((new (copy-sequence old)))
      (cl-loop for (k v) on plist by #'cddr
               do (setq new (plist-put new k v)))
      (rary--send-toolbar (car rary--toolbar)
                          (mapcar (lambda (b) (if (eq b old) new b)) (cadr rary--toolbar))))))

(defun rary-toolbar ()
  "Return the toolbar as a list (PLACE BUTTONS), or nil.
See `rary-set-toolbar'."
  (rary--check)
  rary--toolbar)

;;; Public API: selection

(defun rary-select (node-ids &optional edge-ids)
  "Replace the selection with the lists NODE-IDS and EDGE-IDS."
  (rary--check)
  (mapc #'rary--get-node node-ids)
  (mapc #'rary--get-edge edge-ids)
  (rary--set-selection (delete-dups (copy-sequence node-ids))
                       (delete-dups (copy-sequence edge-ids))))

(defun rary-selected-nodes ()
  "Return the list of selected node IDs, in selection order."
  (rary--check)
  rary--selected-nodes)

(defun rary--selectable-nodes ()
  "Return the nodes in z-order without the nodes of kind `caption'."
  (cl-remove-if (lambda (n) (eq (rary-node-kind n) 'caption)) (rary-nodes)))

(defun rary--toggle (id ids)
  "Return the list IDS without ID when ID is in it, else with ID at the end."
  (if (member id ids) (remove id ids) (append ids (list id))))

(defun rary--nodes-in-rect (nodes x0 y0 x1 y1)
  "Return the IDs of the NODES that intersect a world rectangle.
X0, Y0 and X1, Y1 are two opposite corners in any order.  Keep the
order of NODES."
  (let ((l (min x0 x1)) (r (max x0 x1)) (top (min y0 y1)) (bottom (max y0 y1)))
    (cl-loop for n in nodes
             when (and (< (rary-node-x n) r) (> (+ (rary-node-x n) (rary-node-w n)) l)
                       (< (rary-node-y n) bottom) (> (+ (rary-node-y n) (rary-node-h n)) top))
             collect (rary-node-id n))))

(defconst rary--directions '((left -1 . 0) (right 1 . 0) (up 0 . -1) (down 0 . 1))
  "Alist (DIRECTION UX . UY) of unit vectors in world coordinates.")

(defun rary--nearest (from nodes dir)
  "Return the node of NODES nearest to node FROM in direction DIR, or nil.
DIR is `left', `right', `up' or `down'.  Distances go from center to
center.  A node is a candidate only when its center is in the 90
degree cone of DIR from the center of FROM."
  (let* ((u (alist-get dir rary--directions))
         (cx (+ (rary-node-x from) (/ (rary-node-w from) 2.0)))
         (cy (+ (rary-node-y from) (/ (rary-node-h from) 2.0)))
         best best-d)
    (dolist (n nodes)
      (let* ((dx (- (+ (rary-node-x n) (/ (rary-node-w n) 2.0)) cx))
             (dy (- (+ (rary-node-y n) (/ (rary-node-h n) 2.0)) cy))
             (along (+ (* dx (car u)) (* dy (cdr u))))
             (d (+ (* dx dx) (* dy dy))))
        (when (and (not (eq n from)) (> along 0)
                   (<= (abs (- (* dx (cdr u)) (* dy (car u)))) along)
                   (or (null best) (< d best-d)))
          (setq best n best-d d))))
    best))

(defun rary-selected-edges ()
  "Return the list of selected edge IDs."
  (rary--check)
  rary--selected-edges)

;;; Public API: view and geometry

(defun rary-view ()
  "Return the view as (X Y ZOOM).  X, Y is the world point at the top left."
  (rary--check)
  (list rary--view-x rary--view-y rary--zoom))

(defun rary--put-view (x y zoom)
  "Set the view to X, Y and ZOOM, clamped to 0.1..4.0, and schedule a redraw."
  (setq rary--view-x (float x)
        rary--view-y (float y)
        rary--zoom (min 4.0 (max 0.1 (float zoom))))
  (rary--schedule))

(defun rary-set-view (x y zoom)
  "Show world point X, Y at the top left, with ZOOM clamped to 0.1..4.0.
Stop the view animation."
  (rary--check)
  (rary--stop 'view)
  (setq rary--view-goal nil)
  (rary--put-view x y zoom))

(defun rary--fit-target (&optional margin max-zoom bounds)
  "Return the view (X Y ZOOM) that shows all nodes.
MARGIN is in pixels (default 40).  MAX-ZOOM caps the zoom (default
4.0).  BOUNDS is a world box [X Y W H] to show in place of all
nodes.  Without nodes, return the world origin at zoom 1."
  (pcase (or bounds (rary-core-bounds rary--board))
    ('nil (list 0.0 0.0 1.0))
    (`[,x ,y ,bw ,bh]
     (let* ((margin (or margin 40.0))
            (w (rary--width))
            (h (rary--height))
            (fit (min (/ (max 1.0 (- w (* 2 margin))) (max 1.0 bw))
                      (/ (max 1.0 (- h (* 2 margin))) (max 1.0 bh))))
            (zoom (min (or max-zoom 4.0) 4.0 (max 0.1 (/ fit rary--scale))))
            (s (* zoom rary--scale)))
       (list (- (+ x (/ bw 2.0)) (/ w 2.0 s)) (- (+ y (/ bh 2.0)) (/ h 2.0 s)) zoom)))))

(defun rary-fit-target (&optional margin max-zoom bounds)
  "Return the view (X Y ZOOM) that shows all nodes of the board.
MARGIN is in canvas pixels (default 40).  MAX-ZOOM caps the zoom
\(default 4.0).  BOUNDS is a world box [X Y W H] to show in place of
all nodes.  Without nodes, return the world origin at zoom 1.  The
view does not change: give the value to `rary-set-view' or to
`rary-animate-view', for example
\(apply #\='rary-set-view (rary-fit-target nil 1.25)).  The canvas has
the size of the window after its first display."
  (rary--check)
  (rary--fit-target margin max-zoom bounds))

(defun rary-fit-view (&optional max-zoom)
  "Show all nodes with a margin of 40 pixels, with a short animation.
MAX-ZOOM caps the zoom (default 4.0).  Without nodes, show the world
origin at zoom 1."
  (interactive)
  (rary--check)
  (apply #'rary-animate-view (rary--fit-target nil max-zoom)))

(defun rary-zoom-to-selection ()
  "Move the view to show the selected nodes with a margin.
The zoom is at most 2.0, so that one small card does not fill the
screen.  Without a selected node, show all nodes as `rary-fit-view'.
The view moves with an ease-in-out motion of 0.35 seconds."
  (interactive)
  (rary--check)
  (let ((nodes (delq nil (mapcar #'rary-node rary--selected-nodes))))
    (apply #'rary-animate-view
           (append (if (not nodes)
                       (rary--fit-target)
                     (let ((x0 (apply #'min (mapcar #'rary-node-x nodes)))
                           (y0 (apply #'min (mapcar #'rary-node-y nodes)))
                           (x1 (apply #'max (mapcar (lambda (n) (+ (rary-node-x n) (rary-node-w n))) nodes)))
                           (y1 (apply #'max (mapcar (lambda (n) (+ (rary-node-y n) (rary-node-h n))) nodes))))
                       (rary--fit-target (* 80.0 rary--scale) 2.0
                                         (vector x0 y0 (- x1 x0) (- y1 y0)))))
                   '(0.35)))))

(defun rary-zoom-reset ()
  "Move the view to zoom 1 around the center of the canvas.
The view moves with an ease-in-out motion of 0.35 seconds."
  (interactive)
  (rary--check)
  (let* ((c (rary-pixel-to-world (/ (rary--width) 2.0) (/ (rary--height) 2.0)))
         (s rary--scale))
    (rary-animate-view (- (car c) (/ (rary--width) 2.0 s)) (- (cdr c) (/ (rary--height) 2.0 s))
                       1.0 0.35)))

(defun rary-reveal-node (id)
  "Pan the view the minimum amount to show node ID with a margin of 20 pixels.
Keep the zoom.  When the node is larger than the view, show its top
left.  The view moves with a short animation."
  (rary--check)
  (let* ((n (rary--get-node id))
         (s (* rary--zoom rary--scale))
         (m (/ 20.0 s)))
    (cl-flet ((start (v x w size)
                (cond ((< (- x m) v) (- x m))
                      ((> (+ x w m) (+ v size)) (min (- x m) (- (+ x w m) size)))
                      (t v))))
      (rary-animate-view (start rary--view-x (rary-node-x n) (rary-node-w n) (/ (rary--width) s))
                         (start rary--view-y (rary-node-y n) (rary-node-h n) (/ (rary--height) s))
                         rary--zoom))))

(defun rary-pixel-to-world (px py)
  "Return the world point (X . Y) at canvas pixel PX, PY."
  (rary--check)
  (let ((s (* rary--zoom rary--scale)))
    (cons (+ rary--view-x (/ px s)) (+ rary--view-y (/ py s)))))

(defun rary-hit (px py)
  "Return the top element at canvas pixel PX, PY, or nil.
The result is (node ID PART) with PART `body', `port' or `resize',
\(edge ID), (edge ID END) on the grab handle of the end END (`from'
or `to') of a selected edge, (popover ID KEY) with KEY the symbol of
the button, or nil outside the buttons, or (toolbar KEY) with KEY
the symbol of an active button, or nil on the rest of the toolbar, or
\(actions ID KEY) on the action bar of node ID (see `rary-actions'),
with KEY nil outside the buttons, or (title) on the board title.  While a panel
shows (see `rary-show-panel'), the result is (panel nil) on the
panel, (panel banner) on its banner, (panel choice KEY VALUE) or
\(panel chips KEY VALUE) on a row or an option, (panel toggle KEY) on
a switch, (panel field KEY) on a text field, (panel button KEY) on a
button, (panel action KEY) on a button of a buttons item, (panel
calendar KEY DATE) on a day of a calendar,
\(panel calendar KEY previous) and (panel calendar KEY next) on its
month buttons, and nil out of the panel.  On the toast (see
`rary-show-toast'), it is (toast action) on its button
and (toast nil) on the rest.  The toast is on top of all, then the
panel, the toolbar, the board title, the action bar and the popover.
A node of kind `image' has no port and no resize handle.  A node of
kind `caption' is never hit.  The tolerance for edges is 6 pixels."
  (rary--check)
  (let* ((w (rary-pixel-to-world px py))
         (hit (rary-core-hit rary--board (car w) (cdr w)
                             (/ 6.0 rary--zoom))))
    (cond ((null hit) nil)
          ((equal (aref hit 0) "panel")
           (rary-panel--element (aref hit 1) (aref hit 2) (aref hit 3)))
          ((equal (aref hit 0) "title") (list 'title))
          ((equal (aref hit 0) "toast") (list 'toast (and (equal (aref hit 1) "action") 'action)))
          ((equal (aref hit 0) "edge")
           (if (equal (aref hit 2) "")
               (list 'edge (aref hit 1))
             (list 'edge (aref hit 1) (intern (aref hit 2)))))
          ((equal (aref hit 0) "toolbar")
           (list 'toolbar (and (> (length (aref hit 1)) 0) (intern (aref hit 1)))))
          ((equal (aref hit 0) "popover")
           (list 'popover (aref hit 1) (and (> (length (aref hit 2)) 0) (intern (aref hit 2)))))
          ((equal (aref hit 0) "actions")
           (list 'actions (aref hit 1) (and (> (length (aref hit 2)) 0) (intern (aref hit 2)))))
          (t (list 'node (aref hit 1) (intern (aref hit 2)))))))

(defun rary-node-fit-height (id)
  "Set the height of node ID to the height that its text needs."
  (rary--check)
  (rary--get-node id)
  (rary-update-node id :h (rary-core-text-height rary--board id)))

(defun rary-redraw ()
  "Draw the board now and cancel the pending redraw.
Return the module draw time in milliseconds, or nil when no graphic
window shows the board.  When no window shows the board, the board
stays dirty: `rary--shown' draws it when a window shows it again."
  (rary--check)
  (run-hooks 'rary--before-redraw-hook)
  (let ((view (list rary--view-x rary--view-y rary--zoom)))
    (unless (equal view rary--hooked-view)
      (setq rary--hooked-view view)
      (run-hooks 'rary-view-changed-hook)))
  (when rary--timer
    (cancel-timer rary--timer)
    (setq rary--timer nil))
  (let ((win (get-buffer-window nil t)))
    (when win
      (setq rary--dirty nil))
    (when (and win (display-graphic-p (window-frame win)))
      (unless (eq rary-show-dirty rary--dirty-overlay)
        (setq rary--dirty-overlay rary-show-dirty)
        (rary-core-set-dirty-overlay rary--board rary-show-dirty))
      (prog1 (let* ((key (list (rary--width) (rary--height) rary--view-x rary--view-y
                               (* rary--zoom rary--scale)))
                    (partial (and (not rary-full-redraw) (equal key rary--last-render))))
               (setq rary--last-render key)
               (apply (if partial #'rary-core-render-partial #'rary-core-render)
                      rary--board rary--canvas key))
        (canvas-refresh rary--canvas)
        ;; An animated image came into the view: start the clock.
        (unless (or rary--anim-timer (eq rary--in-tick (current-buffer)))
          (when (rary--ambient-p)
            (rary--clock)))))))

;;; Animation

;; One clock for each board: a one-shot timer that draws a frame and
;; plans the next one.  It runs only while a window shows the board
;; and the board has a running animation, a flow edge, or an animated
;; image in the view of the last draw, or a spinning toolbar button.
;; A flow edge, an animated image and a spin need the focus on a frame
;; of the board.  A running animation or a flow edge draws at 60 frames
;; per second.  Animated images and spins alone draw at the larger of
;; `rary--ambient-rate' and `rary--spin-fps'.  A one-shot timer does
;; not run frames late to catch up, as a repeat timer does.

(defconst rary--frame-time (/ 1.0 60) "Seconds between two animation frames.")

(defconst rary--spin-fps 20
  "Frames per second of the clock for a spinning toolbar button alone.
A spin turns once per second: 20 frames give steps of 18 degrees.")

(defun rary--ease (u)
  "Return the ease-in-out value of U for a motion from 0 to 1.
U is clamped to 0..1.  The curve is a cubic, slow at the two ends.
It gives exactly 0.0 for 0 and exactly 1.0 for 1."
  (let ((u (min 1.0 (max 0.0 (float u)))))
    (if (< u 0.5)
        (* 4 u u u)
      (- 1 (/ (expt (- 2 (* 2 u)) 3) 2)))))

(defun rary--ease-out (u)
  "Return the ease-out value of U for a motion from 0 to 1.
U is clamped to 0..1.  The curve is a cubic, fast at the start and
slow at the end.  It gives exactly 0.0 for 0 and exactly 1.0 for 1."
  (let ((u (min 1.0 (max 0.0 (float u)))))
    (- 1.0 (expt (- 1.0 u) 3))))

(defun rary--visible-p ()
  "Return non-nil when a window on a visible frame shows the board."
  (get-buffer-window nil 'visible))

(defun rary--flow-p ()
  "Return non-nil when the board has a flow edge."
  (cl-loop for e being the hash-values of rary--edges thereis (eq (rary-edge-kind e) 'flow)))

(defun rary--spin-p ()
  "Return non-nil when a toolbar button has :spin."
  (cl-loop for b in (cadr rary--toolbar) thereis (plist-get b :spin)))

(defun rary--focus-p ()
  "Return non-nil when a visible frame that shows the board has the focus.
A frame that is not graphic counts as a frame with the focus."
  (cl-loop for w in (get-buffer-window-list nil nil 'visible)
           for f = (window-frame w)
           thereis (or (not (display-graphic-p f)) (frame-focus-state f))))

(defun rary--ambient-p ()
  "Return non-nil when the last draw showed an animated image."
  (and (> rary-ambient-fps 0) (rary-core-animated-visible-p rary--board)))

(defun rary--ambient-rate ()
  "Return the frame rate of the clock for the animated images, or nil.
It is the least common multiple of the images per second (rounded up)
of the nodes with two or more frames, at most `rary-ambient-fps'."
  ;; ponytail: the rate counts all the animated nodes, not only the
  ;; nodes in the view; ask the module for the rates of the view if a
  ;; fast node out of the view makes slow boards draw too often.
  (let ((rate nil))
    (cl-loop for n being the hash-values of rary--nodes
             when (cdr (rary-node-frames n))
             do (setq rate (cl-lcm (or rate 1) (ceiling (or (rary-node-fps n) 8))))
             until (and rate (>= rate rary-ambient-fps)))
    (and rate (> rary-ambient-fps 0) (min rate rary-ambient-fps))))

(defun rary--clock ()
  "Start the animation clock when the board has something to animate."
  (when (and (not rary--anim-timer) rary--board (rary--visible-p)
             (or rary--anims
                 (and rary-animate (rary--focus-p)
                      (or (rary--ambient-p) (rary--flow-p) (rary--spin-p)))))
    (setq rary--anim-timer (run-with-timer 0 nil #'rary--tick (current-buffer)))))

(defun rary--focus-changed ()
  "Start the clock of the boards on the visible frames that need it.
This is in `after-focus-change-function'.  A clock without the focus
stops at its next frame."
  (walk-windows (lambda (w)
                  (with-current-buffer (window-buffer w)
                    (when (derived-mode-p 'rary-mode)
                      (rary--clock))))
                nil 'visible))

(defun rary--tick (buffer)
  "Draw one animation frame of the board in BUFFER and plan the next one.
When no window shows the board or `rary-animate' is nil, put the
animations at their end state and stop the clock."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq rary--anim-timer nil)
      (let ((now (float-time)))
        (if (not (and rary-animate (rary--visible-p)))
            (while rary--anims
              (rary--stop (caar rary--anims) t))
          (let ((rary--in-tick buffer))
            (dolist (a rary--anims)
              (unless (funcall (cdr a) now)
                (setq rary--anims (delq a rary--anims))))
            (rary-core-set-time rary--board now)
            (rary-redraw))
          ;; An animation that started in this tick started a clock:
          ;; stop it, so that one clock draws each frame once.
          (when rary--anim-timer
            (cancel-timer rary--anim-timer)
            (setq rary--anim-timer nil))
          (let* ((focus (rary--focus-p))
                 (dt (cond ((or rary--anims (and focus (rary--flow-p))) rary--frame-time)
                           (focus
                            (let ((rate (max (if (rary--spin-p) rary--spin-fps 0)
                                             (or (and (rary--ambient-p) (rary--ambient-rate)) 0))))
                              (and (> rate 0) (/ 1.0 rate)))))))
            (when dt
              ;; At least 2 ms: a frame longer than DT would else make a
              ;; timer that is due at once, and Emacs would not paint the
              ;; frame or read the keys until the animation ends.
              (setq rary--anim-timer
                    (run-with-timer (max 0.002 (- (+ now dt) (float-time))) nil
                                    #'rary--tick buffer)))))))))

(defun rary--animate (key fn)
  "Run the animation FN in place of the running animation KEY.
KEY is `view', `layout' or (fade . ID).  At each frame, the clock
calls FN with the time in seconds, and FN returns nil when it ends.
FN with the time 1.0e+INF goes to its end state, FN with nil stops in
its current state; both return nil when the animation ended.  When
`rary-animate' is nil or no window shows the board, run FN to its end
state now."
  (rary--stop key)
  (if (not (and rary-animate (rary--visible-p)))
      (while (funcall fn 1.0e+INF))
    (push (cons key fn) rary--anims)
    (rary--clock)))

(defun rary--stop (key &optional finish)
  "Stop the running animation KEY.  With FINISH, put it at its end state."
  (when-let* ((a (assoc key rary--anims)))
    (setq rary--anims (delq a rary--anims))
    (if finish
        (while (funcall (cdr a) 1.0e+INF))
      (funcall (cdr a) nil))))

(defun rary-run-animation (key fn)
  "Run the animation FN in place of the running animation KEY.
KEY is any value; `equal' compares two keys.  rary uses the keys
`view', `layout' and (fade . ID): do not use them.  At each frame, the
clock calls FN with the time in seconds, and FN returns nil when it
ends.  FN with the time 1.0e+INF goes to its end state, FN with nil
stops in its current state; both return nil when the animation ended.
When `rary-animate' is nil or no window shows the board, run FN to its
end state now.  See `rary-stop-animation'."
  (rary--check)
  (rary--animate key fn))

(defun rary-stop-animation (key &optional finish)
  "Stop the running animation KEY.  With FINISH, put it at its end state.
See `rary-run-animation'."
  (rary--check)
  (rary--stop key finish))

;;; Screen transition

(declare-function rary-core-set-veil "rary-core" (board veil))

(defvar-local rary--transition nil
  "The running screen transition, a plist, or nil.
See `rary-run-transition'.")

(defvar rary--transition-map
  (let ((map (make-sparse-keymap)))
    (dolist (mod '("" "S-" "C-" "M-" "A-"))
      (dolist (kind '("down-mouse" "mouse" "double-down-mouse" "double-mouse"
                      "triple-down-mouse" "triple-mouse" "drag-mouse"))
        (dotimes (i 3)
          (keymap-set map (format "%s<%s-%d>" mod kind (1+ i)) #'ignore))))
    map)
  "Keys of a board during a transition: the mouse buttons do nothing.
It is in `minor-mode-overriding-map-alist' with the variable
`rary--transition', after the keys of a panel.")

(defun rary--world-pixel (x y)
  "Return the canvas pixel (PX . PY) of the world point X, Y."
  (let ((s (* rary--zoom rary--scale)))
    (cons (* (- x rary--view-x) s) (* (- y rary--view-y) s))))

(defun rary--transition-veil (tr amount center)
  "Send the veil of the transition TR to the module, and redraw.
AMOUNT is 0 (open) to 1 (covered), CENTER the canvas pixel (PX . PY)
of the iris or nil for the canvas center."
  (rary-core-set-veil
   rary--board
   (and (> amount 0)
        (let ((iris (eq (plist-get tr :kind) 'iris))
              (a (min 1.0 (float amount))))
          (vector (plist-get tr :rgb) (if iris 1.0 a) (and iris (- 1.0 a))
                  (car center) (cdr center)))))
  (rary--schedule))

(defun rary--transition-step (tr now)
  "Draw the frame at the time NOW of the transition TR.
Return nil when the transition ended.  NOW nil or 1.0e+INF ends it at
once: it calls :midpoint when it did not run yet, then :done."
  (when (eq rary--transition tr)
    (let* ((e (- (or now 1.0e+INF) (plist-get tr :start)))
           (close (plist-get tr :close))
           (hold (plist-get tr :hold))
           (open (plist-get tr :open))
           (at (lambda (x y) (and x (rary--world-pixel x y)))))
      (if (< e close)
          (progn (rary--transition-veil tr (rary--ease (/ e close))
                                        (funcall at (plist-get tr :x) (plist-get tr :y)))
                 t)
        (unless (plist-get tr :mid)
          ;; The screen is covered: the client changes the scene and the view.
          (let ((center (funcall at (plist-get tr :x) (plist-get tr :y))))
            (rary--transition-veil tr 1.0 center)
            (setq tr (plist-put tr :mid t))
            (setq tr (plist-put tr :at center))
            (when-let* ((f (plist-get tr :midpoint)))
              (funcall f))))
        (cond
         ;; The midpoint can stop the transition.
         ((not (eq rary--transition tr)) nil)
         ((< e (+ close hold)) (rary--transition-veil tr 1.0 (plist-get tr :at)) t)
         ((< e (+ close hold open))
          (rary--transition-veil tr (- 1.0 (rary--ease (/ (- e close hold) open)))
                                 (if (plist-get tr :x2)
                                     (funcall at (plist-get tr :x2) (plist-get tr :y2))
                                   (plist-get tr :at)))
          t)
         (t (rary--transition-veil tr 0 nil)
            (setq rary--transition nil)
            (when-let* ((f (plist-get tr :done)))
              (funcall f))
            nil))))))

(defun rary-run-transition (kind &rest props)
  "Cover the canvas, call :midpoint, then show it again.
KIND is `iris' (a veil with a round hole that closes on a point, then
opens on a point) or `fade' (a uniform veil that fades in, then out).
The veil draws above the board, the decor and the HUD, below the
panel and the toast.  PROPS is a plist:

- :x :y, a world point: the center of the iris that closes (default:
  the center of the view).
- :x2 :y2, a world point: the center of the iris that opens, at its
  place after :midpoint (default: the screen point of :x :y).
- :color, the color of the veil (default \"#000000\").
- :close, :hold and :open, the seconds of the close, of the full veil
  and of the open (default 0.35, 0.08 and 0.35).
- :midpoint, a function with no argument, called once in the board
  buffer while the veil covers the canvas: the client changes the
  scene and the view there.
- :done, a function with no argument, called at the end.

The radius of the iris goes from the distance to the farthest corner
of the canvas to 0, then back, with an ease-in-out; the fade goes from
0 to 1 opacity, then back.  The animation runs on the animation clock
of the board.  During a transition, a mouse press on the board does
nothing; the keys work.  A new transition first ends the running one
\(see `rary-stop-transition').  With `rary-animate' nil or no window on
the board, the transition ends at once: :midpoint, then :done.  A bad
argument signals an error.  Return t."
  (rary--check)
  (unless (memq kind '(iris fade))
    (error "Bad transition kind, need iris or fade: %S" kind))
  (unless (and (proper-list-p props) (cl-evenp (length props))
               (cl-loop for k in props by #'cddr
                        always (memq k '(:x :y :x2 :y2 :color :close :hold :open :midpoint :done))))
    (error "Bad transition props, the keys are :x :y :x2 :y2 :color :close :hold :open :midpoint :done: %S"
           props))
  (dolist (p '((:x . :y) (:x2 . :y2)))
    (let ((x (plist-get props (car p))) (y (plist-get props (cdr p))))
      (unless (or (and (null x) (null y)) (and (numberp x) (numberp y)))
        (error "Bad transition %s %s, need two numbers or nil: %S %S" (car p) (cdr p) x y))))
  (dolist (k '(:close :hold :open))
    (let ((v (plist-get props k)))
      (unless (or (null v) (and (numberp v) (>= v 0)))
        (error "Bad transition %s, need seconds (0 or more): %S" k v))))
  (dolist (k '(:midpoint :done))
    (unless (or (null (plist-get props k)) (functionp (plist-get props k)))
      (error "Bad transition %s, need a function: %S" k (plist-get props k))))
  (let ((color (or (plist-get props :color) "#000000")))
    (unless (and (stringp color)
                 (or (string-match-p "\\`#[[:xdigit:]]\\{6\\}\\'" color) (color-name-to-rgb color)))
      (error "Bad transition :color, need a color name: %S" color))
    (when rary--transition
      (rary-stop-transition))
    (let ((tr (list :kind kind :start (float-time)
                    :rgb (if (string-prefix-p "#" color) (string-to-number (substring color 1) 16) (rary--rgb color))
                    :x (plist-get props :x) :y (plist-get props :y)
                    :x2 (plist-get props :x2) :y2 (plist-get props :y2)
                    :close (float (or (plist-get props :close) 0.35))
                    :hold (float (or (plist-get props :hold) 0.08))
                    :open (float (or (plist-get props :open) 0.35))
                    :midpoint (plist-get props :midpoint) :done (plist-get props :done)
                    :mid nil :at nil))
          (buffer (current-buffer)))
      (setq rary--transition tr)
      ;; The keys of a panel stay first: a panel shows above the veil.
      (unless (assq 'rary--transition minor-mode-overriding-map-alist)
        (setq-local minor-mode-overriding-map-alist
                    (append minor-mode-overriding-map-alist
                            (list (cons 'rary--transition rary--transition-map)))))
      (rary--animate 'rary-transition
                     (lambda (now)
                       (and (buffer-live-p buffer)
                            (with-current-buffer buffer
                              (rary--transition-step tr now)))))))
  t)

(defun rary-transition-active-p ()
  "Return non-nil while a transition of `rary-run-transition' runs."
  (rary--check)
  (and rary--transition t))

(defun rary-stop-transition ()
  "End the running transition at once.
Call its :midpoint when it did not run yet, then its :done.  Do
nothing when no transition runs."
  (rary--check)
  (when-let* ((tr rary--transition))
    (unless (assoc 'rary-transition rary--anims)
      ;; Not on the clock (for example during its own :midpoint): end it here.
      (rary--transition-step tr nil))
    (rary--stop 'rary-transition t)))

(defun rary--input ()
  "Stop the view animation and the layout.  This is in `pre-command-hook'.
A mouse movement does not stop them."
  (unless (mouse-movement-p last-input-event)
    (rary--stop 'view)
    (rary--stop 'layout)))

(defun rary--shown (window)
  "Start the clock of the board in WINDOW when it needs it.
Draw the board when it changed while no window showed it, for example
at a theme change.  This is in `window-buffer-change-functions'."
  (with-current-buffer (window-buffer window)
    (when rary--board
      ;; The size first: a canvas of a new size draws once.
      (rary--fit window)
      (when rary--dirty
        (rary-redraw)))
    (rary--clock)))

(defun rary-animate-view (x y zoom &optional seconds ease)
  "Move the view to X, Y and ZOOM in SECONDS with an ease-in-out motion.
SECONDS defaults to 0.25.  EASE is a function from 0..1 to 0..1 with
0 for 0 and 1 for 1 in place of `rary--ease', for example
`rary--ease-out'.  X, Y is the world point at the top left
and ZOOM is clamped to 0.1..4.0, as for `rary-set-view'.  The zoom
changes at a constant rate in log space around the world point that
has the same pixel in the start view and in the end view, so the
motion has no jump.  The motion ends exactly on the target.
`rary-set-view' and a new input stop it.  When `rary-animate' is nil
or no window shows the board, set the view at once."
  (rary--check)
  (let* ((x1 (float x))
         (y1 (float y))
         (z1 (min 4.0 (max 0.1 (float zoom))))
         (x0 rary--view-x)
         (y0 rary--view-y)
         (z0 rary--zoom)
         (r (log (/ z1 z0)))
         ;; The fixed world point: z0 (P - V0) = z1 (P - V1).
         (px (and (> (abs r) 1e-4) (/ (- (* z1 x1) (* z0 x0)) (- z1 z0))))
         (py (and px (/ (- (* z1 y1) (* z0 y0)) (- z1 z0))))
         (seconds (or seconds 0.25))
         (start (float-time)))
    (setq rary--view-goal (list x1 y1 z1))
    (rary--animate
     'view
     (lambda (now)
       (when now
         (let* ((u (funcall (or ease #'rary--ease) (/ (- now start) seconds)))
                (z (* z0 (exp (* r u)))))
           (cond ((= u 1.0) (rary--put-view x1 y1 z1))
                 (px (rary--put-view (- px (/ (* z0 (- px x0)) z)) (- py (/ (* z0 (- py y0)) z)) z))
                 (t (rary--put-view (+ x0 (* u (- x1 x0))) (+ y0 (* u (- y1 y0))) z)))
           (< u 1.0)))))))

(defun rary-fade-node (id from to &optional seconds)
  "Change the opacity of node ID from FROM to TO in SECONDS (default 0.15).
FROM and TO are numbers from 0.0 to 1.0.  An input does not stop a
fade.  When `rary-animate' is nil or no window shows the board, set the
opacity TO at once."
  (rary--check)
  (rary--get-node id)
  (let ((start (float-time))
        (seconds (or seconds 0.15)))
    (rary--send #'rary-core-set-node-opacity id (min 1.0 (max 0.0 (float from))))
    (puthash id (min 1.0 (max 0.0 (float to)))
             (or rary--opacity (setq rary--opacity (make-hash-table :test #'equal))))
    (rary--animate
     (cons 'fade id)
     (lambda (now)
       (when (gethash id rary--nodes)
         (let ((u (if now (min 1.0 (/ (- now start) seconds)) 1.0)))
           (rary--send #'rary-core-set-node-opacity id
                       (min 1.0 (max 0.0 (+ from (* u (- to from))))))
           (rary--schedule)
           (< u 1.0)))))))

(defun rary--fade-in (ids)
  "Show the new nodes IDS with `rary-node-enter-functions'.
When no function shows them, fade them in quickly."
  (unless (run-hook-with-args-until-success 'rary-node-enter-functions ids)
    (dolist (id ids)
      (rary-fade-node id 0.0 1.0))))

;;; Layout

(defconst rary--layout-steps 110
  "Steps of a layout.  The clock runs one step at each frame.")

(defconst rary--layout-gap 40.0
  "Gap in world units that the layout keeps between two cards.")

(defun rary--layout-nodes (node-ids)
  "Return the nodes of a layout of NODE-IDS: a list (NODE . FREE).
All nodes except frames, captions and the nodes that go with a frame
\(see `rary-members-functions') take part.  A frame with members takes
part as one block (see `rary--layout-blocks-of').  FREE is non-nil for
a node that moves: a node of NODE-IDS (for a block: its frame), or
every node when NODE-IDS is nil."
  (let ((moving (make-hash-table :test #'equal :size (length node-ids)))
        (members (make-hash-table :test #'equal)))
    (dolist (id node-ids)
      (puthash id t moving))
    (when rary-members-functions
      (dolist (id (rary--with-members (cl-loop for n in (rary-nodes)
                                               when (eq (rary-node-kind n) 'frame)
                                               collect (rary-node-id n))))
        (puthash id t members)))
    (nconc
     (cl-loop for n in (rary-nodes)
              unless (or (memq (rary-node-kind n) '(frame caption))
                         (gethash (rary-node-id n) members))
              collect (cons n (or (null node-ids) (gethash (rary-node-id n) moving))))
     (mapcar (lambda (b) (cons b (or (null node-ids) (gethash (car (car (plist-get (rary-node-data b) :rary-block)))
                                                              moving))))
             (rary--layout-blocks-of)))))

(defun rary--layout-blocks-of ()
  "Return the blocks of a layout: one node for each frame with members.
A frame with members (see `rary-members-functions'), for example a
group, and its members move as one block.  The node of a block has the
box of the frame and its members, an ID that no node has, and in its
data, :rary-block, the list (ID X Y) of the frame and of its members.
A frame in another frame is a member of that block."
  (when rary-members-functions
    ;; ponytail: one `rary--with-members' call for each frame, O(frames x nodes).
    (let* ((frames (cl-loop for n in (rary-nodes) when (eq (rary-node-kind n) 'frame)
                            collect (rary-node-id n)))
           (of (mapcar (lambda (f) (cons f (remove f (rary--with-members (list f))))) frames))
           (inner (make-hash-table :test #'equal)))
      (dolist (f of)
        (dolist (id (cdr f))
          (puthash id t inner)))
      (cl-loop for (f . ids) in of
               when (and ids (not (gethash f inner)))
               collect (let* ((nodes (delq nil (mapcar #'rary-node (cons f ids))))
                              (x0 (apply #'min (mapcar #'rary-node-x nodes)))
                              (y0 (apply #'min (mapcar #'rary-node-y nodes))))
                         (make-rary-node
                          :id (concat "\0block:" f) :kind 'card :x x0 :y y0
                          :w (- (apply #'max (mapcar (lambda (n) (+ (rary-node-x n) (rary-node-w n))) nodes)) x0)
                          :h (- (apply #'max (mapcar (lambda (n) (+ (rary-node-y n) (rary-node-h n))) nodes)) y0)
                          :data (list :rary-block
                                      (mapcar (lambda (n) (list (rary-node-id n) (rary-node-x n) (rary-node-y n)))
                                              nodes))))))))

(defun rary--layout-move-blocks (items free corner &optional final)
  "Move the frames and the members of the free blocks of a layout.
ITEMS and FREE are the vectors of `rary-layout'.  CORNER is a function
of an item index that returns the new top left corner (X . Y) of its
box.  Each node of a block moves by the motion of the box of the block.
With FINAL, move with `rary-move-node' to integer places, without undo
entries.  Else move the nodes as a layout frame does."
  (dotimes (i (length items))
    (when-let* (((aref free i))
                (b (car (aref items i)))
                (nodes (plist-get (rary-node-data b) :rary-block)))
      (pcase-let ((`(,x . ,y) (funcall corner i)))
        (pcase-dolist (`(,id ,x0 ,y0) nodes)
          (when-let* ((node (gethash id rary--nodes)))
            (let ((nx (+ x0 (- x (rary-node-x b))))
                  (ny (+ y0 (- y (rary-node-y b)))))
              (if final
                  (let ((rary-inhibit-undo t))
                    (rary-move-node id (round nx) (round ny)))
                (setf (rary-node-x node) nx
                      (rary-node-y node) ny)
                (unless rary--bulk
                  (rary-core-move-node rary--board id nx ny))
                (rary--changed 'update 'node id)))))))))

(defun rary--separate (cx cy hw hh free gap)
  "Push apart the overlapping boxes of a layout until no two overlap.
CX, CY are the center vectors, HW, HH the half sizes, FREE the vector
of the moving nodes.  GAP is the minimum gap.  Stop after 200 passes.
A grid of cells as large as the largest box with the gap holds the
centers, so a box is compared only with the boxes of the 9 cells
around its cell.  A box that moves goes to its new cell at once."
  (let* ((n (length cx)) (pass 0) (again t)
         (sw (+ gap (* 2 (cl-reduce #'max hw :initial-value 1.0))))
         (sh (+ gap (* 2 (cl-reduce #'max hh :initial-value 1.0))))
         (grid (make-hash-table :test #'eql))
         (cell (make-vector n nil)))
    (cl-labels ((key (gx gy)
                  ;; Two cells can share a key: they only give more pairs to test.
                  (+ (* gx 1000003) gy))
                (file (k)
                  ;; Put box K in the cell of its center.
                  (let ((c (key (floor (aref cx k) sw) (floor (aref cy k) sh))))
                    (unless (eql c (aref cell k))
                      (when (aref cell k)
                        (puthash (aref cell k) (delq k (gethash (aref cell k) grid)) grid))
                      (push k (gethash c grid))
                      (aset cell k c)))))
      (dotimes (k n)
        (file k))
      (while (and again (< pass 200))
        (setq again nil pass (1+ pass))
        (dotimes (i n)
          ;; LO: the smallest index J to test.  When box I goes to another
          ;; cell, the boxes near its new place after J are tested.
          (let ((lo (1+ i)) (more t))
            (while more
              (setq more nil)
              (let ((c (aref cell i)) near)
                (dolist (ox '(-1 0 1))
                  (dolist (oy '(-1 0 1))
                    (dolist (j (gethash (key (+ (floor (aref cx i) sw) ox) (+ (floor (aref cy i) sh) oy))
                                        grid))
                      (when (>= j lo)
                        (push j near)))))
                ;; In index order, as a pass over all pairs.
                (cl-loop
                 for j in (sort near #'<) do
                 (let* ((dx (- (aref cx j) (aref cx i)))
                        (dy (- (aref cy j) (aref cy i)))
                        (ox (- (+ (aref hw i) (aref hw j) gap) (abs dx)))
                        (oy (- (+ (aref hh i) (aref hh j) gap) (abs dy))))
                   (when (and (> ox 0) (> oy 0) (or (aref free i) (aref free j)))
                     (setq again t)
                     ;; Move along the axis with the smaller overlap.  A fixed
                     ;; node does not move: the free node moves the full amount.
                     (let* ((fi (if (aref free i) (if (aref free j) 0.5 1.0) 0.0))
                            (fj (- 1.0 fi)))
                       (if (< ox oy)
                           (let ((d (* (if (< dx 0) -1 1) (+ ox 0.5))))
                             (aset cx i (- (aref cx i) (* fi d)))
                             (aset cx j (+ (aref cx j) (* fj d))))
                         (let ((d (* (if (< dy 0) -1 1) (+ oy 0.5))))
                           (aset cy i (- (aref cy i) (* fi d)))
                           (aset cy j (+ (aref cy j) (* fj d)))))
                       (file i)
                       (file j))
                     (unless (eql c (aref cell i))
                       (setq lo (1+ j) more t)
                       (cl-return)))))))))))))

(defun rary-layout (&optional node-ids)
  "Place the nodes with a force-directed layout and animate the motion.
NODE-IDS are the nodes that move.  Without NODE-IDS (interactively:
when less than two nodes are selected), all nodes move.  The other
nodes stay in place.  A frame with members (a group) and its members
move as one block: they keep their places in the block.  The block
moves when its frame is in NODE-IDS.  Other frames do not take part.

The nodes push each other away, with their sizes, an edge pulls its
two nodes together and a light gravity pulls the nodes to the center
of their start box.  At the end, no two cards overlap.  The nodes
glide to their place in about two seconds, then the layout stops.
The whole layout is one undo step.  Any input stops it and keeps the
current positions.  When `rary-animate' is nil or no window shows the
board, move the nodes to their end place at once."
  (interactive (list (and (cdr (rary-selected-nodes)) (rary-selected-nodes))))
  (rary--check)
  ;; A running layout ends first: it keeps its own state in the module.
  (rary--stop 'layout)
  ;; The module steps with a quadtree (src/layout.rs).  Without it (an
  ;; older module), the steps below run in Elisp.
  ;; ponytail: O(n^2) pair loop in Elisp, good to about 150 nodes at 60
  ;; frames per second byte-compiled.
  (let* ((items (vconcat (rary--layout-nodes node-ids)))
         (n (length items))
         (ids (cl-map 'vector (lambda (it) (rary-node-id (car it))) items))
         (free (cl-map 'vector #'cdr items))
         (hw (cl-map 'vector (lambda (it) (/ (rary-node-w (car it)) 2.0)) items))
         (hh (cl-map 'vector (lambda (it) (/ (rary-node-h (car it)) 2.0)) items))
         (cx (cl-map 'vector (lambda (it) (+ (rary-node-x (car it)) (/ (rary-node-w (car it)) 2.0)))
                     items))
         (cy (cl-map 'vector (lambda (it) (+ (rary-node-y (car it)) (/ (rary-node-h (car it)) 2.0)))
                     items))
         ;; The steps use fixnums in 1/256 world units: float math in
         ;; Elisp makes a new object for each value, and the garbage
         ;; collection would stop the animation.  PX, PY are the centers,
         ;; VX, VY the velocities, PW, PH the half sizes.
         (px (cl-map 'vector (lambda (v) (round (* 256 v))) cx))
         (py (cl-map 'vector (lambda (v) (round (* 256 v))) cy))
         (pw (cl-map 'vector (lambda (v) (round (* 256 v))) hw))
         (ph (cl-map 'vector (lambda (v) (round (* 256 v))) hh))
         (vx (make-vector n 0))
         (vy (make-vector n 0))
         (start (cl-loop for i below n when (aref free i)
                         collect (let ((node (car (aref items i))))
                                   (list (aref ids i) (rary-node-x node) (rary-node-y node)))))
         (index (make-hash-table :test #'equal))
         (degree (make-vector n 0))
         (gx (round (* 256 (/ (cl-loop for i below n when (aref free i) sum (aref cx i))
                              (max 1 (length start))))))
         (gy (round (* 256 (/ (cl-loop for i below n when (aref free i) sum (aref cy i))
                              (max 1 (length start))))))
         (gap rary--layout-gap)
         ;; Half sizes with half the gap.
         (bw (cl-map 'vector (lambda (v) (round (* 256 (+ v (/ gap 2))))) hw))
         (bh (cl-map 'vector (lambda (v) (round (* 256 (+ v (/ gap 2))))) hh))
         (step 0)
         (mod (fboundp 'rary-core-layout-start))
         links)
    (dotimes (i n)
      (puthash (aref ids i) i index))
    (dolist (e (rary-edges))
      (let ((i (gethash (rary-edge-from e) index))
            (j (gethash (rary-edge-to e) index)))
        (when (and i j (/= i j))
          (cl-incf (aref degree i))
          (cl-incf (aref degree j))
          (push (cons i j) links))))
    (when mod
      (rary-core-layout-start
       rary--board
       (cl-map 'vector (lambda (it)
                         (let ((node (car it)))
                           (vector (rary-node-id node) (rary-node-x node) (rary-node-y node)
                                   (rary-node-w node) (rary-node-h node) (cdr it))))
               items)
       (vconcat (mapcan (lambda (l) (list (car l) (cdr l))) links))
       (vector gap rary--layout-steps)))
    ;; A link is [I J REST DIV]: REST is the rest length of the spring,
    ;; from the sizes, and DIV divides the pull (see `forces').
    (setq links
          (mapcar (pcase-lambda (`(,i . ,j))
                    (vector i j
                            (round (* 256 (+ 60.0 (/ (+ (aref hw i) (aref hh i) (aref hw j) (aref hh j))
                                                     1.5))))
                            (* 1048576 (min (aref degree i) (aref degree j))
                               (+ (aref degree i) (aref degree j)))))
                  links))
    (cl-labels
        ((put (&optional pos)
           ;; Show the current positions.  They are not undo steps.  This
           ;; is the work of `rary-move-node' without the undo entry and
           ;; the argument lists, which are garbage at each frame.  POS
           ;; is the vector of the module: it has moved its scene nodes to
           ;; the exact places, and POS has the nearest integers.
           (dotimes (i n)
             (when-let* (((aref free i))
                         (id (aref ids i))
                         (node (gethash id rary--nodes)))
               (let ((x (if pos (aref pos (* 2 i)) (/ (- (aref px i) (aref pw i)) 256.0)))
                     (y (if pos (aref pos (1+ (* 2 i))) (/ (- (aref py i) (aref ph i)) 256.0))))
                 (setf (rary-node-x node) x
                       (rary-node-y node) y)
                 (unless (or pos rary--bulk)
                   (rary-core-move-node rary--board id x y))
                 (rary--changed 'update 'node id))))
           (rary--layout-move-blocks
            items free (lambda (i) (if pos
                                       (cons (aref pos (* 2 i)) (aref pos (1+ (* 2 i))))
                                     (cons (/ (- (aref px i) (aref pw i)) 256.0)
                                           (/ (- (aref py i) (aref ph i)) 256.0))))))
         (finish (&optional end)
           ;; With END, push apart the boxes that overlap.  Then integer
           ;; positions, and one undo step from START.  The module runs
           ;; its remaining steps first.
           (if-let* ((pos (and mod (rary-core-layout-stop rary--board end))))
               (dotimes (i n)
                 (aset cx i (+ (aref pos (* 2 i)) (aref hw i)))
                 (aset cy i (+ (aref pos (1+ (* 2 i))) (aref hh i))))
             (dotimes (i n)
               (aset cx i (/ (aref px i) 256.0))
               (aset cy i (/ (aref py i) 256.0)))
             (when end
               (rary--separate cx cy hw hh free (/ gap 2))))
           (let ((rary-inhibit-undo t))
             (dotimes (i n)
               (when (and (aref free i) (gethash (aref ids i) rary--nodes))
                 (rary-move-node (aref ids i) (round (- (aref cx i) (aref hw i)))
                                 (round (- (aref cy i) (aref hh i)))))))
           (rary--layout-move-blocks
            items free (lambda (i) (cons (round (- (aref cx i) (aref hw i)))
                                         (round (- (aref cy i) (aref hh i)))))
            t)
           (rary-undo-group
             (pcase-dolist (`(,id ,x ,y) start)
               (when (gethash id rary--nodes)
                 (rary--record (list #'rary-move-node id x y) id)))
             (dotimes (i n)
               (when (aref free i)
                 (pcase-dolist (`(,id ,x ,y) (plist-get (rary-node-data (car (aref items i))) :rary-block))
                   (when (gethash id rary--nodes)
                     (rary--record (list #'rary-move-node id x y) id))))))
           nil)
         (forces (alpha)
           ;; C: the repulsion; A, G: the spring and the gravity, times 2^20.
           ;; The push of a pair is a multiple of 1/16 unit: a weaker push
           ;; is lost.  This keeps the graph as compact as before.
           (let ((c (round (* 4000.0 4096 alpha)))
                 (a (round (* 0.7 1048576 alpha)))
                 (g (round (* 0.05 1048576 alpha))))
             ;; Repulsion and collision for each pair.
             (dotimes (i n)
               (let ((xi (aref px i)) (yi (aref py i)) (wi (aref bw i)) (hi (aref bh i))
                     (fx 0) (fy 0))
                 (cl-loop
                  for j from (1+ i) below n do
                  ;; RX, RY: the push on J, away from I.  I gets the opposite.
                  (let* ((dx (- (aref px j) xi))
                         (dy (- (aref py j) yi))
                         (d2 (max 65536 (+ (* dx dx) (* dy dy))))
                         (rx (* 16 (/ (* c dx) d2)))
                         (ry (* 16 (/ (* c dy) d2)))
                         (ox (- (+ wi (aref bw j)) (abs dx)))
                         (oy (- (+ hi (aref bh j)) (abs dy))))
                    (when (and (> ox 0) (> oy 0))
                      ;; The boxes overlap: push along the smaller overlap.
                      (if (< ox oy)
                          (setq rx (+ rx (if (< dx 0) (- (/ ox 4)) (/ ox 4))))
                        (setq ry (+ ry (if (< dy 0) (- (/ oy 4)) (/ oy 4))))))
                    (setq fx (- fx rx) fy (- fy ry))
                    (aset vx j (+ (aref vx j) rx))
                    (aset vy j (+ (aref vy j) ry))))
                 (aset vx i (+ (aref vx i) fx))
                 (aset vy i (+ (aref vy i) fy))))
             ;; Springs on the edges.  The pull K is 0.7 ALPHA (D - REST) / D
             ;; times 2^20, shared between the two nodes by their degrees.
             (pcase-dolist (`[,i ,j ,rest ,div] links)
               (let* ((dx (- (+ (aref px j) (aref vx j)) (+ (aref px i) (aref vx i))))
                      (dy (- (+ (aref py j) (aref vy j)) (+ (aref py i) (aref vy i))))
                      ;; The only float of the loop: Elisp has no integer root.
                      (d (max 256 (truncate (sqrt (+ (* dx dx) (* dy dy))))))
                      (k (/ (* (- d rest) a) d))
                      (kx (* dx k))
                      (ky (* dy k))
                      (di (aref degree i))
                      (dj (aref degree j)))
                 (aset vx j (- (aref vx j) (/ (* kx di) div)))
                 (aset vy j (- (aref vy j) (/ (* ky di) div)))
                 (aset vx i (+ (aref vx i) (/ (* kx dj) div)))
                 (aset vy i (+ (aref vy i) (/ (* ky dj) div)))))
             ;; Gravity, friction and motion.  A step moves 80 units at most.
             (dotimes (i n)
               (if (not (aref free i))
                   (progn (aset vx i 0) (aset vy i 0))
                 (let* ((ux (/ (* 3 (+ (aref vx i) (/ (* (- gx (aref px i)) g) 1048576))) 5))
                        (uy (/ (* 3 (+ (aref vy i) (/ (* (- gy (aref py i)) g) 1048576))) 5))
                        (s2 (+ (* ux ux) (* uy uy))))
                   (when (> s2 (* 20480 20480))
                     (let ((sp (truncate (sqrt s2))))
                       (setq ux (/ (* ux 20480) sp)
                             uy (/ (* uy 20480) sp))))
                   (aset vx i ux)
                   (aset vy i uy)
                   (aset px i (+ (aref px i) ux))
                   (aset py i (+ (aref py i) uy))))))))
      (rary--animate
       'layout
       (lambda (now)
         (cond ((null now) (finish))
               ((or (>= step rary--layout-steps) (and mod (= now 1.0e+INF))) (finish t))
               (mod (put (rary-core-layout-step rary--board 1))
                    (setq step (1+ step))
                    t)
               (t (forces (expt 0.001 (/ (float step) rary--layout-steps)))
                  (setq step (1+ step))
                  ;; Without the clock, draw only the end state.
                  (unless (= now 1.0e+INF)
                    (put))
                  t)))))))

;;; Minimap

(defun rary-toggle-minimap ()
  "Show or hide the minimap in the bottom right corner of the board.
A press in the minimap centers the view on that point, and a drag
moves the view.  The minimap is not an undo step and is not saved.
The option `rary-minimap' sets it for new boards."
  (interactive)
  (rary--check)
  (setq rary--minimap (not rary--minimap))
  (rary-core-set-minimap rary--board rary--minimap)
  (rary--schedule))

(defun rary--minimap-map (px py)
  "Return the minimap map at canvas pixel PX, PY, or nil outside the minimap.
The value is (X Y K): the world point X, Y that the minimap shows at
the pixel, and K, the world units of one minimap pixel.  PX nil (the
pointer is not on the canvas) gives nil."
  (when-let* ((rary--minimap)
              (px)
              (p (rary-core-minimap-hit rary--board px py)))
    ;; The map is linear with the same scale on the two axes.
    (let ((q (rary-core-minimap-hit rary--board (1+ px) py)))
      (list (aref p 0) (aref p 1)
            (if q
                (- (aref q 0) (aref p 0))
              (- (aref p 0) (aref (rary-core-minimap-hit rary--board (1- px) py) 0)))))))

(defun rary--minimap-center (map dx dy)
  "Center the view on the world point that MAP shows DX, DY pixels away.
MAP is a value of `rary--minimap-map' at the press.  A drag keeps the
map of the press: the box of the minimap changes with the view."
  (pcase-let* ((`(,x ,y ,k) map)
               (s (* rary--zoom rary--scale)))
    (rary-set-view (- (+ x (* k dx)) (/ (rary--width) 2.0 s))
                   (- (+ y (* k dy)) (/ (rary--height) 2.0 s))
                   rary--zoom)))

;;; Hover

;; The canvas text has a `help-echo' function.  Emacs calls it at each
;; pointer move on an image, even without `mouse-fine-grained-tracking'.
;; It is not a command: `pre-command-hook' does not run and the echo
;; area keeps its message.  No event comes when the pointer leaves the
;; canvas, so a timer checks the pointer while an element is hovered.
;; In a `track-mouse' form (a drag), the hover does not change:
;; `mouse-pixel-position' clears the flag that makes the next movement
;; event, so the drag would lose its events.

(defun rary-hovered ()
  "Return the element under the pointer as `rary-hit' returns it, or nil.
The value changes only when `rary-hover-functions' is not empty or the
board has a toolbar or a popover."
  (rary--check)
  rary--hovered)

(defun rary--pointer-xy ()
  "Return the canvas pixel (X . Y) under the pointer, or nil.
The value is nil when the pointer is not on the canvas of the current
buffer."
  (pcase-let* ((`(,frame ,x . ,y) (mouse-pixel-position))
               (posn (and x (>= x 0) (>= y 0) (posn-at-x-y x y frame)))
               (win (and posn (posn-window posn))))
    (and (windowp win) (eq (window-buffer win) (current-buffer))
         (not (posn-area posn)) (posn-image posn)
         (rary--event-xy (list 'mouse-movement posn)))))

(defun rary--hover-update (px py)
  "Set the hovered element to the element at canvas pixel PX, PY.
PX nil means that the pointer is not on the canvas.  When the element
changes, run `rary-hover-functions'.  When the hovered toolbar button
or popover button changes, send it to the module and redraw.  While an
element is hovered, a timer checks the pointer."
  (let* ((at (and px (rary-hit px py)))
         ;; The toolbar is above the minimap.
         (hit (and (or (eq (car at) 'toolbar) (not (rary--minimap-map px py))) at))
         (key (and (eq (car hit) 'toolbar) (cadr hit)))
         (pop-key (and (eq (car hit) 'popover) (nth 2 hit))))
    (unless (eq key rary--toolbar-hover)
      (setq rary--toolbar-hover key)
      (rary-core-set-toolbar-hover rary--board (and key (symbol-name key)))
      (rary--schedule))
    (unless (eq pop-key rary--popover-hover)
      (setq rary--popover-hover pop-key)
      (rary-core-set-popover-hover rary--board (and pop-key (symbol-name pop-key)))
      (rary--schedule))
    (unless (equal hit rary--hovered)
      (setq rary--hovered hit)
      (run-hook-with-args 'rary-hover-functions hit px py))
    ;; ponytail: poll 5 times a second while an element is hovered;
    ;; Emacs sends no event when the pointer leaves the canvas.
    (cond ((and hit (not rary--hover-timer))
           (setq rary--hover-timer
                 (run-with-timer 0.2 0.2 #'rary--hover-check (current-buffer))))
          ((and (not hit) rary--hover-timer)
           (cancel-timer rary--hover-timer)
           (setq rary--hover-timer nil)))))

(defun rary--hover-check (buffer)
  "Update the hovered element of the board in BUFFER from the pointer."
  (when (and (buffer-live-p buffer) (not track-mouse))
    (with-current-buffer buffer
      (let ((xy (and (or rary-hover-functions rary--toolbar rary--popover) (rary--pointer-xy))))
        (rary--hover-update (car xy) (cdr xy))))))

(defun rary--hover-echo (window _object _pos)
  "Update the pointer shape and the hovered element of the board in WINDOW.
This is the `help-echo' function of the canvas.  It sets the shape of
`rary--pointer-at' and runs `rary--hover-update' when
`rary-hover-functions' is not empty or the board has a toolbar or a
popover.
Return nil: Emacs shows no help text."
  (with-current-buffer (window-buffer window)
    (unless track-mouse
      (let ((xy (rary--pointer-xy)))
        (when xy
          (rary--set-pointer (rary--pointer-at (car xy) (cdr xy))))
        (when (or rary-hover-functions rary--toolbar rary--popover)
          (rary--hover-update (car xy) (cdr xy)))
        (when (and xy rary-hover-functions)
          (run-hook-with-args 'rary-pointer-move-functions (car xy) (cdr xy))))))
  nil)

;;; Motion: glide, snap and guides

(defconst rary--guide-fade 0.09 "Seconds of the fade of a drag guide.")
(defconst rary--snap-px 6.0 "Snap distance in logical pixels.")
(defconst rary--snap-tau 0.03
  "Time constant in seconds of the motion of a node into its snap.")
(defconst rary--settle-time 0.14
  "Seconds of the motion of a released node into its snap.")

(defun rary--glide (v)
  "Let the view glide on after a pan, from the release speed V.
V is (VX . VY) in canvas pixels per second.  The speed decays as in
`rary-motion-glide' and the glide stops under the stop speed.  Any
input stops it: it is the view animation."
  (let* ((x0 rary--view-x)
         (y0 rary--view-y)
         (end (rary-motion-glide-time (sqrt (+ (* (car v) (car v)) (* (cdr v) (cdr v))))))
         (start (float-time)))
    (setq rary--view-goal nil)
    (rary--animate
     'view
     (lambda (now)
       (when now
         (let ((s (* rary--zoom rary--scale))
               (e (min end (- now start))))
           (rary--put-view (- x0 (/ (rary-motion-glide (car v) e) s))
                           (- y0 (/ (rary-motion-glide (cdr v) e) s))
                           rary--zoom)
           (< e end)))))))

(defun rary--snap-index (ids)
  "Return the snap index of the visible nodes that are not in IDS.
Nodes of kind `caption' do not count."
  (let* ((s (* rary--zoom rary--scale))
         (x1 (+ rary--view-x (/ (rary--width) s)))
         (y1 (+ rary--view-y (/ (rary--height) s))))
    (rary-motion-index
     (cl-loop for n in rary--order
              for x = (rary-node-x n) for y = (rary-node-y n)
              for r = (+ x (rary-node-w n)) for b = (+ y (rary-node-h n))
              unless (or (eq (rary-node-kind n) 'caption) (member (rary-node-id n) ids)
                         (>= x x1) (<= r rary--view-x) (>= y y1) (<= b rary--view-y))
              collect (list x y r b)))))

(defun rary--nodes-box (ids)
  "Return the world box (X0 Y0 X1 Y1) of the nodes IDS."
  (let ((nodes (mapcar #'rary-node ids)))
    (list (apply #'min (mapcar #'rary-node-x nodes))
          (apply #'min (mapcar #'rary-node-y nodes))
          (apply #'max (mapcar (lambda (n) (+ (rary-node-x n) (rary-node-w n))) nodes))
          (apply #'max (mapcar (lambda (n) (+ (rary-node-y n) (rary-node-h n))) nodes)))))

(defun rary--snap-target (index box state resize anchor)
  "Return (DX DY GUIDES STATE): the snap of the world box BOX.
DX, DY move BOX (or, with RESIZE, its right and bottom edges) to its
snap.  INDEX is a value of `rary--snap-index' and STATE the value of
the last call of the drag.  With `rary-snap-grid', ANCHOR (X . Y) is
the top left of the node under the pointer: it snaps to the grid.
GUIDES are the guides of `rary-motion-guides' at the snap."
  (let* ((g rary-snap-grid)
         (snap (if g
                   (let ((x (if resize (nth 2 box) (car anchor)))
                         (y (if resize (nth 3 box) (cdr anchor))))
                     (cons (list (- (* g (round x g)) x) (- (* g (round y g)) y)) state))
                 (let ((r (rary-motion-snap index box (/ rary--snap-px rary--zoom) state resize)))
                   (cons (if resize
                             (list (- (nth 2 (car r)) (nth 2 box)) (- (nth 3 (car r)) (nth 3 box)))
                           (list (- (nth 0 (car r)) (nth 0 box)) (- (nth 1 (car r)) (nth 1 box))))
                         (cdr r)))))
         (dx (car (car snap)))
         (dy (cadr (car snap)))
         (final (if resize
                    (list (nth 0 box) (nth 1 box) (+ (nth 2 box) dx) (+ (nth 3 box) dy))
                  (list (+ (nth 0 box) dx) (+ (nth 1 box) dy) (+ (nth 2 box) dx) (+ (nth 3 box) dy)))))
    (list dx dy (rary-motion-guides index final resize) (cdr snap))))

(defun rary--guide-key (guide)
  "Return the identity of GUIDE: a line keeps it while its length changes."
  (take (if (eq (car guide) 'line) 3 4) guide))

(defun rary--guides-step (guides dt)
  "Fade the drag guides on the screen toward the list GUIDES.
DT is the time in seconds since the last step.  A new guide fades in
and a guide that is not in GUIDES fades out in `rary--guide-fade'
seconds, or at once when `rary-animate' is nil.  A guide that stays
takes its new length.  Send the guides to the module.  Return non-nil
while a guide fades."
  (let ((step (if rary-animate (/ dt rary--guide-fade) 1.0))
        (keys (mapcar #'rary--guide-key guides))
        (shown rary--guides)
        fading)
    (dolist (g guides)
      (let ((e (assoc (rary--guide-key g) rary--guides)))
        (if e
            (setf (nth 2 e) g)
          (push (list (rary--guide-key g) 0.0 g) rary--guides))))
    (dolist (e rary--guides)
      (let* ((goal (if (member (car e) keys) 1.0 0.0))
             (a (+ (nth 1 e) (max (- step) (min step (- goal (nth 1 e)))))))
        (setf (nth 1 e) a)
        (unless (= a goal)
          (setq fading t))))
    (setq rary--guides (cl-remove-if (lambda (e) (and (<= (nth 1 e) 0.0) (not (member (car e) keys))))
                                     rary--guides))
    (when (or shown rary--guides)
      (rary--send-guides))
    fading))

(defun rary--guide-colors ()
  "Return the colors (GUIDE . BACKGROUND) for the drag guides.
GUIDE is the foreground of the face `rary-guide', BACKGROUND the
background of the theme."
  (let ((fg (and (display-graphic-p) (face-foreground 'rary-guide nil t))))
    (cons (if fg (rary--rgb fg) #xd6336c)
          (aref (rary--look-theme) 0))))

(defun rary--mix (c1 c2 u)
  "Return the color C1 mixed with U of the color C2.  Colors are #xRRGGBB."
  (apply #'logior (mapcar (lambda (sh)
                            (let ((a (logand (ash c1 (- sh)) 255)) (b (logand (ash c2 (- sh)) 255)))
                              (ash (round (+ a (* u (- b a)))) sh)))
                          '(16 8 0))))

(defun rary--send-guides ()
  "Send the decor and the HUD of the board with the drag guides to the module.
A line guide is a line of 1 pixel in the color of the face
`rary-guide'.  A gap guide is a line with a tick at each end and its
length as a HUD text in the same color.
The guides are not in `rary--decor' and `rary--hud'."
  (let* ((s (* rary--zoom rary--scale))
         (tick (/ 4.0 rary--zoom))
         ;; H: half a screen pixel.  A line of 1 pixel on a pixel edge
         ;; would cover two pixels at half strength.
         (h (/ 0.5 s))
         (sel (car rary--guide-colors))
         (decor nil)
         (hud nil))
    (pcase-dolist (`(,_ ,a ,g) rary--guides)
      (let ((fill (list sel (* 0.95 a)))
            (text-color (rary--mix (cdr rary--guide-colors) sel a)))
        (cl-flet ((line (x0 y0 x1 y1) (push `(front line (,x0 ,y0 ,x1 ,y1 1.0) ,fill 1.0 over) decor)))
          (pcase g
            (`(line 0 ,v ,from ,to) (line (+ v h) (- from tick) (+ v h) (+ to tick)))
            (`(line 1 ,v ,from ,to) (line (- from tick) (+ v h) (+ to tick) (+ v h)))
            (`(gap ,axis ,from ,to ,at)
             (let ((mid (/ (+ from to) 2.0))
                   (label (format "%d" (round (- to from)))))
               (if (= axis 0)
                   (progn (line from (+ at h) to (+ at h))
                          (line (+ from h) (- at tick) (+ from h) (+ at tick))
                          (line (+ to h) (- at tick) (+ to h) (+ at tick))
                          (push (list label (/ (* (- mid rary--view-x) s) (rary--width))
                                      (- (* (- at rary--view-y) rary--zoom) 18) 'center 8 text-color)
                                hud))
                 (line (+ at h) from (+ at h) to)
                 (line (- at tick) (+ from h) (+ at tick) (+ from h))
                 (line (- at tick) (+ to h) (+ at tick) (+ to h))
                 (push (list label (/ (+ (* (- at rary--view-x) s) (* 6 rary--scale)) (rary--width))
                             (- (* (- mid rary--view-y) rary--zoom) 7) 'left 8 text-color)
                       hud))))))))
    (rary-core-set-decor rary--board (vconcat (mapcar #'rary--decor-vector
                                                      (append rary--decor (nreverse decor)))))
    (rary-core-set-hud rary--board (vconcat (mapcar #'rary--hud-vector (append rary--hud hud))))
    (rary--schedule)))

(defun rary--guides-fade ()
  "Fade out the drag guides with the clock, then remove them."
  (when rary--guides
    (let ((last (float-time)))
      (rary--animate
       'guides
       (lambda (now)
         (if (and now (< now 1.0e+INF))
             (prog1 (rary--guides-step nil (- now last))
               (setq last now))
           (setq rary--guides nil)
           (rary--send-guides)
           nil))))))

(defun rary--settle (offsets)
  "Show nodes at an offset from their place and move them in with an ease-out.
OFFSETS is a list of (ID DX DY): node ID shows DX, DY world units away
from its place at the start.  The model has the place already: only
the module draws the motion, in `rary--settle-time' seconds."
  (let ((start (float-time)))
    (cl-flet ((show (k)
                (pcase-dolist (`(,id ,dx ,dy) offsets)
                  (when-let* ((n (gethash id rary--nodes)))
                    (rary-core-move-node rary--board id (+ (rary-node-x n) (* k dx))
                                         (+ (rary-node-y n) (* k dy)))))
                (rary--schedule)
                (> k 0.0)))
      ;; The next frame shows the nodes where they were, not at their place.
      (show 1.0)
      (rary--animate
       'settle
       (lambda (now)
         (show (if (and now (< now 1.0e+INF))
                   (- 1.0 (rary--ease-out (/ (- now start) rary--settle-time)))
                 0.0)))))))

;;; Commands

(defun rary--event-xy (event)
  "Return the pixel position (X . Y) of EVENT in the canvas.
For a drag event, use the end position."
  (let* ((posn (event-end event))
         ;; Outside the image (during a drag), use the window position.
         ;; The image is at the top left of the text area.
         (xy (if (posn-image posn) (posn-object-x-y posn) (posn-x-y posn))))
    ;; Events are in logical pixels, the canvas is in screen pixels.
    (cons (* rary--scale (car xy)) (* rary--scale (cdr xy)))))

(defun rary--pointer-at (px py)
  "Return the mouse pointer shape for canvas pixel PX, PY.
The resize handle gives `hdrag' (a left-right arrow), the minimap, a
node (body, port, frame border, link), an edge, a popover button and
an active toolbar button give `hand', and the background, the rest of
the popover and the rest of the toolbar give `arrow'.  Emacs has no
diagonal or crosshair shape for the `pointer' property, so the port
shows a hand too."
  (let ((hit (rary-hit px py)))
    (cond ((eq (car hit) 'toolbar) (if (cadr hit) 'hand 'arrow))
          ((eq (car hit) 'actions) (if (nth 2 hit) 'hand 'arrow))
          ((rary--minimap-map px py) 'hand)
          ((eq (nth 2 hit) 'resize) 'hdrag)
          ((equal hit (list 'popover (cadr hit) nil)) 'arrow)
          ((equal hit '(panel nil)) 'arrow)
          ((equal hit '(toast nil)) 'arrow)
          (hit 'hand)
          (t 'arrow))))

(defun rary--set-pointer (shape)
  "Show the mouse pointer SHAPE over the canvas of the current board.
Change the `pointer' property of the canvas character only when SHAPE
is new.  This does not draw the board again and does not mark the
buffer as modified."
  (unless (eq (get-text-property (point-min) 'pointer) shape)
    (with-silent-modifications
      (put-text-property (point-min) (1+ (point-min)) 'pointer shape))))

;;; Linking

(defconst rary--link-magnet-px 24.0
  "Distance in logical pixels at which a card takes the edge in creation.")
(defconst rary--link-snap-time 0.08
  "Seconds of the snap of the edge in creation to the anchor of its target.")
(defconst rary--link-retract-time 0.15
  "Seconds of the return of the edge in creation to its port.")

(defconst rary--link-port-px 12.0
  "Distance in logical pixels from a port at which the edge in creation ends on it.")

(cl-defstruct (rary--link (:constructor rary--link-make) (:copier nil))
  "State of a link drag, or of the drag of an end of an edge.
FROM is the source node ID, SIDE the side name of the port of the
press, X0 and Y0 the world point of that port.  For the drag of an
end, EDGE is the edge ID, FROM, SIDE, X0 and Y0 are its other end (the
end that stays), REVERSE is non-nil when the end that moves is the
source of the edge, and HOME is the point (X . Y) of the end at the
press (see `rary--reattach-start').  TARGET is the node ID
near the pointer or nil, VALID non-nil when it can take the edge.
ANCHOR is (X Y SIDE START PINS) of a valid target: the end of the
final edge and the side of TARGET that takes it, START the list
\(X0 Y0 SIDE0) of the start of the final edge, and PINS nil or
\(FROM-SIDE . TO-SIDE), the sides that the edge keeps as :from-side and
:to-side (a side name or nil).  T0 is the time of the last change of
TARGET or ANCHOR, ORIGIN the end point (X . Y) at that time, END the
end point on the screen.  T1 is the time of the last change of TARGET,
and AMOUNT the progress of the ring, of the dot or of the dim, from
0.0 to 1.0."
  from side x0 y0 edge reverse home target valid anchor (t0 0.0) (t1 0.0) origin end (amount 0.0))

(defun rary--ease-in (u)
  "Return the ease-in value of U for a motion from 0 to 1.
U is clamped to 0..1.  The curve is a square, slow at the start and
fast at the end.  It gives exactly 0.0 for 0 and exactly 1.0 for 1."
  (let ((u (min 1.0 (max 0.0 (float u)))))
    (* u u)))

(defun rary--ports (node)
  "Return the ports of NODE: a list of (SIDE X . Y), SIDE a side name.
A port is in the middle of each side.  A drag from a port of a selected
node adds an edge."
  (let ((x (rary-node-x node)) (y (rary-node-y node))
        (w (rary-node-w node)) (h (rary-node-h node)))
    `(("right" ,(+ x w) . ,(+ y (/ h 2.0))) ("left" ,x . ,(+ y (/ h 2.0)))
      ("top" ,(+ x (/ w 2.0)) . ,y) ("bottom" ,(+ x (/ w 2.0)) . ,(+ y h)))))

(defun rary--port-at (node x y)
  "Return the port (SIDE X . Y) of NODE that is nearest to world X, Y."
  (cl-loop with best and bd
           for port in (rary--ports node)
           for d = (+ (expt (- (cadr port) x) 2) (expt (- (cddr port) y) 2))
           when (or (null bd) (< d bd)) do (setq best port bd d)
           finally return best))

(defun rary--box-distance (node x y)
  "Return the distance from world X, Y to the box of NODE.
It is negative inside the box: minus the distance to the nearest side.
For a frame, it is the distance to the border, never negative."
  (let* ((x0 (rary-node-x node)) (y0 (rary-node-y node))
         (x1 (+ x0 (rary-node-w node))) (y1 (+ y0 (rary-node-h node)))
         (dx (max (- x0 x) 0 (- x x1)))
         (dy (max (- y0 y) 0 (- y y1)))
         (d (if (and (= dx 0) (= dy 0))
                (- (min (- x x0) (- x1 x) (- y y0) (- y1 y)))
              (sqrt (+ (* dx dx) (* dy dy))))))
    (if (eq (rary-node-kind node) 'frame) (abs d) d)))

(defun rary--link-candidate (from px py &optional edge reverse)
  "Return (ID . VALID) for the node that takes an edge from FROM, or nil.
PX, PY is the pointer, a canvas pixel.  The node is the top node under
the pointer, else the nearest node at `rary--link-magnet-px' logical
pixels or less.  A node of kind `caption' never takes an edge.  The
node FROM is a candidate only when the pointer is that far inside it.
VALID is nil for FROM and for a node that has an edge from FROM
already.  With REVERSE non-nil, the edge goes from the node to FROM:
VALID is nil for a node that has an edge to FROM already.  The edge
EDGE (an ID or nil) does not count: it is the edge whose end moves."
  (let* ((w (rary-pixel-to-world px py))
         (r (/ rary--link-magnet-px rary--zoom))
         (hit (rary-hit px py))
         (id (and (eq (car hit) 'node) (cadr hit))))
    (when (equal id from)
      (setq id nil))
    (unless id
      (cl-loop with bd
               for n in rary--order
               for d = (and (not (eq (rary-node-kind n) 'caption))
                            (rary--box-distance n (car w) (cdr w)))
               when (and d (if (equal (rary-node-id n) from) (<= d (- r)) (<= d r))
                         (or (null bd) (< d bd)))
               do (setq id (rary-node-id n) bd d)))
    (and id (cons id (not (or (equal id from)
                              (if reverse
                                  (rary--edge-between id from edge)
                                (rary--edge-between from id edge))))))))

(defun rary--link-start (from x y)
  "Return the state of a link drag from node FROM.
X, Y is the world point of the press, on a port: the nearest port is
the start."
  (let ((port (rary--port-at (rary-node from) x y)))
    (rary-core-set-link rary--board nil)
    (rary--stop 'link)
    (rary--link-make :from from :side (car port) :x0 (cadr port) :y0 (cddr port)
                     :origin (cdr port) :end (cdr port))))

(defun rary--link-port (node px py)
  "Return the side name of the port of NODE near canvas pixel PX, PY, or nil.
A port is near at `rary--link-port-px' logical pixels or less.  The
value is nil when `rary-edge-ports' is nil, when PX is nil and for a
node of kind `image' or `caption': it has no port."
  (when (and rary-edge-ports px (not (memq (rary-node-kind node) '(image caption))))
    (let* ((w (rary-pixel-to-world px py))
           (port (rary--port-at node (car w) (cdr w)))
           (r (/ rary--link-port-px rary--zoom)))
      (and (<= (+ (expt (- (cadr port) (car w)) 2) (expt (- (cddr port) (cdr w)) 2)) (* r r))
           (car port)))))

(defun rary--reattach-start (id end)
  "Return the state of the drag of the end END of edge ID.
END is `from' or `to'.  The other end of the edge stays: it is the
start of the edge in creation, which shows the edge during the drag
\(see `rary--link-step')."
  (let* ((e (rary-edge id))
         (reverse (eq end 'from))
         (v (rary-core-edge-ends rary--board (rary-edge-from e) (rary-edge-to e)
                                 (vector (rary--edge-side e :from-side)
                                         (rary--edge-side e :to-side))))
         (home (if reverse (cons (aref v 0) (aref v 1)) (cons (aref v 3) (aref v 4)))))
    (rary-core-set-link rary--board nil)
    (rary--stop 'link)
    (rary--link-make :from (if reverse (rary-edge-to e) (rary-edge-from e))
                     :side (aref v (if reverse 5 2))
                     :x0 (aref v (if reverse 3 0)) :y0 (aref v (if reverse 4 1))
                     :edge id :reverse reverse :home home :origin home :end home)))

(defun rary--link-anchor-to (link to &optional px py)
  "Return the anchor (X Y SIDE START PINS) of an edge of LINK to node TO.
See `rary--link'.  PX, PY is the pointer, a canvas pixel, or nil.
With `rary-edge-ports' non-nil, the edge ends on the port of TO near
the pointer (see `rary--link-port'), and starts on the port of the
press.  It keeps the side of such a port as its :to-side or
:from-side when it is not the side that the edge takes without it.
Else it uses the facing sides.  For the drag of an end of an edge, TO
takes the end that moves, and the end that stays keeps its side as it
is."
  (let* ((edge (and (rary--link-edge link) (rary-edge (rary--link-edge link))))
         (reverse (rary--link-reverse link))
         ;; The source and the target of the final edge.
         (src (if reverse to (rary--link-from link)))
         (dst (if reverse (rary--link-from link) to))
         ;; FIXED is the side of the end that stays, MOVING of the other end.
         (ends (lambda (fixed moving)
                 (rary-core-edge-ends rary--board src dst
                                      (if reverse (vector moving fixed) (vector fixed moving)))))
         (side (if edge
                   (rary--edge-side edge (if reverse :to-side :from-side))
                 (and rary-edge-ports (rary--link-side link))))
         (port (rary--link-port (rary-node to) px py))
         (port (and port (not (equal port (aref (funcall ends side nil) (if reverse 2 5))))
                    port))
         (side (if edge
                   side
                 (and side (not (equal side (aref (funcall ends nil port) 2))) side)))
         (v (funcall ends side port))
         (pins (and (or side port) (if reverse (cons port side) (cons side port)))))
    (if reverse
        (list (aref v 0) (aref v 1) (aref v 2) (list (aref v 3) (aref v 4) (aref v 5)) pins)
      (list (aref v 3) (aref v 4) (aref v 5) (list (aref v 0) (aref v 1) (aref v 2)) pins))))

(defun rary--link-send (link)
  "Send the edge in creation of LINK to the module.
It starts at the start of the final edge, else at the port of the press.
With `rary-edge-ports' non-nil, a valid target shows its ports.  For
the drag of an end of an edge, it has the kind of the edge, and its
head is at its start when the end that moves is the source."
  (let ((target (rary--link-target link))
        (anchor (rary--link-anchor link)))
    (pcase-let ((`(,x0 ,y0 ,side0) (or (nth 3 anchor)
                                       (list (rary--link-x0 link) (rary--link-y0 link)
                                             (rary--link-side link)))))
      (rary-core-set-link
       rary--board
       (vector x0 y0 side0 (car (rary--link-end link)) (cdr (rary--link-end link))
               (nth 2 anchor)
               (symbol-name (if (rary--link-edge link)
                                (rary-edge-kind (rary-edge (rary--link-edge link)))
                              rary-default-edge-kind))
               target (rary--link-valid link) (rary--link-amount link) rary-edge-ports
               (rary--link-reverse link))))))

(defun rary--link-step (link px py now)
  "Move the edge in creation of LINK to the pointer at canvas pixel PX, PY.
NOW is the time in seconds.  Near a card that takes the edge, the end
moves to the anchor of the final edge in `rary--link-snap-time' with an
ease-out motion, and the card shows a ring; a card that cannot take it
shows a dim.  The anchor is a port of the card when the pointer is
near it (see `rary--link-anchor-to').  Send the result to the module.
For the drag of an end of an edge, the edge does not draw: the edge in
creation shows it.  Return non-nil while the end moves: the drag loop
then draws a frame without an event."
  (when (rary--link-edge link)
    (rary-core-set-edge-fx rary--board (rary--link-edge link) "alpha" 0.0))
  (pcase-let* ((`(,id . ,valid) (rary--link-candidate (rary--link-from link) px py
                                                       (rary--link-edge link)
                                                       (rary--link-reverse link)))
               (anchor (and id valid (rary--link-anchor-to link id px py)))
               (w (rary-pixel-to-world px py)))
    (unless (and (equal id (rary--link-target link)) (equal anchor (rary--link-anchor link)))
      (unless (equal id (rary--link-target link))
        (setf (rary--link-t1 link) now))
      (setf (rary--link-target link) id
            (rary--link-valid link) valid
            (rary--link-anchor link) anchor
            (rary--link-t0 link) now
            (rary--link-origin link) (rary--link-end link)))
    (let* ((goal (if anchor (cons (nth 0 anchor) (nth 1 anchor)) w))
           (u (if rary-animate (/ (- now (rary--link-t0 link)) rary--link-snap-time) 1.0))
           (k (rary--ease-out u))
           (a (if rary-animate (/ (- now (rary--link-t1 link)) rary--link-snap-time) 1.0))
           (o (rary--link-origin link)))
      (setf (rary--link-end link) (if (>= u 1.0) goal
                                    (cons (+ (car o) (* k (- (car goal) (car o))))
                                          (+ (cdr o) (* k (- (cdr goal) (cdr o))))))
            (rary--link-amount link) (if id (rary--ease-out a) 0.0))
      (rary--link-send link)
      (< u 1.0))))

(defun rary--link-add (link to &optional px py)
  "Add the edge of LINK to node TO and return its ID.
PX, PY is the pointer at the release, a canvas pixel, or nil: the data
of the edge has the sides of `rary--link-anchor-to'.  The edge has the
kind `rary-default-edge-kind' and no label."
  (let ((pins (nth 4 (rary--link-anchor-to link to px py))))
    (rary-add-edge (rary--link-from link) to :kind rary-default-edge-kind
                   :data (append (and (car pins) (list :from-side (car pins)))
                                 (and (cdr pins) (list :to-side (cdr pins)))))))

(defun rary--link-release (link px py control)
  "End the link drag of LINK at canvas pixel PX, PY.
On a node that takes the edge, add the edge.  With CONTROL non-nil and
no node near the pointer, add a node there with `rary-new-node' and
an edge to it.  Else the edge in creation goes back to its port in
`rary--link-retract-time' with an ease-in motion.  Return the new
edge ID, or nil.  For the drag of an end of an edge, a node that takes
the edge takes that end (see `rary--link-reattach'), else the end goes
back to its place, and the edge stays as it was; the value is the
edge ID or nil."
  (pcase-let ((`(,id . ,valid) (rary--link-candidate (rary--link-from link) px py
                                                      (rary--link-edge link)
                                                      (rary--link-reverse link)))
              (w (rary-pixel-to-world px py)))
    (cond ((rary--link-edge link)
           (rary-core-set-edge-fx rary--board (rary--link-edge link) "alpha" 1.0)
           (if (not (and id valid))
               (progn (rary--link-retract link) nil)
             (rary-core-set-link rary--board nil)
             (rary--link-reattach link id px py)))
          ((and id valid)
           (rary-core-set-link rary--board nil)
           ;; The edge in creation is on the final edge already: no
           ;; `rary-fx' growth of the new edge, which starts at its source.
           (let ((this-command nil))
             (rary--link-add link id px py)))
          ((and control (not id))
           (rary-core-set-link rary--board nil)
           (rary-undo-group
             (rary--link-add link (rary-new-node (car w) (cdr w)))))
          (t (rary--link-retract link) nil))))

(defun rary--link-retract (link)
  "Move the edge in creation of LINK back to its port, then remove it.
For the drag of an end of an edge, it goes back to the place of that end."
  (let ((t0 (float-time))
        (from (rary--link-end link))
        (port (or (rary--link-home link) (cons (rary--link-x0 link) (rary--link-y0 link)))))
    (setf (rary--link-target link) nil (rary--link-anchor link) nil (rary--link-amount link) 0.0)
    (rary--link-send link)
    (rary--animate
     'link
     (lambda (now)
       (let ((u (if (numberp now) (/ (- now t0) rary--link-retract-time) 1.0)))
         (if (or (null now) (>= u 1.0))
             (progn (setf (rary--link-end link) port)
                    (rary-core-set-link rary--board nil)
                    nil)
           (let ((k (rary--ease-in u)))
             (setf (rary--link-end link)
                   (cons (+ (car from) (* k (- (car port) (car from))))
                         (+ (cdr from) (* k (- (cdr port) (cdr from))))))
             (rary--link-send link)
             t)))))))

(defun rary--plist-without (plist key)
  "Return a copy of PLIST without KEY."
  (cl-loop for (k v) on plist by #'cddr unless (eq k key) nconc (list k v)))

(defun rary--link-reattach (link to px py)
  "Move the end that moves of the edge of LINK to node TO.
PX, PY is the pointer at the release, a canvas pixel.  The end keeps
the side of `rary--link-anchor-to' as its :from-side or :to-side, or
loses it.  It is one call of `rary-update-edge', and none when the end
stays on the same node with the same side.  Return the edge ID."
  (let* ((id (rary--link-edge link))
         (e (rary-edge id))
         (reverse (rary--link-reverse link))
         (pins (nth 4 (rary--link-anchor-to link to px py)))
         (key (if reverse :from-side :to-side))
         (side (if reverse (car pins) (cdr pins)))
         (data (if side
                   (plist-put (copy-sequence (rary-edge-data e)) key side)
                 (rary--plist-without (rary-edge-data e) key))))
    (unless (and (equal to (if reverse (rary-edge-from e) (rary-edge-to e)))
                 (equal data (rary-edge-data e)))
      (rary-update-edge id (if reverse :from :to) to :data data))
    id))

(defun rary-link-new-node ()
  "Add a node at the right of the single selected node and an edge to it.
The two changes are one undo step.  The edge has the kind
`rary-default-edge-kind'.  Return the new node ID."
  (interactive)
  (rary--check)
  (pcase rary--selected-nodes
    (`(,from)
     (let* ((n (rary-node from))
            (cy (+ (rary-node-y n) (/ (rary-node-h n) 2.0))))
       (rary-undo-group
         (let* ((id (rary-new-node (+ (rary-node-x n) (rary-node-w n) 200) cy))
                (m (rary-node id)))
           (rary-move-node id (+ (rary-node-x n) (rary-node-w n) 80)
                           (- cy (/ (rary-node-h m) 2.0)))
           (rary-add-edge from id :kind rary-default-edge-kind)
           id))))
    (_ (user-error "Select one node"))))

(defun rary-mouse-down (event)
  "Handle the mouse press EVENT and the drag that follows it.
The element under the pointer and the Shift key choose the action.
See `rary-mode'.  All model changes of the drag are one undo step.
A pan that ends with speed glides on (see `rary-motion-glide').  A
node drag and a resize snap (see `rary-snap' and `rary-snap-grid'),
except with Alt (Meta) at the press."
  (interactive "e")
  (select-window (posn-window (event-start event)))
  (rary--stop 'settle t)
  (rary--stop 'guides t)
  (rary-undo-group
    (let* (;; Else a drag longer than `echo-keystrokes' echoes its events.
           (echo-keystrokes 0)
           (start (rary--event-xy event))
           (w0 (rary-pixel-to-world (car start) (cdr start)))
           (hit (rary-hit (car start) (cdr start)))
           (id (and (eq (car hit) 'node) (cadr hit)))
           (node (and id (rary-node id)))
           (shift (memq 'shift (event-modifiers event)))
           (single (and id (equal rary--selected-nodes (list id))))
           (map (rary--minimap-map (car start) (cdr start)))
           (mode (cond ((eq (car hit) 'toolbar) 'toolbar)
                       ((eq (car hit) 'toast) 'toast)
                       ((eq (car hit) 'title) 'title)
                       (map 'minimap)
                       ((eq (car hit) 'popover) 'popover)
                       ((eq (car hit) 'actions) 'actions)
                       ((eq (event-basic-type event) 'mouse-2) 'pan)
                       ((and (eq (car hit) 'edge) (nth 2 hit)) 'reattach)
                       ((eq (car hit) 'edge) 'edge)
                       ((null hit) (if shift 'frame 'pan))
                       ((eq (nth 2 hit) 'port) 'link)
                       ((eq (nth 2 hit) 'resize) 'resize)
                       (shift 'toggle)
                       (t 'move)))
           (snap (and (memq mode '(move resize)) (or rary-snap rary-snap-grid)
                      (not (cl-intersection '(meta alt) (event-modifiers event)))))
           (vx rary--view-x)
           (vy rary--view-y)
           (s (* rary--zoom rary--scale))
           ;; Without this, Emacs sends no movement events while the
           ;; pointer stays on the same glyph (the whole canvas).
           (mouse-fine-grained-tracking t)
           (xy start)
           ;; SAMPLES: (TIME X Y) of the pan, the newest first.
           ;; CX, CY: the snap offset on the screen, which moves to the
           ;; snap offset TX, TY.  PENDING: a frame without an event is
           ;; necessary.
           ;; LDX, LDY: the drag offset of the last frame.
           (samples nil) (cx 0.0) (cy 0.0) (tx 0.0) (ty 0.0) (ldx 0.0) (ldy 0.0) (pending nil)
           (last-frame (float-time))
           starts moved ev index box0 sstate guides link)
      (pcase mode
        ('edge (let ((edge (cadr hit)))
                 (if shift
                     (rary-select rary--selected-nodes (rary--toggle edge rary--selected-edges))
                   (rary-select nil (list edge)))))
        ('toggle (rary-select (rary--toggle id rary--selected-nodes) rary--selected-edges))
        ('minimap (rary--minimap-center map 0 0))
        ('pan (rary--set-pointer 'hand))
        ('resize (setq starts (cons (rary-node-w node) (rary-node-h node))))
        ('link (setq link (rary--link-start id (car w0) (cdr w0))))
        ('reattach (setq link (rary--reattach-start (cadr hit) (nth 2 hit))))
        ('move (unless (member id rary--selected-nodes)
                 (rary-select (list id)))
               ;; The nodes that go with it (see `rary-members-functions')
               ;; come to the top with it, above it, in their order.
               (let* ((with (rary--with-members (list id)))
                      (n (length with)))
                 (unless (and (eq (nth (1- n) rary--order) node)
                              (cl-every (lambda (m) (member (rary-node-id m) with))
                                        (take n rary--order)))
                   (rary-raise-node id)
                   (when (cdr with)
                     (dolist (m (rary-nodes))
                       (when (member (rary-node-id m) (cdr with))
                         (rary-raise-node (rary-node-id m)))))))
               ;; The start positions: (ID X . Y) for each selected node
               ;; and each node that goes with it.
               (setq starts (mapcar (lambda (sid)
                                      (let ((n (rary-node sid)))
                                        (cons sid (cons (rary-node-x n) (rary-node-y n)))))
                                    (rary--with-members rary--selected-nodes)))))
      (when snap
        (setq rary--guide-colors (rary--guide-colors))
        (setq index (rary--snap-index (if (eq mode 'move) (mapcar #'car starts) (list id)))
              box0 (rary--nodes-box (if (eq mode 'move) (mapcar #'car starts) (list id)))))
      (rary-redraw)
      (unwind-protect
          (track-mouse
            (while (progn (setq ev (read-event nil nil (and pending rary--frame-time)))
                          (or (null ev) (mouse-movement-p ev)))
              (when ev
                (setq xy (rary--event-xy ev))
                (when (eq mode 'pan)
                  (push (list (/ (or (posn-timestamp (event-end ev)) 0) 1000.0) (car xy) (cdr xy))
                        samples)
                  (setq samples (ntake 20 samples))))
              (when (or moved
                        (> (max (abs (- (car xy) (car start))) (abs (- (cdr xy) (cdr start))))
                           double-click-fuzz))
                (setq moved t)
                (let ((dx (/ (- (car xy) (car start)) s))
                      (dy (/ (- (cdr xy) (cdr start)) s))
                      (dt (- (float-time) last-frame)))
                  (setq last-frame (+ last-frame dt) ldx dx ldy dy)
                  (when snap
                    ;; The raw box of the drag, then its snap.  The nodes
                    ;; on the screen move to the snap in a few frames.
                    (pcase-let*
                        ((`(,x0 ,y0 ,x1 ,y1) box0)
                         (box (if (eq mode 'move)
                                  (list (+ x0 dx) (+ y0 dy) (+ x1 dx) (+ y1 dy))
                                (list x0 y0 (+ x0 (max 40 (+ (car starts) dx)))
                                      (+ y0 (max 30 (+ (cdr starts) dy))))))
                         (anchor (and (eq mode 'move)
                                      (let ((st (cdr (assoc id starts))))
                                        (cons (+ (car st) dx) (+ (cdr st) dy)))))
                         (`(,sx ,sy ,gs ,st) (rary--snap-target index box sstate (eq mode 'resize)
                                                                anchor))
                         (k (if rary-animate (- 1.0 (exp (- (/ dt rary--snap-tau)))) 1.0)))
                      (setq sstate st tx sx ty sy guides gs
                            cx (if (< (abs (- tx cx)) 0.05) tx (+ cx (* k (- tx cx))))
                            cy (if (< (abs (- ty cy)) 0.05) ty (+ cy (* k (- ty cy)))))
                      (setq pending (or (/= cx tx) (/= cy ty)))
                      (when (rary--guides-step guides dt)
                        (setq pending t))))
                  (pcase mode
                    ('pan (rary-set-view (- vx dx) (- vy dy) rary--zoom))
                    ('minimap (rary--minimap-center map (- (car xy) (car start))
                                                    (- (cdr xy) (cdr start))))
                    ('move (dolist (st starts)
                             (rary-move-node (car st) (+ (cadr st) dx cx) (+ (cddr st) dy cy)))
                           (run-hook-with-args 'rary-drag-functions (mapcar #'car starts)))
                    ('resize (rary-update-node id :w (max 40 (+ (max 40 (+ (car starts) dx)) cx))
                                               :h (max 30 (+ (max 30 (+ (cdr starts) dy)) cy))))
                    ('frame (let ((w (rary-pixel-to-world (car xy) (cdr xy))))
                              (rary-core-set-overlay
                               rary--board
                               (vector (min (car w0) (car w)) (min (cdr w0) (cdr w))
                                       (abs (- (car w) (car w0))) (abs (- (cdr w) (cdr w0))))
                               nil)))
                    ((or 'link 'reattach)
                     (setq pending (rary--link-step link (car xy) (cdr xy) (float-time)))))
                  (rary-redraw)
                  (redisplay)))))
        (rary-core-set-overlay rary--board nil nil)
        (when link
          (rary-core-set-link rary--board nil)
          ;; The edge of the drag of an end draws again.
          (when (rary--link-edge link)
            (rary-core-set-edge-fx rary--board (rary--link-edge link) "alpha" 1.0))))
      (when (mouse-event-p ev)
        (setq xy (rary--event-xy ev)))
      (let ((double (memq 'double (event-modifiers ev)))
            (w (rary-pixel-to-world (car xy) (cdr xy)))
            (dx (/ (- (car xy) (car start)) s))
            (dy (/ (- (cdr xy) (cdr start)) s)))
        (when (and snap moved (memq mode '(move resize)))
          ;; The release puts the nodes at their snap.  The module shows
          ;; the rest of the way into it.
          (when (mouse-event-p ev)
            (pcase-let* ((`(,x0 ,y0 ,x1 ,y1) box0)
                         (box (if (eq mode 'move)
                                  (list (+ x0 dx) (+ y0 dy) (+ x1 dx) (+ y1 dy))
                                (list x0 y0 (+ x0 (max 40 (+ (car starts) dx)))
                                      (+ y0 (max 30 (+ (cdr starts) dy))))))
                         (anchor (and (eq mode 'move)
                                      (let ((st (cdr (assoc id starts))))
                                        (cons (+ (car st) dx) (+ (cdr st) dy)))))
                         (`(,sx ,sy ,gs ,_) (rary--snap-target index box sstate (eq mode 'resize)
                                                               anchor)))
              (rary--guides-step gs 0.0)
              (setq tx sx ty sy)))
          (pcase mode
            ('move (dolist (st starts)
                     (rary-move-node (car st) (+ (cadr st) dx tx) (+ (cddr st) dy ty))))
            ('resize (rary-update-node id :w (max 40 (+ (max 40 (+ (car starts) dx)) tx))
                                       :h (max 30 (+ (max 30 (+ (cdr starts) dy)) ty))))))
        ;; A callback can select a window of another buffer (for example
        ;; a button that opens a buffer in another window): the rest of
        ;; the handler runs in the board buffer.
        (save-current-buffer
          (pcase mode
            ('frame (when moved
                      (rary-select (delete-dups
                                    (append rary--selected-nodes
                                            (rary--nodes-in-rect (rary--selectable-nodes) (car w0) (cdr w0)
								 (car w) (cdr w))))
                                   rary--selected-edges)))
            ('link (when moved
                     (rary--link-release link (car xy) (cdr xy)
					 (memq 'control (event-modifiers ev)))))
            ;; A key (as Escape) ends the drag of an end with no change.
            ('reattach (cond ((not moved)
                              (if shift
                                  (rary-select rary--selected-nodes
                                               (rary--toggle (cadr hit) rary--selected-edges))
                                (rary-select nil (list (cadr hit)))))
                             ((mouse-event-p ev)
                              (rary--link-release link (car xy) (cdr xy) nil))
                             (t (rary--link-retract link))))
            ('popover (when (and (nth 2 hit) (not (or moved double)))
			(run-hook-with-args 'rary-popover-functions (cadr hit) (nth 2 hit))))
            ('toolbar (when (and (cadr hit) (not (or moved double)))
			(if (eq (cadr hit) rary--appearance-key)
                            (rary-toggle-appearance)
                          (run-hook-with-args 'rary-toolbar-functions (cadr hit)))))
            ('title (unless (or moved double)
                      (run-hook-with-args 'rary-board-title-functions event)))
            ('toast (when (and (cadr hit) (not (or moved double)))
                      (rary-toast--press)))
            ('actions (when (and (nth 2 hit) (not (or moved double)))
			(run-hook-with-args 'rary-action-bar-functions (cadr hit) (nth 2 hit))))
            ('pan (cond ((and moved rary-animate (mouse-event-p ev))
			 (when-let* ((v (rary-motion-velocity
					 (cons (list (/ (or (posn-timestamp (event-end ev)) 0) 1000.0)
                                                     (car xy) (cdr xy))
                                               samples))))
                           (rary--glide v)))
			((not (or moved (eq (event-basic-type event) 'mouse-2)))
			 (rary-select nil)
                         (unless double
                           (run-hook-with-args 'rary-background-click-functions (car w0) (cdr w0))))))
            ('move (if moved
                       (run-hook-with-args 'rary-drop-functions (mapcar #'car starts))
                     (rary-select (list id))
                     (when (and single (not double))
                       (run-hook-with-args-until-success 'rary-node-click-functions id (car w0) (cdr w0)))))))
        (when (and snap moved)
          (when (and (eq mode 'move) (or (> (abs (- (+ ldx cx) dx tx)) 0.05)
                                         (> (abs (- (+ ldy cy) dy ty)) 0.05)))
            (rary--settle (mapcar (lambda (st) (list (car st) (- (+ ldx cx) dx tx) (- (+ ldy cy) dy ty)))
                                  starts)))
          (rary--guides-fade))
        (rary-redraw)
        ;; The loop reads the button release.  Give a double click back
        ;; to the command loop, for `rary-activate'.
        (when double
          (push ev unread-command-events))))))

(defun rary-activate (&optional event)
  "Activate the element under the pointer, or the selected element.
For a mouse EVENT: on a node, run `rary-node-activate-functions' with
its ID; on an edge or its label, select it and run
`rary-edit-edge-label'; on the background, add a node there with
`rary-new-node'; on the minimap, do nothing.
Else: with exactly one selected node, run the hook with its ID; with
one selected edge and no selected node, run `rary-edit-edge-label'.
When the hook is empty, load `rary-text' first: it gives the editor."
  (interactive (list last-nonmenu-event))
  (rary--check)
  (unless rary-node-activate-functions
    (require 'rary-text nil t))
  (if (mouse-event-p event)
      (let* ((xy (rary--event-xy event))
             (hit (and (not (rary--minimap-map (car xy) (cdr xy)))
                       (or (rary-hit (car xy) (cdr xy)) 'background))))
        (pcase hit
          (`(node ,id ,_) (run-hook-with-args 'rary-node-activate-functions id))
          (`(edge ,id . ,_) (rary-select nil (list id))
                            (rary-edit-edge-label))
          ('background (let ((w (rary-pixel-to-world (car xy) (cdr xy))))
                  (rary-new-node (car w) (cdr w))))))
    (pcase (list rary--selected-nodes rary--selected-edges)
      (`((,id) ,_) (run-hook-with-args 'rary-node-activate-functions id))
      (`(nil (,_)) (rary-edit-edge-label)))))

(defun rary-new-node-default (x y)
  "Add a node with the title \"New node\" centered on world X, Y.
Return its ID.  This is the default of `rary-new-node-function'."
  (let* ((id (rary-add-node :title "New node" :format rary-default-format))
         (n (rary-node id)))
    (rary-move-node id (- x (/ (rary-node-w n) 2.0)) (- y (/ (rary-node-h n) 2.0)))
    id))

(defun rary-new-node (&optional x y)
  "Add a node at world X, Y with `rary-new-node-function', select it, fade it in.
Without X and Y, use the center of the view.  Return the node ID."
  (interactive)
  (rary--check)
  (let* ((c (rary-pixel-to-world (/ (rary--width) 2.0) (/ (rary--height) 2.0)))
         (id (rary-undo-group
               (funcall rary-new-node-function (or x (car c)) (or y (cdr c))))))
    (rary-select (list id))
    (rary--fade-in (list id))
    id))

(defun rary-delete-selection (&optional confirm)
  "Delete the selected nodes and edges as one undo step.
With CONFIRM non-nil (always for an interactive call), ask first."
  (interactive (list t))
  (rary--check)
  (when (and confirm (or rary--selected-nodes rary--selected-edges)
             (not (y-or-n-p (format "Delete %d node(s) and %d edge(s)? "
                                    (length rary--selected-nodes)
                                    (length rary--selected-edges)))))
    (user-error "Nothing deleted"))
  (rary-undo-group
    (run-hook-with-args 'rary-delete-selection-functions confirm)
    (dolist (id rary--selected-edges)
      (rary-delete-edge id))
    (dolist (id rary--selected-nodes)
      (rary-delete-node id))))

(defun rary-link ()
  "Add an edge from the first selected node to the second selected node.
Exactly two nodes must be selected.  Do not add a second edge with the
same direction between them.  Return the new edge ID, or nil."
  (interactive)
  (rary--check)
  (pcase rary--selected-nodes
    (`(,from ,to) (if (rary--edge-between from to)
                      (progn (message "The edge exists already") nil)
                    (rary-add-edge from to :kind rary-default-edge-kind)))
    (_ (message "Select exactly two nodes") nil)))

(defun rary-edit-edge-label ()
  "Read a new label for the single selected edge.
An empty or blank answer removes the label."
  (interactive)
  (rary--check)
  (pcase rary--selected-edges
    (`(,id) (let ((label (string-trim (read-string "Edge label: "
                                                   (rary-edge-label (rary-edge id))))))
              (rary-update-edge id :label (and (not (string-empty-p label)) label))))
    (_ (message "Select one edge"))))

(defun rary-rename (id title)
  "Set the title of node ID to TITLE.
Interactively, run `rary-rename-functions' with the ID of the single
selected node, then read its title in the minibuffer."
  (interactive
   (let ((id (pcase (progn (rary--check) rary--selected-nodes)
               (`(,id) id)
               (_ (user-error "Select one node")))))
     (run-hook-with-args 'rary-rename-functions id)
     (list id (read-string "Title: " (rary-node-title (rary-node id))))))
  (rary--check)
  (rary-update-node id :title title))

(defun rary--read-color ()
  "Read a name of `rary-colors', \"Default\" or \"Custom...\".
Return the color as an integer #xRRGGBB, or nil for \"Default\"."
  (let ((name (completing-read "Color: " (append (mapcar #'car rary-colors)
                                                 '("Default" "Custom..."))
                               nil t)))
    (pcase name
      ((or "" "Default") nil)
      ("Custom..." (rary--read-custom-color))
      (_ (alist-get name rary-colors nil nil #'equal)))))

(defun rary--read-custom-color ()
  "Read any color name and return it as an integer #xRRGGBB."
  (let ((c (read-color "Custom color: ")))
    (unless (color-name-to-rgb c)
      (user-error "Unknown color: %s" c))
    (rary--rgb c)))

(defun rary-set-color (color)
  "Set the fill COLOR of the selected nodes as one undo step.
COLOR is an integer #xRRGGBB, or nil for the color of the theme.
Interactively, read a name of `rary-colors', \"Default\" or
\"Custom...\" (any color name)."
  (interactive (progn (rary--check)
                      (unless rary--selected-nodes
                        (user-error "Select nodes first"))
                      (list (rary--read-color))))
  (rary--check)
  (rary-undo-group
    (dolist (id rary--selected-nodes)
      (rary-update-node id :color color))))

(defun rary-set-edge-color (color)
  "Set the COLOR of the selected edges as one undo step.
COLOR is an integer #xRRGGBB, or nil for the edge color of the theme.
The arrow head, the label border and the dashes or pulses of a `flow'
edge take the color.  The selection and the hover focus show over it.
Interactively, read a name of `rary-colors', \"Default\" or
\"Custom...\" (any color name)."
  (interactive (progn (rary--check)
                      (unless rary--selected-edges
                        (user-error "Select edges first"))
                      (list (rary--read-color))))
  (rary--check)
  (rary-undo-group
    (dolist (id rary--selected-edges)
      (rary-update-edge id :color color))))

(defun rary-raise-selection ()
  "Move the selected nodes to the top of the z-order, as one undo step.
The selected nodes keep their order among themselves."
  (interactive)
  (rary--check)
  (rary-undo-group
    (dolist (n (rary-nodes))
      (when (member (rary-node-id n) rary--selected-nodes)
        (rary-raise-node (rary-node-id n))))))

(defun rary--set-edge-kind (kind)
  "Set the KIND of the selected edges as one undo step."
  (rary-undo-group
    (dolist (id rary--selected-edges)
      (rary-update-edge id :kind kind))))

;;; Clipboard

(defvar rary--clipboard nil
  "The nodes and edges of the last `rary-copy', for all boards.
A cons (NODES . EDGES).  NODES is a list of (ID . PLIST) in z-order.
EDGES is a list of (FROM TO . PLIST).  The PLIST keys are those of
`rary-update-node' and `rary-update-edge'.")

(defvar rary--clipboard-directory nil
  "The `default-directory' of the board of the last `rary-copy'.")

(defvar rary--paste-count 0
  "Number of `rary-paste' calls without a position since the last copy.")

(defun rary--copy-selection ()
  "Return the selected nodes and the edges between them.
The value has the format of `rary--clipboard'."
  (rary--check)
  (unless rary--selected-nodes
    (user-error "Select nodes first"))
  (let ((ids (rary--with-members rary--selected-nodes)))
    (cons (cl-loop for n in (rary-nodes)
                   when (member (rary-node-id n) ids)
                   collect (cons (rary-node-id n)
                                 (copy-tree (rary--plist 'rary-node n rary--node-keys))))
          (cl-loop for e in (rary-edges)
                   when (and (member (rary-edge-from e) ids) (member (rary-edge-to e) ids))
                   collect (cl-list* (rary-edge-from e) (rary-edge-to e)
                                     (copy-tree (rary--plist 'rary-edge e rary--edge-keys)))))))

(defun rary-copy ()
  "Copy the selected nodes and the edges between them.
The copy is for all boards.  Put the titles and the texts of the nodes
in the kill ring too, for other buffers."
  (interactive)
  (setq rary--clipboard (rary--copy-selection)
        rary--clipboard-directory default-directory
        rary--paste-count 0)
  (kill-new (mapconcat (lambda (n)
                         (string-join (cl-remove-if (lambda (s) (member s '(nil "")))
                                                    (list (plist-get (cdr n) :title)
                                                          (plist-get (cdr n) :text)))
                                      "\n\n"))
                       (car rary--clipboard) "\n\n"))
  (let ((n (length (car rary--clipboard))))
    (message "Copied %d node%s" n (if (= n 1) "" "s"))))

(defun rary-cut ()
  "Copy the selected nodes with `rary-copy', then delete the selection."
  (interactive)
  (rary-copy)
  (rary-delete-selection))

(defun rary-paste (&optional x y)
  "Add the nodes and edges of the last `rary-copy' and select the new nodes.
The new nodes and edges get new IDs.  With X and Y, put the top left
of the group at world X, Y.  Else, put the nodes at their copied
positions plus 24 world units for each paste since the copy.  All
changes are one undo step.  The new nodes fade in.  Return the new
node IDs."
  (interactive)
  (rary--check)
  (unless rary--clipboard
    (user-error "Nothing to paste: copy nodes first"))
  (let* ((nodes (car rary--clipboard))
         (d (and (not x) (* 24 (cl-incf rary--paste-count))))
         (dx (or d (- x (apply #'min (mapcar (lambda (n) (plist-get (cdr n) :x)) nodes)))))
         (dy (or d (- y (apply #'min (mapcar (lambda (n) (plist-get (cdr n) :y)) nodes)))))
         (ids (rary-undo-group
                ;; NEW maps each copied ID to its new ID.
                (let ((new (mapcar (lambda (n)
                                     (let ((p (copy-tree (cdr n))))
                                       (plist-put p :x (+ (plist-get p :x) dx))
                                       (plist-put p :y (+ (plist-get p :y) dy))
                                       (cons (car n) (apply #'rary-add-node p))))
                                   nodes)))
                  (pcase-dolist (`(,from ,to . ,plist) (cdr rary--clipboard))
                    (apply #'rary-add-edge (cdr (assoc from new)) (cdr (assoc to new))
                           (copy-tree plist)))
                  (run-hook-with-args 'rary-paste-functions new)
                  (mapcar #'cdr new)))))
    (rary-select ids)
    (rary--fade-in ids)
    ids))

(defun rary-duplicate ()
  "Copy and paste the selected nodes.
The clipboard of `rary-copy' and the kill ring do not change.  Return
the new node IDs."
  (interactive)
  (let ((rary--clipboard (rary--copy-selection))
        (rary--clipboard-directory default-directory)
        (rary--paste-count 0))
    (rary-paste)))

(defun rary-paste-text (&optional x y)
  "Add a node with the last killed text and select it.
The node has the format `rary-default-format'.
With X and Y, put its top left at world X, Y.  Else, put it at the
center of the view.  Return the node ID."
  (interactive)
  (rary--check)
  (let* ((text (current-kill 0))
         (c (rary-pixel-to-world (/ (rary--width) 2.0) (/ (rary--height) 2.0)))
         (id (rary-add-node :x (or x (- (car c) 110)) :y (or y (- (cdr c) 55))
                            :text text :format rary-default-format)))
    (rary-select (list id))
    (rary--fade-in (list id))
    id))

;;; Context menu

(defun rary--item (map key name command &optional enable plist)
  "Add the item NAME at the end of the menu MAP, with KEY (a symbol).
COMMAND runs when the user chooses the item.  ENABLE nil makes the
item inactive.  PLIST has more menu item properties."
  (define-key-after map (vector key)
    `(menu-item ,name ,command :enable ,enable ,@plist)))

(defun rary--color-menu (current &optional setter)
  "Return the Color submenu.  CURRENT is the color of the clicked element.
SETTER is the function that sets a color, default `rary-set-color'."
  (let ((map (make-sparse-keymap))
        (setter (or setter #'rary-set-color)))
    (pcase-dolist (`(,name . ,color) (append rary-colors '(("Default"))))
      (rary--item map (intern name) name (lambda () (interactive) (funcall setter color))
                  t `(:button (:radio . ,(eql color current)))))
    (rary--item map 'custom "Custom..."
                (lambda () (interactive) (funcall setter (rary--read-custom-color))) t)
    map))

(defun rary--background-menu ()
  "Return the Background submenu of the board: Color and Pattern."
  (let ((map (make-sparse-keymap))
        (colors (make-sparse-keymap))
        (patterns (make-sparse-keymap))
        (current rary--background-color))
    (pcase-dolist (`(,name ,light ,dark) rary-background-colors)
      (rary--item colors (intern name) name
                  (lambda () (interactive) (rary-set-background :color (if (rary-dark-p) dark light)))
                  t `(:button (:radio . ,(and (memql current (list light dark)) t)))))
    (rary--item colors 'default "Default" (lambda () (interactive) (rary-set-background :color nil))
                t `(:button (:radio . ,(null current))))
    (rary--item colors 'custom "Custom..."
                (lambda () (interactive) (rary-set-background :color (rary--read-custom-color))) t)
    (dolist (p rary--patterns)
      (rary--item patterns p (capitalize (symbol-name p))
                  (lambda () (interactive) (rary-set-background :pattern p))
                  t `(:button (:radio . ,(eq p rary--pattern)))))
    (define-key-after map [color] `(menu-item "Color" ,colors))
    (define-key-after map [pattern] `(menu-item "Pattern" ,patterns))
    map))

(defun rary--appearance-menu ()
  "Return the Appearance submenu of the board: Auto, Light and Dark."
  (let ((map (make-sparse-keymap)))
    (dolist (a '(auto light dark))
      (rary--item map a (capitalize (symbol-name a))
                  (lambda () (interactive) (rary-set-appearance a))
                  t `(:button (:radio . ,(eq a rary--appearance)))))
    map))

(defun rary-context-menu (hit x y)
  "Return the context menu of the element HIT, a keymap.
HIT is a value of `rary-hit': (node ID PART), (edge ID), or nil for the
background.  X and Y are the world point of the click.  The node and
edge items act on the selection.  Then each function of
`rary-context-menu-functions' can change the menu.  This function does
not change the board."
  (rary--check)
  (let ((map (make-sparse-keymap))
        (one-node (= (length rary--selected-nodes) 1)))
    (pcase hit
      (`(node ,id . ,_)
       (rary--item map 'rename "Rename..." #'rary-rename one-node)
       (rary--item map 'link-new "Link to a new node" #'rary-link-new-node one-node)
       (define-key-after map [color]
         `(menu-item "Color" ,(rary--color-menu (rary-node-color (rary-node id)))))
       (rary--item map 'sep-edit "--" nil)
       (rary--item map 'copy "Copy" #'rary-copy t)
       (rary--item map 'cut "Cut" #'rary-cut t)
       (rary--item map 'duplicate "Duplicate" #'rary-duplicate t)
       (rary--item map 'delete "Delete" #'rary-delete-selection t)
       (rary--item map 'sep-order "--" nil)
       (rary--item map 'zoom-to "Zoom to node" #'rary-zoom-to-selection t)
       (rary--item map 'raise "Bring to front" #'rary-raise-selection t))
      (`(edge ,id)
       (let ((kinds (make-sparse-keymap))
             (current (rary-edge-kind (rary-edge id))))
         (dolist (kind '(arrow line dashed flow step))
           (rary--item kinds kind (capitalize (symbol-name kind))
                       (lambda () (interactive) (rary--set-edge-kind kind))
                       t `(:button (:radio . ,(eq kind current)))))
         (rary--item map 'edit-label "Edit label..." #'rary-edit-edge-label
                     (= (length rary--selected-edges) 1))
         (define-key-after map [kind] `(menu-item "Kind" ,kinds))
         (define-key-after map [color]
           `(menu-item "Color" ,(rary--color-menu (rary-edge-color (rary-edge id))
                                                  #'rary-set-edge-color)))
         (rary--item map 'delete "Delete" #'rary-delete-selection t)))
      (_
       (rary--item map 'new-node "New node here" (lambda () (interactive) (rary-new-node x y)) t)
       (rary--item map 'paste "Paste here" (lambda () (interactive) (rary-paste x y))
                   (and rary--clipboard t))
       (rary--item map 'paste-text "Paste text as node"
                   (lambda () (interactive) (rary-paste-text x y))
                   (and (ignore-errors (current-kill 0 t)) t))
       (rary--item map 'sep-view "--" nil)
       (rary--item map 'select-all "Select all" #'rary-select-all (and rary--order t))
       (rary--item map 'search "Search the board..." #'rary-search (and rary--order t))
       (rary--item map 'fit-view "Fit view" #'rary-fit-view t)
       (rary--item map 'layout "Lay out" #'rary-layout (and rary--order t))
       (rary--item map 'minimap "Minimap" #'rary-toggle-minimap t
                   `(:button (:toggle . ,rary--minimap)))
       (define-key-after map [appearance] `(menu-item "Appearance" ,(rary--appearance-menu)))
       (define-key-after map [background] `(menu-item "Background" ,(rary--background-menu)))
       (rary--item map 'undo "Undo" #'rary-undo (and rary--undo t))
       (rary--item map 'redo "Redo" #'rary-redo (and rary--redo t))))
    (run-hook-wrapped 'rary-context-menu-functions
                      (lambda (fn) (setq map (funcall fn map hit x y)) nil))
    map))

(defun rary-context-menu-open (&optional event)
  "Show the context menu of the element under the pointer of EVENT.
A node or an edge that is not selected becomes the only selected
element.  A click on a selected node keeps the selection: the items act
on all selected nodes.  Without a mouse EVENT, show the menu of the
selected node (or edge) at its position, or the background menu at the
center of the view.  A click on the toolbar shows no menu.  See
`rary-context-menu'."
  (interactive (list last-nonmenu-event))
  (rary--check)
  (let (hit xy)
    (if (mouse-event-p event)
        (progn
          (setq xy (rary--event-xy event)
                hit (rary-hit (car xy) (cdr xy)))
          ;; The grab handle of an end is a part of its edge.
          (when (eq (car hit) 'edge)
            (setq hit (list 'edge (cadr hit))))
          (pcase hit
            (`(node ,id . ,_) (unless (member id rary--selected-nodes) (rary-select (list id))))
            (`(edge ,id) (unless (member id rary--selected-edges) (rary-select nil (list id))))))
      (let ((s (* rary--zoom rary--scale))
            (id (car rary--selected-nodes)))
        (setq xy (cons (/ (rary--width) 2.0) (/ (rary--height) 2.0)))
        (cond (id (setq hit (list 'node id 'body))
                  (rary-reveal-node id)
                  (let ((n (rary-node id)))
                    (setq xy (cons (* s (- (+ (rary-node-x n) 16) rary--view-x))
                                   (* s (- (+ (rary-node-y n) 16) rary--view-y))))))
              (rary--selected-edges (setq hit (list 'edge (car rary--selected-edges)))))))
    ;; The toolbar and the action bar have no menu.
    (unless (memq (car hit) '(toolbar actions))
      (rary-redraw)
      (let ((w (rary-pixel-to-world (car xy) (cdr xy))))
        (popup-menu (rary-context-menu hit (car w) (cdr w))
                    (if (mouse-event-p event)
                        event
                      ;; A menu position is in logical pixels in the window.
                      (list (list (round (/ (car xy) rary--scale)) (round (/ (cdr xy) rary--scale)))
                            (selected-window))))))))

(defun rary-select-all ()
  "Select all nodes, except the nodes of kind `caption'."
  (interactive)
  (rary--check)
  (rary-select (mapcar #'rary-node-id (rary--selectable-nodes))))

(defun rary-select-none ()
  "Clear the selection."
  (interactive)
  (rary--check)
  (rary-select nil))

(defun rary--focus (node)
  "Select only NODE and reveal it."
  (rary-select (list (rary-node-id node)))
  (rary-reveal-node (rary-node-id node)))

(defun rary-select-next (&optional n)
  "Select the node N places after the last selected node in the z-order.
N defaults to 1; a negative N goes back.  Wrap at the ends.  Skip the
nodes of kind `caption'.  Reveal the node with `rary-reveal-node'."
  (interactive "p")
  (rary--check)
  (let* ((n (or n 1))
         (nodes (rary--selectable-nodes))
         (pos (cl-position (car (last rary--selected-nodes)) nodes
                           :key #'rary-node-id :test #'equal)))
    (when nodes
      (rary--focus (nth (mod (if pos (+ pos n) (if (> n 0) 0 -1)) (length nodes)) nodes)))))

(defun rary-select-previous (&optional n)
  "Select the node N places before the last selected node in the z-order.
See `rary-select-next'."
  (interactive "p")
  (rary-select-next (- (or n 1))))

(defun rary-select-toward (dir)
  "Select the nearest node in direction DIR from the single selected node.
DIR is `left', `right', `up' or `down'; interactively, the arrow key.
See `rary--nearest'.  Skip the nodes of kind `caption'.  Reveal the node."
  (interactive (list (event-basic-type last-command-event)))
  (rary--check)
  (let ((from (and (= (length rary--selected-nodes) 1) (rary-node (car rary--selected-nodes)))))
    (if (not from)
        (message "Select one node")
      (when-let* ((to (rary--nearest from (rary--selectable-nodes) dir)))
        (rary--focus to)))))

;;; Search and echo of the selection

(defun rary--node-label (node)
  "Return the title of NODE, else the first non-empty line of its text, or nil."
  (seq-find (lambda (s) (not (string-empty-p s)))
            (mapcar #'string-trim (cons (or (rary-node-title node) "")
                                        (split-string (or (rary-node-text node) "") "\n")))))

(defun rary--selection-echo ()
  "Return the echo text of the selected nodes, or nil.
One node gives its label (see `rary--node-label'), two or more nodes
give \"N selected\", no node gives nil."
  (pcase rary--selected-nodes
    ('nil nil)
    (`(,id) (rary--node-label (rary-node id)))
    (ids (format "%d selected" (length ids)))))

(defvar rary--search-board nil
  "The board buffer of the running `rary-search', or nil.")

(defun rary--echo-selection ()
  "Show the selected node in the echo area.  See `rary-echo-selection'.
Do nothing during `rary-search' and during a drag."
  (when-let* (((and rary-echo-selection (not rary--search-board) (not track-mouse)))
              (text (rary--selection-echo)))
    (let ((message-log-max nil))
      (message "%s" text))))

(defun rary--reading-order (nodes)
  "Return a new list of NODES in reading order.
The rows go from top to bottom, and each row goes from left to right.
A node is in a row when its top is 40 world units or less below the
top of the first node of the row."
  (let (rows)
    (dolist (n (sort nodes :key #'rary-node-y))
      (if (and rows (<= (- (rary-node-y n) (rary-node-y (car (last (car rows))))) 40))
          (push n (car rows))
        (push (list n) rows)))
    (mapcan (lambda (row) (sort row :key #'rary-node-x)) (nreverse rows))))

(defun rary--search-matches (string)
  "Return the IDs of the nodes whose title or text contain STRING.
The IDs are in reading order (see `rary--reading-order').  The nodes
of kind `caption' do not count.  An empty STRING matches no node.  The
case follows `case-fold-search', but an upper-case letter in STRING
makes the search case sensitive, as in Isearch."
  (unless (string-empty-p string)
    (let ((case-fold-search (and case-fold-search (isearch-no-upper-case-p string nil)))
          (re (regexp-quote string)))
      (cl-loop for n in (rary--reading-order (rary--selectable-nodes))
               when (cl-some (lambda (s) (and s (string-match-p re s)))
                             (list (rary-node-title-prefix n) (rary-node-title n) (rary-node-text n)))
               collect (rary-node-id n)))))

(defvar rary-search-history nil
  "History of the strings of `rary-search'.")

(defvar rary--search-backward nil
  "Non-nil when the running `rary-search' starts at the last match.")
(defvar rary--search-matches nil
  "The node IDs that match the input of the running `rary-search'.")
(defvar rary--search-index 0
  "The index of the current match in `rary--search-matches'.")
(defvar rary--search-overlay nil
  "The overlay that shows the match count at the end of the minibuffer.")

(defun rary--search-step (index)
  "Make match INDEX, modulo the match count, the current match.
Select the node and reveal it.  With no match, do nothing."
  (when rary--search-matches
    (setq rary--search-index (mod index (length rary--search-matches)))
    (with-current-buffer rary--search-board
      (rary--focus (rary-node (nth rary--search-index rary--search-matches))))))

(defun rary--search-status (input)
  "Return the status text of the search for INPUT.
For example \" [2/5] Fix the parser\" or \" [no match]\".  An empty
INPUT gives \"\"."
  (cond ((string-empty-p input) "")
        ((null rary--search-matches) " [no match]")
        (t (format " [%d/%d] %s" (1+ rary--search-index) (length rary--search-matches)
                   (or (with-current-buffer rary--search-board
                         (rary--node-label (rary-node (nth rary--search-index
                                                           rary--search-matches))))
                       "")))))

(defun rary--search-refresh ()
  "Show the search status at the end of the minibuffer."
  (move-overlay rary--search-overlay (point-max) (point-max))
  (overlay-put rary--search-overlay 'after-string
               (rary--search-status (minibuffer-contents-no-properties))))

(defun rary--search-changed (&rest _)
  "Search the board again for the minibuffer input and go to the first match.
With `rary-search-backward', go to the last match."
  (let ((input (minibuffer-contents-no-properties)))
    (setq rary--search-matches (with-current-buffer rary--search-board
                                 (rary--search-matches input))))
  (rary--search-step (if rary--search-backward -1 0))
  (rary--search-refresh))

(defun rary--search-setup ()
  "Prepare the minibuffer of `rary-search'."
  (setq rary--search-overlay (make-overlay (point-max) (point-max)))
  (add-hook 'after-change-functions #'rary--search-changed nil t))

(defun rary--search-move (n)
  "Go N matches forward in the running `rary-search', with a wrap.
With an empty input, insert the last search string."
  (if (and (string-empty-p (minibuffer-contents-no-properties)) rary-search-history)
      (insert (car rary-search-history))
    (rary--search-step (+ rary--search-index n))
    (rary--search-refresh)))

(defun rary-search-next ()
  "Go to the next match of `rary-search'.  After the last, go to the first.
With an empty input, use the last search string."
  (interactive)
  (rary--search-move 1))

(defun rary-search-previous ()
  "Go to the previous match of `rary-search'.  Before the first, go to the last.
With an empty input, use the last search string."
  (interactive)
  (rary--search-move -1))

(defvar-keymap rary-search-map
  :parent minibuffer-local-map
  "C-s" #'rary-search-next
  "C-r" #'rary-search-previous)

(defun rary-search (&optional backward)
  "Search the title and the text of the nodes as you type.
Read a string in the minibuffer.  At each change of the input, select
the first node in reading order that contains it, and reveal it (see
`rary--search-matches' for the case rule).  The end of the minibuffer
shows the match count and the label of the match.
\\<rary-search-map>\\[rary-search-next] goes to the next match, \\[rary-search-previous] to the previous one.  With an
empty input, they use the last search string.  `RET' ends the search
with the match selected.  `C-g' puts back the selection and the view
of before the search.  With BACKWARD, start at the last match."
  (interactive)
  (rary--check)
  (let ((rary--search-board (current-buffer))
        (rary--search-backward backward)
        (rary--search-matches nil)
        (rary--search-index 0)
        (rary--search-overlay nil)
        (nodes rary--selected-nodes)
        (edges rary--selected-edges)
        (view (rary-view))
        done)
    (unwind-protect
        (progn
          (minibuffer-with-setup-hook #'rary--search-setup
            (read-from-minibuffer "Search board: " nil rary-search-map nil 'rary-search-history))
          (setq done t))
      (when rary--search-overlay
        (delete-overlay rary--search-overlay))
      (unless done
        (with-current-buffer rary--search-board
          (rary-select nodes edges)
          (apply #'rary-animate-view view))))))

(defun rary-search-backward ()
  "Run `rary-search' from the last match in reading order."
  (interactive)
  (rary-search t))

(defun rary-nudge (dir)
  "Move the selected nodes by 10 world units in direction DIR.
DIR is `left', `right', `up' or `down'; interactively, the arrow key."
  (interactive (list (event-basic-type last-command-event)))
  (rary--check)
  (let ((u (alist-get dir rary--directions)))
    (rary-undo-group
      (dolist (id (rary--with-members rary--selected-nodes))
        (let ((n (rary-node id)))
          (rary-move-node id (+ (rary-node-x n) (* 10 (car u)))
                          (+ (rary-node-y n) (* 10 (cdr u)))))))))

(defconst rary--wheel-time 0.15
  "Seconds of the zoom glide of one wheel notch.")

(defun rary--zoom-at (factor px py &optional animate)
  "Multiply the zoom by FACTOR.
The world point at pixel PX, PY stays at that pixel.  With ANIMATE,
move with `rary-animate-view' to FACTOR times the zoom of the target
of the last view animation, so that fast presses add up into one
moving target.  ANIMATE `wheel' moves in `rary--wheel-time' with an
ease-out, else in 0.25 seconds with an ease-in-out.  The world point
at PX, PY of the current view stays at that pixel during the whole
motion."
  (let* ((z (if (and animate rary--view-goal) (nth 2 rary--view-goal) rary--zoom))
         (zoom (min 4.0 (max 0.1 (* z factor))))
         (w (rary-pixel-to-world px py))
         (s1 (* zoom rary--scale))
         (x (- (car w) (/ px s1)))
         (y (- (cdr w) (/ py s1))))
    (cond ((eq animate 'wheel) (rary-animate-view x y zoom rary--wheel-time #'rary--ease-out))
          (animate (rary-animate-view x y zoom))
          (t (rary-set-view x y zoom)))))

(defun rary-zoom-in-at-mouse (event)
  "Zoom in around the pointer position of EVENT, with a short glide."
  (interactive "e")
  (let ((xy (rary--event-xy event)))
    (rary--zoom-at 1.1 (car xy) (cdr xy) 'wheel)))

(defun rary-zoom-out-at-mouse (event)
  "Zoom out around the pointer position of EVENT, with a short glide."
  (interactive "e")
  (let ((xy (rary--event-xy event)))
    (rary--zoom-at (/ 1 1.1) (car xy) (cdr xy) 'wheel)))

(defun rary--touchpad-p ()
  "Return non-nil when the last input event comes from a touchpad."
  (and last-event-device (fboundp 'device-class)
       (eq (ignore-errors (device-class last-event-frame last-event-device)) 'touchpad)))

(defun rary-wheel (event)
  "Zoom or pan the view with the wheel EVENT.
A wheel notch zooms around the pointer with a short glide, and fast
notches add up into one moving target.  Control and the wheel zoom
too.  Shift and the wheel, a horizontal wheel, and a two-finger scroll
on a touchpad pan the view.  A touchpad scroll pans by its pixel
delta at once; a wheel notch pans 80 pixels with a short glide."
  (interactive "e")
  (rary--check)
  (let* ((type (event-basic-type event))
         (mods (event-modifiers event))
         (delta (nth 4 event))
         (up (memq type '(wheel-up mouse-4)))
         (touchpad (and (consp delta) (not (memq 'control mods)) (rary--touchpad-p))))
    (cond
     ((memq type '(wheel-left wheel-right mouse-6 mouse-7))
      (rary--pan-step (* (if (memq type '(wheel-left mouse-6)) -1 1)
                         (if touchpad (abs (car delta)) 80.0))
                      0 touchpad))
     ((memq 'shift mods) (rary--pan-step (if up -80.0 80.0) 0 nil))
     (touchpad (rary--pan-step 0 (* (if up -1 1) (abs (cdr delta))) t))
     (t (let ((xy (rary--event-xy event)))
          (rary--zoom-at (if up 1.1 (/ 1 1.1)) (car xy) (cdr xy) 'wheel))))))

(defun rary--pan-step (dx dy now)
  "Move the view by DX, DY logical pixels.
With NOW, move at once.  Else glide in `rary--wheel-time' from the
target of the last view animation, so that fast steps add up."
  (if now
      (rary--pan dx dy)
    (pcase-let ((`(,x ,y ,z) (or rary--view-goal (rary-view))))
      (rary-animate-view (+ x (/ dx z)) (+ y (/ dy z)) z rary--wheel-time #'rary--ease-out))))

(defun rary-pinch (event)
  "Zoom the view by the scale of the pinch EVENT around its position.
The fingers also pan the view.  The first event of a pinch has no
motion and no angle: its scale is the start scale."
  (interactive "e")
  (rary--check)
  (pcase-let ((`(,_ ,_ ,dx ,dy ,scale ,angle) event)
              (xy (rary--event-xy event)))
    (when (and (zerop dx) (zerop dy) (zerop angle))
      (setq rary--pinch-scale scale))
    (rary--pan (- dx) (- dy))
    (rary--zoom-at (/ scale (or rary--pinch-scale scale)) (car xy) (cdr xy))
    (setq rary--pinch-scale scale)))

(defun rary-zoom-in ()
  "Zoom in around the center of the canvas."
  (interactive)
  (rary--zoom-at 1.1 (/ (rary--width) 2.0) (/ (rary--height) 2.0) t))

(defun rary-zoom-out ()
  "Zoom out around the center of the canvas."
  (interactive)
  (rary--zoom-at (/ 1 1.1) (/ (rary--width) 2.0) (/ (rary--height) 2.0) t))

(defun rary--pan (dx dy)
  "Move the view by DX, DY logical pixels."
  (rary-set-view (+ rary--view-x (/ dx rary--zoom)) (+ rary--view-y (/ dy rary--zoom))
                 rary--zoom))

(defun rary-pan-left () "Pan the view left." (interactive) (rary--pan -60.0 0))
(defun rary-pan-right () "Pan the view right." (interactive) (rary--pan 60.0 0))
(defun rary-pan-up () "Pan the view up." (interactive) (rary--pan 0 -60.0))
(defun rary-pan-down () "Pan the view down." (interactive) (rary--pan 0 60.0))

(defun rary-reset-view ()
  "Show the world origin at zoom 1, with a short animation."
  (interactive)
  (rary-animate-view 0 0 1.0))

(defvar-keymap rary-mode-map
  "<down-mouse-1>" #'rary-mouse-down
  "S-<down-mouse-1>" #'rary-mouse-down
  "<down-mouse-2>" #'rary-mouse-down
  "<double-mouse-1>" #'rary-activate
  "<down-mouse-3>" #'rary-context-menu-open
  ;; The menu reads the release.  A late release must not run the global command.
  "<mouse-3>" #'ignore
  ;; `rary-mouse-down' reads the release of its press.  When another
  ;; event ends its loop first, the release comes later: it must not
  ;; run the global region commands, which say "Mark set" or yank.
  "<drag-mouse-1>" #'ignore
  "<drag-mouse-2>" #'ignore
  "<mouse-2>" #'ignore
  "<menu>" #'rary-context-menu-open
  "S-<f10>" #'rary-context-menu-open
  "RET" #'rary-activate
  "M-<down-mouse-1>" #'rary-mouse-down
  "A-<down-mouse-1>" #'rary-mouse-down
  "<wheel-up>" #'rary-wheel
  "<wheel-down>" #'rary-wheel
  "C-<wheel-up>" #'rary-wheel
  "C-<wheel-down>" #'rary-wheel
  "S-<wheel-up>" #'rary-wheel
  "S-<wheel-down>" #'rary-wheel
  "<wheel-left>" #'rary-wheel
  "<wheel-right>" #'rary-wheel
  "<mouse-4>" #'rary-wheel
  "<mouse-5>" #'rary-wheel
  "S-<mouse-4>" #'rary-wheel
  "S-<mouse-5>" #'rary-wheel
  "<mouse-6>" #'rary-wheel
  "<mouse-7>" #'rary-wheel
  "<pinch>" #'rary-pinch
  "<left>" #'rary-pan-left
  "<right>" #'rary-pan-right
  "<up>" #'rary-pan-up
  "<down>" #'rary-pan-down
  "M-<left>" #'rary-select-toward
  "M-<right>" #'rary-select-toward
  "M-<up>" #'rary-select-toward
  "M-<down>" #'rary-select-toward
  "S-<left>" #'rary-nudge
  "S-<right>" #'rary-nudge
  "S-<up>" #'rary-nudge
  "S-<down>" #'rary-nudge
  "TAB" #'rary-select-next
  "<backtab>" #'rary-select-previous
  "DEL" #'rary-delete-selection
  "<delete>" #'rary-delete-selection
  "<deletechar>" #'rary-delete-selection
  "C-g" #'rary-select-none
  "<escape>" #'rary-select-none
  "<remap> <mark-whole-buffer>" #'rary-select-all
  "C-s" #'rary-search
  "<remap> <isearch-forward>" #'rary-search
  "C-r" #'rary-search-backward
  "<remap> <isearch-backward>" #'rary-search-backward
  "C-/" #'rary-undo
  "C-_" #'rary-undo
  "<remap> <undo>" #'rary-undo
  "C-?" #'rary-redo
  "C-M-_" #'rary-redo
  "<remap> <undo-redo>" #'rary-redo
  "<remap> <kill-ring-save>" #'rary-copy
  "<remap> <kill-region>" #'rary-cut
  "<remap> <yank>" #'rary-paste
  "c" #'rary-set-color
  "d" #'rary-duplicate
  "r" #'rary-rename
  "n" #'rary-new-node
  "l" #'rary-link
  "e" #'rary-edit-edge-label
  "f" #'rary-fit-view
  "Z" #'rary-fit-view
  "z" #'rary-zoom-to-selection
  "m" #'rary-toggle-minimap
  "T" #'rary-toggle-appearance
  "L" #'rary-layout
  "+" #'rary-zoom-in
  "=" #'rary-zoom-in
  "-" #'rary-zoom-out
  "0" #'rary-zoom-reset
  "q" #'bury-buffer)

(defun rary--refuse-write ()
  "Signal an error: the text of a board buffer is not its content.
`rary-file-mode' saves a board; its function runs before this one."
  (user-error "This board does not visit a .rary file; use `rary-file-write'"))

(define-derived-mode rary-mode special-mode "Rary"
  "Major mode for a rary board.
The mode makes a new empty board in the module and a canvas image
for it.  Killing the buffer frees the board.

Mouse:
- Click a node or an edge to select only it.  Shift+click adds it to
  the selection or removes it.  Click the background to clear the
  selection.
- Drag a node to move the selected nodes.  Drag a port (the middle of
  a side of a selected node) to another node to add an edge: near a
  card that takes it, the end snaps to its anchor.  Hold Ctrl at the
  release on the background to add a node there with the edge.  Drag
  the handle (bottom right corner of a selected node) to resize it.
- Drag the background, or drag with the middle button, to pan.  A
  fast drag glides on after the release; any press, key or wheel
  stops it.  Shift+drag the background to select the nodes in a frame.
- A drag or a resize snaps to the edges and the centers of the visible
  nodes and to equal gaps, and guides show it (`rary-snap').  Alt
  held at the press turns the snap off for one drag.  `rary-snap-grid'
  snaps to a grid in place.
- Double click a node to activate it, or the background to add a node.
- Click a selected node again to run `rary-node-click-functions'.
- Click a button of the popover to run `rary-popover-functions', and
  a button of the toolbar to run `rary-toolbar-functions'.
- The right button opens the context menu of the node, the edge or the
  background under the pointer (`rary-context-menu').  On a node that
  is not selected, it selects only that node first.  The menu key and
  S-<f10> open the menu of the selection.
- The wheel zooms at the pointer with a short glide.  Shift+wheel and
  a horizontal wheel pan.  A touchpad pans with two fingers and zooms
  with a pinch.
- With the minimap on (\\[rary-toggle-minimap]), a press in the minimap centers the view
  there and a drag moves the view.
- The pointer shows what a press does: a hand over a node, an edge or
  the minimap, a left-right arrow over the resize handle, an arrow over
  the background.  A pan shows a hand.

Keys:
- \\[rary-copy], \\[rary-cut] and \\[rary-paste] copy, cut and paste nodes, also between two
  boards.  \\[rary-duplicate] duplicates the selected nodes.
- \\[rary-set-color] sets the color of the selected nodes.  \\[rary-rename] renames the
  selected node.
- \\[rary-fit-view], \\[rary-zoom-to-selection] (the selected nodes), \\[rary-zoom-reset] (zoom 1), \\[rary-zoom-in] and
  \\[rary-zoom-out] move the view with a short animation.
- \\[rary-layout] places the nodes with a force-directed layout.  Any input
  stops it.  \\[rary-undo] puts all nodes back.
- \\[rary-elk-remove-overlaps] removes overlaps, \\[rary-elk-layered] places the nodes in layers along their
  edges, \\[rary-elk-pack] packs them in rows and \\[rary-elk-layout] runs any ELK layout
  (`rary-elk').
- \\[rary-search] searches the title and the text of the nodes as you type
  and selects the match (\\[rary-search-backward] from the last match).  With
  `rary-echo-selection', the echo area tells the selected node.
- \\[rary-toggle-appearance] switches between the light and the dark appearance, as
  the round button at the top right does.  The background menu sets
  the appearance, the background color and the background pattern.

Animations: `flow' edges have moving dashes, the view moves and new
nodes fade in.  Set `rary-animate' to nil to turn them off.

\\{rary-mode-map}"
  (rary--require-module)
  (setq-local cursor-type nil
              truncate-lines t
              left-fringe-width 0
              right-fringe-width 0
              ;; No line numbers, also with `global-display-line-numbers-mode':
              ;; they take a part of the body width that the canvas fills.
              display-line-numbers-type nil
              buffer-display-table (make-display-table))
  ;; A narrow truncation glyph: Emacs keeps its width free at the right.
  (set-display-table-slot buffer-display-table 'truncation
                          (make-glyph-code ?\s 'rary--edge-glyph))
  (setq rary--board (rary-core-board-create)
        rary--canvas (list 'image :type 'canvas
                           :id (intern (format "rary-%d" rary--board))
                           :data-width 1 :data-height 1 :scale 1.0)
        rary--nodes (make-hash-table :test #'equal)
        rary--edges (make-hash-table :test #'equal)
        rary--moved (make-hash-table :test #'equal)
        rary--depth 0
        rary--minimap rary-minimap)
  (rary-core-set-minimap rary--board rary--minimap)
  (add-hook 'kill-buffer-hook #'rary--free nil t)
  (add-hook 'change-major-mode-hook #'rary--free nil t)
  (add-hook 'window-size-change-functions #'rary--fit nil t)
  (add-hook 'window-buffer-change-functions #'rary--shown nil t)
  (add-function :after after-focus-change-function #'rary--focus-changed)
  (add-hook 'pre-command-hook #'rary--input nil t)
  (add-hook 'rary-selection-changed-hook #'rary--echo-selection nil t)
  ;; The buffer text is the canvas glyph: never write it to a file.
  (add-hook 'write-contents-functions #'rary--refuse-write nil t)
  (add-hook 'enable-theme-functions #'rary--theme-changed)
  (add-hook 'disable-theme-functions #'rary--theme-changed)
  (let ((inhibit-read-only t))
    (erase-buffer)
    (insert (propertize " " 'display rary--canvas 'pointer 'arrow 'help-echo #'rary--hover-echo))
    (goto-char (point-min)))
  (rary--send-theme)
  ;; A mode derived from `rary-mode' can set `rary-appearance-button' in
  ;; its body: send the toolbar again after all mode bodies.
  (add-hook 'after-change-major-mode-hook #'rary--sync-toolbar nil t)
  ;; Hover, enter and leave effects (see `rary-fx').
  (require 'rary-fx)
  ;; The action bar, images, groups and the ELK layouts.
  (require 'rary-actions)
  (require 'rary-image)
  (require 'rary-group)
  (require 'rary-elk)
  ;; Panels, the board title and the empty hint.
  (require 'rary-panel))

;;; Module reload

(defvar rary-module-reloaded-hook nil
  "Normal hook run in each board buffer after `rary-reload-module'.
It runs after the board got a new module board and rary sent its own
state to it again: the nodes, the edges, the selection, the theme, the
settings of `rary-set-backdrop', `rary-set-hud' and the other setters
of the board look, the popover, the panel, the toast, the board title
and the empty hint.  A mode or a client that sends board state to the
module itself, outside the public functions of rary, sends it again
here: `rary--board' is the new board.")

(defun rary--reload-settle ()
  "Put the animations of the board at their end state and stop its timers.
The old module runs them, before `rary-reload-module' loads the new one."
  (while rary--anims
    (rary--stop (caar rary--anims) t))
  (dolist (timer (list rary--timer rary--anim-timer rary--hover-timer))
    (when timer
      (cancel-timer timer)))
  (setq rary--timer nil rary--anim-timer nil rary--hover-timer nil))

(defun rary--reload-board (free)
  "Give the board a new module board and send the board state to it.
FREE is the function `rary-core-board-free' of the old module."
  (funcall free rary--board)
  (setq rary--board (rary-core-board-create))
  ;; The spec is the same list for the life of the board: change it in place.
  (plist-put (cdr rary--canvas) :id (intern (format "rary-%d" rary--board)))
  (setq rary--last-render nil
        rary--dirty-overlay nil
        rary--toolbar-hover nil
        rary--popover-hover nil)
  (rary-core-set-pixel-scale rary--board rary--scale)
  (rary-core-set-minimap rary--board rary--minimap)
  (rary-refresh-theme)
  (when rary--backdrop (rary-set-backdrop rary--backdrop))
  (when rary--hud (rary-set-hud rary--hud))
  (when rary--hud-style (apply #'rary-set-hud-style rary--hud-style))
  (when rary--image-label-style (apply #'rary-set-image-label-style rary--image-label-style))
  (when rary--caption-style (apply #'rary-set-caption-style rary--caption-style))
  (when rary--text-min-px (rary-set-text-min-px rary--text-min-px))
  (when rary--decor (rary-set-decor rary--decor))
  (let ((opacity rary--opacity))
    (rary--sync)
    ;; `rary--sync' puts the opacity of the nodes back to 1.0.
    (when opacity
      (maphash (lambda (id alpha)
                 (when (gethash id rary--nodes)
                   (rary-core-set-node-opacity rary--board id alpha)))
               opacity)
      (setq rary--opacity opacity)))
  (when rary--popover-vector
    (if (gethash rary--popover rary--nodes)
        (rary-core-set-popover rary--board rary--popover-vector)
      (setq rary--popover nil rary--popover-vector nil)))
  (run-hooks 'rary-module-reloaded-hook)
  (when-let* ((w (get-buffer-window nil t)))
    (rary--fit w))
  (rary--schedule))

(defun rary-reload-module (&optional lib)
  "Load the module library LIB in place of the module loaded now.
This is a convenience for the development of the module: build it,
then reload it into the running Emacs.  LIB defaults to the library
that cargo built in the package directory (see `rary-build-module';
the variable CARGO_TARGET_DIR moves it), else to the module file
rary-core in the package directory.  With a prefix argument, ask for
LIB.  When LIB has the content of the module loaded now (the same
SHA-256 checksum), do nothing.  Return non-nil when the module was
reloaded.

Emacs cannot unload a module, and it does not load the same file
twice: rary loads a copy of LIB at a new file name, which rebinds
each rary-core function to the new code.  Each reload keeps the old
library in memory, a few MB.  The board handles of the old module
mean nothing to the new one, so rary first puts the running
animations of each board at their end state (a running `rary-layout'
ends) and stops the key tracking (`rary-key-tracking-start'), then
loads the copy, frees each old board, makes a new one and sends the
board state again: the nodes and the edges, the selection, the view,
the theme, the toolbar, the minimap, the backdrop, the HUD, the decor
and the styles of the setters, the opacity of the faded nodes, the
popover, and with the files of rary, the panel, the toast, the board
title, the empty hint, the guide and the hover effects.  Then it runs
`rary-module-reloaded-hook' in each board buffer and starts the key
tracking again.  The hover state and the action bar start over at the
next pointer motion.

Without LIB, the ELK module rary-elk-core reloads too, from the
library that cargo built, else from its module file in the package
directory, when it is loaded and that library changed (see
`rary--reload-elk-module').

When the module API changed (the vectors of the nodes, new or changed
rary-core functions), load the Elisp files of the same commit too,
else the old Elisp calls the new module in a way it does not know.
After such a change, a restart of Emacs is the safe way."
  (interactive
   (list (and current-prefix-arg
              (read-file-name "Module library: " rary--directory nil t))))
  (let* ((default (null lib))
         (lib (expand-file-name (or lib (rary--default-library "rary_core" "rary-core"))))
         (hash (progn (unless (file-readable-p lib)
                        (user-error "No module library %s" lib))
                      (rary--file-hash lib))))
    (when default
      (rary--reload-elk-module))
    (if (and (featurep 'rary-core) (equal hash rary--module-hash))
        (progn (message "The module loaded now is %s already" lib)
               nil)
      (let* ((boards (cl-remove-if-not
                      (lambda (b) (with-current-buffer b
                                    (and (derived-mode-p 'rary-mode) rary--board)))
                      (buffer-list)))
             (keys (> rary--key-clients 0))
             (free (and (fboundp 'rary-core-board-free)
                        (indirect-function 'rary-core-board-free))))
        (dolist (b boards)
          (with-current-buffer b
            (rary--reload-settle)))
        (when keys
          (rary-core-key-tracking-stop))
        ;; The old boards live on in the old library until FREE.
        ;; When the load fails, they work on.
        (condition-case err
            (rary--module-load-copy lib "rary-core")
          (error
           (when keys
             (rary-core-key-tracking-start))
           (dolist (b boards)
             (with-current-buffer b
               (rary--schedule)))
           (signal (car err) (cdr err))))
        (setq rary--module-error nil
              rary--module-hash hash)
        (dolist (b boards)
          (with-current-buffer b
            (condition-case-unless-debug err
                (rary--reload-board free)
              (error (message "Cannot restore the board %s: %s"
                              (buffer-name) (error-message-string err))))))
        (when keys
          (rary-core-key-tracking-start))
        (message "Reloaded the module from %s (%d %s)" lib (length boards)
                 (if (= (length boards) 1) "board" "boards"))
        t))))

(defun rary--module-load-copy (lib name)
  "Load a copy of the module library LIB, at the file NAME in a new directory.
Emacs does not load the same file twice: the copy at a new file name
rebinds each function of the module to the new code.  The old library
stays in memory."
  (let ((dir (make-temp-file (concat name "-") t)))
    (unwind-protect
        (let ((copy (expand-file-name (concat name module-file-suffix) dir)))
          (copy-file lib copy)
          (module-load copy))
      ;; The loaded library needs no file.
      (delete-directory dir t))))

(defun rary--reload-elk-module (&optional lib)
  "Load the ELK module library LIB in place of the ELK module loaded now.
LIB defaults to the library that cargo built in the package directory,
else to the module file rary-elk-core there.  Do nothing when no ELK
module is loaded (rary-elk.el loads the module file on first use), or
when LIB has the content of the loaded module.  Return non-nil when the
module was reloaded.  The ELK module keeps no state: the copy of LIB
that `rary--module-load-copy' loads rebinds each rary-elk-core function,
and the next layout runs the new code."
  (when (featurep 'rary-elk-core)
    (let ((lib (expand-file-name
                (or lib (rary--default-library "rary_elk_core" rary--elk-module)))))
      (when (file-readable-p lib)
        (let ((hash (rary--file-hash lib)))
          (unless (equal hash rary--elk-module-hash)
            (rary--module-load-copy lib rary--elk-module)
            (setq rary--elk-module-hash hash)
            (message "Reloaded the ELK module from %s" lib)
            t))))))

;;; Demo and bench

(defconst rary--words
  ["graph" "node" "edge" "canvas" "emacs" "module" "pixel" "frame" "render" "layout"
   "text" "card" "board" "zoom" "pan" "drag" "scene" "buffer" "cairo" "pango" "list"
   "vector" "window" "point"]
  "Words for the demo cards.")

;; Middle of the demo grid: nodes cover x 0..6460, y 0..2960.
(defconst rary--center-x 3230.0 "World x of the middle of the demo grid.")
(defconst rary--center-y 1480.0 "World y of the middle of the demo grid.")

(defun rary--demo-build ()
  "Fill the current board with the demo scene (same rules as examples/bench.rs)."
  (let ((rary--bulk t)
        (ids (make-vector 500 nil)))
    (dotimes (n 500)
      (aset ids n (rary-add-node
                   :x (* (% n 25) 260) :y (* (/ n 25) 150)
                   :title (format "Card %d" n)
                   :format rary-default-format
                   :text (mapconcat (lambda (i)
                                      (aref rary--words
                                            (% (+ (* n 13) (* i 7)) (length rary--words))))
                                    (number-sequence 0 (+ 14 (% (* n 7) 26)))
                                    " ")
                   ;; The first 6 colors of `rary-colors', as in examples/bench.rs.
                   :color (cdr (nth (% n 6) rary-colors)))))
    (dotimes (n 499)
      (rary-add-edge (aref ids n) (aref ids (1+ n))))
    (dotimes (n 475)
      (when (zerop (% n 3))
        (rary-add-edge (aref ids n) (aref ids (+ n 25))))))
  (rary--sync))

;;;###autoload
(defun rary-demo ()
  "Show 500 cards with edges in the buffer *rary-demo*."
  (interactive)
  (when-let* ((old (get-buffer "*rary-demo*")))
    (kill-buffer old))
  (let ((buf (rary-board-create "*rary-demo*")))
    (with-current-buffer buf
      (rary--demo-build))
    ;; The mode sets the fringe widths before the window shows the buffer.
    (switch-to-buffer buf)
    (rary--fit (selected-window))))

(defun rary--ramp (i n)
  "Zoom at frame I of N: smooth ramp from 0.15 to 2.0 and back."
  (let* ((s (/ (* 2.0 i) (1- n)))
         (u (if (<= s 1) s (- 2 s))))
    (* 0.15 (expt (/ 2.0 0.15) (/ (- 1 (cos (* float-pi u))) 2)))))

(defun rary--bench-case (name step)
  "Draw 300 frames.  Call STEP with the frame index before each frame.
Return a result line for case NAME."
  (let ((draw 0.0)
        (start (float-time)))
    (dotimes (i 300)
      (funcall step i)
      (setq draw (+ draw (rary-redraw)))
      (redisplay t))
    (let* ((total (- (float-time) start))
           (draw-ms (/ draw 300)))
      (format "case=%s fps=%.1f draw_ms=%.2f other_ms=%.2f width=%d height=%d"
              name (/ 300 total) draw-ms (- (/ (* total 1000) 300) draw-ms)
              (rary--width) (rary--height)))))

;;;###autoload
(defun rary-bench ()
  "Measure frame times for pan, zoom and drag, 300 frames each.
Write the results to `rary-bench-output' and show them.
When `rary-bench-exit' is non-nil, kill Emacs at the end."
  (interactive)
  (let ((out (expand-file-name rary-bench-output))
        (n 0))
    ;; From the command line, the frame can be not visible yet.
    (while (and (not (eq (frame-visible-p (selected-frame)) t)) (< n 100))
      (sit-for 0.05)
      (setq n (1+ n)))
    (unless (derived-mode-p 'rary-mode)
      (rary-demo))
    (rary-redraw)
    (redisplay t)
    (let* ((id (rary-node-id (car (rary-nodes))))
           (x0 (rary-node-x (rary-node id)))
           (y0 (rary-node-y (rary-node id)))
           (w (rary--width))
           (h (rary--height))
           (lines
            (list
             (format "emacs-version=%s window-system=%s" emacs-version window-system)
             (rary--bench-case
              "pan" (lambda (i) (rary-set-view (* 8.0 i) 0.0 1.0)))
             (rary--bench-case
              "zoom" (lambda (i)
                       (let ((z (rary--ramp i 300)))
                         (rary-set-view (- rary--center-x (/ w 2.0 z))
                                        (- rary--center-y (/ h 2.0 z))
                                        z))))
             (rary--bench-case
              "drag" (lambda (i)
                       (rary-set-view 0.0 0.0 1.0)
                       (rary-move-node id (+ x0 (* 2.0 (1+ i))) y0))))))
      (rary-move-node id x0 y0)
      (rary-reset-view)
      (with-temp-file out
        (insert (mapconcat #'identity lines "\n") "\n"))
      (dolist (line lines)
        (message "%s" line))))
  (when rary-bench-exit
    (kill-emacs 0)))

(provide 'rary)
;;; rary.el ends here
