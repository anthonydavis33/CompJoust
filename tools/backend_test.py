"""Test the account server end to end: python tools/backend_test.py  (about a minute)

Runs three parts at once (accounts, names, matches), each on a throwaway copy of the servers (own database
and ports, wiped first). Phones are real headless copies of the game with their own save folders.
Then it tries what a cheater or a stranger might try. Stops the servers at the end.
One part: python tools/backend_test.py accounts|names|matches
"""
import base64, hashlib, hmac, json, os, re, secrets, shutil, subprocess, sys, threading, time, urllib.error, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
PARTS = {"accounts": "--test", "matches": "--test2", "names": "--test3", "guilds": "--test4", "tourney": "--test5"}
PART = next((a for a in sys.argv[1:] if a in PARTS), "")
sys.argv.append(PARTS.get(PART, "--test"))
import backend as B

PHONES = B.HOME / f"phones_{PART}"
fails = 0
ids = []


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else f"   {extra}"), flush=True)


def phone(name, *steps, url=None, script="account_phone", more=(), sec=60):
    """Run the game as phone `name`; returns what it reported after each step."""
    env = dict(os.environ, APPDATA=str(PHONES / name))
    (PHONES / name).mkdir(parents=True, exist_ok=True)
    k = B.keys()["server_key"]
    r = subprocess.run([B.GODOT, "--headless", "--path", str(B.ROOT), "-s", f"res://tests/{script}.gd", "--",
                        f"--account={url or B.URL}", f"--accountkey={k}", *more] + [f"do={s}" for s in steps],
                       capture_output=True, text=True, encoding="utf-8", env=env, timeout=sec)
    out = [json.loads(l[6:]) for l in r.stdout.splitlines() if l.startswith("PHONE ")]
    if len(out) != len(steps) or "SCRIPT ERROR" in r.stderr:
        sys.exit(f"phone {name} broke\n{r.stdout[-2000:]}\n{r.stderr[-2000:]}")
    ids.extend(o["id"] for o in out)
    return out


def call(path, body="{}", auth=None, method="POST"):
    req = urllib.request.Request(B.URL + path, data=None if method in ("GET", "DELETE") else body.encode(), method=method,
                                 headers={"Content-Type": "application/json", **({"Authorization": auth} if auth else {})})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                return r.status, json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode(errors="replace")
        except ConnectionError:  # refused before it read our message, and Windows lost the answer: ask again
            if attempt == 4:
                raise


def basic(key):
    return "Basic " + base64.b64encode(f"{key}:".encode()).decode()


def sign_in(device, extra=""):
    ids.append(device)
    return call("/v2/account/authenticate/device?create=true" + extra, json.dumps({"id": device, "vars": {"email": "x@example.com"}}), basic(B.keys()["server_key"]))


def claims(token):
    p = token.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(p + "=" * (-len(p) % 4)))


def phones_test():
    a = phone("a", "look:baby_dragon,1,2", "sync", "code")
    acct, code, look = a[-1]["user"], a[-1]["out"], a[-1]["setup"]
    check("first launch makes an account", a[1]["out"] == "true" and len(acct) == 36, a)
    check("recovery code looks right", re.fullmatch(r"([A-Z2-9]{4}-){3}[A-Z2-9]{4}", code) is not None, code)
    a2 = phone("a", "sync")
    check("next launch is the same account", a2[0]["user"] == acct and a2[0]["setup"] == look, a2)

    b = phone("b", "sync", f"recover:{code.lower().replace('-', ' ')}", "sync")
    check("a fresh install starts as someone new", b[0]["user"] not in ("", acct) and b[0]["setup"] != look, b[0])
    check("the recovery code brings the account back", b[1]["out"] == "ok" and b[2]["user"] == acct, b[1:])
    check("with its look, weapon and ability", b[2]["setup"] == look and look["weapon"] == 1 and look["ability"] == 2, b[2])
    check("and it stays after a restart", phone("b", "sync")[0]["user"] == acct)

    phone("b", "look:baby_dragon,3,0", "sync")
    a3 = phone("a", "busy:1", "sync", "busy:0", "sync")
    check("a new setup waits while a match is on", a3[1]["setup"] == look, a3)
    check("then reaches the other phone", a3[3]["setup"]["weapon"] == 3, a3)

    off = phone("a", "look:baby_dragon,0,1", "sync", url="http://127.0.0.1:9")
    check("no connection: nothing breaks or is lost", off[1]["state"] == "offline" and off[1]["setup"]["ability"] == 1, off)
    back = phone("a", "sync")
    check("the change is sent once back online", phone("b", "sync")[0]["setup"] == back[0]["setup"] and back[0]["setup"]["ability"] == 1)

    # Names: typed, one owner each.
    check("no name until the player types one", back[0]["name"] == "" and back[0]["ask_name"], back)
    n0 = phone("a", "name:Redderick", "sync", url="http://127.0.0.1:9")
    check("a name can be typed with no connection", n0[0]["out"] == "later" and n0[1]["name"] == "Redderick" and not n0[1]["ask_name"], n0)
    n1 = phone("a", "sync", "name:Redderick", "sync")
    check("the server gets it once online, and it stays", n1[1]["out"] == "ok" and n1[2]["name"] == "Redderick", n1)
    check("the other phone gets the name", phone("b", "sync")[0]["name"] == "Redderick")
    n2 = phone("n", "name:red-DERICK", "name:Sir Bitchalot", "sync", "name:Red Baron")
    check("someone else can't take it, or a rude one", [x["out"] for x in n2] == ["taken", "no", "true", "ok"] and n2[2]["ask_name"], n2)
    phone("n2", "sync", "name:Red.Baron", url="http://127.0.0.1:9")
    n3 = phone("n2", "sync")[0]
    check("typed offline and already taken: the player is asked again", n3["ask_name"] and n3["name"] == "", n3)
    phone("a", "name:Red Baron", "sync", url="http://127.0.0.1:9")
    n4 = phone("a", "sync", "name:REDDERICK", "sync", "name:Redderick")
    check("or keeps the name they had", n4[0]["name"] == "Redderick" and n4[2]["name"] == "REDDERICK" and n4[3]["out"] == "ok", n4)
    name = "Redderick"

    st = phone("b", "codestate", "code", "codestate")
    check("a phone knows its recovery code still works", st[0]["out"] == "known|" + code and st[2]["out"] == "known|" + st[1]["out"], st)
    check("and that another phone replaced it", phone("a", "codestate")[0]["out"] == "other|" + code)
    code = st[1]["out"]
    new = phone("a", "code")[0]["out"]
    c = phone("c", "sync", f"recover:{code}", f"recover:{new}", "sync")
    check("a replaced code no longer works", c[1]["out"] == "wrong" and c[1]["user"] != acct, c[1])
    check("the new one does", c[2]["out"] == "ok" and c[3]["user"] == acct, c[2:])
    check("and the name comes along", c[2]["name"] == name and c[3]["name"] == name, c[2:])
    return acct, [code, new]


def screens_test():
    """The real menus, pressing their buttons."""
    ui = lambda name, *steps: phone(name, *steps, script="account_screens")
    a = ui("s1", "see:What's your name?", "write:x", "press:That's me!", "see:3 to 14 letters", "write:Porn Star", "press:That's me!", "see:You can't use that name",
           "write:Breezy Otter", "press:That's me!", "tutorial", "restart", "see:QUICK MATCH", "name:Breezy Otter",
           "press:PROFILE", "press:My stats", "see:No online matches yet", "press:Back", "write:  Moose!! ", "press:Save name", "name:Moose", "see:Save name",
           "press:SETTINGS", "press:Move to a new phone", "see:You don't have a code yet", "press:Make a code", "code", "press:Back",
           "press:Move to a new phone", "code", "press:Make a new code", "see:Are you sure?", "press:Yes, make a new one", "code")
    check("screens: first name, tutorial, stats, new name, recovery code", all(x["ok"] for x in a), [x for x in a if not x["ok"]])
    c1, c2, c3 = [x["out"] for x in a if x["step"] == "code"]
    check("the code screen shows the same code again, until a new one is made", c1 == c2 != c3 and len(c3) == 19, (c1, c2, c3))
    b = ui("s2", "press:I have a recovery code", f"type:{c1}", "press:Bring my player back", "see:That code doesn't work", "clear", f"type:{c3}",
           "press:Bring my player back", "see:QUICK MATCH", "press:SETTINGS", "press:Delete account", "press:Keep my account", "press:Delete account",
           "press:Delete ...", "press:Delete forever", "see:What's your name?", "write:MOOSE", "press:That's me!", "see:QUICK MATCH", "name:MOOSE")
    check("screens: wrong code, right code, delete, start again", all(x["ok"] for x in b), [x for x in b if not x["ok"]])
    check("the recovered player has the same name", b[7]["name"] == a[-1]["name"], (b[7], a[-1]))
    check("and a different account after deleting", b[-1]["user"] not in ("", b[7]["user"]))


def names_test():
    """The name rules, straight at the server."""
    who = lambda: "Bearer " + sign_in(secrets.token_hex(32))[1]["token"]
    ask = lambda n, me: call("/v2/rpc/name_set?unwrap", json.dumps({"name": n}), me)[0]

    def batch(names):  # a new account per 20, under the limit on tries
        with ThreadPoolExecutor(6) as ex:
            return [r for part in ex.map(lambda i: (lambda me: [(n, ask(n, me)) for n in names[i:i + 20]])(who()), range(0, len(names), 20)) for r in part]
    # Real words and names that contain a rude one.
    good = ["redderick", "Red Derick", "Bob", "xX Slayer Xx", "J.R.Tolkien", "Bass Master", "Cassandra", "Hancock", "Peacock", "Dickens", "Raccoon", "Torpedo", "Essex",
            "Cucumber", "Cuckoo", "Analyst", "Grapes", "Kung Fu Kid", "Smash It", "Swank", "Assassin", "Class Act", "Title Shot", "Canal Boat", "Night Rider",
            "Falcon", "Player One", "BigFoot 99", "Modern Mike", "Rusty Tiger", "Cockatoo", "Therapist", "Document", "Sextant", "Mississippi", "Saturn 5"]
    r = batch(good)
    check("ordinary names are allowed", all(c == 200 for _, c in r), [x for x in r if x[1] != 200])
    rot = lambda s: "".join(chr((ord(c) - 97 + 13) % 26 + 97) if c.islower() else c for c in s)
    rude = [rot(s) for s in ["shpx", "shpxre", "s h p x", "sh px", "sh-px", "shpx lbh", "shhhpxxx", "fuvg", "fu1g", "5u1g", "ovt qvpx", "nff", "n f f", "nff69",
                             "4ff", "frkl", "avttre", "a1ttre", "avt tre", "uvgyre", "anmv", "a4m1", "phagf", "ovgpurf", "fyhg", "cbea", "gur encvfg"]]
    rude = [x for x in rude if 3 <= len(x) <= 14] + ["BigDick", "Admin", "ad min", "M0D", "Moderator", "Bot", "Deleted Player", "Player 1", "bob.com", "www.bob", "1488", "Bob 1488"]
    r = batch(rude)
    check("rude ones aren't, spelled out or disguised", all(c == 400 for _, c in r), [x for x in r if x[1] != 400])
    odd = ["ab", "a" * 15, "", " Bob", "Bob ", "Bo  b", "B__b", "_Bob", "Bob!", "Böb", "Боб", "Bob\n", "<b>Bob", "5551234567", "Bob 5551234", "123", None, 5, ["Bob"], {"a": 1}]
    r = batch(odd)
    check("nor anything that isn't a plain name", all(c == 400 for _, c in r), [x for x in r if x[1] != 400])

    with ThreadPoolExecutor(16) as ex:
        many = list(ex.map(lambda _: who(), range(40)))
        got = list(ex.map(lambda t: ask("Sunny Fox", t), many))
    check("40 at once want one name: one gets it", sorted(got) == [200] + [409] * 39, got)
    check("spelling it differently doesn't help", [ask(n, many[0]) for n in ("sunnyfox", "SUNNY-FOX", "Sunny F0x")].count(200) in (0, 3))
    me = who()
    check("testing the filter all day gets locked", [ask("ab", me) for _ in range(32)] == [400] * 30 + [429] * 2)

    # Taking a name away.
    me, name = who(), "Lava Louse"
    ask(name, me)
    check("a phone can't remove names", call("/v2/rpc/name_remove?unwrap", json.dumps({"name": name}), me)[0] == 403)
    gone = server("name_remove", {"name": "lava louse"})
    now = call("/v2/rpc/setup_get?unwrap", "{}", me)[1]["name"]
    check("a removed name becomes one of ours", gone[0] == 200 and re.fullmatch(r"[A-Z][a-z]+ [A-Z][a-z]+ [1-9]\d{3}", now) and gone[1]["name"] == now, (gone, now))
    check("nobody can take it again", ask(name, me) == 400 and ask("LavaLouse", who()) == 400)
    check("but its owner can type another", ask("Lava Lamp", me) == 200)
    box = call("/v2/rpc/mail_get?unwrap", "{}", me)[1]["mail"]
    check("its owner gets a Mail that doesn't repeat it", len(box) == 1 and now in box[0]["text"] and "lava louse" not in json.dumps(box).lower() and not box[0]["read"], box)
    check("removing an unknown name says so", server("name_remove", {"name": "Nobody Here"})[0] == 404)


