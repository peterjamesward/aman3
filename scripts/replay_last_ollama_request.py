#!/usr/bin/env python3
"""Replay the latest logged Ollama chat request once, without automatic retries."""

import argparse
import json
import time
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlparse
from urllib.request import Request, urlopen


LOG_PATH = Path.home() / "Library/Application Support/Aman/ollama-response.log"
MAX_LOG_BYTES = 10 * 1024 * 1024
MAX_ENTRY_BYTES = 256 * 1024


def timestamp():
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def logged_text(data):
    text = data[:MAX_ENTRY_BYTES].decode("utf-8", errors="replace")
    if len(data) > MAX_ENTRY_BYTES:
        text += f"\n[truncated; original size: {len(data)} bytes]"
    return text


def append_log(path, model, stage, event, details):
    entry = (
        "===== Ollama Interaction =====\n"
        f"Timestamp: {timestamp()}\n"
        f"Model: {model}\n"
        f"Stage: {stage}\n"
        f"Event: {event}\n"
        f"{details}\n\n"
    )
    encoded = entry.encode("utf-8")
    backup_path = path.with_name(path.name + ".1")
    if path.exists() and path.stat().st_size + len(encoded) > MAX_LOG_BYTES:
        if backup_path.exists():
            backup_path.unlink()
        path.replace(backup_path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8") as log_file:
        log_file.write(entry)


def latest_chat_request(path):
    blocks = path.read_text(encoding="utf-8", errors="replace").split(
        "===== Ollama Interaction ====="
    )
    for block in reversed(blocks):
        if "\nEvent: REQUEST\n" not in block:
            continue
        lines = block.splitlines()
        stage = next(
            (line.removeprefix("Stage: ") for line in lines if line.startswith("Stage: ")),
            "unknown",
        )
        request_line = next(
            (line for line in lines if line.startswith("POST http://")),
            None,
        )
        if request_line is None or "Request body:\n" not in block:
            continue
        url = request_line.split(" ", 1)[1]
        body = block.split("Request body:\n", 1)[1].strip()
        return stage, url, json.loads(body)
    raise ValueError(f"No complete POST request was found in {path}.")


def validate_request(url, payload):
    parsed = urlparse(url)
    if (
        parsed.scheme != "http"
        or parsed.hostname not in {"127.0.0.1", "localhost", "::1"}
        or parsed.port != 11434
        or parsed.path != "/api/chat"
    ):
        raise ValueError(f"Refusing to send the logged request to unexpected endpoint: {url}")
    if not isinstance(payload.get("model"), str) or not payload.get("messages"):
        raise ValueError("The logged request is missing its model or messages.")


def repeated_phrases(text):
    words = text.split()
    phrases = Counter(
        " ".join(words[index : index + 4]).casefold()
        for index in range(max(0, len(words) - 3))
    )
    return [(phrase, count) for phrase, count in phrases.most_common(3) if count > 2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log", type=Path, default=LOG_PATH, help="Ollama interaction log")
    parser.add_argument("--timeout", type=float, default=300, help="Request timeout in seconds")
    parser.add_argument(
        "--num-predict",
        type=int,
        help="Optional output-token cap override; otherwise replay the logged value",
    )
    args = parser.parse_args()
    if args.timeout <= 0:
        parser.error("--timeout must be positive")
    if args.num_predict is not None and not 1 <= args.num_predict <= 256 * 1024:
        parser.error("--num-predict must be between 1 and 262144")

    source_stage, url, payload = latest_chat_request(args.log)
    validate_request(url, payload)
    if args.num_predict is not None:
        payload.setdefault("options", {})["num_predict"] = args.num_predict
    body = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    model = payload["model"]
    stage = f"isolated replay of {source_stage}"
    append_log(args.log, model, stage, "REQUEST", f"POST {url}\nRequest body:\n{body}")

    request = Request(
        url,
        data=body.encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    started_at = time.monotonic()
    try:
        with urlopen(request, timeout=args.timeout) as response:
            status = response.status
            response_body = response.read()
    except HTTPError as error:
        status = error.code
        response_body = error.read()
    except (TimeoutError, URLError, OSError) as error:
        append_log(args.log, model, stage, "TRANSPORT ERROR", str(error))
        print(f"Request failed after one attempt: {error}")
        return 2

    elapsed = time.monotonic() - started_at
    append_log(
        args.log,
        model,
        stage,
        "RESPONSE",
        f"HTTP status: {status}\nResponse body:\n{logged_text(response_body)}",
    )
    print(f"HTTP {status} in {elapsed:.1f}s; model={model}")
    try:
        envelope = json.loads(response_body)
        content = envelope["message"]["content"]
    except (json.JSONDecodeError, KeyError, TypeError) as error:
        print(f"Could not decode the Ollama response: {error}")
        print(logged_text(response_body)[:2000])
        return 1

    print(
        f"done={envelope.get('done')} reason={envelope.get('done_reason')} "
        f"eval_count={envelope.get('eval_count')}"
    )
    try:
        result = json.loads(content)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        summary = result.get("summary", "")
        print(f"Summary words: {len(summary.split())}")
        content_to_check = " ".join(str(value) for value in result.values())
    except (json.JSONDecodeError, AttributeError, TypeError):
        print("message.content is not valid JSON:")
        print(repr(content[:2000]))
        content_to_check = content

    repetitions = repeated_phrases(content_to_check)
    print(f"Repeated 4-word phrases (3+ occurrences): {repetitions or 'none'}")
    return 0 if 200 <= status < 300 else 1


if __name__ == "__main__":
    raise SystemExit(main())
