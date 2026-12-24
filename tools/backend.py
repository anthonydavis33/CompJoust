"""Run the account server (Nakama + PostgreSQL) and a match server on this PC, for development only.

  python tools/backend.py install    download both programs into build/backend (about 390 MB)
  python tools/backend.py start      start all three (the first start creates the database and random keys)
  python tools/backend.py stop
  python tools/backend.py status
  python tools/backend.py play       start them, then the game signed in to them
  python tools/backend.py play two   the same with a second window: another player with its own save folder
  python tools/backend.py phone      start them for the phone on USB (an installed debug build); "phone off" undoes it
  python tools/backend.py remove-name "Bad Name"   take a typed name away for good; its owner gets a made-up one and a Mail
  python tools/backend.py review     open the page with reported names, guilds and messages, and suspended players
  python tools/backend.py warn "Name" name|cheating|trading|chat|guild   send that player a ready-made warning by Mail
  python tools/backend.py suspend "Name" 7 cheating|trading|chat   no online play (chat: no writing in guild chat) for 7 days, or "forever"
  python tools/backend.py unsuspend "Name"   end it early
  python tools/backend.py tourney sign|play|day|end   move the Grand Tourney's clock ahead: sign-up, first day, next day,
                                     results. "tourney real" goes back to the real week and forgets what was played
  python tools/backend.py event onehit|lava|moon|lucky   play that event now; "event real" goes back to the calendar
  python tools/backend.py reset      delete the local accounts (asks first)

Add --test (or --test2 to --test5) for a throwaway copy on other ports (tools/backend_test.py uses it).
Programs live in build/backend (not in git); see README "Account server". Both listen on
127.0.0.1 only, so nothing outside this PC can reach them. The match server is open to your Wi-Fi,
but lets in only players signed in to this account server.
"""
import base64, hashlib, json, os, re, secrets, shutil, socket, subprocess, sys, tarfile, time, urllib.error, urllib.request, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOME = ROOT / "build" / "backend"
PG = HOME / "pg" / "pgsql" / "bin"
NAKAMA = HOME / "nakama" / "nakama.exe"
TEST = next((a for a in ("--test", "--test2", "--test3", "--test4", "--test5") if a in sys.argv), "")
DATA = HOME / {"": "data", "--test": "data_test", "--test2": "data_test2", "--test3": "data_test3", "--test4": "data_test4", "--test5": "data_test5"}[TEST]
OFFSET = {"": 0, "--test": 100, "--test2": 200, "--test3": 300, "--test4": 400, "--test5": 500}[TEST]
PG_PORT, API_PORT, CONSOLE_PORT, MATCH_PORT = 55432 + OFFSET, 7350 + OFFSET, 7360 + OFFSET, 7777 + OFFSET
URL = f"http://127.0.0.1:{API_PORT}"
GODOT = os.environ.get("GODOT", r"C:\Users\antho\Documents\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe")
QUIET = subprocess.CREATE_NO_WINDOW | subprocess.CREATE_NEW_PROCESS_GROUP


DOWNLOADS = {  # exact versions with their published sha256
    "nakama.tgz": ("https://github.com/heroiclabs/nakama/releases/download/v3.43.1/nakama-3.43.1-windows-amd64.tar.gz",
                   "64efbbd93c26115603305d8c47965cdef3f749bbe2dfabf7d8ed4c1985e39899"),
    "pg.zip": ("https://get.enterprisedb.com/postgresql/postgresql-17.12-4-windows-x64-binaries.zip",
               "a8cc32b7b87f849fe02f53a07a08f5f3fea1941bd607d347f1454e0502806a08"),
}


def install():
    dl = HOME / "dl"
    dl.mkdir(parents=True, exist_ok=True)
    (HOME / ".gdignore").touch()  # or Godot imports PostgreSQL's files and ships them in the app
    for name, (url, want) in DOWNLOADS.items():
        f = dl / name
        if not f.exists():
            print("downloading", url)
            urllib.request.urlretrieve(url, f)
        with open(f, "rb") as h:
            if hashlib.file_digest(h, "sha256").hexdigest() != want:
                sys.exit(f"{f} does not match its published checksum. Delete it and try again.")
    if not NAKAMA.exists():
        with tarfile.open(dl / "nakama.tgz") as t:
            t.extractall(HOME / "nakama", filter="data")
    if not PG.exists():
        with zipfile.ZipFile(dl / "pg.zip") as z:
            z.extractall(HOME / "pg", [n for n in z.namelist() if n.startswith(("pgsql/bin/", "pgsql/lib/", "pgsql/share/"))])
    print("installed in", HOME)


