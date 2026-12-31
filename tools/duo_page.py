#!/usr/bin/env python3
"""Stands in for Ari's server while tools/try_duo.sh looks at the app: duo_page.py ADDRESS
Its page draws a gold line around the part the app says is free, and writes down the sizes it was told."""
import sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PAGE = b"""<!DOCTYPE html><meta name=viewport content="width=device-width,initial-scale=1,viewport-fit=cover">
<style>:root{--foot:0px;--clock:0px}body{margin:0;background:#0d1512;color:#eef3ee;font:15px system-ui}
#free{position:fixed;inset:var(--clock) 0 var(--foot) 0;border:3px solid #cfb87c;box-sizing:border-box;padding:12px;white-space:pre-line}
#last{position:absolute;bottom:4px;left:12px}</style>
<div id=free><span id=said></span><span id=last>the message box ends here</span></div>
<script>
const app = window.webkit?.messageHandlers?.ariApp, chats = location.port === "3000", told = {};
const show = () => { const s = getComputedStyle(document.documentElement);
  said.textContent = `${chats ? "chats" : location.pathname}\\npage ${innerWidth} x ${innerHeight}, screen ${screen.width} x ${screen.height}\\n${JSON.stringify(told)}\\nariTop ${window.ariTop}`; };
window.ariFoot = px => { told.foot = px; document.documentElement.style.setProperty("--foot", px + "px"); show(); };
window.ariClock = px => { told.clock = px; document.documentElement.style.setProperty("--clock", px + "px"); show(); };
addEventListener("resize", show); setInterval(show, 500); show();
app?.postMessage(chats ? { main: true, at: "chat" } : { drawn: true });
</script>"""


class Page(BaseHTTPRequestHandler):
    def answer(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        path = self.path.split("?")[0]
        page = path.endswith("/")
        body = PAGE if page else b'{"session":"try"}' if path == "/session" else b"[]"
        self.send_response(200)
        self.send_header("Content-Type", "text/html" if page else "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = answer


if __name__ == "__main__":
    chats = ThreadingHTTPServer((sys.argv[1], 3000), Page)
    threading.Thread(target=chats.serve_forever, daemon=True).start()
    ThreadingHTTPServer((sys.argv[1], 8112), Page).serve_forever()
