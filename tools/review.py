"""The page where we decide about reported names, guilds and chat messages, and end suspensions: python tools/backend.py review

Runs on this PC only (127.0.0.1). The account server's key stays in this program; the browser never gets it.
"""
import html, secrets, time, urllib.parse, webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DONE_CHAT = {"fine": "Kept. That message can't be reported again.", "remove": "Message deleted.", "warn": "Message deleted, with a warning.",
             "mute7": "Message deleted. They can't write in guild chat for 7 days.", "mute": "Message deleted. They can't write in guild chat any more."}
DONE = {"fine": "Kept. That name can't be reported again.", "remove": "Taken away.", "warn": "Taken away, with a warning.",
        "lock30": "Taken away. They can't choose their own name for 30 days.", "lock": "Taken away. They can't choose their own name any more.",
        "lift": "Suspension ended."}
STYLE = """
body { background: #121429; color: #f0f2ff; font: 16px system-ui, sans-serif; max-width: 860px; margin: 32px auto; padding: 0 16px }
h1 { font-size: 24px } p, small { color: #9ea8cc } .note { color: #ffc740 }
.case { background: #1a1c36; border: 2px solid #525c94; border-radius: 8px; padding: 14px 18px; margin: 12px 0 }
.name { font-size: 24px; font-weight: 600; margin-right: 12px; overflow-wrap: anywhere }
.hidden { background: #b3261e; border-radius: 4px; padding: 2px 8px; font-size: 13px }
form { display: flex; flex-wrap: wrap; gap: 8px; margin: 10px 0 0 }
button { font: inherit; color: #f0f2ff; background: #2a2f57; border: 2px solid #525c94; border-radius: 6px; padding: 8px 14px; cursor: pointer }
button:hover, button:focus-visible { border-color: #ffc740 } button.bad { background: #6e1a1f; border-color: #f26661 }
h2 { font-size: 20px; margin-top: 32px } .said { border-left: 3px solid #525c94; padding: 2px 12px; margin: 8px 0; color: #9ea8cc; overflow-wrap: anywhere }
.said b { color: #f0f2ff } .said .it { color: #ffc740 } button.next { outline: 2px solid #ffc740; outline-offset: 2px }
"""