def mail_test():
    p = phone("mail", "name:Mail Llama", "sync", "mail")
    check("a new account has no Mail", p[2]["out"] == "[]", p)
    other = phone("mail2", "name:Mail Moose", "sync")
    get = lambda: json.loads(phone("mail", "mail")[0]["out"])
    check("warnings are sent by name", [server("player_warn", {"name": "MAIL-LLAMA", "about": a})[0] for a in ("name", "cheating", "trading")] == [200] * 3)
    m = get()
    check("they arrive, unread", len(m) == 3 and not any(x["read"] for x in m) and all(x["title"] and len(x["text"]) > 40 for x in m), m)
    check("and nobody else gets them", json.loads(phone("mail2", "mail")[0]["out"]) == [])
    phone("mail", "mail", "read:1")
    n = get()
    check("an opened one stays read", [x["read"] for x in n] == [False, True, False] and [x["id"] for x in n] == [x["id"] for x in m], n)
    code = [server("player_warn", d)[0] for d in ({"name": "Mail Llama", "about": "rudeness"}, {"name": "Mail Llama", "about": "constructor"}, {"name": "Mail Llama"}, {"name": "Nobody Here", "about": "name"})]
    check("only ready-made warnings, to someone who exists", code == [400, 400, 400, 404], code)
    me = "Bearer " + sign_in(secrets.token_hex(32))[1]["token"]
    check("a phone can't warn anyone", call("/v2/rpc/player_warn?unwrap", json.dumps({"name": "Mail Llama", "about": "name"}), me)[0] == 403)
    codes = [call("/v2/rpc/mail_read?unwrap", json.dumps({"id": i}), me)[0] for i in (m[0]["id"], "x", None, 5)]
    check("or mark someone else's Mail, or rubbish", codes == [200, 400, 400, 400] and not get()[0]["read"], codes)
    check("nor delete it", call("/v2/rpc/mail_delete?unwrap", json.dumps({"id": m[0]["id"]}), me)[0] == 200 and len(get()) == 3)
    phone("mail", "mail", "read:1")
    off = phone("mail", "mail", "erase:0")
    check("a player can delete a message", off[1]["out"] == "true" and [x["id"] for x in get()] == [x["id"] for x in m[1:]], off)
    server("player_warn", {"name": "Mail Llama", "about": "name"})
    sql("UPDATE storage SET create_time = now() - interval '91 days' WHERE collection='mail'")
    check("old Mail goes once it's been read", server("cleanup", {})[1]["mail"] == 1 and [x["read"] for x in get()] == [False, False])

    given = server("name_remove", {"name": "Mail Moose"})[1]["name"]
    check("someone with a name from us can be warned too", server("player_warn", {"name": given, "about": "name"})[0] == 200)
    ui = phone("mail2", "tutorial", "restart", "mail:2", "name:" + given, "press:We changed your name", "see:You can type a new one", "press:Delete",
               "see:A warning about your name", "press:Back", "mail:1", "press:A warning about your name", "see:Please don't do it again", "press:OK", "press:Back",
               "restart", "mail:0", "press:A warning about your name", "press:Delete", "see:No messages", script="account_screens")
    with ThreadPoolExecutor(1) as ex:
        live = ex.submit(phone, "mail2", "unread:0", "unread:1", "unread:2", script="account_screens")
        sent = []
        for _ in range(2):
            time.sleep(7)
            sent.append(time.time())
            server("player_warn", {"name": given, "about": "name"})
        seen = live.result()
    late = [float(seen[i + 1]["out"]) - sent[i] for i in range(2)]
    check("the envelope lights up with the number within seconds, with nobody touching the game", all(x["ok"] for x in seen) and all(0 < s < 7 for s in late), (late, seen))
    print("      seconds until it showed:", [round(s, 1) for s in late])
    check("screens: the envelope counts unread Mail, which can be read and deleted", all(x["ok"] for x in ui), [x for x in ui if not x["ok"]])


class P:  # an account that has typed a name
    def __init__(self, name):
        self.auth = "Bearer " + sign_in(secrets.token_hex(32))[1]["token"]
        self.id = claims(self.auth)["uid"]
        self.name = name
        assert self.rpc("name_set", {"name": name})[0] == 200, name

    def rpc(self, what, d={}):
        return call(f"/v2/rpc/{what}?unwrap", json.dumps(d), self.auth)

    def report(self, match, name):
        return self.rpc("report_name", {"match": match, "name": name})[0]

    def mail(self):
        return [m["title"] for m in self.rpc("mail_get")[1]["mail"]]


def play(a, b):
    i = secrets.token_hex(16)
    assert server("match_result", {"id": i, "players": [a.id, b.id], "weapons": [0, 0], "abilities": [0, 0], "outcome": "p1", "ticks": 1000,
                                   "left": [-1, -1], "ended": int(time.time()), "sim": 13, "hash": 5, "desyncs": 0})[0] == 200
    return i


def reports_test():
    """Players report names; we decide on the review page."""
    import review
    waiting = lambda: {r["name"]: r for r in server("reports_get", {})[1]["reports"]}
    decide = lambda r, what: server("report_decide", {"account": r["account"], "key": r["key"], "what": what})
    seen = lambda p: p.rpc("stats_get")[1]["recent"][0]["opponent"]

    bad = P("Grubby Toad")
    ps = [P(f"Watcher {c}") for c in "abcd"]
    ms = [play(p, bad) for p in ps]
    check("someone who didn't play them can't report", ps[1].report(ms[0], bad.name) == 404 and ps[0].report("0" * 32, bad.name) == 404 and not waiting())
    check("rubbish is refused", [ps[0].rpc("report_name", d)[0] for d in ({}, {"match": "x", "name": "y"}, {"match": ms[0]}, {"match": ms[0], "name": 5})] == [400] * 4)
    check("a name they no longer have isn't reported", ps[0].report(ms[0], "Other Name") == 200 and not waiting())
    with ThreadPoolExecutor(8) as ex:
        list(ex.map(lambda _: ps[0].report(ms[0], bad.name), range(8)))
    check("one player counts once, however often they report", waiting()["Grubby Toad"]["reports"] == 1 and not waiting()["Grubby Toad"]["hidden"], waiting())
    ps[1].report(ms[1], "grubby-toad")
    check("two reports don't hide a name", seen(ps[0]) == "Grubby Toad" and bad.mail() == [])
    ps[2].report(ms[2], bad.name)
    ticket = lambda p: json.loads(base64.urlsafe_b64decode((lambda b: b + "=" * (-len(b) % 4))(p.rpc("match_ticket")[1]["ticket"].split(".")[0])))["name"]
    for p in (bad, ps[0]):
        p.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})
    check("three do: for other players, in matches too", seen(ps[0]) == "" and ticket(bad) == "" and ticket(ps[0]) == ps[0].name)
    check("its owner still sees it, and is told", bad.rpc("setup_get")[1]["name"] == "Grubby Toad" and bad.mail() == ["We're checking your name"], bad.mail())
    check("no reporter is stored in the open", not any(p.id in sql("SELECT value::text FROM storage WHERE collection='report'") for p in ps))
    check("phones can't see reports or decide", [ps[0].rpc(r, {})[0] for r in ("reports_get", "report_decide")] == [403] * 2)

    check("we say it's fine: it's back, and the owner is told", decide(waiting()["Grubby Toad"], "fine")[0] == 200 and seen(ps[0]) == "Grubby Toad"
          and "Your name is fine" in bad.mail() and not waiting(), bad.mail())
    check("and can't be reported again", ps[3].report(ms[3], bad.name) == 200 and not waiting())

    worse = P("Grubby Newt")
    m = play(ps[0], worse)
    ps[0].report(m, worse.name)
    r = waiting()["Grubby Newt"]
    d = decide(r, "warn")
    check("taken away with a warning: new name, two Mails", d[0] == 200 and worse.rpc("setup_get")[1]["name"] == d[1]["name"] != "Grubby Newt"
          and sorted(worse.mail()) == ["A warning about your name", "We changed your name"], (d, worse.mail()))
    check("deciding twice does nothing", decide(r, "remove")[0] == 404 and len(worse.mail()) == 2)
    check("a name from us can't be reported", ps[0].report(m, d[1]["name"]) == 200 and not waiting())
    worse.rpc("name_set", {"name": "Grubby Slug"})
    ps[0].report(m, "Grubby Slug")
    r = waiting()["Grubby Slug"]
    check("the next report shows their record, even if they delete the Mail", (r["removed"], r["warned"], r["current"]) == (1, 1, True), r)
    worse.rpc("name_set", {"name": "Lovely Slug"})
    r = waiting()["Grubby Slug"]
    check("changing it themselves doesn't lose the report", not r["current"] and decide(r, "remove")[0] == 200 and worse.rpc("setup_get")[1]["name"] == "Lovely Slug"
          and ps[1].rpc("name_set", {"name": "Grubby Slug"})[0] == 400, r)
    check("too many reports in a row get a wait", [ps[3].report(ms[3], "Nobody") for _ in range(20)][-1] == 429)

    # The page itself.
    ps[0].report(m, "Lovely Slug")
    port = 7391 + B.OFFSET
    page = review.serve(B.ask_server, port)
    threading.Thread(target=page.serve_forever, daemon=True).start()

    def web(data=None, host=None):
        req = urllib.request.Request(f"http://127.0.0.1:{port}/", data=urllib.parse.urlencode(data).encode() if data else None, headers={"Host": host} if host else {})
        try:
            return 200, urllib.request.urlopen(req, timeout=10).read().decode()
        except urllib.error.HTTPError as e:
            return e.code, ""
    text = web()[1]
    form = dict(re.findall(r"name=(token|account|key) value='([^']*)'", text))
    check("the review page lists the name, and no key", "Lovely Slug" in text and "Reported by 1 player" in text and B.keys()["http_key"] not in text, text)
    check("other websites can't use it", web(host="evil.example")[0] == 403 and web({**form, "token": "x", "what": "remove"})[0] == 403 and "Lovely Slug" in waiting())
    after = web({**form, "what": "fine"})[1]
    check("a click decides", "Kept." in after and "Nothing to review" in after and not waiting(), after)
    check("a name is shown as text, never as code", "<b>x" not in review.page([{"name": "<b>x", "reports": 1, "hidden": False, "first": 0, "removed": 0, "warned": 0, "suspended": 0, "current": True, "account": "'>", "key": "<"}], [], "t", "<i>"))
    page.shutdown()

    u = phone("rep", "name:Report Rita", "sync")[1]["user"]
    ps[0].id, keep = u, ps[0].id
    play(ps[0], worse)
    ps[0].id = keep
    ui = phone("rep", "tutorial", "restart", "press:PROFILE", "press:My stats", "press:Report name", "press:Sure?", "see:Reported", script="account_screens")
    check("screens: report from My stats", all(x["ok"] for x in ui), [x for x in ui if not x["ok"]])
    bye = P("Leaving Lou")
    m = play(ps[1], bye)
    ps[1].report(m, bye.name)
    bye.rpc("account_delete")
    check("a deleted account leaves no report behind", "Leaving Lou" not in waiting())


