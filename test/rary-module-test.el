;;; rary-module-test.el --- Tests for rary-install-module and rary-reload-module  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run with `make test'.  The release is a directory behind a file URL.

;;; Code:

(require 'ert)
(require 'rary)

(defmacro rary-module-test--with-release (data sum &rest body)
  "Run BODY with a release that holds DATA and the checksum SUM.
DATA is the library of both modules, rary-core and the ELK module
rary-elk-core.  When SUM is nil, use the true checksum of DATA.  When
DATA is nil, the release has no module.  BODY runs with
`rary--directory' bound to an empty directory."
  (declare (indent 2))
  `(let* ((root (make-temp-file "rary-release" t))
          (rary--directory (file-name-as-directory (make-temp-file "rary-pkg" t)))
          (rary-module-release-url (concat "file://" root "/v%s/"))
          (dir (expand-file-name (concat "v" rary-version) root)))
     (unwind-protect
         (progn
           (make-directory dir)
           (when ,data
             (dolist (module '("rary-core" "rary-elk-core"))
               (let ((coding-system-for-write 'no-conversion)
                     (name (format "%s-%s-linux-gnu.so" module
                                   (car (split-string system-configuration "-")))))
                 (write-region ,data nil (expand-file-name name dir) nil 'silent)
                 (write-region (concat (or ,sum (secure-hash 'sha256 ,data)) "  " name "\n")
                               nil (expand-file-name (concat name ".sha256") dir) nil 'silent))))
           ,@body)
       (delete-directory root t)
       (delete-directory rary--directory t))))

(defconst rary-module-test--data (unibyte-string 10 0 13 10 10 127 69 76 70 255)
  "Bytes of a fake module: a newline first, a NUL, CR LF, a blank line.")

(ert-deftest rary-module-test-install ()
  "Both modules land in the package directory."
  (rary-module-test--with-release rary-module-test--data nil
    (rary-install-module)
    (dolist (module '("rary-core" "rary-elk-core"))
      (with-temp-buffer
        (set-buffer-multibyte nil)
        (insert-file-contents-literally
         (expand-file-name (concat module module-file-suffix) rary--directory))
        (should (equal (buffer-string) rary-module-test--data))))))

(ert-deftest rary-module-test-install-without-elk ()
  "A release without the ELK module installs rary-core alone."
  (rary-module-test--with-release rary-module-test--data nil
    (dolist (f (directory-files dir t "rary-elk-core"))
      (delete-file f))
    (rary-install-module)
    (should (file-exists-p (expand-file-name (concat "rary-core" module-file-suffix) rary--directory)))
    (should-not (file-exists-p (expand-file-name (concat "rary-elk-core" module-file-suffix)
                                                 rary--directory)))))

(ert-deftest rary-module-test-bad-checksum ()
  (rary-module-test--with-release rary-module-test--data (make-string 64 ?0)
    (should (string-match-p "checksum"
                            (cadr (should-error (rary-install-module) :type 'user-error))))
    (should-not (directory-files rary--directory nil "rary-"))))

(ert-deftest rary-module-test-no-release ()
  (rary-module-test--with-release nil nil
    (should (string-match-p "rary-build-module"
                            (cadr (should-error (rary-install-module) :type 'user-error))))))

;;; Reload

(declare-function rary-core-render "rary-core" (board canvas width height view-x view-y zoom))
(declare-function rary-core-hit "rary-core" (board x y tolerance))
(declare-function rary-core-board-create "rary-core" ())

(defun rary-module-test--loaded ()
  "Return the file name of the module that rary loaded at the start."
  (expand-file-name (concat "rary-core" module-file-suffix) rary--directory))

(defun rary-module-test--draw ()
  "Draw the current board in a canvas of 400 x 300 pixels."
  (rary-core-render rary--board
                    (list 'image :type 'canvas :id 'rary-module-test :data-width 400 :data-height 300)
                    400 300 0 0 1))

(defun rary-module-test--hit (x y)
  "Return the ID of the node of the current board at world X, Y, or nil."
  (let ((hit (rary-core-hit rary--board x y 0)))
    (and hit (equal (aref hit 0) "node") (aref hit 1))))

(ert-deftest rary-module-test-reload-same ()
  "A library with the content of the loaded module reloads nothing."
  (skip-unless (and (featurep 'rary-core) rary--module-hash))
  (let ((fn (symbol-function 'rary-core-board-create))
        (dir (make-temp-file "rary-module-test" t)))
    (unwind-protect
        (let ((copy (expand-file-name "copy.so" dir)))
          (copy-file (rary-module-test--loaded) copy)
          (should-not (rary-reload-module copy))
          (should (eq (symbol-function 'rary-core-board-create) fn)))
      (delete-directory dir t))))

(ert-deftest rary-module-test-reload-bad ()
  "A library that does not load leaves the module and the boards as they were."
  (skip-unless (featurep 'rary-core))
  (let ((fn (symbol-function 'rary-core-board-create))
        (hash rary--module-hash)
        (file (make-temp-file "rary-module-test" nil module-file-suffix))
        (buf (rary-board-create "*rary-module-test*")))
    (unwind-protect
        (with-current-buffer buf
          (let ((coding-system-for-write 'no-conversion))
            (write-region rary-module-test--data nil file nil 'silent))
          (rary-add-node :id "a" :x 0 :y 0 :w 100 :h 60 :title "A")
          (should-error (rary-reload-module file))
          (should (eq (symbol-function 'rary-core-board-create) fn))
          (should (equal rary--module-hash hash))
          (rary-add-node :id "b" :x 200 :y 0 :w 100 :h 60 :title "B")
          (should (equal (rary-module-test--hit 50 30) "a"))
          (should (equal (rary-module-test--hit 250 30) "b")))
      (kill-buffer buf)
      (delete-file file))))

(ert-deftest rary-module-test-reload ()
  "A reload binds the rary-core functions to the new library.
Each board gets a new module board with its nodes, edges, selection
and settings, and works on."
  (skip-unless (featurep 'rary-core))
  (let* ((fn (symbol-function 'rary-core-board-create))
         ;; A copy has the content of the loaded module: forget its checksum.
         (rary--module-hash "other")
         (a (rary-board-create "*rary-module-test-a*"))
         (b (rary-board-create "*rary-module-test-b*"))
         (hooked nil)
         (hook (lambda () (push (current-buffer) hooked))))
    (add-hook 'rary-module-reloaded-hook hook)
    (unwind-protect
        (progn
          (with-current-buffer a
            (rary-add-node :id "a1" :x 0 :y 0 :w 100 :h 60 :title "A1")
            (rary-add-node :id "a2" :x 200 :y 0 :w 100 :h 60 :title "A2")
            (rary-add-edge "a1" "a2")
            (rary-select '("a1"))
            (rary-set-hud '(("HUD" 0.5 10 center 12 nil)))
            (rary-set-text-min-px 3))
          (with-current-buffer b
            (rary-add-node :id "b1" :x 1000 :y 1000 :w 100 :h 60 :title "B1"))
          (should (rary-reload-module (rary-module-test--loaded)))
          (should-not (eq (symbol-function 'rary-core-board-create) fn))
          (should (equal (rary--file-hash (rary-module-test--loaded)) rary--module-hash))
          (should (memq a hooked))
          (should (memq b hooked))
          (should-not (= (buffer-local-value 'rary--board a) (buffer-local-value 'rary--board b)))
          (with-current-buffer a
            (should (eq (plist-get (cdr rary--canvas) :id)
                        (intern (format "rary-%d" rary--board))))
            (should (equal rary--selected-nodes '("a1")))
            (should (equal rary--hud '(("HUD" 0.5 10 center 12 nil))))
            (should (rary-module-test--draw))
            (should (equal (rary-module-test--hit 50 30) "a1"))
            (should (equal (rary-module-test--hit 250 30) "a2"))
            ;; Board A does not see the node of board B.
            (should-not (rary-module-test--hit 1050 1030))
            ;; New nodes and changes go to the new board.
            (rary-add-node :id "a3" :x 400 :y 0 :w 100 :h 60 :title "A3")
            (should (equal (rary-module-test--hit 450 30) "a3"))
            (rary-move-node "a1" 0 200)
            (should (equal (rary-module-test--hit 50 230) "a1")))
          (with-current-buffer b
            (should (equal (rary-module-test--hit 1050 1030) "b1"))
            (should-not (rary-module-test--hit 50 30)))
          ;; Killing a board frees its own board only.
          (kill-buffer b)
          (with-current-buffer a
            (should (equal (rary-module-test--hit 250 30) "a2"))))
      (remove-hook 'rary-module-reloaded-hook hook)
      (kill-buffer a)
      (when (buffer-live-p b)
        (kill-buffer b)))))

(provide 'rary-module-test)
;;; rary-module-test.el ends here
