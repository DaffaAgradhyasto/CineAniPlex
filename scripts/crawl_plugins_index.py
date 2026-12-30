#!/usr/bin/env python3
"""
Crawls real, live public GitHub repositories for Nuvio (`scrapers`), Vega (`vega`),
Shorts (`dramabox`, `reelshort`, `shortmax`, etc.), and JS `repo.json` plugin manifests,
verifies every manifest URL live, and optionally publishes the verified index to
https://www.cineaniplex.my.id/api/plugins/publish (chunked into Cloudflare D1).

Zero fabricated entries: every repo and plugin count is parsed from a live HTTP 200 JSON manifest.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import datetime as dt
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

UA = "CineAniPlex-PluginCrawler/1.4 (+https://www.cineaniplex.my.id)"

SEED_REPOS = [
    "NuvioPlugin/All-in-One-Nuvio",
    "yoruix/nuvio-providers",
    "SA7ANI/cb-providers",
    "Zenda-Cross/vega-providers",
    "D4N4/vega-providers",
    "tapframe/NuvioStreaming",
    "Phisher98/cloudstream-extensions-phisher",
    "recloudstream/extensions",
    "punisher100/nuvio-providers",
    "michat88/nuvio-providers",
    "abhishek10351/vega-providers",
    "himanshu8443/vega-providers",
]

SEARCH_QUERIES = [
    "nuvio-providers",
    "nuvio providers",
    "nuvio-plugins",
    "nuvio plugins",
    "nuvio scraper",
    "nuvio",
    "vega-providers",
    "vega providers",
    "vega-plugins",
    "vega-app",
    "vega extension",
    "reelshort dramabox",
    "shortmax scraper",
    "dramabox api",
    "microdrama",
    "stremio scraper providers",
]

MANIFEST_CANDIDATES = [
    "manifest.json",
    "repo.json",
    "providers.json",
    "plugins.json",
    "index.json",
]

SHORT_KEYWORDS = (
    "short", "reelshort", "dramabox", "shortmax", "netshort", "goodshort",
    "kalos", "flextv", "flickreels", "microdrama", "vertical", "moboreels",
    "shorttv", "dramawave", "melolo", "vigloo", "my-drama", "mydrama",
)

ADULT_KEYWORDS = (
    "nsfw", "18+", "adult", "hentai", "porn", "xxx", "jav", "hanime", "rule34",
    "pornhub", "xnxx", "xvideos", "xhamster", "stripchat", "chaturbate", "missav",
)


def get_github_token() -> str:
    env_tok = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or ""
    if env_tok:
        return env_tok.strip()
    try:
        out = subprocess.check_output(["gh", "auth", "token"], text=True, stderr=subprocess.DEVNULL).strip()
        return out
    except Exception:
        return ""


def http_get_json(url: str, token: str = "", timeout: int = 12) -> tuple[int, Any]:
    headers = {"User-Agent": UA, "Accept": "application/json"}
    if token and "api.github.com" in url:
        headers["Authorization"] = f"Bearer {token}"
        headers["Accept"] = "application/vnd.github+json"
    req = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            if raw.startswith("\ufeff"):
                raw = raw[1:]
            return resp.status, json.loads(raw)
    except urllib.error.HTTPError as e:
        return e.code, None
    except Exception:
        return 0, None


def search_github_repos(token: str, max_pages: int = 3) -> dict[str, dict[str, Any]]:
    found: dict[str, dict[str, Any]] = {}
    for seed in SEED_REPOS:
        found[seed.lower()] = {"full_name": seed, "stars": 0, "description": "", "pushed_at": "", "default_branch": "main"}

    # 1. Repo searches
    for q in SEARCH_QUERIES:
        for page in range(1, max_pages + 1):
            url = (
                "https://api.github.com/search/repositories?"
                + urllib.parse.urlencode({"q": q, "sort": "stars", "order": "desc", "per_page": 100, "page": page})
            )
            status, data = http_get_json(url, token=token, timeout=15)
            if status == 403:
                print(f"[warn] GitHub search rate limit on '{q}' p{page}; sleeping 15s...", file=sys.stderr)
                time.sleep(15)
                continue
            if status != 200 or not isinstance(data, dict):
                break
            items = data.get("items") or []
            if not items:
                break
            for item in items:
                fn = item.get("full_name")
                if not fn or item.get("archived"):
                    continue
                found[fn.lower()] = {
                    "full_name": fn,
                    "stars": int(item.get("stargazers_count") or 0),
                    "description": str(item.get("description") or "").strip(),
                    "pushed_at": str(item.get("pushed_at") or ""),
                    "default_branch": str(item.get("default_branch") or "main"),
                    "topics": item.get("topics") or [],
                }
            if len(items) < 100:
                break
            time.sleep(1.5)

    # 2. Code search for `"scrapers"` manifests on GitHub (finds hundreds of Nuvio forks!)
    if token:
        for code_q in ['filename:manifest.json "scrapers"', 'filename:manifest.json "display_name" "value"']:
            for page in range(1, 5):
                url = (
                    "https://api.github.com/search/code?"
                    + urllib.parse.urlencode({"q": code_q, "per_page": 100, "page": page})
                )
                status, data = http_get_json(url, token=token, timeout=15)
                if status != 200 or not isinstance(data, dict):
                    break
                items = data.get("items") or []
                if not items:
                    break
                for item in items:
                    repo = item.get("repository") or {}
                    fn = repo.get("full_name")
                    if fn and fn.lower() not in found:
                        found[fn.lower()] = {
                            "full_name": fn,
                            "stars": 0,
                            "description": str(repo.get("description") or "").strip(),
                            "pushed_at": "",
                            "default_branch": "main",
                            "path_hint": str(item.get("path") or ""),
                        }
                if len(items) < 100:
                    break
                time.sleep(3.5)

    return found


def norm_lang(raw: str) -> str:
    s = raw.strip().lower()
    if not s:
        return ""
    mapping = {
        "english": "en", "eng": "en", "en-us": "en", "en-gb": "en",
        "hindi": "hi", "hin": "hi", "indonesia": "id", "indonesian": "id",
        "arabic": "ar", "turkish": "tr", "spanish": "es", "portuguese": "pt",
        "french": "fr", "german": "de", "italian": "it", "japanese": "ja",
        "korean": "ko", "chinese": "zh", "russian": "ru", "vietnamese": "vi",
        "thai": "th", "bengali": "bn", "tamil": "ta", "telugu": "te",
        "malayalam": "ml", "kannada": "kn", "polish": "pl", "persian": "fa",
        "urdu": "ur", "romanian": "ro", "multilingual": "multi", "all": "multi",
    }
    return mapping.get(s, s[:5])


def classify_and_extract(repo_meta: dict[str, Any], raw_url: str, data: Any) -> dict[str, Any] | None:
    fn = repo_meta["full_name"]
    owner = fn.split("/")[0]
    repo_name = fn.split("/")[-1]
    blob_str = json.dumps(data, ensure_ascii=False)[:10000].lower()

    entries: list[dict[str, Any]] = []
    kind = ""
    manifest_name = repo_name
    manifest_desc = repo_meta.get("description") or ""

    if isinstance(data, dict):
        if isinstance(data.get("name"), str) and data["name"].strip():
            manifest_name = data["name"].strip()
        if isinstance(data.get("description"), str) and data["description"].strip():
            manifest_desc = data["description"].strip()

        if isinstance(data.get("scrapers"), list) and len(data["scrapers"]) > 0:
            kind = "scrapers"
            entries = [x for x in data["scrapers"] if isinstance(x, dict)]
        elif isinstance(data.get("providers"), list) and len(data["providers"]) > 0:
            kind = "vega" if "vega" in fn.lower() or "vega" in manifest_desc.lower() or "value" in json.dumps(data["providers"][0]) else "scrapers"
            entries = [x for x in data["providers"] if isinstance(x, dict)]
        elif isinstance(data.get("plugins"), list) and len(data["plugins"]) > 0:
            # Skip pure CloudStream/LNReader if not JS compatible unless explicitly tagged
            if "vega" in fn.lower() or "nuvio" in fn.lower():
                kind = "vega" if "vega" in fn.lower() else "scrapers"
            else:
                kind = "scrapers"
            entries = [x for x in data["plugins"] if isinstance(x, dict)]
        elif isinstance(data.get("pluginLists"), list) and data.get("manifestVersion") is not None:
            # CloudStream-style meta-repo; skip direct unless Vega/Nuvio
            return None
    elif isinstance(data, list) and len(data) > 0 and isinstance(data[0], dict):
        sample = data[0]
        has_nuvio_shape = any(k in sample for k in ("filename", "url", "id", "display_name", "value", "supportedTypes"))
        if not has_nuvio_shape:
            return None
        if "vega" in fn.lower() or "display_name" in sample:
            kind = "vega"
        else:
            kind = "scrapers"
        entries = [x for x in data if isinstance(x, dict)]
    else:
        return None

    # Filter out obviously non-plugin JSON arrays (like random package lists)
    valid_entries = [
        e for e in entries
        if (e.get("enabled", True) is not False) and (e.get("name") or e.get("display_name") or e.get("id") or e.get("value"))
    ]
    if len(valid_entries) == 0:
        return None

    names: list[str] = []
    langs: set[str] = set()
    types: set[str] = set()
    is_shorts = any(kw in fn.lower() or kw in manifest_desc.lower() for kw in SHORT_KEYWORDS)

    for e in valid_entries:
        nm = str(e.get("name") or e.get("display_name") or e.get("value") or e.get("id") or "").strip()
        if nm and nm not in names:
            names.append(nm)
        if any(kw in nm.lower() for kw in SHORT_KEYWORDS):
            is_shorts = True
        for lk in ("contentLanguage", "language", "lang", "languages"):
            lv = e.get(lk)
            if isinstance(lv, list):
                for item in lv:
                    nl = norm_lang(str(item))
                    if nl:
                        langs.add(nl)
            elif isinstance(lv, str):
                nl = norm_lang(lv)
                if nl:
                    langs.add(nl)
        for tk in ("supportedTypes", "types", "type", "category"):
            tv = e.get(tk)
            if isinstance(tv, list):
                for item in tv:
                    t = str(item).strip().lower()
                    if t:
                        types.add("shorts" if "short" in t or "drama" in t else t)
            elif isinstance(tv, str):
                t = tv.strip().lower()
                if t:
                    types.add("shorts" if "short" in t or "drama" in t else t)

    if is_shorts:
        types.add("shorts")
    if not types:
        types.update(["movie", "tv"])
    if not langs:
        langs.add("en")

    adult = any(kw in fn.lower() or kw in manifest_name.lower() or kw in blob_str[:2000] for kw in ADULT_KEYWORDS)
    stars = int(repo_meta.get("stars") or 0)
    updated = repo_meta.get("pushed_at") or dt.datetime.now(dt.timezone.utc).isoformat()
    featured = (fn.lower() in {s.lower() for s in SEED_REPOS[:6]}) or stars >= 50 or len(valid_entries) >= 25

    return {
        "url": raw_url,
        "name": manifest_name[:80],
        "kind": kind,
        "author": owner,
        "description": manifest_desc[:240],
        "plugins": len(valid_entries),
        "names": names[:40],
        "languages": sorted(langs)[:8],
        "types": sorted(types)[:8],
        "updated": updated,
        "stars": stars,
        "featured": featured,
        "adult": adult,
    }


def probe_repo(repo_meta: dict[str, Any]) -> list[dict[str, Any]]:
    fn = repo_meta["full_name"]
    branches = []
    if repo_meta.get("default_branch"):
        branches.append(repo_meta["default_branch"])
    for b in ("main", "master"):
        if b not in branches:
            branches.append(b)

    paths = list(MANIFEST_CANDIDATES)
    hint = str(repo_meta.get("path_hint") or "").strip("/")
    if hint and hint not in paths:
        paths.insert(0, hint)

    results: list[dict[str, Any]] = []
    seen_sigs: set[tuple[str, int]] = set()
    for branch in branches:
        for path in paths:
            raw_url = f"https://raw.githubusercontent.com/{fn}/{branch}/{path}"
            status, data = http_get_json(raw_url, timeout=10)
            if status != 200 or data is None:
                continue
            item = classify_and_extract(repo_meta, raw_url, data)
            if item:
                sig = (item["kind"], item["plugins"])
                if sig not in seen_sigs:
                    seen_sigs.add(sig)
                    results.append(item)
                break  # one valid manifest per branch
        if results:
            break
    return results


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="plugins_index.json", help="Output JSON path")
    ap.add_argument("--publish-url", default="", help="e.g. https://www.cineaniplex.my.id/api/plugins/publish")
    ap.add_argument("--max-pages", type=int, default=3)
    ap.add_argument("--workers", type=int, default=20)
    args = ap.parse_args()

    token = get_github_token()
    print(f"GitHub token present: {bool(token)}")
    repos = search_github_repos(token=token, max_pages=args.max_pages)
    print(f"Candidate GitHub repositories discovered: {len(repos)}")

    verified: list[dict[str, Any]] = []
    seen_urls: set[str] = set()
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as ex:
        futs = [ex.submit(probe_repo, meta) for meta in repos.values()]
        for fut in concurrent.futures.as_completed(futs):
            try:
                for entry in fut.result():
                    k = entry["url"].lower().replace("refs/heads/", "")
                    if k in seen_urls:
                        continue
                    seen_urls.add(k)
                    verified.append(entry)
            except Exception:
                continue

    verified.sort(key=lambda r: (bool(r.get("featured")), int(r.get("plugins") or 0), int(r.get("stars") or 0)), reverse=True)
    total_plugins = sum(int(r.get("plugins") or 0) for r in verified)
    shorts_repos = sum(1 for r in verified if "shorts" in (r.get("types") or []))

    payload = {
        "updated": dt.datetime.now(dt.timezone.utc).isoformat(),
        "repos": verified,
    }
    raw_json = json.dumps(payload, ensure_ascii=False)
    with open(args.out, "w", encoding="utf-8") as f:
        f.write(raw_json)

    print(f"Verified LIVE repositories: {len(verified)}")
    print(f"Total plugins across all verified repos: {total_plugins}")
    print(f"Repos containing Shorts: {shorts_repos}")
    print(f"Index JSON size: {len(raw_json) / 1024:.1f} KB -> {args.out}")

    if args.publish_url:
        headers = {"Content-Type": "application/json", "User-Agent": UA}
        if os.environ.get("RELEASE_UPLOAD_SECRET"):
            headers["X-Release-Secret"] = os.environ["RELEASE_UPLOAD_SECRET"]
        elif os.environ.get("ADMIN_PASSWORD"):
            headers["X-Admin-Password"] = os.environ["ADMIN_PASSWORD"]
        req = urllib.request.Request(args.publish_url, data=raw_json.encode("utf-8"), headers=headers, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                print(f"Publish response ({resp.status}): {resp.read().decode('utf-8', errors='replace')}")
        except urllib.error.HTTPError as e:
            print(f"Publish FAILED ({e.code}): {e.read().decode('utf-8', errors='replace')}", file=sys.stderr)
            return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
