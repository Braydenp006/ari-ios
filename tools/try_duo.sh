#!/bin/bash
# Pictures of the app on an iPhone Duo simulator, folded and open, upright and sideways, and on a normal iPhone: try_duo.sh APP FOLDER
# GitHub's Mac runs it on the check build, never on main. There's no server: tools/duo_page.py stands in for it, on an address only this Mac has.
set -euo pipefail
app=$1 seen=$2/duo here=$(cd "$(dirname "$0")" && pwd) at=10.200.0.1 bundle=com.braydenp.ari
mkdir -p "$seen"
sudo ifconfig lo0 alias $at
python3 "$here/duo_page.py" $at > "$seen/page.txt" 2>&1 &
trap "kill $!" EXIT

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
duo=$(xcrun simctl create "Ari Duo" "$type" "$ios")
echo "iPhone Duo with $ios"

# duoctl (github.com/skarol/duoctl, MIT) folds and turns the simulator, which Apple's own tools can't. One commit of it, so a later change can't get in unseen.
git init -q "$RUNNER_TEMP/duoctl"
git -C "$RUNNER_TEMP/duoctl" fetch -q --depth 1 https://github.com/skarol/duoctl c6ff3e961a9858fb061907448e702d7d1617dc4a
git -C "$RUNNER_TEMP/duoctl" checkout -q FETCH_HEAD
export DUOCTL_UDID=$duo PATH=$RUNNER_TEMP/duoctl/bin:$PATH
again() { for _ in 1 2 3; do "$@" && return; sleep 8; done; echo "::error::didn't work: $*"; return 1; }   # the hinge can be slow on a busy Mac

ready() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b
  xcrun simctl status_bar "$1" override --time 9:41 --dataNetwork wifi --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
  xcrun simctl install "$1" "$app"
}
start() {   # DEVICE NAME [PAGE]
  xcrun simctl terminate "$1" $bundle 2>/dev/null || true
  SIMCTL_CHILD_ARI_TRY=layout SIMCTL_CHILD_ARI_PAGE=${3:-} SIMCTL_CHILD_ARI_HOME="ari://pair?host=$at:8112&key=0000000000000000000000000000000000000000" \
    xcrun simctl launch --stderr="$PWD/$seen/$2.txt" "$1" $bundle
  for _ in $(seq 20); do grep -q LAYOUT "$seen/$2.txt" 2>/dev/null && break; sleep 1; done
  sleep 5   # the page loads, and App/TryLayout.swift opens its screen after 2
}

ready "$duo"
for pose in "close portrait" "close landscape" "open landscape" "open portrait"; do
  read -r hinge way <<< "$pose"
  name=$hinge-$way
  again duoctl $hinge
  start "$duo" "$name"   # it has to be in front, or there's nothing to turn
  again duoctl rotate "$way" || continue
  sleep 3
  duoctl screenshot "$seen/$name-chats.png"
  duoctl state | tee "$seen/$name-state.json"
  # Tools, the last button: at the bottom of the column, or at the right end of the bar
  read -r x y <<< "$(python3 -c 'import json, sys; w, h = json.load(open(sys.argv[1]))["sizePoints"]; print(*((w - 42, h - 63) if sys.argv[2] != "open-portrait" else (w - 70, h - 45)))' "$seen/$name-state.json" "$name")"
  duoctl tap "$x" "$y" || true
  sleep 2
  duoctl screenshot "$seen/$name-tools.png"
  for page in inbox studio terminal; do
    start "$duo" "$name-$page" $page
    duoctl screenshot "$seen/$name-$page.png"
  done
done
# Folding and opening it while the app runs: it has to lay itself out again
again duoctl rotate landscape || true
start "$duo" folding
for hinge in close open; do again duoctl $hinge; sleep 4; duoctl screenshot "$seen/folding-$hinge.png"; done

phone=$(xcrun simctl list devices booted -j | python3 -c 'import json, sys; print(next((d["udid"] for l in json.load(sys.stdin)["devices"].values() for d in l if d["name"] != "Ari Duo"), ""))')
if [ -n "$phone" ]; then   # the one the terminal was tried on
  ready "$phone"
  start "$phone" phone
  xcrun simctl io "$phone" screenshot "$seen/phone-chats.png"
fi
grep -h LAYOUT "$seen"/*.txt | sort | uniq -c
