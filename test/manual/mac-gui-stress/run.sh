#!/bin/bash
# run.sh APP events|soak SECS SEED [GENS]
#
# Run a random GUI stress test in APP, an Emacs.app of this source tree, for
# SECS seconds, and print whether it ended normally, crashed or hung.
# GENS is a value for EMACS_IGC_GENS: a small one such as "1000 0.5" makes
# an igc build collect all the time.  APP needs a CFBundleIdentifier of its
# own if another Emacs is running.  Run this from the build tree.  Set ACTIVATE=1 to bring APP to the front;
# macOS delivers mouse movements only then.
set -u
app=$1 kind=$2 secs=$3 seed=$4 gens=${5:-}
[ -d "$app" ] || { echo "no such app: $app"; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
out=${STRESS_DIR:-/tmp/mac-gui-stress}; mkdir -p "$out/home"
o=$out/$(basename "$app" .app)-$kind-$seed${gens:+-gens}; rm -f "$o" "$o".*
if [ $kind = events ]; then
  m=$out/events.dylib
  [ $m -nt $here/events.m ] || /usr/bin/clang -fobjc-arc -w -O1 -shared -fPIC -I"$here/../../../src" "$here/events.m" -framework AppKit -undefined dynamic_lookup -o $m || exit 1
  vars="(setq ev-out \"$o\" ev-secs $secs ev-seed $seed)"
else
  vars="(setq sk-out \"$o\" sk-secs $secs sk-seed $seed sk-ops nil)"
fi
g=-g; [ -n "${ACTIVATE:-}" ] && g=
/usr/bin/open $g -n -a "$app" --stderr "$o.err" --env HOME="$out/home" --env EVENTS_MODULE="$out/events.dylib" \
  ${gens:+--env "EMACS_IGC_GENS=$gens"} --args -Q -g 90x30 --eval "$vars" -l "$here/$kind.el"
sleep 4; p=$(pgrep -f "MacOS/Emacs .*$o\"" | head -1); r=CRASH; t=0
while [ -n "$p" ] && kill -0 $p 2>/dev/null; do
  sleep 1; t=$((t + 1))
  if [ $t -gt $((secs + 40)) ]; then r=HANG; /usr/bin/sample $p 1 -file "$o.sample" >/dev/null 2>&1; kill -9 $p; break; fi
done
[ $r = CRASH ] && grep -q ' END ' "$o" && r=ok
echo "$r $(basename "$o") errors=$(grep -c ERR "$o") $(tail -1 "$o" | cut -c1-200)"
grep ERR "$o" | cut -c10-160 | sort | uniq -c | sort -rn | head -3
# A hang: the stacks of the GUI thread and the Lisp thread, one line for each frame.
[ $r = HANG ] && awk '/Thread_/ { n++; d = 0 } n && n < 4 && / \(in / && d++ < 60 { sub(/^[ +!:|]*/, ""); print substr($0, 1, 110) }' "$o.sample"
[ $r = ok ] || grep -v -e ApplePersistence -e 'unexpected menu tracking' "$o.err" | head -${LINES_ERR:-40}
[ $r = ok ]