def suspensions_test():
    """No online play for a while or for good, and no name of their own after repeat trouble."""
    import review
    suspend = lambda p, days, about="cheating", **d: server("player_suspend", {"name": p.name, "days": days, "about": about, **d})[0]
    ticket = lambda p: p.rpc("match_ticket")[1]
    waiting = lambda: {r["name"]: r for r in server("reports_get", {})[1]["reports"]}
    listed = lambda: {r["name"]: r for r in server("suspensions_get", {})[1]["players"]}

    a, b = P("Cheaty Goose"), P("Honest Goose")
    for p in (a, b):
        p.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})
    check("anyone can play at first", "ticket" in ticket(a) and not listed())
    bad = [suspend(a, d) for d in (-2, 1.5, "7", 9999, None)] + [suspend(a, 7, w) for w in ("name", "constructor", None)]
    check("only a sensible time and a known reason", bad == [400] * 8 and "ticket" in ticket(a), bad)
    check("only someone who exists", server("player_suspend", {"name": "Nobody Here", "days": 1, "about": "cheating"})[0] == 404 and suspend(a, 0) == 404)
    check("phones can't suspend anyone, or see who is", [b.rpc(r, {"name": a.name, "days": 1, "about": "cheating"})[0] for r in ("player_suspend", "suspensions_get")] == [403] * 2)
    ok, t = suspend(a, 7), ticket(a)
    day = time.gmtime(time.time() + 7 * 86400)
    when = f"{day.tm_mday} {time.strftime('%B', day)} {day.tm_year}"
    check("suspended: no ticket, but told why and until when", ok == 200 and t.get("suspended") and "ticket" not in t and when in t["text"] and "cheating" in t["text"], t)
    m = a.rpc("mail_get")[1]["mail"]
    check("the Mail says the same", len(m) == 1 and m[0]["title"] == "You can't play online for a while" and when in m[0]["text"], m)
    check("they can still sign in, save and see their matches", a.rpc("setup_get")[0] == a.rpc("stats_get")[0] == a.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 1, "ability": 0})[0] == 200)
    check("nobody else is affected", "ticket" in ticket(b) and list(listed()) == ["Cheaty Goose"], listed())
    res = lambda x, y: server("match_result", {"id": secrets.token_hex(16), "players": [x.id, y.id], "weapons": [0, 0], "abilities": [0, 0], "outcome": "p1", "ticks": 1000,
                                               "left": [-1, -1], "ended": int(time.time()), "sim": 13, "hash": 5, "desyncs": 0})
    r = res(a, b)
    check("suspended during a match: it counts, and the match server is told", r == (200, {"repeated": False, "stop": [a.id]}), r)
    sql(f"UPDATE storage SET value = jsonb_set(value, '{{online}}', '{int(time.time()) - 1}') WHERE collection='ban' AND user_id='{a.id}'")
    check("it ends by itself", "ticket" in ticket(a) and not listed() and res(a, b)[1]["stop"] == [])
    suspend(a, -1, "trading")
    t = ticket(a)
    check("for good", "any more" in t["text"] and "win" in t["text"].lower() and "You can't play online any more" in a.mail(), (t, a.mail()))
    check("ended early: playing again, with a Mail", suspend(a, 0, None) == 200 and "ticket" in ticket(a) and "Your suspension is over" in a.mail())

    # Names: a warning, then 30 days without one of their own, then for good.
    c = P("Rotten Egg")
    r = play(b, c)
    b.report(r, c.name)
    w = waiting()["Rotten Egg"]
    got = server("report_decide", {"account": w["account"], "key": w["key"], "what": "lock30"})[1]["name"]
    no = c.rpc("name_set", {"name": "Fresh Egg"})
    check("30 days: a name from us, and they can't change it", no[0] == 200 and no[1].get("locked") and " until " in no[1]["text"] and c.rpc("setup_get")[1]["name"] == got, (got, no))
    m = c.rpc("mail_get")[1]["mail"]
    check("told in one Mail, which doesn't invite a new name", len(m) == 1 and "You can't choose your own name until" in m[0]["text"] and "Profile" not in m[0]["text"], m)
    c.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})
    check("they can still play online", "ticket" in ticket(c))
    sql(f"UPDATE storage SET value = jsonb_set(value, '{{name}}', '1') WHERE collection='ban' AND user_id='{c.id}'")
    check("after that they can", c.rpc("name_set", {"name": "Fresh Egg"})[1].get("name") == "Fresh Egg")
    b.report(r, "Fresh Egg")
    w = waiting()["Fresh Egg"]
    html = review.page([w], [], "t", "")
    check("the review page suggests the next step", w["removed"] == 1 and "class='bad next' name=what value=lock30" in html and html.count("bad next") == 1, html)
    server("report_decide", {"account": w["account"], "key": w["key"], "what": "lock"})
    check("for good", "any more" in c.rpc("name_set", {"name": "Third Egg"})[1]["text"])

    port = 7391 + B.OFFSET
    page = review.serve(B.ask_server, port)
    threading.Thread(target=page.serve_forever, daemon=True).start()
    text = urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=10).read().decode()
    form = dict(re.findall(r"name=(token|account) value='([^']*)'", text))
    after = urllib.request.urlopen(f"http://127.0.0.1:{port}/", urllib.parse.urlencode({**form, "what": "lift"}).encode(), timeout=10).read().decode()
    page.shutdown()
    check("the review page lists them and can end it", "choose their own name any more" in text and "Suspension ended" in after and "Nobody right now" in after, (text, after))
    check("so they can choose a name again", c.rpc("name_set", {"name": "Third Egg"})[1].get("name") == "Third Egg")

    # The real screens.
    phone("sus", "name:Banned Bob", "sync")
    server("player_suspend", {"name": "Banned Bob", "days": 3, "about": "cheating"})
    ui = phone("sus", "tutorial", "restart", "press:PLAY", "see:You can't play online until", "press:Back", "mail:1", "press:You can't play online for a while",
               "see:You can still play against bots", "restart", "press:PLAY", "press:Play a bot", script="account_screens")
    check("screens: Play says why, and offers a bot", all(x["ok"] for x in ui), [x for x in ui if not x["ok"]])
    given = server("name_remove", {"name": "Banned Bob"})[1]["name"]
    sql(f"UPDATE storage SET value = jsonb_set(value, '{{name}}', '9999999999') WHERE collection='ban' AND user_id=(SELECT id FROM users WHERE username='{given.replace(' ', '_')}')")
    ui = phone("sus", "sync")
    ui = phone("sus", "restart", "name:" + given, "press:PROFILE", "write:Bobby", "press:Save name", "see:You can't choose your own name any more", "name:" + given, script="account_screens")
    check("screens: Profile says why a name can't be changed", all(x["ok"] for x in ui), [x for x in ui if not x["ok"]])
    d = P("Gone Goose")
    suspend(d, 5)
    d.rpc("account_delete")
    check("deleting the account takes its suspension along", sql(f"SELECT count(*) FROM storage WHERE collection IN ('ban', 'record') AND user_id='{d.id}'") == "0" and not any(r["account"] == d.id for r in listed().values()))


BANNER = {"symbol": 1, "pattern": 2, "a": 3, "b": 4}


def why(answer):  # the code in an error, which says more than the HTTP status
    return (json.loads(answer[1]) if isinstance(answer[1], str) else answer[1])["code"]


def ready(*ids):  # allowed to make a guild: enough matches (draws, so no wins are added), and none made this week
    foe = "00000000-0000-4000-8000-" + secrets.token_hex(6)  # nobody we know
    for i in ids:
        for _ in range(5):
            server("match_result", {"id": secrets.token_hex(16), "players": [i, foe], "weapons": [0, 0], "abilities": [0, 0], "outcome": "draw", "ticks": 1000,
                                    "left": [-1, -1], "ended": int(time.time()) - 30, "sim": 13, "hash": 5, "desyncs": 0})


def make(p, name, tag, open_=True, **more):
    if not hasattr(p, "ready"):
        ready(p.id)
        p.ready = True
    sql(f"DELETE FROM storage WHERE collection='guild_member' AND key='made' AND user_id='{p.id}'")
    return p.rpc("guild_make", {"name": name, "tag": tag, "open": open_, "banner": BANNER, **more})


def gid(p, name):
    return next((g["id"] for g in p.rpc("guild_list", {"search": name})[1]["guilds"] if g["name"] == name), None)


def act(p, who, what):
    m = next((x["m"] for x in guild(p)["members"] + guild(p)["asks"] if x["name"] == who.name), "gone")
    return p.rpc("guild_act", {"m": m, "what": what})[0]


def guild(p):
    return p.rpc("guild_get")[1]


def won(a, b, **more):
    return server("match_result", {"id": secrets.token_hex(16), "players": [a.id, b.id], "weapons": [0, 0], "abilities": [0, 0], "outcome": "p1", "ticks": 1000,
                                   "left": [-1, -1], "ended": int(time.time()), "sim": 13, "hash": 5, "desyncs": 0, **more})


