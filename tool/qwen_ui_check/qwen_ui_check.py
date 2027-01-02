#!/usr/bin/env python3
"""Ardestan UI screenshot check via local Ollama vision model.

Stdlib only (no pip install). Sends one screenshot + a short checklist to
Ollama (default http://localhost:11434, model qwen3-vl:8b-instruct) and
prints one normalized PASS/FAIL JSON object to stdout.

Exit codes: 0 = PASS, 1 = FAIL, 2 = ERROR (usage / network / bad reply).

Token economy: terse prompt, JSON-only reply, temperature 0, num_predict
capped per check, optional Pillow downscale (used only if already installed).
"""
from __future__ import annotations

import argparse
import base64
import io
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

DEFAULT_HOST = "http://localhost:11434"
DEFAULT_MODEL = "qwen3-vl:8b-instruct"


# ---------------------------------------------------------------- checklist
def load_checklist(path: str | None, inline: list[str]) -> list[dict]:
    """Return [{'id': 'c1', 'text': '...'}, ...] from file and/or --check.

    File formats: .json list of strings / {"checks": [...]} (items may be
    strings or {"id": ..., "text": ...}), otherwise one check per line
    ('#' comments and blank lines ignored).
    """
    items: list = []
    if path:
        raw = Path(path).read_text(encoding="utf-8")
        if path.lower().endswith(".json"):
            data = json.loads(raw)
            items = data.get("checks", []) if isinstance(data, dict) else data
        else:
            items = [ln.strip() for ln in raw.splitlines()
                     if ln.strip() and not ln.strip().startswith("#")]
    items += inline
    checks = []
    for i, it in enumerate(items, 1):
        if isinstance(it, dict):
            text = str(it.get("text") or it.get("check") or "").strip()
            cid = str(it.get("id") or f"c{i}").strip()
        else:
            text, cid = str(it).strip(), f"c{i}"
        if text:
            checks.append({"id": cid, "text": text})
    if not checks:
        raise ValueError("empty checklist: give --checklist FILE or --check TEXT")
    ids = [c["id"] for c in checks]
    if len(set(ids)) != len(ids):
        raise ValueError(f"duplicate check ids: {ids}")
    return checks


# ------------------------------------------------------------------- prompt
def build_prompt(checks: list[dict]) -> str:
    """Deliberately terse: every token here is paid on every run."""
    lines = "\n".join(f'{c["id"]}: {c["text"]}' for c in checks)
    ids = ",".join(c["id"] for c in checks)
    return (
        "UI screenshot. PASS only if clearly true, else FAIL. "
        f"Reply with exactly {len(checks)} checks, ids {ids}, every id once. "
        'JSON only, no prose: {"checks":[{"id":"c1","result":"PASS","note":"short reason"},'
        '{"id":"c2","result":"FAIL","note":"short reason"}]}\n'
        f"Checks:\n{lines}"
    )


def build_payload(model: str, prompt: str, image_b64: str, n_checks: int,
                  num_predict: int | None) -> dict:
    return {
        "model": model,
        "stream": False,
        "format": "json",
        "options": {
            "temperature": 0,
            # ~28 tokens/check is ample for {"id","result","note"}; cap hard.
            "num_predict": num_predict or (40 + 28 * n_checks),
        },
        "messages": [{"role": "user", "content": prompt, "images": [image_b64]}],
    }


# -------------------------------------------------------------------- image
def encode_image(path: str, max_width: int) -> tuple[str, dict]:
    data = Path(path).read_bytes()
    info = {"image": path, "bytes": len(data), "resized": False}
    if max_width > 0:
        try:  # optional: only if Pillow already present, never required
            from PIL import Image  # type: ignore

            img = Image.open(io.BytesIO(data))
            if img.width > max_width:
                img = img.convert("RGB").resize(
                    (max_width, round(img.height * max_width / img.width)))
                buf = io.BytesIO()
                img.save(buf, "JPEG", quality=80)
                data = buf.getvalue()
                info.update(bytes=len(data), resized=True, width=max_width)
        except Exception:
            pass  # no Pillow, or unreadable image: send original as-is
    return base64.b64encode(data).decode(), info


# ------------------------------------------------------------------ parsing
def parse_reply(content: str, checks: list[dict]) -> dict:
    """Normalize model reply. Missing/unknown verdicts become FAIL."""
    text = content.strip()
    if text.startswith("```"):  # strip accidental code fence
        text = text.strip("`")
        text = text[4:] if text.lower().startswith("json") else text
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end < start:
        raise ValueError(f"no JSON object in reply: {content[:200]!r}")
    data = json.loads(text[start:end + 1])
    got = {}
    for row in data.get("checks", []) if isinstance(data, dict) else []:
        if isinstance(row, dict) and row.get("id"):
            got[str(row["id"])] = row
    out = []
    for c in checks:
        row = got.get(c["id"], {})
        result = str(row.get("result", "")).upper()
        if result not in ("PASS", "FAIL"):
            out.append({"id": c["id"], "result": "FAIL", "note": "no verdict"})
        else:
            out.append({"id": c["id"], "result": result,
                        "note": str(row.get("note", ""))[:80]})
    verdict = "PASS" if all(r["result"] == "PASS" for r in out) else "FAIL"
    return {"verdict": verdict, "checks": out}


