"""Fetch GitHub Actions run summary, test log and artifacts for local QA."""

from __future__ import annotations

import argparse
import io
import json
import subprocess
import urllib.error
import zipfile
from pathlib import Path

import requests
import urllib3

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "artifacts" / "ci"
OUT.mkdir(parents=True, exist_ok=True)


def token() -> str:
    raw = subprocess.check_output(
        "git credential fill", input=b"protocol=https\nhost=github.com\n\n", shell=True
    ).decode()
    return [line[9:] for line in raw.splitlines() if line.startswith("password=")][0]


def fetch(url: str, tok: str, headers: dict[str, str] | None = None, redirects: int = 0) -> bytes:
    """Fetch with explicit redirect handling so GitHub auth is dropped on blob hosts."""
    response = requests.get(
        url,
        headers=headers or {"User-Agent": "LXTsoftScanner-QA"},
        timeout=120,
        verify=False,
        allow_redirects=False,
    )
    if 300 <= response.status_code < 400 and response.headers.get("Location"):
        if redirects >= 6:
            raise RuntimeError("TOO_MANY_REDIRECTS")
        return fetch(response.headers["Location"], tok, None, redirects + 1)
    response.raise_for_status()
    return response.content


def api(path: str, tok: str):
    headers = {
        "User-Agent": "LXTsoftScanner-QA",
        "Accept": "application/vnd.github+json",
        "Authorization": "Bearer " + tok,
    }
    return json.loads(fetch("https://api.github.com" + path, tok, headers))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--run", type=int, default=0, help="Run ID; 0 = latest")
    parser.add_argument("--download", action="store_true")
    args = parser.parse_args()
    tok = token()
    if args.run:
        run = api(f"/repos/lxtsoft/LXTsoftScanner/actions/runs/{args.run}", tok)
    else:
        run = api("/repos/lxtsoft/LXTsoftScanner/actions/runs?per_page=1", tok)["workflow_runs"][0]
    rid = int(run["id"])
    print("RUN", rid, run["status"], run["conclusion"], run["head_sha"][:8])
    arts = api(f"/repos/lxtsoft/LXTsoftScanner/actions/runs/{rid}/artifacts", tok)["artifacts"]
    print("ARTIFACTS", [(a["name"], a["expired"]) for a in arts])
    for art in arts:
        if art["expired"] or not args.download:
            continue
        if art["name"] not in ("LXTsoftScanner-test-results", "LXTsoftScanner-smart-hd-review", "LXTsoftScanner-unsigned-ipa"):
            continue
        blob = fetch(
            art["archive_download_url"],
            tok,
            {"User-Agent": "LXTsoftScanner-QA", "Authorization": "Bearer " + tok},
        )
        dest = OUT / f"{rid}-{art['name']}.zip"
        dest.write_bytes(blob)
        print("SAVED", dest, len(blob))
        if art["name"] == "LXTsoftScanner-test-results":
            z = zipfile.ZipFile(io.BytesIO(blob))
            log_name = next((n for n in z.namelist() if n.endswith("test.log")), None)
            if log_name:
                text = z.read(log_name).decode("utf-8", "replace")
                (OUT / f"{rid}-test.log").write_text(text, encoding="utf-8")
                for line in text.splitlines():
                    if any(k in line for k in [
                        "error:", "failed (", "GOLDEN_CASE", "Camera crop edge",
                        "Real capture worst", "REAL_EDGE", "REAL_EDGE_PROFILE", "ORIENTATION_SCORES", "ORIENTATION_ACCURATE", "REAL_ORIENTATION", "ORIENT_MATRIX", "ORIENT_FEATURES", "VERTICAL_MIRROR", "COLOR_FILTER", "RENDER_ORIENTATION", "Camera crop edge", "TEST FAILED", "TEST SUCCEEDED",
                        "SmartHD synthetic", "SmartHD high-res", "Watermark removal metrics",
                    ]):
                        print(line[:360])


if __name__ == "__main__":
    main()