def keys() -> dict:
    """Random keys, made once per database. Never Nakama's well-known defaults, never in git."""
    f = DATA / "keys.json"
    names = ["db", "server_key", "http_key", "session", "refresh", "console", "console_signing", "mfa", "ticket"]
    k = json.loads(f.read_text(encoding="utf-8")) if f.exists() else {}
    if any(n not in k for n in names):
        DATA.mkdir(parents=True, exist_ok=True)
        k = {n: k.get(n) or secrets.token_hex(32 if n == "ticket" else 16) for n in names}
        f.write_text(json.dumps(k), encoding="utf-8")
    return k


def run(*cmd, **kw):
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, creationflags=subprocess.CREATE_NO_WINDOW, **kw)
    if r.returncode != 0:
        sys.exit(f"FAILED: {Path(str(cmd[0])).name} {cmd[1] if len(cmd) > 1 else ''}\n{r.stdout[-1500:]}{r.stderr[-1500:]}")
    return r.stdout


def pg_up() -> bool:
    return (DATA / "pg").exists() and subprocess.run(
        [str(PG / "pg_ctl.exe"), "-D", str(DATA / "pg"), "status"], capture_output=True).returncode == 0


def our_pid(name: str, program: Path) -> int:
    """The process id of the server we started, or 0. Checks the program's path, in case the id was reused."""
    f = DATA / f"{name}.pid"
    if not f.exists():
        return 0
    pid = int(f.read_text())
    out = subprocess.run(["powershell", "-NoProfile", "-Command", f"(Get-Process -Id {pid} -ErrorAction SilentlyContinue).Path"],
                         capture_output=True, text=True).stdout.strip()
    return pid if out and Path(out) == program else 0


def nakama_pid() -> int:
    return our_pid("nakama", NAKAMA)


def kill(name: str, program: Path):
    pid = our_pid(name, program)
    if pid:
        subprocess.run(["taskkill", "/F", "/T", "/PID", str(pid)], capture_output=True)
    (DATA / f"{name}.pid").unlink(missing_ok=True)


def healthy() -> bool:
    try:
        return urllib.request.urlopen(URL + "/healthcheck", timeout=2).status == 200
    except OSError:
        return False