def spam_test():
    ned, foe, pal = P("New Ned"), P("Other Otto"), P("Pal Pam")
    ask = lambda p, name, tag, **m: p.rpc("guild_make", {"name": name, "tag": tag, "open": True, "banner": BANNER, **m})[1]
    age = lambda name, field, days: sql(f"UPDATE storage SET value = jsonb_set(value, '{{{field}}}', '{int(time.time()) - days * 86400}') WHERE collection='guild' AND value->>'name'='{name}'")
    names = lambda **f: [g["name"] for g in pal.rpc("guild_list", f)[1]["guilds"]]
    check("a new player can't make a guild, and is told why", "Finish 5 online matches" in ask(ned, "Spam One", "SPM").get("stop", "") and "Finish 5" in guild(ned)["stop"] and not names(search="Spam"))
    for i in range(4):
        won(ned, foe) if i % 2 else won(foe, ned)
    won(ned, foe, friendly=True), won(ned, foe, outcome="abandoned")
    check("friendly and abandoned matches don't count", "Finish 1 more online match to" in ask(ned, "Spam One", "SPM").get("stop", ""), guild(ned))
    won(ned, foe)
    check("after 5 matches they can", guild(ned)["stop"] == "" and ask(ned, "Quiet Quails", "QQ", kind=1, lang=2) == {})
    ned.rpc("guild_leave")
    check("one guild a week, leaving it doesn't help", "Next one in 7 days" in ask(ned, "Spam Two", "SPT").get("stop", "") and "one guild a week" in guild(ned)["stop"])
    sql(f"UPDATE storage SET value = jsonb_set(value, '{{at}}', '{int(time.time()) - 7 * 86400 - 5}') WHERE collection='guild_member' AND key='made' AND user_id='{ned.id}'")
    check("a week later they can again", ask(ned, "Quiet Quails", "QQ", kind=1, lang=2) == {})

    a, b, c = P("Filter Fee"), P("Filter Foe"), P("Filter Fum")
    make(a, "Chill Chaps", "CC", kind=0, lang=0), make(b, "New Nobles", "NN", False, kind=3, lang=2), make(c, "Wild Kinds", "WK", kind=99, lang="x")
    check("filters: type, language, both, join at once", names(kind=1) == ["Quiet Quails"] and sorted(names(lang=2)) == ["New Nobles", "Quiet Quails"] and names(kind=3, lang=2) == ["New Nobles"]
          and names(kind=1, lang=0) == [] and sorted(names(now=True)) == ["Chill Chaps", "Quiet Quails", "Wild Kinds"], names())
    check("filters work with a search, and nonsense is harmless", names(search="new", kind=3) == ["New Nobles"] and names(search="new", kind=1) == []
          and len(names(kind="' OR 1=1", lang={}, now="x")) == 4 and guild(c)["guild"]["kind"] == 0 and guild(c)["guild"]["lang"] == 0, names())
    b.rpc("guild_edit", {"name": "New Nobles", "tag": "NN", "open": True, "kind": 2, "lang": 1, "banner": BANNER})
    check("the leader can change the type", names(kind=2, lang=1, now=True) == ["New Nobles"])
    pal.rpc("guild_join", {"guild": gid(ned, "Chill Chaps")})
    check("bigger guilds come first", names()[0] == "Chill Chaps", names())
    age("Chill Chaps", "active", 8)
    first = names()
    age("Chill Chaps", "active", 15)
    check("not played this week: last. Quiet for two weeks: only found by name", first[-1] == "Chill Chaps" and "Chill Chaps" not in names() and names(search="chill") == ["Chill Chaps"], (first, names()))
    won(pal, foe)
    check("one match brings it back", names()[0] == "Chill Chaps")

    age("Quiet Quails", "alone", 15), age("New Nobles", "alone", 13), age("Chill Chaps", "alone", 15)
    n = server("cleanup", {})[1]["guilds"]
    check("a guild of one closes after two weeks, with a Mail; others stay", n == 1 and "Quiet Quails" not in names(search="quiet") and guild(ned)["state"] == "none"
          and "Your guild has closed" in ned.mail() and {"New Nobles", "Chill Chaps", "Wild Kinds"} <= set(names()), (n, names()))
    check("its name is free again", make(ned, "Quiet Quails", "QQ")[1] == {})


def guilds_test():
    lee, ola, max_, zed = P("Leader Lee"), P("Officer Ola"), P("Member Max"), P("Outsider Zed")
    code = [make(lee, n, t) for n, t in (("ab", "OWL"), ("Porn Owls", "OWL"), ("Night Owls", "KKK"), ("Night Owls", "owl"), ("Night Owls", "TOOLONG"), ("Night Owls", "12"), (5, "OWL"), ("Night Owls", None))]
    check("rude or malformed guild names and tags are refused", [c[0] for c in code] == [400] * 8 and why(code[2]) == 11 and guild(lee)["state"] == "none", code)
    check("a guild can be made", make(lee, "Night Owls", "OWL")[0] == 200 and guild(lee)["guild"] == {"name": "Night Owls", "tag": "OWL", "open": True, "banner": {**BANNER, "trim": 0}, "size": 1, "kind": 0, "lang": 0, "days": 0, "level": 1, "trophies": 0}, guild(lee))
    n, tg = make(zed, "night-owls", "ABC"), make(zed, "Day Owls", "0WL")
    check("names and tags have one owner, look-alikes too", (n[0], why(n), tg[0], why(tg)) == (409, 6, 409, 10), (n, tg))
    check("one guild each", make(lee, "Second Guild", "TWO")[0] == 403)
    owls = gid(zed, "Night Owls")
    check("search finds it, by tag too", owls and zed.rpc("guild_list", {"search": "ow"})[1]["guilds"][0]["id"] == owls and not zed.rpc("guild_list", {"search": "xyz%'"})[1]["guilds"])
    check("no account ID reaches a phone", lee.id not in json.dumps([zed.rpc("guild_list", {}), guild(lee)]))

    check("open: joining is immediate", ola.rpc("guild_join", {"guild": owls})[1] == {"state": "in"} and guild(ola)["guild"]["size"] == 2)
    check("only the leader changes the guild", ola.rpc("guild_edit", {"name": "Ola Owls", "tag": "OLA", "open": True, "banner": BANNER})[0] == 403)
    check("the leader can rename it and close it", lee.rpc("guild_edit", {"name": "Snow Owls", "tag": "SNO", "open": False, "banner": BANNER})[0] == 200 and gid(zed, "Snow Owls") == owls)
    check("the old name is free again", make(zed, "Night Owls", "OWL")[0] == 200 and zed.rpc("guild_leave")[0] == 200 and gid(zed, "Night Owls") is None)
    check("closed: joining asks", max_.rpc("guild_join", {"guild": owls})[1] == {"state": "asked"} and guild(max_)["state"] == "asked" and guild(ola)["asks"] == [])
    check("a member can't let people in, an officer can", act(ola, max_, "accept") == 403 and act(lee, ola, "promote") == 200 and act(ola, max_, "accept") == 200 and guild(max_)["state"] == "in" and "You're in!" in max_.mail())
    zed.rpc("guild_join", {"guild": owls})
    check("refused: told kindly, free to ask elsewhere", act(ola, zed, "refuse") == 200 and guild(zed)["state"] == "none" and "Your request to join a guild" in zed.mail())
    zed.rpc("guild_join", {"guild": owls})
    zed.rpc("guild_leave")
    check("a request can be taken back", guild(lee)["asks"] == [] and guild(zed)["state"] == "none")
    check("officers can't touch the leader or make officers", [act(ola, lee, w) for w in ("kick", "quiet", "demote")] + [act(ola, max_, w) for w in ("promote", "lead")] == [403] * 5)
    check("outsiders can't do anything", [zed.rpc(r, d)[0] for r, d in (("guild_act", {"m": "x", "what": "kick"}), ("chat_get", {}), ("chat_send", {"text": "hi"}), ("friendly_ask", {"m": "x"}))] == [404] * 4)

    zed.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})
    lee.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})
    tick = lambda p, d={}: json.loads(base64.urlsafe_b64decode((lambda b: b + "=" * (-len(b) % 4))(p.rpc("match_ticket", d)[1]["ticket"].split(".")[0])))
    check("the tag goes along to matches", tick(lee)["tag"] == "SNO" and tick(zed)["tag"] == "")

    for _ in range(3):
        won(max_, zed)
    won(ola, zed)
    won(ola, zed, friendly=True)
    old = won(ola, zed, ended=int(time.time()) - 8 * 86400)
    g = guild(max_)
    check("this week's online wins add up; old and friendly ones don't", (g["week"]["wins"], g["week"]["goal"]) == (4, 10) and [m["wins"] for m in g["members"] if m["name"] == "Member Max"] == [3], g)
    s = ola.rpc("stats_get")[1]
    check("friendly matches don't change anyone's totals", s["totals"]["all"]["wins"] == 2 and [m["friendly"] for m in s["recent"]].count(True) == 1, s)
    check("kicked: out, told, and the wins stay", act(ola, max_, "kick") == 200 and guild(max_)["state"] == "none" and "You're no longer in your guild" in max_.mail() and guild(lee)["week"]["wins"] == 4)

    lee.rpc("guild_edit", {"name": "Snow Owls", "tag": "SNO", "open": True, "banner": BANNER})
    sql(f"UPDATE storage SET value = jsonb_set(value, '{{members}}', (SELECT jsonb_agg(jsonb_build_object('id', gen_random_uuid(), 'm', lpad(i::text, 8, '0'), 'role', 0, 'joined', 1, 'quiet', 0)) FROM generate_series(1, 24) i) || (value->'members')) WHERE collection='guild' AND key='{owls}'")
    crowd = [P(f"Crowd {c}") for c in "abcdefgh"]
    with ThreadPoolExecutor(8) as ex:
        got = list(ex.map(lambda p: p.rpc("guild_join", {"guild": owls})[0], crowd))
    check("8 at once for the last 4 places: exactly 4 get in", sorted(got) == [200] * 4 + [429] * 4 and guild(lee)["guild"]["size"] == 30
          and sum(guild(p)["state"] == "in" for p in crowd) == 4, got)
    late = P("Late Lou")
    two = [P("Two A"), P("Two B")]
    make(two[0], "Guild A", "GA"), make(two[1], "Guild B", "GB")
    ids_ = [gid(late, "Guild A"), gid(late, "Guild B")]
    with ThreadPoolExecutor(2) as ex:
        got = list(ex.map(lambda i: late.rpc("guild_join", {"guild": i})[0], ids_))
    check("joining two at once: only one works", sorted(got) == [200, 403] and guild(two[0])["guild"]["size"] + guild(two[1])["guild"]["size"] == 3, got)
    sql(f"UPDATE storage SET value = jsonb_set(value, '{{members}}', (SELECT jsonb_agg(x) FROM jsonb_array_elements(value->'members') x WHERE x->>'joined' <> '1')) WHERE collection='guild' AND key='{owls}'")
    lee.rpc("guild_leave")
    check("the leader leaves: the officer takes over", next(m["name"] for m in guild(ola)["members"] if m["role"] == 2) == "Officer Ola" and "You now lead your guild" in ola.mail())

    # A reported guild name.
    for p in crowd[:3]:
        p.rpc("report_guild", {"guild": owls})
    rep = lambda: [x for x in server("reports_get", {})[1]["reports"] if x["kind"] == "guild"]
    check("three reports hide a guild's name, except from its leader", rep()[0]["hidden"] and gid(zed, "Snow Owls") is None and guild(ola)["guild"]["name"] == "Snow Owls"
          and next(guild(p) for p in crowd if guild(p)["state"] == "in")["guild"]["name"] == "" and "We're checking your guild's name" in ola.mail(), rep())
    server("report_decide", {"account": rep()[0]["account"], "key": rep()[0]["key"], "what": "fine"})
    crowd[4].rpc("report_guild", {"guild": owls})
    check("fine: it's back and can't be reported again", gid(zed, "Snow Owls") == owls and not rep() and "Your guild's name is fine" in ola.mail())
    ga = ids_[0]
    zed.rpc("report_guild", {"guild": ga})
    d = server("report_decide", {"account": rep()[0]["account"], "key": rep()[0]["key"], "what": "warn"})
    g = guild(two[0])["guild"]
    check("taken away: a name from us, no tag, leader told and warned", g["name"] == d[1]["name"] != "Guild A" and g["tag"] == "" and {"We changed your guild's name", "A warning about your guild's name"} <= set(two[0].mail()), (d, g))
    check("nobody can use it again", make(zed, "Guild A", "ZZ")[0] == 400 and make(zed, "Guild Z", "GA")[0] == 400)
    check("the leader picks a new one", two[0].rpc("guild_edit", {"name": "Better Name", "tag": "BN", "open": True, "banner": BANNER})[0] == 200 and guild(two[0])["guild"]["tag"] == "BN")
    for p in (two[0], late, two[1]):
        p.rpc("guild_leave")
    check("the last one out closes it, and its name is free", gid(zed, "Better Name") is None and make(zed, "Better Name", "BN")[0] == 200
          and sql(f"SELECT count(*) FROM storage WHERE collection='guild' AND key IN ('{ids_[0]}', '{ids_[1]}')") == "0")


