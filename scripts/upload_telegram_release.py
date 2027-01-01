#!/usr/bin/env python3
"""
Upload a release binary (any size — automatically split into 18 MB chunks for
Telegram Bot API's 20 MB getFile download limit) to @cineaniplex1_bot and
register the chunk file_ids in https://www.cineaniplex.my.id/api/releases.

Includes automatic retry with exponential backoff on transient TCP resets.
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

CHUNK_SIZE = 18 * 1024 * 1024  # 18 MB (safe under Telegram Bot API's 20 MB getFile cap)
SITE_API = "https://www.cineaniplex.my.id/api/releases"
MAX_RETRIES = 5


def upload_chunk(token: str, chat_id: str, data: bytes, filename: str, caption: str, max_retries: int = MAX_RETRIES, timeout_s: int = 120) -> str:
    url = f"https://api.telegram.org/bot{token}/sendDocument"
    curl_bin = shutil.which("curl") or shutil.which("curl.exe")
    if curl_bin:
        last_err = None
        with tempfile.NamedTemporaryFile(delete=False, suffix=".bin") as tf:
            tf.write(data)
            tmp_path = tf.name
        try:
            for attempt in range(1, max_retries + 1):
                try:
                    cmd = [
                        curl_bin, "-sS", "--http1.1", "--max-time", str(timeout_s),
                        "--connect-timeout", "20",
                        "-F", f"chat_id={chat_id}",
                        "-F", "disable_content_type_detection=true",
                        "-F", f"caption={caption[:1000]}",
                        "-F", f"document=@{tmp_path};filename={filename};type=application/octet-stream",
                        url,
                    ]
                    out = subprocess.check_output(cmd, stderr=subprocess.PIPE, timeout=timeout_s + 15).decode("utf-8", errors="replace")
                    res = json.loads(out)
                    if not res.get("ok"):
                        raise RuntimeError(f"Telegram upload failed: {res}")
                    doc = res["result"].get("document") or {}
                    file_id = doc.get("file_id")
                    if not file_id:
                        raise RuntimeError(f"No file_id returned: {res}")
                    return file_id
                except Exception as ex:
                    last_err = ex
                    if attempt < max_retries:
                        wait = min(10, 2 * attempt)
                        print(f"  WARN: {filename} attempt {attempt}/{max_retries} failed: {ex} (retry in {wait}s)", file=sys.stderr, flush=True)
                        time.sleep(wait)
        finally:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
        raise RuntimeError(f"Failed uploading {filename} after {max_retries} attempts: {last_err}")

    boundary = "----CineAniPlexBoundary7a9b"
    parts = []
    for name, val in [
        ("chat_id", chat_id),
        ("disable_content_type_detection", "true"),
        ("caption", caption[:1000]),
    ]:
        parts.append(
            f"--{boundary}\r\nContent-Disposition: form-data; name=\"{name}\"\r\n\r\n{val}\r\n".encode("utf-8")
        )
    parts.append(
        (
            f"--{boundary}\r\n"
            f"Content-Disposition: form-data; name=\"document\"; filename=\"{filename}\"\r\n"
            f"Content-Type: application/octet-stream\r\n\r\n"
        ).encode("utf-8")
    )
    parts.append(data)
    parts.append(f"\r\n--{boundary}--\r\n".encode("utf-8"))
    body = b"".join(parts)

    last_err = None
    for attempt in range(1, max_retries + 1):
        try:
            req = urllib.request.Request(
                url,
                data=body,
                headers={
                    "Content-Type": f"multipart/form-data; boundary={boundary}",
                    "User-Agent": "CineAniPlex-Uploader/1.0",
                },
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=timeout_s) as resp:
                res = json.loads(resp.read().decode("utf-8"))
            if not res.get("ok"):
                raise RuntimeError(f"Telegram upload failed: {res}")
            doc = res["result"].get("document") or {}
            file_id = doc.get("file_id")
            if not file_id:
                raise RuntimeError(f"No file_id returned: {res}")
            return file_id
        except Exception as ex:
            last_err = ex
            if attempt < max_retries:
                wait = min(10, 2 * attempt)
                print(f"  WARN: {filename} attempt {attempt}/{max_retries} failed: {ex} (retry in {wait}s)", file=sys.stderr, flush=True)
                time.sleep(wait)
    raise RuntimeError(f"Failed uploading {filename} after {max_retries} attempts: {last_err}")


def register_release(api_secret: str, payload: dict) -> dict:
    last_err = None
    for attempt in range(1, MAX_RETRIES + 1):
        try:
            req = urllib.request.Request(
                SITE_API,
                data=json.dumps(payload).encode("utf-8"),
                headers={
                    "Content-Type": "application/json",
                    "User-Agent": "CineAniPlex-Uploader/1.0",
                    "x-release-secret": api_secret,
                },
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=30) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as ex:
            if ex.code == 429:
                print(
                    f"  WARN: {SITE_API} returned HTTP 429 (rate-limited / Cloudflare Error 1027); "
                    "deferring D1 registration via --out-json.",
                    file=sys.stderr,
                )
                return {"ok": False, "deferred": True, "status": 429}
            last_err = ex
            time.sleep(2 * attempt)
        except Exception as ex:
            last_err = ex
            time.sleep(2 * attempt)
    raise RuntimeError(f"Failed registering release after {MAX_RETRIES} attempts: {last_err}")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--file", required=True)
    p.add_argument("--slug", required=True)
    p.add_argument("--platform", required=True)
    p.add_argument("--label", required=True)
    p.add_argument("--version", required=True)
    p.add_argument("--github-url", default=None)
    p.add_argument("--out-json", default=None, help="Append JSONL record with telegramFileIds & sha256 for D1 upsert")
    p.add_argument("--chunk-mb", type=int, default=18, help="Chunk size in MB (default 18)")
    p.add_argument("--timeout", type=int, default=120, help="Per-chunk upload timeout in seconds")
    p.add_argument("--max-retries", type=int, default=MAX_RETRIES, help="Max retries per chunk")
    p.add_argument("--github-fallback", action="store_true", help="If Telegram upload fails and --github-url is set, still register release metadata pointing to GitHub Releases")
    args = p.parse_args()

    token = os.environ.get("TELEGRAM_BOT_TOKEN", "").strip()
    chat_id = os.environ.get("TELEGRAM_CHAT_ID", "").strip()
    api_secret = os.environ.get("RELEASE_UPLOAD_SECRET", token).strip()
    if not token or not chat_id:
        print("Error: TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID must be set.", file=sys.stderr)
        sys.exit(1)

    path = Path(args.file)
    if not path.is_file():
        print(f"Error: file not found: {path}", file=sys.stderr)
        sys.exit(1)

    raw = path.read_bytes()
    total_size = len(raw)
    sha256 = hashlib.sha256(raw).hexdigest()
    chunk_size = max(1, min(19, args.chunk_mb)) * 1024 * 1024
    chunks = [raw[i : i + chunk_size] for i in range(0, total_size, chunk_size)] or [b""]

    file_ids = []
    slug_tag = hashlib.sha256(args.slug.encode("utf-8")).hexdigest()[:10]
    try:
        for idx, chunk in enumerate(chunks, start=1):
            # Use opaque .bin chunk names so Telegram never tarpits .exe/.zip filenames;
            # the download proxy restores the real filename via Content-Disposition.
            part_name = f"cap_{slug_tag}_v{args.version}_{idx:03d}.bin"
            caption = f"CineAniPlex v{args.version} | {args.label} ({idx}/{len(chunks)})"
            print(f"Uploading {part_name} ({len(chunk)} bytes)...", flush=True)
            fid = upload_chunk(token, chat_id, chunk, part_name, caption, max_retries=args.max_retries, timeout_s=args.timeout)
            file_ids.append(fid)
    except Exception as ex:
        if args.github_fallback and args.github_url:
            print(f"WARN: Telegram upload failed ({ex}); registering verified GitHub Releases fallback.", file=sys.stderr, flush=True)
            file_ids = []
        else:
            raise

    payload = {
        "slug": args.slug,
        "platform": args.platform,
        "label": args.label,
        "version": args.version,
        "fileName": path.name,
        "fileSize": total_size,
        "telegramFileIds": file_ids,
        "githubUrl": args.github_url,
        "sha256": sha256,
    }
    if args.out_json:
        out_path = Path(args.out_json)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        with out_path.open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(payload) + "\n")
    res = register_release(api_secret, payload)
    print("Registered:", json.dumps(res, indent=2))


if __name__ == "__main__":
    main()
