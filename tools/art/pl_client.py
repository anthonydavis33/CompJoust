"""Minimal PixelLab v2 API client (stdlib + Pillow only).

Auth: reads the token from the PIXELLAB_API_TOKEN environment variable.
Docs: https://api.pixellab.ai/v2/llms.txt  (OpenAPI: https://api.pixellab.ai/v2/openapi.json)
"""
from __future__ import annotations

import base64
import io
import json
import os
import time
import urllib.error
import urllib.request

from PIL import Image

BASE = "https://api.pixellab.ai/v2"


class PixelLabError(RuntimeError):
    pass


def _token() -> str:
    tok = os.environ.get("PIXELLAB_API_TOKEN", "")
    if not tok:
        raise PixelLabError("PIXELLAB_API_TOKEN is not set")
    return tok


def _request(method: str, path: str, body: dict | None = None, timeout: int = 180) -> dict:
    url = path if path.startswith("http") else BASE + path
    data = json.dumps(body).encode() if body is not None else None
    for attempt in range(6):
        req = urllib.request.Request(url, data=data, method=method)
        req.add_header("Authorization", "Bearer " + _token())
        if data is not None:
            req.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            detail = e.read().decode(errors="replace")[:600]
            if e.code in (429, 529, 502, 503) and attempt < 5:
                time.sleep(5 * (attempt + 1))
                continue
            raise PixelLabError(f"{method} {path} -> HTTP {e.code}: {detail}") from None
    raise PixelLabError(f"{method} {path}: gave up after retries")


def post(path: str, body: dict) -> dict:
    return _request("POST", path, body)


def get(path: str) -> dict:
    return _request("GET", path)


def balance() -> dict:
    return get("/balance")


def wait_job(job_id: str, every: float = 4.0, limit: float = 600.0) -> dict:
    t0 = time.time()
    while time.time() - t0 < limit:
        j = get(f"/background-jobs/{job_id}")
        st = j.get("status")
        if st == "completed":
            return j.get("last_response") or {}
        if st == "failed":
            raise PixelLabError(f"job {job_id} failed: {j.get('last_response')}")
        time.sleep(every)
    raise PixelLabError(f"job {job_id} timed out")


# ------------------------------------------------------------------ images

def img_to_b64(img: Image.Image) -> dict:
    buf = io.BytesIO()
    img.save(buf, "PNG")
    return {"type": "base64", "base64": base64.b64encode(buf.getvalue()).decode(), "format": "png"}


def b64_to_img(obj: dict | str) -> Image.Image:
    s = obj["base64"] if isinstance(obj, dict) else obj
    if "," in s[:64]:
        s = s.split(",", 1)[1]
    return Image.open(io.BytesIO(base64.b64decode(s))).convert("RGBA")


def download(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (pixel-art tools)"})
    if url.startswith(BASE):
        req.add_header("Authorization", "Bearer " + _token())
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def usage_str(resp: dict) -> str:
    u = resp.get("usage") or {}
    if u.get("type") == "generations":
        return f"{u.get('generations')} gen"
    if u.get("usd") is not None:
        return f"${u['usd']:.4f}"
    return "?"
