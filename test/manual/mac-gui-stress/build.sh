#!/bin/bash
# build.sh DIR NAME [CONFIGURE-ARGS]
#
# Copy this source tree to DIR, build it there, and make DIR/NAME.app, which
# has its own bundle identifier and does not get in the way of another Emacs.
set -eu
src=$(cd "$(dirname "$0")/../../.." && pwd); dir=$1 name=$2; shift 2
mkdir -p "$dir"; /usr/bin/rsync -a --exclude .git --exclude '/*.app' "$src/" "$dir/"; cd "$dir"
[ -f configure ] || ./autogen.sh autoconf > autogen.log 2>&1 || { tail -20 autogen.log; exit 1; }
[ -f Makefile ] || ./configure --prefix="$dir/inst" --enable-mac-app="$dir/inst/Applications" \
  --without-native-compilation --with-gnutls=ifavailable --with-xml2=ifavailable \
  --with-tree-sitter=ifavailable --with-sqlite3=ifavailable --without-makeinfo "$@" > configure.log 2>&1 \
  || { tail -20 configure.log; exit 1; }
make -j"$(sysctl -n hw.ncpu)" > make.log 2>&1 || { grep -n 'error:' make.log | head -20; tail -5 make.log; exit 1; }
make install > install.log 2>&1 || { tail -5 install.log; exit 1; }
rm -rf "$name.app"; cp -R inst/Applications/Emacs.app "$name.app"; chmod -R u+w "$name.app"
for k in CFBundleIdentifier=org.gnu.$name CFBundleName=$name CFBundleDisplayName=$name; do
  /usr/bin/plutil -replace ${k%%=*} -string ${k#*=} "$name.app/Contents/Info.plist"
done
# Everything in MacOS counts as code, and has to be signed before the bundle.
find "$name.app/Contents/MacOS" -type f ! -name Emacs -exec /usr/bin/codesign -f -s - {} + 2> sign.log \
  && /usr/bin/codesign -f -s - "$name.app" 2>> sign.log && /usr/bin/codesign --verify "$name.app" 2>> sign.log \
  || { cat sign.log; exit 1; }
"$dir/src/emacs" -Q --batch --eval '(princ (format "%s mps=%s\n" emacs-version (featurep (quote mps))))'
echo "built $dir/$name.app"