def chat_test():
    ann, bob, cat, dan = (P(f"Chatty {n}") for n in ("Ann", "Bob", "Cat", "Dan"))
    make(ann, "Chat Guild", "CHT")
    for p in (bob, cat, dan):
        p.rpc("guild_join", {"guild": gid(p, "Chat Guild")})
    out = P("Nosy Ned")
    make(out, "Other Guild", "OTH")
    now = lambda p, t: p.rpc("chat_send", {"text": t})

    def say(p, t):  # at the pace the server allows
        r = now(p, t)
        if r[0] == 429:
            time.sleep(2.1)
            r = now(p, t)
        return r
    chat = lambda p: p.rpc("chat_get")[1]["chat"]
    texts = lambda p: [m["text"] for m in chat(p)]
    check("a message reaches the guild, and nobody else", say(ann, "  Hello   everyone! ") == (200, {}) and texts(bob) == ["Hello everyone!"] and texts(out) == [])
    check("quickly again: slow down", now(ann, "again")[0] == 429)
    bad = [say(ann, t)[0] for t in ("", "   ", "x" * 201, "you are a bitch", "f u c k", "look at www.example.org", "mail me@home", "call 555-123-4567", "\u202eabc", 5, None)]
    check("rude words, links, numbers to call and rubbish are refused", bad == [400] * 11, bad)
    news = bob.rpc("mail_get")[1]["guild"]
    check("the menu hears about it; your own don't count", news["last"] == chat(bob)[0]["id"] and ann.rpc("mail_get")[1]["guild"]["last"] == "", news)
    st = bob.rpc("chat_get")[1]["stamp"]
    check("nothing new: a short answer", bob.rpc("chat_get", {"stamp": st})[1] == {"same": True})
    say(bob, "I am the bad message"), say(cat, "that isn't nice")
    mid = chat(ann)[1]["id"] if chat(ann)[1]["text"].startswith("I am") else chat(ann)[0]["id"]
    check("no account IDs in chat", not any(p.id in json.dumps(chat(ann)) for p in (ann, bob, cat)))
    check("only the writer, or an officer, deletes", cat.rpc("chat_delete", {"id": mid})[0] == 403 and out.rpc("chat_delete", {"id": mid})[0] == 404)
    check("someone outside the guild can't report or read it", out.rpc("chat_report", {"id": mid})[0] == 404)
    cat.rpc("chat_report", {"id": mid}), cat.rpc("chat_report", {"id": mid}), bob.rpc("chat_report", {"id": mid})
    rep = lambda: [x for x in server("reports_get", {})[1]["reports"] if x["kind"] == "chat"]
    r = rep()[0]
    check("a report keeps the message and what was around it", len(rep()) == 1 and r["reports"] == 1 and r["text"] == "I am the bad message" and "Hello everyone!" in [a["text"] for a in r["around"]]
          and [a["it"] for a in r["around"]].count(True) == 1, r)
    ann.rpc("chat_report", {"id": mid}), dan.rpc("chat_report", {"id": mid})
    check("three reports hide it, except from its writer", "I am the bad message" not in texts(cat) and "I am the bad message" in texts(bob))
    check("deleting it doesn't delete the report", bob.rpc("chat_delete", {"id": mid})[0] == 200 and rep()[0]["text"] == "I am the bad message" and "I am the bad message" not in texts(bob))
    import review
    html = review.page([r], [], "t", "")
    check("the review page shows it with a next step", "A message by Chatty Bob" in html and "that isn&#x27;t nice" in html and "class='bad next' name=what value=warn" in html, html)
    server("report_decide", {"account": r["account"], "key": r["key"], "what": "mute7"})
    s = say(bob, "am I muted?")
    check("muted for 7 days: told why, can still read and play", "You can't write in guild chat until" in s[1].get("stop", "") and "You can't write in guild chat for a while" in bob.mail() and len(texts(bob)) > 0
          and bob.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})[0] == 200 and "ticket" in bob.rpc("match_ticket")[1], s)
    check("listed as suspended, and can be ended", [x["muted"][:5] for x in server("suspensions_get", {})[1]["players"]] == ["until"] and server("player_suspend", {"name": bob.name, "days": 0})[0] == 200 and say(bob, "thanks") == (200, {}))
    check("a warning about chat exists", server("player_suspend", {"name": bob.name, "days": 1, "about": "chat"})[0] == 200 and server("player_suspend", {"name": bob.name, "days": 0})[0] == 200 and server("player_warn", {"name": bob.name, "about": "chat"})[0] == 200)

    check("an officer mutes for a day", act(ann, cat, "quiet") == 200 and "stop" in say(cat, "hey")[1] and act(ann, cat, "unquiet") == 200 and say(cat, "back")[0] == 200)
    mid = chat(dan)[0]["id"]
    check("a block hides a player's messages from you only", dan.rpc("block_add", {"id": mid})[0] == 200 and "back" not in texts(dan) and "back" in texts(bob) and dan.rpc("block_add", {"m": "none"})[0] == 404)
    b = dan.rpc("blocks_get")[1]["blocks"]
    check("the list of blocked players undoes it", [x["name"] for x in b] == ["Chatty Cat"] and cat.id not in json.dumps(b) and dan.rpc("block_end", {"who": b[0]["who"]})[0] == 200 and "back" in texts(dan))

    # Deleting an account with all of this around it.
    dan.rpc("block_add", {"id": mid})
    m = next(x["m"] for x in guild(dan)["members"] if x["name"] == cat.name)
    dan.rpc("friendly_ask", {"m": m})
    cat.rpc("block_add", {"m": next(x["m"] for x in guild(cat)["members"] if x["name"] == dan.name)})
    cat.rpc("account_delete")
    left = sql(f"SELECT collection FROM storage x WHERE x::text LIKE '%{cat.id}%'")
    check("a deleted player leaves no messages, blocks, challenges or seat", not left and "back" not in texts(bob) and guild(ann)["guild"]["size"] == 3, left)
    sql("UPDATE storage SET create_time = now() - interval '31 days' WHERE collection IN ('chat', 'friendly')")
    n = server("cleanup", {})[1]
    check("chat goes after 30 days", n["chat"] >= 2 and n["friendly"] >= 0 and texts(bob) == [], n)