def start():
    if not NAKAMA.exists() or not PG.exists():
        sys.exit("Nakama or PostgreSQL is missing. Run: python tools/backend.py install")
    k = keys()
    if not (DATA / "pg").exists():
        pw = DATA / "pw.tmp"
        pw.write_text(k["db"])
        run(PG / "initdb.exe", "-D", DATA / "pg", "-U", "postgres", "-A", "scram-sha-256", f"--pwfile={pw}", "-E", "UTF8", "--no-locale")
        pw.unlink()
    if not pg_up():
        # Not run(): the database keeps the output pipes open, which would hang us.
        r = subprocess.run([str(PG / "pg_ctl.exe"), "-D", str(DATA / "pg"), "-w", "-l", str(DATA / "pg.log"),
                            "-o", f"-p {PG_PORT} -c listen_addresses=127.0.0.1", "start"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=QUIET)
        if r.returncode != 0:
            sys.exit(f"PostgreSQL did not start. See {DATA / 'pg.log'}")
    if not nakama_pid():
        with socket.socket() as s:
            if s.connect_ex(("127.0.0.1", API_PORT)) == 0:
                sys.exit(f"Port {API_PORT} is used by another program.")
        conf = {
            "name": "fwso", "data_dir": str(DATA), "shutdown_grace_sec": 0,
            "logger": {"level": "info", "file": str(DATA / "nakama.log"), "stdout": False},
            "database": {"address": [f"postgres:{k['db']}@127.0.0.1:{PG_PORT}/nakama"]},
            "runtime": {"path": str(ROOT / "backend"), "js_entrypoint": "fwso.js", "http_key": k["http_key"],
                        "env": [f"ticket_key={k['ticket']}"]},
            "socket": {"address": "127.0.0.1", "port": API_PORT, "server_key": k["server_key"], "max_request_size_bytes": 65536},
            "session": {"encryption_key": k["session"], "refresh_encryption_key": k["refresh"], "token_expiry_sec": 3600},
            "console": {"address": "127.0.0.1", "port": CONSOLE_PORT, "username": "admin", "password": k["console"],
                        "signing_key": k["console_signing"], "mfa": {"storage_encryption_key": k["mfa"]}},
        }
        cfg = DATA / "nakama.yml"
        cfg.write_text(json.dumps(conf, indent=1), encoding="utf-8")  # JSON is valid YAML
        run(NAKAMA, "migrate", "up", "--config", cfg)
        out = open(DATA / "nakama.out", "w")
        p = subprocess.Popen([str(NAKAMA), "--config", str(cfg)], stdin=subprocess.DEVNULL, stdout=out, stderr=out, creationflags=QUIET)
        (DATA / "nakama.pid").write_text(str(p.pid))
        for _ in range(60):
            if healthy() or p.poll() is not None:
                break
            time.sleep(0.5)
    if not healthy():
        sys.exit(f"Nakama did not start. See {DATA / 'nakama.log'} and nakama.out")
    print(f"account server running: {URL}   admin page: http://127.0.0.1:{CONSOLE_PORT} (user admin, password in {DATA / 'keys.json'})")


def start_match(*extra):
    """The match server, checking tickets and reporting results to the account server."""
    if our_pid("match", Path(GODOT)):
        return
    k = keys()
    conf = DATA / "match_server.json"  # a file, because other programs can read a command line
    conf.write_text(json.dumps({"url": URL, "http_key": k["http_key"], "ticket_key": k["ticket"],
                                "outbox": (DATA / "outbox").as_posix()}), encoding="utf-8")
    out = open(DATA / "match.log", "a", encoding="utf-8")
    p = subprocess.Popen([GODOT, "--headless", "--path", str(ROOT), "--", "--server", f"--port={MATCH_PORT}", "--no-beacon",
                          f"--accounts={conf.as_posix()}", *extra], stdin=subprocess.DEVNULL, stdout=out, stderr=out, creationflags=QUIET)
    (DATA / "match.pid").write_text(str(p.pid))


def stop():
    kill("match", Path(GODOT))
    kill("nakama", NAKAMA)
    if pg_up():
        run(PG / "pg_ctl.exe", "-D", DATA / "pg", "-m", "fast", "-w", "stop")
    print("stopped")


def reset():
    if not TEST and input(f"Delete every account in {DATA}? Type yes: ") != "yes":
        sys.exit("kept")
    stop()
    if DATA.exists():
        shutil.rmtree(DATA)


def game_flags() -> list:
    return [f"--account={URL}", f"--accountkey={keys()['server_key']}", f"--matchserver=127.0.0.1:{MATCH_PORT}"]


def phone(on: bool):
    """The phone reaches the account server through the USB cable (adb), so nothing is opened on the Wi-Fi,
    and the match server over Wi-Fi like any LAN game. The game reads its flags from a file in its own folder."""
    sdk = os.environ.get("ANDROID_HOME") or os.path.join(os.environ["LOCALAPPDATA"], "Android", "Sdk")
    adb = [os.path.join(sdk, "platform-tools", "adb.exe")]
    if not re.search(r"\tdevice$", run(*adb, "devices"), re.M):
        sys.exit("No phone found. Plug it in, unlock it and check that USB debugging is on.")
    pkg = ["shell", "run-as", "com.compjoust.prototype"]
    run(*adb, "shell", "am", "force-stop", pkg[2])
    if not on:
        run(*adb, *pkg, "rm", "-f", "files/dev_args.txt")
        subprocess.run(adb + ["reverse", "--remove", f"tcp:{API_PORT}"], capture_output=True)
        print("the phone is back to playing without an account")
        return
    start()
    start_match()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect(("192.0.2.1", 9))  # sends nothing: it only asks Windows which address it would use
        lan = s.getsockname()[0]
    run(*adb, "reverse", f"tcp:{API_PORT}", f"tcp:{API_PORT}")
    flags = "\n".join(game_flags()[:2] + [f"--matchserver={lan}:{MATCH_PORT}"])
    run(*adb, *pkg, "sh", "-c", "'cat > files/dev_args.txt'", input=flags)
    print(f"ready: open the game on the phone (cable in, same Wi-Fi as this PC, {lan}). Undo: python tools/backend.py phone off")


def words(n: int) -> list:
    """The n words after the command."""
    w = [a for a in sys.argv[1:] if not a.startswith("--")][1:]
    if len(w) != n:
        sys.exit(__doc__)
    return w


def ask_server(rpc: str, d: dict) -> dict:
    """One of the account server's calls that phones can't make."""
    req = urllib.request.Request(f"{URL}/v2/rpc/{rpc}?unwrap", data=json.dumps(d).encode(),
                                 headers={"Authorization": "Basic " + base64.b64encode((keys()["http_key"] + ":").encode()).decode()})
    try:
        return json.loads(urllib.request.urlopen(req, timeout=10).read())
    except urllib.error.HTTPError as e:
        sys.exit("failed: " + str(json.loads(e.read()).get("message", e.code)))
    except OSError:
        sys.exit("The account server isn't running. Run: python tools/backend.py start")


if __name__ == "__main__":
    cmd = next((a for a in sys.argv[1:] if not a.startswith("--")), "")
    if cmd == "install":
        install()
    elif cmd == "start":
        start()
        start_match()
    elif cmd == "stop":
        stop()
    elif cmd == "status":
        print("database", "up" if pg_up() else "down", "| account server", "up" if healthy() else "down",
              "| match server", "up" if our_pid("match", Path(GODOT)) else "down")
        if healthy():
            print("reports to review:", len(ask_server("reports_get", {})["reports"]))
    elif cmd == "reset":
        reset()
    elif cmd == "remove-name":  # its owner gets a made-up one and a Mail, and nobody can take the old one again
        print("removed. They are now called", ask_server("name_remove", {"name": words(1)[0]})["name"])
    elif cmd == "warn":
        name, about = words(2)
        ask_server("player_warn", {"name": name, "about": about})
        print("warning sent to", name)
    elif cmd == "suspend":
        name, days, about = words(3)
        if days != "forever" and not days.isdigit() or days == "0":
            sys.exit('say how many days, or "forever"')
        ask_server("player_suspend", {"name": name, "days": -1 if days == "forever" else int(days), "about": about})
        print(name, "can't write in guild chat" if about == "chat" else "can't play online", "any more" if days == "forever" else f"for {days} day{'s' if days != '1' else ''}")
    elif cmd == "unsuspend":
        name = words(1)[0]
        ask_server("player_suspend", {"name": name, "days": 0})
        print(name, "isn't suspended any more")
    elif cmd == "review":
        import review
        review.run(ask_server, 7391 + OFFSET)
    elif cmd == "tourney":
        to = (words(1) or [""])[0]
        if to not in ("sign", "play", "day", "end", "real"):
            sys.exit('say: python tools/backend.py tourney sign|play|day|end|real')
        r = ask_server("tourney_clock", {"to": to})
        print("back to the real week" if to == "real" else f"the Tourney is on: day {r['day'] - 2} of 4" if r["play"] else "sign-up is open")
    elif cmd == "event":
        to = (words(1) or [""])[0]
        if to not in ("onehit", "lava", "moon", "lucky", "real"):
            sys.exit('say: python tools/backend.py event onehit|lava|moon|lucky|real')
        print("the event is now", ask_server("event_set", {} if to == "real" else {"id": to})["id"])
    elif cmd == "phone":
        phone("off" not in sys.argv)
    elif cmd == "play":
        start()
        start_match()
        game = [GODOT, "--path", str(ROOT), "--"] + game_flags()
        if "two" in sys.argv:
            second = HOME / "player2"
            second.mkdir(exist_ok=True)
            subprocess.Popen(game, env=dict(os.environ, APPDATA=str(second)))
        subprocess.run(game)
    else:
        print(__doc__)
