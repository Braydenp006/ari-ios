#!/bin/bash
# Pictures of the app on an iPhone Duo simulator, folded and open, upright and sideways, and on a normal iPhone: try_duo.sh APP FOLDER
# GitHub's Mac runs it on the check build, never on main. There's no server: tools/duo_page.py stands in for it, on an address only this Mac has.
set -euo pipefail
app=$1 seen=$2/duo here=$(cd "$(dirname "$0")" && pwd) at=10.200.0.1 bundle=com.braydenp.ari
mkdir -p "$seen"
SECONDS=0
say() { echo "[$SECONDS s] $*"; }
# A simulator that hangs ends that one command, not the whole run. bootstatus and the first use of duoctl are slow.
xcrun() { perl -e 'alarm shift; exec @ARGV' 240 "$(type -P xcrun)" "$@"; }
duoctl() { say "duoctl $*" >&2; perl -e 'alarm shift; exec @ARGV' 120 "$(type -P duoctl)" "$@"; }
sudo ifconfig lo0 alias $at
python3 "$here/duo_page.py" $at > "$seen/page.txt" 2>&1 &
trap "kill $! 2>/dev/null || true" EXIT

type=$(xcrun simctl list devicetypes -j | python3 -c 'import json, sys; print(next((d["identifier"] for d in json.load(sys.stdin)["devicetypes"] if "iPhone Duo" in d["name"]), ""))')
[ -n "$type" ] || { echo "::error::this Xcode has no iPhone Duo"; exit 1; }
# The newest iOS that runs on it
runtime() { xcrun simctl list runtimes -j | python3 -c '
import json, sys
fits = [r for r in json.load(sys.stdin)["runtimes"] if r["platform"] == "iOS" and r["isAvailable"] and any(d["identifier"] == sys.argv[1] for d in r.get("supportedDeviceTypes", []))]
fits.sort(key=lambda r: [int(n) for n in r["version"].split(".")])
print(fits[-1]["identifier"] if fits else "")' "$type"; }
ios=$(runtime)
[ -n "$ios" ] || { xcodebuild -downloadPlatform iOS; ios=$(runtime); }
say "$type, ${ios:-no iOS for it yet}"
duo=$(xcrun simctl create "Ari Duo" "$type" "$ios")
echo "iPhone Duo with $ios"

# duoctl (github.com/skarol/duoctl, MIT) folds and turns the simulator, which Apple's own tools can't. One commit of it, so a later change can't get in unseen.
git init -q "$RUNNER_TEMP/duoctl"
git -C "$RUNNER_TEMP/duoctl" fetch -q --depth 1 https://github.com/skarol/duoctl c6ff3e961a9858fb061907448e702d7d1617dc4a
git -C "$RUNNER_TEMP/duoctl" checkout -q FETCH_HEAD
export DUOCTL_UDID=$duo PATH=$RUNNER_TEMP/duoctl/bin:$PATH
again() { for _ in 1 2 3; do "$@" && return; sleep 8; done; echo "::error::didn't work: $*"; return 1; }   # the hinge can be slow on a busy Mac

ready() {
  say "ready $1"
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b
  xcrun simctl status_bar "$1" override --time 9:41 --dataNetwork wifi --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
  xcrun simctl install "$1" "$app"
}
start() {   # DEVICE NAME [PAGE]
  say "start $2 ${3:-}"
  xcrun simctl terminate "$1" $bundle 2>/dev/null || true
  SIMCTL_CHILD_ARI_TRY=layout SIMCTL_CHILD_ARI_PAGE=${3:-} SIMCTL_CHILD_ARI_HOME="ari://pair?host=$at:8112&key=0000000000000000000000000000000000000000" \
    xcrun simctl launch --stderr="$PWD/$seen/$2.txt" "$1" $bundle || { echo "::warning::$2 did not start"; return 0; }
  for _ in $(seq 20); do grep -q LAYOUT "$seen/$2.txt" 2>/dev/null && break; sleep 1; done
  sleep 5   # the page loads, and App/TryLayout.swift opens its screen after 2
}

phone=$(xcrun simctl list devices booted -j | python3 -c 'import json, sys; print(next((d["udid"] for l in json.load(sys.stdin)["devices"].values() for d in l if d["name"] != "Ari Duo"), ""))')
if [ -n "$phone" ]; then   # the one the terminal was tried on
  ready "$phone"
  start "$phone" phone
  xcrun simctl io "$phone" screenshot "$seen/phone-chats.png" || true
  xcrun simctl shutdown "$phone" || true   # two of them are a lot for this Mac
fi

shot() {   # NAME: the screen that's on. simctl knows them by number, and asking duoctl each time takes long
  local screen=1; [ "$hinge" = open ] && screen=3
  say "picture $1"
  xcrun simctl io "$duo" screenshot --display=$screen "$seen/$1.png" || true
}
ready "$duo"
# Every pose, then what Tools opens in it. The taps are on the last button of the bar, in points.
for pose in "open landscape 909 606" "close portrait 424 615" "close landscape" "open portrait"; do
  read -r hinge way x y <<< "$pose"
  name=$hinge-$way
  again duoctl $hinge || continue
  start "$duo" "$name"   # it has to be in front, or there's nothing to turn
  again duoctl rotate "$way" || continue
  sleep 3
  shot "$name-chats"
  if [ -n "$x" ]; then duoctl tap "$x" "$y" || true; sleep 2; shot "$name-tools"; fi
  start "$duo" "$name-inbox" inbox
  shot "$name-inbox"
done
# Folding and opening it while the app runs: it has to lay itself out again
start "$duo" folding
for hinge in close open; do again duoctl $hinge || true; sleep 4; shot "folding-$hinge"; done
for page in studio terminal; do start "$duo" "open-$page" $page; shot "open-$page"; done

grep -h LAYOUT "$seen"/*.txt | sort | uniq -c
