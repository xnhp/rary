#!/usr/bin/env bash
# Install rary from this checkout: Emacs with canvas, the Rust modules
# (rary-core and the ELK layouts, rary-elk-core), and a short self test.
#
# Usage: scripts/install.sh [--deps] [--emacs PATH] [--prefix DIR] [--jobs N]
#   --deps        install the missing Debian or Ubuntu packages with apt
#   --emacs PATH  use this Emacs with canvas, do not build one
#   --prefix DIR  where to build Emacs (default ~/.local/opt/emacs-canvas)
#   --jobs N      parallel jobs for the Emacs build (default: all cores)
set -euo pipefail

# Packages for the module, and curl for the rustup command.
PACKAGES=(build-essential pkg-config libcairo2-dev libpango1.0-dev curl ca-certificates)
RUST_MIN=1.92  # The gtk-rs crates (glib, pango) need it.

here=$(cd "$(dirname "$0")/.." && pwd)
emacs=${EMACS:-}
deps=no
pass=()

die() { echo "install: $*" >&2; exit 1; }
say() { echo "install: $*"; }

while [ $# -gt 0 ]; do
  case $1 in
    --deps) deps=yes; pass+=(--deps); shift ;;
    --emacs) emacs=$2; shift 2 ;;
    --prefix|--jobs) pass+=("$1" "$2"); shift 2 ;;
    -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done

# Same function as in install-emacs-canvas.sh.
apt_need() {
  command -v dpkg-query >/dev/null || return 0
  local missing=() p
  for p in "$@"; do
    dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null | grep -qx installed \
      || missing+=("$p")
  done
  [ ${#missing[@]} -eq 0 ] && return 0
  local sudo=; [ "$(id -u)" -eq 0 ] || sudo=sudo
  if [ $deps = yes ]; then
    say "install ${missing[*]}"
    $sudo apt-get update
    $sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing[@]}"
  else
    die "missing packages.  Run:
  $sudo apt-get install ${missing[*]}
or run this script again with --deps."
  fi
}

# 1. System packages of the module.
apt_need "${PACKAGES[@]}"
for m in cairo pango pangocairo glib-2.0; do
  pkg-config --exists "$m" || die "pkg-config finds no $m.  Install the Cairo and Pango development files."
done

# 2. Rust.  Check it before the long Emacs build.
PATH="$HOME/.cargo/bin:$PATH"
command -v cargo >/dev/null || die "no cargo.  Install Rust with:
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
then open a new shell (or run: . \"\$HOME/.cargo/env\") and run this script again."
rust=$(rustc --version | cut -d' ' -f2)
[ "$(printf '%s\n' "$RUST_MIN" "$rust" | sort -V | head -1)" = "$RUST_MIN" ] \
  || die "rustc $rust is too old, rary needs $RUST_MIN or later.  Run: rustup update stable"

# 3. Emacs with canvas.
if [ -z "$emacs" ]; then
  emacs=$("$here/scripts/install-emacs-canvas.sh" "${pass[@]}" | tail -1)
fi
"$emacs" -Q --batch --eval '(unless (and (fboundp (quote canvas-refresh)) (image-type-available-p (quote canvas))) (kill-emacs 1))' \
  || die "$emacs has no canvas support"

# 4. The modules: rary-core.so and rary-elk-core.so.
say "build the modules"
make -C "$here" -s build

# 5. Self test: make the demo board in batch.
say "self test"
out=$("$emacs" -Q --batch -L "$here" -l rary \
  --eval '(progn (rary-demo) (princ (length (rary-nodes))))') \
  || die "self test failed"
[ "$out" = 500 ] || die "self test: the demo board has $out nodes, not 500"
# The ELK module loads and lists its algorithms.
"$emacs" -Q --batch -L "$here" -l rary-elk \
  --eval '(progn (rary-elk--check-module) (unless (rary-elk-core-algorithms) (kill-emacs 1)))' \
  || die "self test: the ELK module rary-elk-core does not load"

say "done.  Start the demo with:
  $emacs -Q -L $here -l rary -l rary-text -l rary-file -f rary-demo"
