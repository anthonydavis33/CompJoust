"""Test the account server end to end: python tools/backend_test.py  (about a minute)

Runs two halves at once (accounts, matches), each on a throwaway copy of the servers (own database
and ports, wiped first). Phones are real headless copies of the game with their own save folders.
Then it tries what a cheater or a stranger might try. Stops the servers at the end.
One half: python tools/backend_test.py accounts|matches
"""
import base64, hashlib, hmac, json, os, re, secrets, shutil, subprocess, sys, time, urllib.error, urllib.request
from concurrent.futures import ThreadPoolExecutor
PART = next((a for a in sys.argv[1:] if a in ("accounts", "matches")), "")
sys.argv.append("--test2" if PART == "matches" else "--test")
import backend as B

PHONES = B.HOME / f"phones_{PART}"
fails = 0
ids = []


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else f"   {extra}"), flush=True)


def phone(name, *steps, url=None):
    """Run the game as phone `name`; returns what it reported after each step."""
    env = dict(os.environ, APPDATA=str(PHONES / name))
    (PHONES / name).mkdir(parents=True, exist_ok=True)
    k = B.keys()["server_key"]
    r = subprocess.run([B.GODOT, "--headless", "--path", str(B.ROOT), "-s", "res://tests/account_phone.gd", "--",
                        f"--account={url or B.URL}", f"--accountkey={k}"] + [f"do={s}" for s in steps],
                       capture_output=True, text=True, encoding="utf-8", env=env, timeout=60)
    out = [json.loads(l[6:]) for l in r.stdout.splitlines() if l.startswith("PHONE ")]
    if len(out) != len(steps) or "SCRIPT ERROR" in r.stderr:
        sys.exit(f"phone {name} broke\n{r.stdout[-2000:]}\n{r.stderr[-2000:]}")
    ids.extend(o["id"] for o in out)
    return out


def call(path, body="{}", auth=None, method="POST"):
    req = urllib.request.Request(B.URL + path, data=None if method in ("GET", "DELETE") else body.encode(), method=method,
                                 headers={"Content-Type": "application/json", **({"Authorization": auth} if auth else {})})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors="replace")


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

    new = phone("a", "code")[0]["out"]
    c = phone("c", "sync", f"recover:{code}", f"recover:{new}", "sync")
    check("a replaced code no longer works", c[1]["out"] == "wrong" and c[1]["user"] != acct, c[1])
    check("the new one does", c[2]["out"] == "ok" and c[3]["user"] == acct, c[2:])
    return acct, [code, new]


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


def player(name):
    """The real game with a bot playing online, as phone `name`."""
    log = open(PHONES / f"{name}.log", "w", encoding="utf-8")
    return subprocess.Popen([B.GODOT, "--headless", "--path", str(B.ROOT), "--", f"--online=127.0.0.1:{B.MATCH_PORT}", "--bot"] + B.game_flags(),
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
        phone(n, f"look:baby_dragon,{w},{a}")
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
    check("and arrive after both servers restart", wait_for(lambda: not list(box.glob("*.json")), 30))

    (u1, s1), (u2, s2), (_, sq) = stats("m1"), stats("m2"), stats("q1")
    end = re.search(r"match 1 end: (P1 wins|P2 wins|Draw) at tick (\d+) hash (\w+)", match_log())
    want = {"P1 wins": ("wins", "losses"), "P2 wins": ("losses", "wins"), "Draw": ("draws", "draws")}[end[1]]
    check("both players' totals are right", s1["totals"]["all"][want[0]] == 1 and s2["totals"]["all"][want[1]] == 1
          and sum(s1["totals"]["all"].values()) == 1 and sum(s2["totals"]["all"].values()) == 1, (end[1], s1, s2))
    check("counted under the weapon each saved", list(s1["totals"]["weapons"]) == ["1"] and list(s2["totals"]["weapons"]) == ["3"], (s1, s2))
    check("recent matches name the opponent's account", s1["recent"][0]["opponent"] == u2 and s2["recent"][0]["opponent"] == u1, s1)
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

    old = lambda c, days: sql(f"UPDATE storage SET create_time = now() - interval '{days} days' WHERE collection='{c}' AND key LIKE '%{done['id']}'")
    old("recording", 31), old("match", 89), old("history", 91)
    n = server("cleanup", {})[1]
    check("old data is dropped on time", n == {"match": 0, "history": 2, "recording": 1}, n)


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


def both():
    ps = [subprocess.Popen([sys.executable, __file__, p], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8")
          for p in ("accounts", "matches")]
    with ThreadPoolExecutor(2) as ex:
        outs = list(ex.map(lambda p: p.communicate()[0], ps))
    print("\n".join(outs))
    ok = all(p.returncode == 0 for p in ps)
    print("BOTH:", "PASS" if ok else "FAIL")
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
            B.stop()
            B.start()
            check("accounts survive a server restart", phone("c", "sync")[0]["user"] == acct)
        else:
            matches_test()
            tickets_test()
        log = "".join(f.read_text(encoding="utf-8", errors="replace") for f in B.DATA.iterdir() if f.suffix in (".log", ".out"))
        secret = [s for s in set(ids) | set(codes) | {c.replace("-", "") for c in codes} if s in log]
        check("logs hold no IDs or recovery codes", len(ids) > 10 and not secret, len(secret))
        addr = [l for l in log.splitlines() if re.search(r"client_?ip|remote_?addr", l, re.I)]
        check("logs hold no player addresses", not addr, addr[:2])
        if PART == "matches":
            check("nor does the match server's, or any names", "127.0.0.1" not in match_log() and "Bob" not in match_log())
            errs = [l for l in match_log().splitlines() if "ERROR" in l]
            check("the match server had no errors", not errs, errs[:3])
    finally:
        B.stop()
    print("RESULT", PART + ":", "FAIL" if fails else "PASS")
    sys.exit(1 if fails else 0)


main() if PART else both()
