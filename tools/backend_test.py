"""Test the account server end to end: python tools/backend_test.py  (about a minute)

Starts a throwaway copy (own database and ports, wiped first), plays several phones against it,
each a real headless copy of the game with its own save folder, then tries what a cheater
or a stranger might try. Stops the server at the end.
"""
import base64, json, os, re, shutil, subprocess, sys, urllib.error, urllib.request
if "--test" not in sys.argv:
    sys.argv.append("--test")
import backend as B

PHONES = B.HOME / "phones"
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


def main():
    B.reset()
    shutil.rmtree(PHONES, ignore_errors=True)
    B.start()
    try:
        acct, codes = phones_test()
        stranger_test()
        B.stop()
        B.start()
        check("accounts survive a server restart", phone("c", "sync")[0]["user"] == acct)
        log = "".join((B.DATA / f).read_text(encoding="utf-8", errors="replace") for f in ("nakama.log", "nakama.out", "pg.log"))
        secret = [s for s in set(ids) | set(codes) | {c.replace("-", "") for c in codes} if s in log]
        check("logs hold no IDs or recovery codes", len(ids) > 10 and not secret, len(secret))
        addr = [l for l in log.splitlines() if re.search(r"client_?ip|remote_?addr", l, re.I)]
        check("logs hold no player addresses", not addr, addr[:2])
    finally:
        B.stop()
    print("RESULT:", "FAIL" if fails else "PASS")
    sys.exit(1 if fails else 0)


main()
