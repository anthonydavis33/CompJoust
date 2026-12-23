"""Run the account server (Nakama + PostgreSQL) on this PC, for development only.

  python tools/backend.py install    download both programs into build/backend (about 390 MB)
  python tools/backend.py start      start both (the first start creates the database and random keys)
  python tools/backend.py stop
  python tools/backend.py status
  python tools/backend.py play       start both, then the game signed in to them
  python tools/backend.py reset      delete the local accounts (asks first)

Add --test for a second, throwaway copy on other ports (tools/backend_test.py uses it).
Programs live in build/backend (not in git); see README "Account server". Both listen on
127.0.0.1 only, so nothing outside this PC can reach them.
"""
import hashlib, json, os, secrets, shutil, socket, subprocess, sys, tarfile, time, urllib.request, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOME = ROOT / "build" / "backend"
PG = HOME / "pg" / "pgsql" / "bin"
NAKAMA = HOME / "nakama" / "nakama.exe"
TEST = "--test" in sys.argv
DATA = HOME / ("data_test" if TEST else "data")
OFFSET = 100 if TEST else 0
PG_PORT, API_PORT, CONSOLE_PORT = 55432 + OFFSET, 7350 + OFFSET, 7360 + OFFSET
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
    if not f.exists():
        DATA.mkdir(parents=True, exist_ok=True)
        names = ["db", "server_key", "http_key", "session", "refresh", "console", "console_signing", "mfa"]
        f.write_text(json.dumps({n: secrets.token_hex(16) for n in names}), encoding="utf-8")
    return json.loads(f.read_text(encoding="utf-8"))


def run(*cmd, **kw):
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, creationflags=subprocess.CREATE_NO_WINDOW, **kw)
    if r.returncode != 0:
        sys.exit(f"FAILED: {Path(str(cmd[0])).name} {cmd[1] if len(cmd) > 1 else ''}\n{r.stdout[-1500:]}{r.stderr[-1500:]}")
    return r.stdout


def pg_up() -> bool:
    return (DATA / "pg").exists() and subprocess.run(
        [str(PG / "pg_ctl.exe"), "-D", str(DATA / "pg"), "status"], capture_output=True).returncode == 0


def nakama_pid() -> int:
    """The process id of the Nakama we started, or 0. Checks the program's path, in case the id was reused."""
    f = DATA / "nakama.pid"
    if not f.exists():
        return 0
    pid = int(f.read_text())
    out = subprocess.run(["powershell", "-NoProfile", "-Command", f"(Get-Process -Id {pid} -ErrorAction SilentlyContinue).Path"],
                         capture_output=True, text=True).stdout.strip()
    return pid if out and Path(out) == NAKAMA else 0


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
            "runtime": {"path": str(ROOT / "backend"), "js_entrypoint": "fwso.js", "http_key": k["http_key"]},
            "socket": {"address": "127.0.0.1", "port": API_PORT, "server_key": k["server_key"], "max_request_size_bytes": 16384},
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


def stop():
    pid = nakama_pid()
    if pid:
        subprocess.run(["taskkill", "/F", "/PID", str(pid)], capture_output=True)
    (DATA / "nakama.pid").unlink(missing_ok=True)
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
    return [f"--account={URL}", f"--accountkey={keys()['server_key']}"]


if __name__ == "__main__":
    cmd = next((a for a in sys.argv[1:] if not a.startswith("--")), "")
    if cmd == "install":
        install()
    elif cmd == "start":
        start()
    elif cmd == "stop":
        stop()
    elif cmd == "status":
        print("database", "up" if pg_up() else "down", "| account server", "up" if healthy() else "down")
    elif cmd == "reset":
        reset()
    elif cmd == "play":
        start()
        subprocess.run([GODOT, "--path", str(ROOT), "--"] + game_flags())
    else:
        print(__doc__)