# ------------------------------------------------------------------- ollama
def call_ollama(host: str, payload: dict, timeout: float) -> str:
    req = urllib.request.Request(
        host.rstrip("/") + "/api/chat",
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = json.loads(resp.read().decode())
    return data["message"]["content"]


def check_server(host: str, model: str, timeout: float) -> dict:
    with urllib.request.urlopen(host.rstrip("/") + "/api/tags",
                                timeout=timeout) as resp:
        names = [m.get("name", "") for m in json.loads(resp.read()).get("models", [])]
    # Ollama may report the tag with or without an explicit :latest suffix.
    present = model in names or any(n.split(":")[0] == model.split(":")[0]
                                    and model.endswith(":latest") for n in names)
    return {"host": host, "model": model, "model_present": present,
            "models": names}


MOCK_REPLIES = {
    "pass": lambda checks: json.dumps({"checks": [
        {"id": c["id"], "result": "PASS", "note": "visible"} for c in checks]}),
    "fail": lambda checks: json.dumps({"checks": [
        {"id": c["id"], "result": "PASS" if i == 0 else "FAIL",
         "note": "visible" if i == 0 else "not seen"}
        for i, c in enumerate(checks)]}),
    "garbage": lambda checks: "looks fine to me!",
}


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("image", nargs="?", help="screenshot PNG/JPG")
    ap.add_argument("--checklist", help="checklist .txt (1/line) or .json")
    ap.add_argument("--check", action="append", default=[],
                    help="one inline check; repeatable")
    ap.add_argument("--host", default=DEFAULT_HOST)
    ap.add_argument("--model", default=DEFAULT_MODEL)
    ap.add_argument("--timeout", type=float, default=180)
    ap.add_argument("--max-width", type=int, default=1280,
                    help="downscale if Pillow present; 0 = never")
    ap.add_argument("--num-predict", type=int, default=None)
    ap.add_argument("--dry-run", action="store_true",
                    help="print payload summary (no image data), no network")
    ap.add_argument("--mock", choices=sorted(MOCK_REPLIES),
                    help="simulate model reply locally, no network")
    ap.add_argument("--check-server", action="store_true",
                    help="GET /api/tags and report whether --model is present")
    args = ap.parse_args(argv)

    try:
        if args.check_server:
            print(json.dumps(check_server(args.host, args.model, args.timeout)))
            return 0
        if not args.image:
            ap.error("image is required (unless --check-server)")
        checks = load_checklist(args.checklist, args.check)
        prompt = build_prompt(checks)
        image_b64, info = encode_image(args.image, args.max_width)
        payload = build_payload(args.model, prompt, image_b64, len(checks),
                                args.num_predict)
        if args.dry_run:
            print(json.dumps({
                "dry_run": True, "host": args.host, "model": args.model,
                **info, "prompt_chars": len(prompt),
                "prompt_est_tokens": round(len(prompt) / 4),
                "num_predict": payload["options"]["num_predict"],
                "prompt": prompt,
            }, ensure_ascii=False))
            return 0
        content = (MOCK_REPLIES[args.mock](checks) if args.mock
                   else call_ollama(args.host, payload, args.timeout))
        result = parse_reply(content, checks)
        if not args.mock and any(r["note"] == "no verdict"
                                 for r in result["checks"]):
            # Degenerate replies (e.g. crash screens) sometimes return only
            # one check; one retry with an explicit reminder, then the
            # missing=FAIL fail-safe stands.
            retry = build_payload(
                args.model,
                prompt + f"\nReminder: exactly {len(checks)} checks, "
                         "every id, even if the screen looks broken.",
                image_b64, len(checks), args.num_predict)
            try:
                result2 = parse_reply(
                    call_ollama(args.host, retry, args.timeout), checks)
                if sum(r["note"] == "no verdict" for r in result2["checks"]) \
                        < sum(r["note"] == "no verdict"
                              for r in result["checks"]):
                    result = result2
            except (ValueError, KeyError, json.JSONDecodeError,
                    urllib.error.URLError):
                pass  # keep first result; fail-safe already applied
        result.update(model=args.model, image=args.image)
        if args.mock:
            result["mock"] = args.mock
        print(json.dumps(result, ensure_ascii=False))
        return 0 if result["verdict"] == "PASS" else 1
    except (ValueError, OSError, KeyError, json.JSONDecodeError,
            urllib.error.URLError) as e:
        print(json.dumps({"verdict": "ERROR", "error": f"{type(e).__name__}: {e}"}))
        return 2


if __name__ == "__main__":
    sys.exit(main())
