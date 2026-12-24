# The first Emacs with canvas found: the author's build, then the one of
# scripts/install-emacs-canvas.sh, then emacs in the path.
EMACS ?= $(firstword $(wildcard $(HOME)/apps/emacs-canvas/bin/emacs $(HOME)/.local/opt/emacs-canvas/bin/emacs) emacs)
CARGO = CARGO_BUILD_JOBS=4 nice -n 10 cargo

.PHONY: build test bench-render demo bench showcase install check bench-film

# Both modules: rary-core and the ELK layouts, rary-elk-core (elk/).
build:
	$(CARGO) build --release --workspace
	cp target/release/library_core.so rary-core.so.tmp
	mv -f rary-core.so.tmp rary-core.so
	cp target/release/library_elk_core.so rary-elk-core.so.tmp
	mv -f rary-elk-core.so.tmp rary-elk-core.so

test: build
	$(CARGO) test --release --workspace
	$(EMACS) -Q --batch -L . -L test --eval "(setq load-prefer-newer t)" $(foreach f,$(wildcard test/*-test.el),-l $(f)) -f ert-run-tests-batch-and-exit

bench-render:
	$(CARGO) run --release --example bench
	$(CARGO) run --release --example bench -- film
	$(CARGO) run --release --example bench -- partial
	$(CARGO) run --release --example gallery

demo: build
	$(EMACS) -Q -L . -l rary.el -l rary-text.el -l rary-file.el -f rary-demo

org-demo: build
	$(EMACS) -Q -L . -l rary-org -f rary-org-demo

# Compile on each run and delete the .elc files at the end: a stale
# .elc file never hides a newer .el file.
showcase: build
	@trap 'rm -f rary.elc rary-showcase.elc' EXIT INT TERM; \
	$(EMACS) -Q --batch -L . -f batch-byte-compile rary.el rary-showcase.el && \
	$(EMACS) -Q -mm -L . --eval "(setq load-prefer-newer t inhibit-startup-screen t)" \
	  --eval "(progn (tool-bar-mode -1) (menu-bar-mode -1) (scroll-bar-mode -1) (load-theme 'modus-operandi t))" \
	  -l rary-showcase --eval "(run-with-timer 1 nil #'rary-showcase)"

bench: build
	$(EMACS) -Q -L . -l rary.el --eval "(setq rary-bench-exit t)" -f rary-bench

# The film cases (zoom, dark zoom, layout) in Emacs, results in bench-film.txt.
bench-film: build
	$(EMACS) -Q --batch -L . -f batch-byte-compile rary.el rary-text.el rary-showcase.el examples/film-bench.el
	$(EMACS) -Q -mm -L . -L examples --eval "(setq load-prefer-newer t inhibit-startup-screen t)" \
	  --eval "(progn (tool-bar-mode -1) (menu-bar-mode -1) (scroll-bar-mode -1) (load-theme 'modus-operandi t))" \
	  -l film-bench --eval "(run-with-timer 1 nil (lambda () (rary-film-bench) (kill-emacs 0)))"; \
	  rm -f rary.elc rary-text.elc rary-showcase.elc examples/film-bench.elc

# A send dialog, a help panel, a board title and an empty hint.
panel-demo: build
	$(EMACS) -Q -L . -l examples/panel-demo.el -f rary-panel-demo

live-demo: build
	$(EMACS) -Q -L . -l rary-live -f rary-live-demo

# The examples of examples/: a mind map, a require graph, a flow editor.
example-mindmap example-deps example-flow: build
	$(EMACS) -Q -L . -l examples/rary-$(@:example-%=%).el -f rary-$(@:example-%=%)

install:
	scripts/install.sh

# Run the tests, byte-compile with warnings as errors, look for the em
# dash.  The compilation does not load the module, as after a package
# install: a call to the module without `declare-function' warns.
check: test
	$(EMACS) -Q --batch -L . -L test --eval "(setq byte-compile-error-on-warn t load-suffixes '(\".elc\" \".el\"))" \
	  -f batch-byte-compile *.el test/*.el examples/rary-*.el; status=$$?; rm -f *.elc test/*.elc examples/*.elc; exit $$status
	! git grep -nP '\x{2014}'
