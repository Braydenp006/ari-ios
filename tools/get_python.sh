#!/usr/bin/env bash
# Python for the app's terminal: BeeWare's build for iOS, which isn't committed because it's big. Only what an iPhone can use is kept.
set -euo pipefail
cd "$(dirname "$0")/.."
version=3.14-b16
sum=6325ff19b7ec06d0d90b882903d24000ff6935f1e8936674a100c6115cca26f2
[ "$(cat Python.xcframework/.ari 2>/dev/null)" != "$version" ] || exit 0
file=$(mktemp); trap 'rm -f "$file"' EXIT
curl -fsSL --retry 3 -o "$file" "https://github.com/beeware/Python-Apple-support/releases/download/$version/Python-${version%-*}-iOS-support.${version#*-}.tar.gz"
echo "$sum  $file" | shasum -a 256 -c - >/dev/null
rm -rf Python.xcframework
tar xzf "$file" Python.xcframework
lib=Python.xcframework/lib/python${version%-*}
rm -rf "$lib"/{test,idlelib,tkinter,turtledemo,turtle.py,__phello__}   # tests, and what needs a computer's windows
rm -f Python.xcframework/*/lib*/python*/lib-dynload/{_test,_ctypes_test,xx,_xx}*   # Python's own tests: Apple signs every part online, 17 seconds each
# certificates for https in Python and curl: the ones that come with pip
python3 -c 'import sys, zipfile; sys.stdout.buffer.write(zipfile.ZipFile(sys.argv[1]).read("pip/_vendor/certifi/cacert.pem"))' "$lib"/ensurepip/_bundled/pip-*.whl > App/ShellHelp/cacert.pem
echo "$version" > Python.xcframework/.ari