def tourney_test():
    clock = lambda to: server("tourney_clock", {"to": to})
    tg = lambda p: p.rpc("tourney_get")[1]
    seat = lambda p, w: p.rpc("match_ticket", {"tourney": w})
    body = lambda r: json.loads(base64.urlsafe_b64decode((lambda b: b + "=" * (-len(b) % 4))(r[1]["ticket"].split(".")[0])))

    def joust(a, b, weapons=(0, 0), outcome="p1", **more):
        return server("match_result", {"id": secrets.token_hex(16), "players": [a.id, b.id if b else ""], "weapons": weapons, "abilities": [0, 0], "outcome": outcome, "ticks": 1000,
                                       "left": [-1, -1], "ended": int(time.time()), "sim": 13, "hash": 5, "desyncs": 0, "tourney": True, "bot": b is None, **more})

    # Guild levels.
    ann, bob, cid = P("Tilt Ann"), P("Tilt Bob"), P("Tilt Cid")
    make(ann, "Red Lances", "RED"), make(bob, "Blue Shields", "BLU")
    red = gid(ann, "Red Lances")
    cid.rpc("guild_join", {"guild": red})
    lv = lambda p: (guild(p)["guild"]["level"], guild(p)["xp"]["have"], guild(p)["xp"]["need"])
    edit = lambda p, **b: p.rpc("guild_edit", {"name": "Red Lances", "tag": "RED", "open": True, "banner": {**BANNER, **b}})[0]
    check("a new guild is level 1", lv(ann) == (1, 0, 200), guild(ann))
    won(ann, bob), won(ann, cid), won(ann, bob, friendly=True)
    check("a win brings experience, not one against your own guild", lv(ann) == (1, 10, 200), guild(ann))
    xp = lambda n: sql(f"UPDATE storage SET value = jsonb_set(value, '{{xp}}', '{n}') WHERE collection='guild' AND key='{red}'")
    codes = [edit(ann, symbol=12), edit(ann, pattern=5), edit(ann, symbol=64), edit(ann, symbol=11)]
    xp(590)
    codes += [edit(ann, symbol=12), edit(ann, symbol=13), guild(ann)["guild"]["banner"]["trim"]]
    won(ann, bob)
    codes += [guild(ann)["guild"]["level"]]
    xp(2000)
    codes += [edit(ann, pattern=5), guild(ann)["guild"]["banner"]["trim"]]
    check("levels unlock banner parts, and only then", codes == [403, 403, 400, 200, 200, 403, 0, 3, 200, 1], codes)
    sql(f"UPDATE storage SET value = jsonb_set(value, '{{won}}', jsonb_set(value->'won', '{{xp}}', '1000')) WHERE collection='guild' AND key='{red}'")
    won(ann, bob)
    check("only so much experience from wins a week", lv(ann)[1] == 0, lv(ann))
    check("nobody can call their guild BOT", make(cid, "Real Humans", "BOT")[0] in (400, 403) and make(P("Bot Ted"), "Real Humans", "BOT")[0] == 400)

    # Signing up, and the groups.
    clock("sign")
    check("only officers and the leader sign up", cid.rpc("tourney_sign")[0] == 403 and not tg(ann)["signed"] and ann.rpc("tourney_sign")[0] == 200 and tg(cid)["signed"] and not tg(cid)["play"], tg(cid))
    more = [P(f"Lead {c}") for c in "abcdef"]
    for i, p in enumerate([bob] + more):
        if i:
            make(p, f"Rival Guild {'ABCDEF'[i - 1]}", f"R{'ABCDEF'[i - 1]}")
    for p in [bob] + more[:5]:
        p.rpc("tourney_sign")
    for p in (ann, bob, cid, *more):
        p.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})
    check("no Tourney match before Thursday", seat(ann, 0)[0] == 404)
    clock("play")
    with ThreadPoolExecutor(6) as ex:  # everyone looks the moment it starts
        see = list(ex.map(tg, [ann, bob] + more[:5]))
    check("7 guilds: a group of 4 and one of 3, the same for everyone", sorted(len(s["group"]) for s in see) == [3, 3, 3, 4, 4, 4, 4] and all(sum(g["me"] for g in s["group"]) == 1 for s in see), [len(s["group"]) for s in see])
    check("sign-up is over, and those who didn't sign up can't play", more[5].rpc("tourney_sign")[0] == 404 and seat(more[5], 0)[0] == 404 and not tg(more[5])["signed"])
    time.sleep(1.1)
    late = P("Late Lena")
    late.rpc("guild_join", {"guild": red})
    late.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})
    check("whoever joins now plays from the next one on", tg(late)["late"] and seat(late, 0)[0] == 404)
    t = body(seat(ann, 3))
    check("the ticket carries the weapon, the guild and the group", t["weapon"] == 3 and t["tourney"]["guild"] == red and re.fullmatch(r"\d+\.[01]", t["tourney"]["group"]) and t["cheer"], t)
    check("no made-up weapons", [seat(ann, w)[0] for w in (2, 7, "0", None, -1)] == [404] * 5)

    # Runs and points.
    had = tg(ann)
    joust(ann, bob, (0, 1)), joust(ann, bob, (0, 0))
    a, b = tg(ann), tg(bob)
    check("a win is 100, a loss 40; the same weapon twice doesn't count", had["runs"] == 2 and a["points"] == 100 and [x["w"] for x in a["run"]] == [0] and b["points"] == 80 and seat(ann, 0)[0] == 404, (a, b))
    joust(ann, bob, (1, 3), "draw"), joust(ann, bob, (3, 0))
    a = tg(ann)
    check("a full run; then the second one", a["runs"] == 1 and a["points"] == 0 if not a["run"] else a["points"] == 270 and a["runs"] == 1, a)
    joust(ann, None, (0, 1)), joust(ann, None, (1, 1), "p2"), joust(ann, bob, (3, 1), "p1", left=[500, -1])
    a = tg(ann)
    check("bots bring half, leaving nothing, and 2 runs are all for today", not a["open"] and a["points"] == 70 and a["runs"] == 0 and seat(ann, 0)[0] == 404 and [x["p"] for x in a["run"]] == [50, 20, 0], a)
    mine = lambda p: next(g for g in tg(p)["group"] if g["me"])
    check("the guild has the sum", mine(ann)["points"] == 340 and tg(cid)["players"] == [{"name": "Tilt Ann", "points": 340, "me": False}], tg(cid))
    s = ann.rpc("stats_get")[1]
    check("bot matches change no totals or weekly wins", sum(s["totals"]["all"].values()) == 5 + 1 + 8 and sum(m["bot"] for m in s["recent"]) == 2 and guild(ann)["week"]["wins"] == 8, (s["totals"], guild(ann)["week"]))
    clock("day")
    for w in (0, 1, 3):
        joust(cid, None, (w, 0))
    check("winning all three brings 100 more; new runs each day", tg(cid)["group"] and next(p for p in tg(cid)["players"] if p["me"])["points"] == 250 and tg(ann)["runs"] == 2 and tg(ann)["day"] == 2, tg(cid))
    joust(late, bob, (0, 0))
    check("a late member's match brings nothing", mine(ann)["points"] == 590)
    crew = [P(f"Crew {c}") for c in "abcde"]
    sql(f"""INSERT INTO storage (collection, key, user_id, value, version, read, write) SELECT 'tourney_run', r.key, u.id, jsonb_build_object('guild', '{red}', 'runs', jsonb_build_array(
        jsonb_build_object('day', 5, 'games', '[{{"w":0,"r":"wins","p":100}},{{"w":1,"r":"losses","p":0}}, {{"w":3,"r":"losses","p":0}}]'::jsonb), jsonb_build_object('day', 5, 'games', '[{{"w":0,"r":"draws","p":70}}]'::jsonb))), 'x', 0, 0
        FROM users u, (SELECT DISTINCT key FROM storage WHERE collection='tourney_run') r WHERE u.id IN ({",".join("'" + p.id + "'" for p in crew)})""")
    first = mine(ann)["points"]
    sql("UPDATE storage SET value = jsonb_set(value, '{runs}', (value->'runs') || (value->'runs')) WHERE collection='tourney_run' AND version='x'")
    check("only the 10 best runs of a day count", first == 590 + 5 * 100 + 5 * 70 and mine(ann)["points"] == 590 + 10 * 100, (first, mine(ann)["points"]))
    won(cid, bob)
    lee = guild(ann)["xp"]["have"]

    # The end.
    rivals = any(g["tag"] == "BLU" for g in tg(ann)["group"])  # the groups are drawn at random
    clock("end")
    with ThreadPoolExecutor(6) as ex:
        see = list(ex.map(guild, [ann, bob, cid] + more[:5]))
    g = see[0]
    last = tg(ann)["last"]
    check("paid out once: place, trophy, experience, a Mail to who played", last["place"] == 1 and last["points"] == 1590 and g["guild"]["trophies"] == 1 and g["xp"]["have"] == lee + 159 + 500
          and ann.mail().count("Your guild won its Grand Tourney!") == 1 and cid.mail().count("Your guild won its Grand Tourney!") == 1 and not late.mail(), (last, g["guild"], g["xp"], lee, ann.mail()))
    check("second place, or first in the other group; no points, no prize or Mail", see[1]["guild"]["trophies"] == (0 if rivals else 1) and len(bob.mail()) == 1 and not any(m.mail() or guild(m)["guild"]["trophies"] or guild(m)["xp"]["have"] for m in more[:5]), (rivals, see[1]["guild"], bob.mail()))
    server("cleanup", {})
    check("and never twice", guild(ann)["guild"]["trophies"] == 1 and len(ann.mail()) == 1 and not tg(ann)["signed"] and not tg(ann)["play"])
    check("a phone can't move the clock", ann.rpc("tourney_clock", {"to": "end"})[0] == 403)

    # Two real games, and a bot.
    more_ = (f"--matchserver=127.0.0.1:{B.MATCH_PORT}",)
    B.start_match("--short", "--botwait=3")
    for n, x in (("ta", "Ada"), ("tb", "Ben")):
        ready(phone(n, f"name:Tourney {x}", "sync")[-1]["user"])
    ui = lambda n, *s, **k: phone(n, *s, script="account_screens", more=more_, **k)
    with ThreadPoolExecutor(2) as ex:
        r = list(ex.map(lambda x: ui(x[0], "tutorial", "restart", "press:GUILD", "press:Make a guild", f"guildname:{x[1]}", "press:Make it!", "press:Grand Tourney: sign up!", "press:Sign up our guild", "see:Your guild is signed up", "press:Back",
                                     "see:Grand Tourney: signed up", "press:Level 1   0 / 200", "see:Chakram symbol", "press:Back"), (("ta", "Ada Team,ADA"), ("tb", "Ben Team,BEN"))))
    check("screens: sign up, levels", all(x["ok"] for x in r[0] + r[1]), [x for x in r[0] + r[1] if not x["ok"]])
    clock("play")
    with ThreadPoolExecutor(2) as ex:
        r = list(ex.map(lambda x: ui(x[0], "press:GUILD", "press:Grand Tourney: play now!", f"press:{x[1]}", "match", "result", "see:points for your guild", "press:Back to the Tourney", "see:Your run: ", sec=100), (("ta", "LANCE"), ("tb", "AXE"))))
    check("two rivals meet, each with the weapon they picked", all(x["ok"] for x in r[0] + r[1]) and r[0][3]["out"] == "[ADA] Tourney Ada|[BEN] Tourney Ben", [x for x in r[0] + r[1] if not x["ok"] or x["step"] == "match"])
    r = ui("ta", "press:GUILD", "press:Grand Tourney: play now!", "press:CHAKRAM", "match", "result", "see:points for your guild", "press:Back to the Tourney", "see:Your run: ", "press:Who", "see:Tourney Ada (you)", sec=100)
    check("nobody there: a bot that says so", all(x["ok"] for x in r) and "|[BOT] " in r[3]["out"], [x for x in r if not x["ok"] or x["step"] == "match"])
    wait_for(lambda: len(stats("ta")[1]["recent"]) >= 7, 10)
    s = stats("ta")[1]
    check("the bot match is kept as one, with the server and the phone agreeing", s and s["recent"][0]["bot"] and s["recent"][0]["weapon"] == 3 and not s["recent"][1]["bot"] and s["recent"][1]["weapon"] == 0
          and "DESYNC" not in match_log() and "ERROR" not in match_log(), s)
    x, y = (body(p.rpc("match_ticket", {}))["tourney"] for p in (ann, bob))
    check("an ordinary ticket has no seat", x is None and y is None)
    clock("real")
    check("back to the real week", not sql("SELECT key FROM storage WHERE collection LIKE 'tourney%'"))


def event_test():
    """The Event: calendar, queue, bot, and that its matches are saved with their rules. Uses tourney_test's match server."""
    calendar = lambda f: re.search(r"(?:EVENTS|ORDER) :?= (\[.*?\])", (B.ROOT / f).read_text(encoding="utf-8"))[1]
    order = json.loads(calendar("backend/fwso.js"))
    put = lambda id=None: server("event_set", {"id": id} if id else {})
    now = int(time.time())
    check("the phone and the server have the same calendar", order == json.loads(calendar("shared/events.gd")) and put()[1]["id"] == order[now // 172800 % 4]
          and abs(put()[1]["left"] - (172800 - now % 172800)) < 5, (order, put()))
    ada = P("Event Ada")
    check("only we can change it, and only to one that exists", ada.rpc("event_set", {"id": "moon"})[0] == 403 and put("golf")[0] == 400)
    ui = lambda n, *s: phone(n, *s, script="account_screens", more=(f"--matchserver=127.0.0.1:{B.MATCH_PORT}",), sec=100)
    with ThreadPoolExecutor(2) as ex:
        list(ex.map(lambda n: phone(n, f"name:Event {n}", "sync"), ("ea", "eb")))
    put("moon")
    ada.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})
    body = lambda args: json.loads(base64.urlsafe_b64decode((lambda b: b + "=" * (-len(b) % 4))(ada.rpc("match_ticket", args)[1]["ticket"].split(".")[0])))
    check("the ticket and the menu say which one is on", body({"event": True})["event"] == "moon" and body({})["event"] == "" and ada.rpc("mail_get")[1]["event"]["id"] == "moon")
    go = ("tutorial", "restart", "press:EVENT: MOON JOUST", "press:PLAY", "match", "result", "see:New opponent")
    with ThreadPoolExecutor(2) as ex:
        r = list(ex.map(lambda n: ui(n, *go), ("ea", "eb")))
    check("two players meet in the Event", all(x["ok"] for x in r[0] + r[1]) and "event moon" in match_log() and r[0][4]["out"] == "Event ea|Event eb", [x for x in r[0] + r[1] if not x["ok"] or x["step"] == "match"])
    wait_for(lambda: len(stats("ea")[1]["recent"]) >= 1, 10)
    one = stats("ea")[1]
    check("it counts, but not under a weapon", one["recent"][0]["event"] == "moon" and sum(one["totals"]["all"].values()) == 1 and one["totals"]["weapons"] == {}, one)
    put("lucky")
    r = ui("ea", "see:EVENT: LUCKY DIP", "press:All events and practice", "see:LUCKY DIP   on now", "press:Play LUCKY DIP online", "match", "result", "see:Play again")
    check("nobody there: a bot that says so", all(x["ok"] for x in r) and "|[BOT] " in r[4]["out"], [x for x in r if not x["ok"] or x["step"] == "match"])
    wait_for(lambda: len(stats("ea")[1]["recent"]) >= 2, 10)
    two = stats("ea")[1]
    m = two["recent"][0]
    check("Lucky Dip gives both the same weapon; a bot match changes no totals", m["event"] == "lucky" and m["bot"] and m["weapon"] == m["opponent_weapon"] and two["totals"] == one["totals"], two)
    for x, rule in ((one["recent"][0], '"gravity": 16'), (m, '"gravity": 38')):
        rec = PHONES / "rec.json"
        rec.write_text(sql(f"SELECT value FROM storage WHERE collection='recording' AND key='{x['match']}'"))
        kept = json.loads(sql(f"SELECT value FROM storage WHERE collection='match' AND key='{x['match']}'"))
        out = phone("ea", f"replay:{rec.as_posix()}")[0]["out"].split()
        check(f"the {kept['event']} recording has its rules and replays to the same end", rule in rec.read_text() and (int(out[1]), int(out[2])) == (kept["ticks"], kept["hash"]), (out, kept))
    check("no desyncs or errors", "DESYNC" not in match_log() and "ERROR" not in match_log(), match_log()[-600:])
    put()


