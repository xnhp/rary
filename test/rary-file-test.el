;;; rary-file-test.el --- Tests for rary-file  -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run in batch.  Each test works in a new temporary directory.

;;; Code:

(require 'ert)
(require 'rary-file)

(declare-function rary-text-add-ref-node "rary-text" (type ref &rest plist))
(declare-function rary-text-refresh "rary-text" ())

(defmacro rary-file-test--in-dir (&rest body)
  "Run BODY with `dir' bound to a new temporary directory, then delete it.
Kill the buffers that visit files in it."
  (declare (indent 0))
  `(let ((dir (file-name-as-directory (make-temp-file "rary-file-test-" t))))
     (unwind-protect (progn ,@body)
       (dolist (b (buffer-list))
         (when (and (buffer-file-name b) (string-prefix-p dir (buffer-file-name b)))
           (with-current-buffer b (set-buffer-modified-p nil))
           (kill-buffer b)))
       (delete-directory dir t))))

(defmacro rary-file-test--with-board (&rest body)
  "Run BODY in a new board buffer, then kill the buffer."
  (declare (indent 0))
  `(let ((buf (rary-board-create "*rary-file-test*")))
     (unwind-protect
         (with-current-buffer buf ,@body)
       (kill-buffer buf))))

(defun rary-file-test--state ()
  "Return a copy of the nodes in z-order, the edges sorted by ID and the view."
  (list (mapcar #'copy-rary-node (rary-nodes))
        (sort (mapcar #'copy-rary-edge (rary-edges))
              (lambda (a b) (string< (rary-edge-id a) (rary-edge-id b))))
        (rary-view)))

(defun rary-file-test--fill ()
  "Fill the current board with nodes and edges that use every slot."
  (rary-add-node :id "a" :x 10 :y -20.5 :w 300 :h 120 :title "Été → A" :text "line 1\nline \"2\""
                 :format 'org :kind 'frame :color #xdbeafe
                 :data '(:ref-type "org-id" :ref "1234-abcd" :ref-file "notes/a.org"
                         :nested (:n 1 :f 2.5 :flag t :list ("x" 2 (:deep "y")) :vec ("v"))))
  (rary-add-node :id "b" :x 400 :y 0 :footer "opus \u00b7 38 s" :title-prefix "silver-crow")
  (rary-add-node :id "c" :x 0 :y 300 :kind 'text :title "" :text "")
  (rary-raise-node "a")
  (rary-add-edge "a" "b" :id "ab" :label "uses" :kind 'dashed :data '(:weight 3))
  (rary-add-edge "c" "a" :id "ca")
  (rary-set-view 5 -6 1.5))

(defun rary-file-test--contents (file)
  "Return the text of FILE."
  (with-temp-buffer
    (insert-file-contents file)
    (buffer-string)))

(ert-deftest rary-file-test-round-trip ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "b.rary" dir))
          state)
      (rary-file-test--with-board
        (rary-file-test--fill)
        (setq state (rary-file-test--state))
        (rary-file-write file))
      (rary-file-test--with-board
        (rary-add-node :id "old")
        (rary-undo)
        (rary-add-node :id "old")
        (rary-select '("old"))
        (rary-file-read file)
        (should (equal (rary-file-test--state) state))
        (should (equal (mapcar #'rary-node-id (rary-nodes)) '("b" "c" "a")))
        (should (null (rary-selected-nodes)))
        (should (null rary--undo))
        (should (null rary--redo))
        ;; The module has the nodes.
        (rary-set-view 0 0 1)
        (should (equal (rary-hit 15 310) '(node "c" body))))
      ;; One node or edge on each line, data as an object.
      (let ((text (rary-file-test--contents file)))
        (should (string-prefix-p "{\"rary\": 1,\n \"view\": {\"x\":5.0,\"y\":-6.0,\"zoom\":1.5},\n \"nodes\": [\n  {\"id\":\"b\"" text))
        (should (string-search "\"data\":{\"ref-type\":\"org-id\",\"ref\":\"1234-abcd\",\"ref-file\":\"notes/a.org\",\"nested\":{\"n\":1,\"f\":2.5,\"flag\":true,\"list\":[\"x\",2,{\"deep\":\"y\"}],\"vec\":[\"v\"]}}}"
                               text))
        ;; The title prefix after the footer, and only on the node that has one.
        (should (string-search "\"footer\":\"opus \u00b7 38 s\",\"title-prefix\":\"silver-crow\"}" text))
        (should (= (length (split-string text "title-prefix")) 2))
        (should (= (cl-count ?\n text) 9))))))

(ert-deftest rary-file-test-flow-edge ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "flow.rary" dir)))
      (rary-file-test--with-board
        (rary-add-node :id "a")
        (rary-add-node :id "b" :x 300)
        (rary-add-edge "a" "b" :id "ab" :kind 'flow)
        (rary-file-write file))
      (should (string-search "{\"id\":\"ab\",\"from\":\"a\",\"to\":\"b\",\"kind\":\"flow\"}"
                             (rary-file-test--contents file)))
      (rary-file-test--with-board
        (rary-file-read file)
        (should (eq (rary-edge-kind (rary-edge "ab")) 'flow))))))

(ert-deftest rary-file-test-image-node ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "img.rary" dir))
          (svg (expand-file-name "s.svg" dir))
          state)
      (rary-file-test--with-board
        (rary-add-node :id "i" :kind 'image :image svg :tint #x2563eb :flip t)
        (rary-add-node :id "j" :kind 'image :image svg)
        (rary-file-write file)
        (setq state (rary-file-test--state)))
      (let ((text (rary-file-test--contents file)))
        ;; An image in the directory of the board file has a relative name.
        (should (string-search "{\"id\":\"i\",\"x\":0,\"y\":0,\"w\":220,\"h\":110,\"kind\":\"image\",\"image\":\"s.svg\",\"tint\":2450411,\"flip\":true}"
                               text))
        ;; Nil values are not written.
        (should (string-search "{\"id\":\"j\",\"x\":0,\"y\":0,\"w\":220,\"h\":110,\"kind\":\"image\",\"image\":\"s.svg\"}"
                               text)))
      (rary-file-test--with-board
        (rary-file-read file)
        (should (equal (rary-file-test--state) state))
        (should (eq (rary-node-flip (rary-node "i")) t))
        (should-not (rary-node-tint (rary-node "j")))))))

(ert-deftest rary-file-test-defaults-omitted ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "d.rary" dir)))
      (rary-file-test--with-board
        (rary-add-node :id "n1" :data '(:gone nil))
        (rary-add-node :id "n2" :format 'plain :kind 'card :color nil :data nil)
        (rary-add-edge "n1" "n2" :id "e1" :label "")
        (rary-file-write file))
      (should (equal (rary-file-test--contents file)
                     "{\"rary\": 1,
 \"view\": {\"x\":0.0,\"y\":0.0,\"zoom\":1.0},
 \"nodes\": [
  {\"id\":\"n1\",\"x\":0,\"y\":0,\"w\":220,\"h\":110},
  {\"id\":\"n2\",\"x\":0,\"y\":0,\"w\":220,\"h\":110}],
 \"edges\": [
  {\"id\":\"e1\",\"from\":\"n1\",\"to\":\"n2\"}]}
"))
      ;; The defaults come back on load; a list comes back for a vector.
      (rary-file-test--with-board
        (rary-file-read file)
        (let ((n (rary-node "n1")))
          (should (eq (rary-node-format n) 'plain))
          (should (eq (rary-node-kind n) 'card))
          (should (null (rary-node-data n))))
        (should (eq (rary-edge-kind (rary-edge "e1")) 'arrow)))
      ;; An empty board.
      (rary-file-test--with-board
        (rary-file-write file)
        (should (string-search "\"nodes\": [],\n \"edges\": []}\n" (rary-file-test--contents file)))
        (rary-add-node :id "x" :data '(:v [1 2] :l (nil "a")))
        (rary-file-write file)
        (rary-file-read file)
        (should (equal (rary-node-data (rary-node "x")) '(:v (1 2) :l (nil "a"))))))))

(ert-deftest rary-file-test-bad-files ()
  (rary-file-test--in-dir
    (rary-file-test--with-board
      (rary-file-test--fill)
      (let ((state (rary-file-test--state))
            (n 0))
        (dolist (text '("{\"rary\": 1, \"nodes\": [" ; broken JSON
                        "{\"rary\": 1} trailing"
                        "[1, 2]"
                        "{\"nodes\": []}"
                        "{\"rary\": 1, \"nodes\": [{\"id\": \"a\", \"x\": 0, \"y\": 0, \"w\": 1}]}"
                        "{\"rary\": 1, \"nodes\": [{\"id\": \"a\", \"x\": \"0\", \"y\": 0, \"w\": 1, \"h\": 1}]}"
                        "{\"rary\": 1, \"nodes\": [{\"id\": \"\", \"x\": 0, \"y\": 0, \"w\": 1, \"h\": 1}]}"
                        "{\"rary\": 1, \"nodes\": [{\"id\": \"a\", \"x\": 0, \"y\": 0, \"w\": 1, \"h\": 1, \"color\": -1}]}"
                        "{\"rary\": 1, \"nodes\": [{\"id\": \"a\", \"x\": 0, \"y\": 0, \"w\": 1, \"h\": 1, \"data\": [1]}]}"
                        "{\"rary\": 1, \"nodes\": [{\"id\": \"a\", \"x\": 0, \"y\": 0, \"w\": 1, \"h\": 1}, {\"id\": \"a\", \"x\": 0, \"y\": 0, \"w\": 1, \"h\": 1}]}"
                        "{\"rary\": 1, \"edges\": [{\"id\": \"e\", \"from\": \"a\"}]}"
                        "{\"rary\": 1, \"nodes\": {\"a\": 1}}"
                        "{\"rary\": 1, \"view\": {\"x\": 0, \"y\": 0}}"))
          (let ((file (expand-file-name (format "bad%d.rary" (cl-incf n)) dir)))
            (write-region text nil file nil 'silent)
            (should-error (rary-file-read file) :type 'user-error)
            (should (equal (rary-file-test--state) state))))))))

(ert-deftest rary-file-test-higher-version ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "v2.rary" dir))
          (text "{\"rary\": 2, \"nodes\": [], \"edges\": [], \"new\": true}\n"))
      (write-region text nil file nil 'silent)
      (rary-file-test--with-board
        (rary-add-node :id "keep")
        (let ((err (should-error (rary-file-read file) :type 'user-error)))
          (should (string-search "update rary" (cadr err))))
        (should (rary-node "keep")))
      ;; `find-file' shows the text and does not rewrite the file.
      (with-current-buffer (find-file-noselect file)
        (should-not (derived-mode-p 'rary-mode))
        (should (equal (buffer-string) text))
        (should-not (buffer-modified-p))
        (save-buffer))
      (should (equal (rary-file-test--contents file) text)))))

(ert-deftest rary-file-test-unknown-node-edge ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "e.rary" dir)))
      (write-region "{\"rary\": 1, \"nodes\": [{\"id\": \"a\", \"x\": 0, \"y\": 0, \"w\": 1, \"h\": 1}],
 \"edges\": [{\"id\": \"e1\", \"from\": \"a\", \"to\": \"zz\"}, {\"id\": \"e2\", \"from\": \"a\", \"to\": \"a\"}]}"
                    nil file nil 'silent)
      (rary-file-test--with-board
        (rary-file-read file)
        (should (equal (mapcar #'rary-edge-id (rary-edges)) '("e2")))))))

(ert-deftest rary-file-test-unsavable-value ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "u.rary" dir)))
      (rary-file-test--with-board
        (rary-add-node :id "a")
        (rary-file-write file)
        (let ((old (rary-file-test--contents file)))
          (dolist (data (list (list :buf (current-buffer)) '(:sym foo) '(:deep (:l (1 . 2)))
                              '(:odd (:a 1 :b)) '(:k "v" "notkey" 1) '(:f 1.0e+INF)))
            (rary-update-node "a" :data data)
            (let ((err (should-error (rary-file-write file) :type 'user-error)))
              (should (string-search "node a" (cadr err)))))
          (rary-update-node "a" :data nil)
          (rary-add-node :id "b")
          (rary-add-edge "a" "b" :id "ab" :data '(:bad foo))
          (should (string-search "edge ab" (cadr (should-error (rary-file-write file)
                                                               :type 'user-error))))
          (should (equal (rary-file-test--contents file) old))
          (should (equal (directory-files dir nil "\\`[^.]\\|\\`\\.rary-") '("u.rary"))))))))

(ert-deftest rary-file-test-find-file-and-save ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "f.rary" dir))
          ;; The default predicate makes no backups in /tmp.
          (backup-enable-predicate #'always)
          state)
      (rary-file-test--with-board
        (rary-file-test--fill)
        (setq state (rary-file-test--state))
        (rary-file-write file))
      (with-current-buffer (find-file-noselect file)
        (should (eq major-mode 'rary-file-mode))
        (should (derived-mode-p 'rary-mode))
        (should (equal buffer-file-name file))
        (should (equal (buffer-string) " "))
        (should (equal (rary-file-test--state) state))
        (should-not (buffer-modified-p))
        (should-not buffer-auto-save-file-name)
        ;; A view change does not mark the buffer modified.
        (rary-set-view 100 200 2)
        (should-not (buffer-modified-p))
        (rary-move-node "b" 1 2)
        (should (buffer-modified-p))
        (save-buffer)
        (should-not (buffer-modified-p))
        ;; The first save makes a backup of the previous content.
        (should (file-exists-p (concat file "~")))
        (with-temp-buffer
          (rary-mode)
          (rary-file-read (concat file "~"))
          (should (equal (rary-file-test--state) state)))
        (setq state (rary-file-test--state))
        (should (equal (nth 2 state) '(100.0 200.0 2.0)))
        ;; Undo marks the buffer modified too.
        (rary-undo)
        (should (buffer-modified-p))
        (rary-redo)
        (save-buffer))
      (should (string-search "\"view\": {\"x\":100.0,\"y\":200.0,\"zoom\":2.0}"
                             (rary-file-test--contents file)))
      (rary-file-test--with-board
        (rary-file-read file)
        (should (equal (rary-file-test--state) state))))))

(ert-deftest rary-file-test-revert ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "r.rary" dir)))
      (rary-file-test--with-board
        (rary-add-node :id "a")
        (rary-file-write file))
      (with-current-buffer (find-file-noselect file)
        (rary-add-node :id "b")
        (should (buffer-modified-p))
        (revert-buffer nil t)
        (should (equal (mapcar #'rary-node-id (rary-nodes)) '("a")))
        (should-not (buffer-modified-p))
        (should (null rary--undo))
        ;; A broken file: the revert fails and the board stays.
        (write-region "{" nil file nil 'silent)
        (should-error (revert-buffer nil t) :type 'user-error)
        (should (rary-node "a"))))))

(ert-deftest rary-file-test-new-file-and-write-file ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "sub/new.rary" dir))
          (other (expand-file-name "other.rary" dir))
          (auto-save-default t))
      (make-directory (file-name-directory file))
      (with-current-buffer (find-file-noselect file)
        (should (eq major-mode 'rary-file-mode))
        (should (null (rary-nodes)))
        (should-not (buffer-modified-p))
        (rary-add-node :id "a" :title "A")
        (save-buffer)
        (should (file-exists-p file))
        ;; No backup for a new file.
        (should-not (file-exists-p (concat file "~")))
        (rary-add-node :id "b")
        (write-file other)
        (should (eq major-mode 'rary-file-mode))
        (should (equal buffer-file-name other))
        (should-not (buffer-modified-p))
        (should-not buffer-auto-save-file-name)
        (should (eq revert-buffer-function #'rary-file--revert))
        (should buffer-read-only))
      (rary-file-test--with-board
        (rary-file-read other)
        (should (equal (mapcar #'rary-node-id (rary-nodes)) '("a" "b")))
        (rary-file-read file)
        (should (equal (mapcar #'rary-node-id (rary-nodes)) '("a")))))))

(ert-deftest rary-file-test-save-some-buffers ()
  (rary-file-test--in-dir
    (let ((file (expand-file-name "s.rary" dir)))
      (with-current-buffer (find-file-noselect file)
        (rary-add-node :id "a"))
      (save-some-buffers t)
      (rary-file-test--with-board
        (rary-file-read file)
        (should (rary-node "a"))))))

(ert-deftest rary-file-test-after-load-refresh ()
  ;; The line that rary-text.el adds to `rary-file-after-load-hook'.
  (require 'rary-text)
  (rary-file-test--in-dir
    (let ((file (expand-file-name "board.rary" dir))
          (rary-file-after-load-hook (list #'rary-text-refresh)))
      (make-directory (expand-file-name "notes" dir))
      (write-region "# Old" nil (expand-file-name "notes/page.md" dir) nil 'silent)
      (with-current-buffer (find-file-noselect file)
        (rary-text-add-ref-node "file" (expand-file-name "notes/page.md" dir) :id "p" :x 0 :y 0)
        (should (equal (plist-get (rary-node-data (rary-node "p")) :ref) "notes/page.md"))
        (save-buffer)
        (kill-buffer))
      (write-region "# New" nil (expand-file-name "notes/page.md" dir) nil 'silent)
      ;; Another current directory: the reference is relative to the board.
      (let ((default-directory temporary-file-directory))
        (with-current-buffer (find-file-noselect file)
          (should (equal (rary-node-text (rary-node "p")) "# New"))
          (should-not (buffer-modified-p)))))))

(provide 'rary-file-test)
;;; rary-file-test.el ends here