def ago(sec: float) -> str:
    for size, word in ((86400, "day"), (3600, "hour"), (60, "minute")):
        if sec >= size:
            n = int(sec // size)
            return f"{n} {word}{'s' if n > 1 else ''} ago"
    return "just now"


def times(n: int) -> str:
    return "never" if n == 0 else "once" if n == 1 else f"{n} times"


def page(reports: list, stopped: list, token: str, note: str) -> str:
    e = lambda v: html.escape(str(v), quote=True)
    out = [f"<!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content='width=device-width'><title>Reports ({len(reports)})</title>",
           f"<meta http-equiv=refresh content='20;url=/'><style>{STYLE}</style><h1>Reports</h1>"]
    if note:
        out.append(f"<p class=note role=status>{e(note)}</p>")
    if not reports:
        out.append("<p>Nothing to review. This page looks again every 20 seconds.</p>")
    for r in reports:
        kind, said, more, title = r.get("kind", "name"), "", "", e(r["name"])
        if kind == "chat":
            title = f"A message by {e(r['name'] or 'Unnamed player')}"
            said = "<div class=said>" + "".join(f"<div class={'it' if m['it'] else ''}>{'<b>This player:</b>' if m['them'] else 'Someone else:'} {e(m['text'])}</div>" for m in r["around"]) + "</div>"
            choices = [("remove", "Delete it"), ("warn", "Delete it and warn"), ("mute7", "Delete it, no chat for 7 days"), ("mute", "Delete it, no chat ever")]
            usual = ["warn", "mute7", "mute"][min(r["chats"], 2)]
            more = f"Had a message deleted before: {times(r['chats'])}. "
        elif kind == "guild":
            title = f"Guild: {('[' + e(r['tag']) + '] ') if r['tag'] else ''}{e(r['name'])}"
            choices, usual = [("remove", "Take the name and tag away"), ("warn", "Take them away and warn the leader")], "warn"
        else:
            choices = [("remove", "Take the name away"), ("warn", "Take it away and warn")]
            usual = "warn"  # the first time; then no name of their own for 30 days; then for good
            if r["current"]:
                choices += [("lock30", "Take it away, no own name for 30 days"), ("lock", "Take it away, no own name ever")]
                usual = ["warn", "lock30", "lock"][min(r["removed"], 2)]
            more = f"This player lost a name before: {times(r['removed'])}. "
        if kind != "guild":
            more += f"Warned before: {times(r['warned'])}. Suspended before: {times(r['suspended'])}."
        people = "1 player" if r["reports"] == 1 else f"{r['reports']} players"
        out.append(f"<div class=case><span class=name>{title}</span>{'<span class=hidden>hidden from other players</span>' if r['hidden'] else ''}{said}"
                   f"<p>Reported by {people}, first {ago(time.time() - r['first'])}. {more}"
                   + ("" if r["current"] else " <b>They have already changed it themselves</b>, so removing it only stops anyone from using it again.") + "</p>"
                   f"<form method=post><input type=hidden name=token value='{token}'><input type=hidden name=account value='{e(r['account'])}'><input type=hidden name=kind value='{e(kind)}'>"
                   f"<input type=hidden name=key value='{e(r['key'])}'><button name=what value=fine>It's fine</button>"
                   + "".join(f"<button class='bad{' next' if v == usual else ''}' name=what value={v}>{x}</button>" for v, x in choices) + "</form></div>")
    if reports:
        out.append("<small>Taking a name away gives the player a made-up one, tells them by Mail, and stops anyone from using the old one again. "
                   "The gold outline is the usual next step if it breaks the rules.</small>")
    out.append("<h2>Suspended players</h2>" + ("" if stopped else "<p>Nobody right now.</p>"))
    for s in stopped:
        what = ([f"Can't play online {s['online']}, for {s['about']}."] if s["online"] else []) + ([f"Can't choose their own name {s['named']}."] if s["named"] else []) + (
            [f"Can't write in guild chat {s['muted']}."] if s.get("muted") else [])
        out.append(f"<div class=case><span class=name>{e(s['name'] or 'Unnamed player')}</span><p>{e(' '.join(what))}</p>"
                   f"<form method=post><input type=hidden name=token value='{token}'><input type=hidden name=account value='{e(s['account'])}'>"
                   "<button name=what value=lift>End it now</button></form></div>")
    return "".join(out) + "</html>"


def handler(ask, token: str, hosts: set):
    class Page(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def ours(self) -> bool:
            if self.headers.get("Host") in hosts:  # not another website pointing its name at this PC
                return True
            self.send_error(403)
            return False

        def reply(self, note=""):
            try:
                body, code = page(ask("reports_get", {})["reports"], ask("suspensions_get", {})["players"], token, note), 200
            except SystemExit as e:  # how backend.py says what went wrong
                body, code = f"<!doctype html><meta charset=utf-8><style>{STYLE}</style><h1>Reports</h1><p>{html.escape(str(e))}</p>", 503
            self.send_response(code)
            for k, v in (("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "no-store"), ("X-Frame-Options", "DENY"),
                         ("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'")):
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body.encode())

        def do_GET(self):
            if self.path != "/":
                self.send_error(404)
            elif self.ours():
                self.reply()

        def do_POST(self):
            if not self.ours():
                return
            size = int(self.headers.get("Content-Length") or 0)
            f = dict(urllib.parse.parse_qsl(self.rfile.read(min(size, 4096)).decode(errors="replace")))
            if not secrets.compare_digest(f.get("token", "").encode(), token.encode()):  # the button must be on our own page
                self.send_error(403)
                return
            try:
                if f.get("what") == "lift":
                    ask("player_suspend", {"account": f.get("account", ""), "days": 0})
                    self.reply(DONE["lift"])
                    return
                new = ask("report_decide", {k: f.get(k, "") for k in ("account", "key", "what")}).get("name")
                self.reply((DONE_CHAT if f.get("kind") == "chat" else DONE)[f["what"]] + (f" It's now called {new}." if new and f.get("kind") == "guild" else f" They are now called {new}." if new else ""))
            except SystemExit as e:
                self.reply(str(e))
    return Page


def serve(ask, port: int) -> ThreadingHTTPServer:
    return ThreadingHTTPServer(("127.0.0.1", port), handler(ask, secrets.token_urlsafe(24), {f"127.0.0.1:{port}", f"localhost:{port}"}))


def run(ask, port: int):
    ask("reports_get", {})  # says so and stops if the account server isn't running
    s = serve(ask, port)
    print(f"review page: http://127.0.0.1:{port}   (close it with Ctrl+C)")
    webbrowser.open(f"http://127.0.0.1:{port}")
    try:
        s.serve_forever()
    except KeyboardInterrupt:
        print("closed")