def friendly_test():
    """Two real games: make a guild, join, chat, challenge, play. Then the refusals."""
    B.start_match("--short")
    more = (f"--matchserver=127.0.0.1:{B.MATCH_PORT}",)
    ready(phone("fa", "name:Friendly Fay", "sync")[-1]["user"])
    phone("fb", "name:Friendly Flo", "sync")
    ui = lambda n, *s, **k: phone(n, *s, script="account_screens", more=more, **k)
    a = ui("fa", "tutorial", "restart", "press:GUILD", "press:Make a guild", "guildname:x,Y", "press:Make it!", "see:Name: 3 to 20", "guildname:Test Pilots,tp", "press:Make it!",
           "see:Test Pilots", "write:hello from Fay", "press:Send", "see:hello from Fay", "write:what the fuck", "press:Send", "see:That can't be sent", "press:Members  1 / 30", "see:Friendly Fay (you)", "press:Back", "see:THIS WEEK'S GOAL")
    check("screens: make a guild, write, members", all(x["ok"] for x in a), [x for x in a if not x["ok"]])
    b = ui("fb", "tutorial", "restart", "press:GUILD", "see:Make a guild", "write:Test Pilots", "press:Search", "see:[TP] Test Pilots", "press:Join", "see:hello from Fay", "press:...", "press:Report message", "press:Sure?", "see:Reported", "press:Back",
           "press:SETTINGS", "press:Blocked players", "see:You haven't blocked anyone")
    check("screens: find a guild, join, read, report", all(x["ok"] for x in b), [x for x in b if not x["ok"]])
    with ThreadPoolExecutor(2) as ex:
        fb = ex.submit(ui, "fb", "see:QUICK MATCH", "see:Friendly Fay wants a friendly match!", "press:Play", "match", "result", sec=100)
        time.sleep(1)
        fa = ex.submit(ui, "fa", "press:GUILD", "press:Members  2 / 30", "press:Challenge", "match", "result", sec=100)
        a, b = fa.result(), fb.result()
    check("a challenge puts the two in a match, tags showing", all(x["ok"] for x in a + b) and a[3]["out"] == "[TP] Friendly Fay|[TP] Friendly Flo" and b[3]["out"] == "[TP] Friendly Flo|[TP] Friendly Fay",
          [x for x in a + b if not x["ok"] or x["step"] == "match"])
    s = lambda: stats("fa")[1]
    check("it's saved as friendly and changes no totals", wait_for(lambda: s()["recent"], 10) and s()["recent"][0]["friendly"] and sum(s()["totals"]["all"].values()) == 5, s())  # 5: from ready()
    with ThreadPoolExecutor(2) as ex:
        fb = ex.submit(ui, "fb", "see:Friendly Fay wants a friendly match!", "press:Not now", "press:GUILD", "see:Test Pilots", "press:SETTINGS", "press:Blocked players", "see:You haven't blocked anyone", sec=60)
        fa = ex.submit(ui, "fa", "press:GUILD", "press:Members  2 / 30", "press:Challenge", "see:Friendly Flo can't play right now", "press:Back", "see:QUICK MATCH")
        a, b = fa.result(), fb.result()
    check("saying no tells the other one", all(x["ok"] for x in a + b), [x for x in a + b if not x["ok"]])

    x, y, z = P("Room X"), P("Room Y"), P("Room Z")
    make(x, "Room Guild", "RM")
    for p in (y, z):
        p.rpc("guild_join", {"guild": gid(p, "Room Guild")})
    for p in (x, y, z):
        p.rpc("setup_save", {"look": {}, "arena": {}, "weapon": 0, "ability": 0})
    ask = lambda: x.rpc("friendly_ask", {"m": next(m["m"] for m in guild(x)["members"] if m["name"] == "Room Y")})[1]["room"]
    room = ask()
    codes = [p.rpc("match_ticket", {"room": r_})[0] for p, r_ in ((z, room), (y, "0" * 32), (x, room), (y, room))]
    check("only the two of them get a ticket for the room", codes == [404, 404, 200, 200], codes)
    room = ask()
    x.rpc("friendly_end", {"room": room})
    check("cancelled: the other can't enter", y.rpc("match_ticket", {"room": room})[0] == 404 and y.rpc("mail_get")[1]["guild"]["call"] is None)
    room = ask()
    sql("UPDATE storage SET value = jsonb_set(value, '{at}', '1000') WHERE collection='friendly'")
    check("no answer in two minutes counts as no", x.rpc("friendly_get", {"room": room})[1]["state"] == "no" and y.rpc("match_ticket", {"room": room})[0] == 404)
    y.rpc("block_add", {"m": next(m["m"] for m in guild(y)["members"] if m["name"] == "Room X")})
    ask()
    check("someone you blocked can't bother you with challenges", y.rpc("mail_get")[1]["guild"]["call"] is None)
    t = json.loads(base64.urlsafe_b64decode((lambda b: b + "=" * (-len(b) % 4))(y.rpc("match_ticket")[1]["ticket"].split(".")[0])))
    check("and the match server knows whose phrases to drop", t["mutes"] == [x.id.replace("-", "")[:12]], t["mutes"])


def delete_test():
    """An account with a name, setup, code and history, on two phones."""
    d = phone("d", "look:baby_dragon,1,2", "name:Sleepy Llama", "sync", "code")
    acct, code, name = d[-1]["user"], d[-1]["out"], d[-1]["name"]
    server("player_warn", {"name": name, "about": "name"})
    d2 = phone("d2", f"recover:{code}", "sync")
    other = phone("e", "name:Jolly Lynx", "sync")[1]["user"]
    now = int(time.time())

    def result(players, i):
        return {"id": secrets.token_hex(16), "players": players, "weapons": [1, 0], "abilities": [0, 0], "outcome": "p1", "ticks": 1000,
                "left": [-1, -1], "ended": now - 100 + i, "sim": 13, "hash": 5, "desyncs": 0}
    for i in range(9):
        server("match_result", result([acct, other], i))
    check("no reminder after 9 matches", [x["out"] for x in phone("d", "sync", "remind")] == ["true", "false"])
    server("match_result", result([other, acct], 9))
    check("no reminder for someone who has a code", phone("d", "sync", "remind")[1]["out"] == "false")
    check("one reminder for someone who hasn't, and only one", [x["out"] for x in phone("e", "sync", "remind", "remind")] == ["true", "true", "false"]
          and phone("e", "sync", "remind")[1]["out"] == "false")
    s = json.loads(phone("e", "stats")[0]["out"])
    check("recent matches show the opponent's name", len(s["recent"]) == 10 and s["recent"][0]["opponent"] == name and not s["recent"][0]["deleted"], s)

    check("a failed delete changes nothing", phone("d", "delete", url="http://127.0.0.1:9")[0]["out"] == "false" and phone("d", "sync")[0]["user"] == acct)
    old = d2[1]["id"]
    token = "Bearer " + sign_in(old)[1]["token"]
    time.sleep(1.1)  # Nakama only cancels sign-ins from before the second of the deletion
    gone = phone("d", "sync", "delete")[1]
    check("deleting clears the phone", gone["out"] == "true" and gone["ask_name"] and gone["setup"]["look"] == {} and gone["id"] != d[-1]["id"], gone)
    still = call("/v2/rpc/setup_get?unwrap", "{}", token)
    check("and signs other phones out", still[0] == 401, still)
    left = [t for t in sql("SELECT table_name FROM information_schema.tables WHERE table_schema = 'public'").split()
            if sql(f"SELECT count(*) FROM {t} x WHERE x::text LIKE '%{acct}%' OR x::text ILIKE '%{name}%' OR x::text ILIKE '%n.sieepyiiama%'") != "0"]
    check("nothing about them is left in any table", not left, left)
    s = json.loads(phone("e", "stats")[0]["out"])
    check("their opponent keeps the matches, with a deleted player", len(s["recent"]) == 10 and all(r["deleted"] and r["opponent"] == "" for r in s["recent"])
          and s["totals"]["all"]["wins"] == 1 and s["totals"]["all"]["losses"] == 9, s)
    late = result([other, acct], 11)
    check("a late result doesn't bring them back", server("match_result", late)[0] == 200
          and sql(f"SELECT count(*) FROM storage WHERE value::text LIKE '%{acct}%'") == "0")
    f = phone("f", f"recover:{code}")[0]
    check("their recovery code is dead", f["out"] == "wrong", f)
    b = phone("d2", "sync")[0]
    check("their other phone starts a new account", b["user"] not in ("", acct) and b["name"] == "Sleepy Llama", b)
    return [code]


def stranger_test():
    key = B.keys()["server_key"]
    dev = "ab" * 32
    check("wrong game key is refused", call("/v2/account/authenticate/device?create=true", json.dumps({"id": dev}), basic("defaultkey"))[0] == 401)
    s, r = sign_in(dev, "&username=RealName")
    c = claims(r["token"])
    check("a typed name sent at sign-in is dropped", s == 200 and c.get("usn") != "RealName" and "email" not in json.dumps(c), c)
    check("a short or odd ID is refused", sign_in("my-phone-0001")[0] == 400)
    me = "Bearer " + r["token"]

    # Every route in Nakama's API, except the ones the game uses.
    ok = {"/v2/account/authenticate/device", "/v2/session/logout", "/healthcheck"}
    opened = []
    proto = B.HOME / "dl" / "apigrpc.proto"
    if not proto.exists():
        urllib.request.urlretrieve("https://raw.githubusercontent.com/heroiclabs/nakama/v3.43.1/apigrpc/apigrpc.proto", proto)
    routes = re.findall(r'^\s+(get|post|put|delete|patch): "(/[^"]+)"', proto.read_text(encoding="utf-8"), re.M)
    for m, path in routes:
        if path in ok or "/rpc/" in path:
            continue
        p = re.sub(r"\{[^}]+\}", "11111111-1111-1111-1111-111111111111", path)
        code, body = call(p, "{}", basic(key) if "/authenticate" in p or "/session/refresh" in p else me, m.upper())
        if code != 403:
            opened.append((m, path, code, str(body)[:80]))
    check(f"every other Nakama feature is shut ({len(routes)} routes)", len(routes) > 50 and not any(x[2] < 400 for x in opened), opened)
    for x in opened:
        print("      not refused by our rule:", x)

    def save(d):
        return call("/v2/rpc/setup_save?unwrap", json.dumps(d), me)[0]
    good = {"look": {"mount": "baby_dragon"}, "arena": {}, "weapon": 1, "ability": 0}
    check("a normal setup saves", save(good) == 200)
    bad = [{**good, "look": {"mount": "My Name Is Bob"}}, {**good, "weapon": "1"}, {**good, "weapon": 99}, {**good, "look": []},
           {**good, "look": {"mount": {"a": 1}}}, {"look": {}}, [], {**good, "look": {f"s{chr(97 + i % 26)}{chr(97 + i // 26)}": "x" for i in range(40)}}]
    check("a made-up setup is refused", all(save(d) == 400 for d in bad), [save(d) for d in bad])
    save({**good, "note": "hello"})
    check("extra fields aren't stored", "note" not in str(call("/v2/rpc/setup_get?unwrap", "{}", me)[1]))
    check("game calls need a sign-in", call("/v2/rpc/setup_get?unwrap", "{}")[0] == 401)

    codes = [call("/v2/rpc/recovery_redeem?unwrap", json.dumps({"code": "AAAA-BBBB-CCCC-DDDD", "new_id": "cd" * 32}), me)[0] for _ in range(7)]
    check("guessing recovery codes gets locked", codes == [404] * 5 + [429] * 2, codes)


def sql(q):
    env = dict(os.environ, PGPASSWORD=B.keys()["db"])
    r = subprocess.run([str(B.PG / "psql.exe"), "-h", "127.0.0.1", "-p", str(B.PG_PORT), "-U", "postgres", "-d", "nakama", "-At", "-c", q],
                       capture_output=True, text=True, env=env)
    if r.returncode:
        sys.exit(r.stderr)
    return r.stdout.strip()


def server(rpc, d):
    return call(f"/v2/rpc/{rpc}?unwrap", json.dumps(d), basic(B.keys()["http_key"]))


def stats(name):
    r = phone(name, "stats")[0]
    return r["user"], json.loads(r["out"])


def player(name, *more):
    """The real game with a bot playing online, as phone `name`."""
    log = open(PHONES / f"{name}.log", "w", encoding="utf-8")
    return subprocess.Popen([B.GODOT, "--headless", "--path", str(B.ROOT), "--", f"--online=127.0.0.1:{B.MATCH_PORT}", "--bot", *more] + B.game_flags(),
                            env=dict(os.environ, APPDATA=str(PHONES / name)), stdout=log, stderr=log)


def match_log():
    return (B.DATA / "match.log").read_text(encoding="utf-8", errors="replace")


def wait_for(what, sec):
    end = time.time() + sec
    while time.time() < end:
        if what():
            return True
        time.sleep(0.25)
    return False


def matches_test():
    """Two matches at once: m1 v m2 plays to the end, q1 v q2 both quit. The account server dies in the
    middle, then the match server is killed too. Nothing may be lost."""
    B.start_match("--short")
    ups = [("m1", 1, 2), ("m2", 3, 0), ("q1", 0, 0), ("q2", 1, 1)]
    for n, w, a in ups:
        phone(n, f"look:baby_dragon,{w},{a}", f"name:Phoenix {n}", "sync")
    ps = {}
    for i, (n, _, _) in enumerate(ups):
        ps[n] = player(n)
        wait_for(lambda: match_log().count("waiting for") + match_log().count(" start:") >= i + 1, 15)
    check("two matches start with tickets", match_log().count(" start:") == 2, match_log()[-800:])
    time.sleep(3)
    B.kill("nakama", B.NAKAMA)
    for n in ("q1", "q2"):
        subprocess.run(["taskkill", "/F", "/T", "/PID", str(ps[n].pid)], capture_output=True)
    for n in ("m1", "m2"):
        try:
            ps[n].wait(60)
        except subprocess.TimeoutExpired:
            subprocess.run(["taskkill", "/F", "/T", "/PID", str(ps[n].pid)], capture_output=True)
    res = re.search(r"NETRESULT .*", (PHONES / "m1.log").read_text(encoding="utf-8"))
    check("the match plays on without the account server", res and "match=yes" in res[0] and "desync=none" in res[0], res)
    box = B.DATA / "outbox"
    wait_for(lambda: len(list(box.glob("*.json"))) == 2, 10)
    check("both results wait on disk", len(list(box.glob("*.json"))) == 2, list(box.iterdir()))
    saved = [json.loads(f.read_text()) for f in box.glob("*.json")]
    B.kill("match", B.Path(B.GODOT))
    B.start()
    B.start_match("--short")
    up = time.time()
    check("and arrive after both servers restart", wait_for(lambda: not list(box.glob("*.json")), 30))

    (u1, s1), (u2, s2), (_, sq) = stats("m1"), stats("m2"), stats("q1")
    end = re.search(r"match 1 end: (P1 wins|P2 wins|Draw) at tick (\d+) hash (\w+)", match_log())
    want = {"P1 wins": ("wins", "losses"), "P2 wins": ("losses", "wins"), "Draw": ("draws", "draws")}[end[1]]
    check("both players' totals are right", s1["totals"]["all"][want[0]] == 1 and s2["totals"]["all"][want[1]] == 1
          and sum(s1["totals"]["all"].values()) == 1 and sum(s2["totals"]["all"].values()) == 1, (end[1], s1, s2))
    check("counted under the weapon each saved", list(s1["totals"]["weapons"]) == ["1"] and list(s2["totals"]["weapons"]) == ["3"], (s1, s2))
    n1, n2 = phone("m1", "sync")[0]["name"], phone("m2", "sync")[0]["name"]
    check("recent matches name the opponent", n1 != n2 and s1["recent"][0]["opponent"] == n2 and s2["recent"][0]["opponent"] == n1, s1)
    seen = [re.search(r"NETRESULT .*", (PHONES / f"{n}.log").read_text(encoding="utf-8"))[0] for n in ("m1", "m2")]
    recs = [re.search(r"record=(\w+)", s) for s in seen]
    check("both players know which match to report", all(recs) and recs[0][1] == recs[1][1] in [d["id"] for d in saved], seen)
    check("and so did the match itself", f"vs={n2}" in seen[0].replace("_", " ") and f"vs={n1}" in seen[1].replace("_", " "), seen)
    check("a match both quit is kept as abandoned", sq["totals"]["all"] == {"wins": 0, "losses": 0, "draws": 0, "abandoned": 1} and sq["totals"]["left"] == 1, sq)

    done = next(d for d in saved if d["outcome"] != "abandoned")
    rec = PHONES / "rec.json"
    rec.write_text(sql(f"SELECT value FROM storage WHERE collection='recording' AND key='{done['id']}'"))
    r = phone("m1", f"replay:{rec.as_posix()}")[0]["out"].split()
    check("the recording replays to the same end", int(r[1]) == done["ticks"] and int(r[2]) == done["hash"] == int(end[3], 16), (r, done["hash"]))

    # Sending things twice, at the same time, or without the right key.
    with ThreadPoolExecutor(8) as ex:
        again = list(ex.map(lambda _: server("match_result", done), range(8)))
    check("a repeated result counts once", all(a == (200, {"repeated": True}) for a in again) and stats("m1")[1] == s1, again)
    new = [{**done, "id": secrets.token_hex(16), "outcome": "p1", "players": [u1, u2]} for _ in range(12)]
    with ThreadPoolExecutor(6) as ex:
        got = list(ex.map(lambda d: next((r for r in (server("match_result", d) for _ in range(20)) if r[0] == 200), None), new + new))
    t1, t2 = stats("m1")[1]["totals"]["all"], stats("m2")[1]["totals"]["all"]
    check("12 results at once, each sent twice: exactly 12 more", None not in got and t1["wins"] == s1["totals"]["all"]["wins"] + 12
          and t2["losses"] == s2["totals"]["all"]["losses"] + 12, (t1, t2))
    me = "Bearer " + sign_in("ef" * 32)[1]["token"]
    fake = "{}"
    codes = [call(f"/v2/rpc/{r}?unwrap", fake, a)[0] for r in ("match_result", "cleanup") for a in (me, basic(B.keys()["server_key"]), None)]
    check("a phone can't report a result", codes == [403, 401, 401] * 2, codes)
    bad = [{**done, "id": "x"}, {**done, "players": [u1, u1]}, {**done, "outcome": "p3"}, {**done, "ticks": -1}, {}, {**done, "players": ["Bob", u2]}]
    check("a malformed result is refused", all(server("match_result", b)[0] == 400 for b in bad), [server("match_result", b)[0] for b in bad])
    gone = {**done, "id": secrets.token_hex(16), "players": [u1, "12345678-1234-1234-1234-123456789012"]}
    check("a deleted opponent doesn't block the result", server("match_result", gone)[0] == 200)

    time.sleep(max(0, up + 8 - time.time()))  # the match server does its own clean-up 5 s after it starts
    old = lambda c, days: sql(f"UPDATE storage SET create_time = now() - interval '{days} days' WHERE collection='{c}' AND key LIKE '%{done['id']}'")
    old("recording", 31), old("match", 89), old("history", 91)
    n = server("cleanup", {})[1]
    check("old data is dropped on time", n == {"match": 0, "history": 2, "recording": 1, "mail": 0, "chat": 0, "friendly": 0, "guilds": 0, "tourney": 0, "tourney_run": 0}, n)


def tickets_test():
    port = B.MATCH_PORT
    t = phone("m1", "sync", "ticket", "ticket")
    good, spare = t[1]["out"], t[2]["out"]
    key = B.keys()["ticket"].encode()

    def forge(k=key, **ch):
        body = good.split(".")[0]
        d = {**json.loads(base64.urlsafe_b64decode(body + "=" * (-len(body) % 4))), "id": secrets.token_hex(16), **ch}
        b = base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("=")
        return b + "." + hmac.new(k, b.encode(), hashlib.sha256).hexdigest()
    now = int(time.time())
    swapped = forge(k=b"0" * 64)
    tries = {"a good ticket": good, "used again": good, "someone else's signature": swapped, "changed contents": swapped.split(".")[0] + "." + spare.split(".")[1],
             "expired": forge(made=now - 70, until=now - 10), "from before a restart": forge(made=now - 3600), "no ticket": "", "rubbish": "abc.def"}
    r = phone("stranger", *[f"join:{port},{v}" for v in tries.values()])
    for (name, _), o in zip(tries.items(), r):
        want = "waiting" if name == "a good ticket" else "sign-in failed"
        check(f"ticket: {name} -> {'let in' if want == 'waiting' else 'refused'}", o["out"].startswith(want), o["out"])
    tw = phone("m1", f"twice:{port}")[0]["out"]
    check("one account can't queue against itself", tw == "waiting|this account joined from somewhere else", tw)


def stopped_test():
    """Someone suspended while playing gets no more rematches."""
    count = lambda what: match_log().count(what)
    before, ends = count(" start:"), count(" end:")
    ps = [player(n, "--rematches=9") for n in ("m1", "m2")]
    check("a match with rematches starts", wait_for(lambda: match_log().count(" start:") > before, 15))
    server("player_suspend", {"name": "Phoenix m1", "days": 1, "about": "cheating"})
    played = lambda: count(" start:") - before
    wait_for(lambda: count(" end:") - ends >= 1, 40)
    time.sleep(4)
    if played() == 2:  # the rematch asked for in the same instant may still start
        wait_for(lambda: count(" end:") - ends >= 2, 40)
        time.sleep(4)
    n = played()
    check("suspended during a match: at most the one already asked for follows", 1 <= n <= 2 and count(" end:") - ends == n, (n, match_log()[-600:]))
    for p in ps:
        subprocess.run(["taskkill", "/F", "/T", "/PID", str(p.pid)], capture_output=True)


def all_parts():
    ps = [subprocess.Popen([sys.executable, __file__, p], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8")
          for p in PARTS]
    with ThreadPoolExecutor(len(PARTS)) as ex:
        outs = list(ex.map(lambda p: p.communicate()[0], ps))
    print("\n".join(outs))
    ok = all(p.returncode == 0 for p in ps)
    print("ALL:", "PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)


def main():
    B.reset()
    shutil.rmtree(PHONES, ignore_errors=True)
    B.start()
    try:
        codes = []
        if PART == "accounts":
            acct, codes = phones_test()
            stranger_test()
            suspensions_test()
            B.stop()
            B.start()
            check("accounts survive a server restart", phone("c", "sync")[0]["user"] == acct)
        elif PART == "names":
            screens_test()
            names_test()
            mail_test()
            reports_test()
            codes = delete_test()
        elif PART == "tourney":
            tourney_test()
            event_test()
        elif PART == "guilds":
            spam_test()
            guilds_test()
            chat_test()
            friendly_test()
        else:
            matches_test()
            tickets_test()
            stopped_test()
        log = "".join(f.read_text(encoding="utf-8", errors="replace") for f in B.DATA.iterdir() if f.suffix in (".log", ".out"))
        secret = [s for s in set(ids) | set(codes) | {c.replace("-", "") for c in codes} if s in log]
        check("logs hold no IDs or recovery codes", len(ids) > 10 and not secret, len(secret))
        addr = [l for l in log.splitlines() if re.search(r"client_?ip|remote_?addr", l, re.I)]
        check("logs hold no player addresses", not addr, addr[:2])
        if PART == "matches":
            check("nor does the match server's, or any names", "127.0.0.1" not in match_log() and "Bob" not in match_log() and "Phoenix" not in match_log())
            errs = [l for l in match_log().splitlines() if "ERROR" in l]
            check("the match server had no errors", not errs, errs[:3])
    finally:
        B.stop()
    print("RESULT", PART + ":", "FAIL" if fails else "PASS")
    sys.exit(1 if fails else 0)


main() if PART else all_parts()
