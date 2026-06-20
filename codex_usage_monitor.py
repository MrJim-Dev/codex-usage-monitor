#!/usr/bin/env python3
"""Show Codex banked rate limit reset credits.

This uses the local Codex auth file and the ChatGPT backend endpoint shown in
the original snippet. It is intentionally stdlib-only so it can run anywhere
Python 3 is available.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any


DEFAULT_ENDPOINT = "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits"
DEFAULT_AUTH_FILE = "~/.codex/auth.json"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Display Codex banked rate limit reset credits."
    )
    parser.add_argument(
        "--auth-file",
        default=DEFAULT_AUTH_FILE,
        help=f"Path to Codex auth JSON. Default: {DEFAULT_AUTH_FILE}",
    )
    parser.add_argument(
        "--endpoint",
        default=os.environ.get("CODEX_RESET_CREDITS_ENDPOINT", DEFAULT_ENDPOINT),
        help="Backend endpoint URL.",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Print the raw API response as formatted JSON.",
    )
    parser.add_argument(
        "--mock-response",
        help="Read a saved JSON response from disk instead of calling the API.",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=20.0,
        help="Request timeout in seconds. Default: 20",
    )
    parser.add_argument(
        "--no-color",
        action="store_true",
        help="Disable ANSI color in the pretty output.",
    )
    return parser.parse_args()


def load_auth(path: str) -> tuple[str, str | None]:
    auth_path = Path(path).expanduser()
    try:
        auth = json.loads(auth_path.read_text())
    except FileNotFoundError as exc:
        raise SystemExit(f"Auth file not found: {auth_path}") from exc
    except json.JSONDecodeError as exc:
        raise SystemExit(f"Auth file is not valid JSON: {auth_path}") from exc

    tokens = auth.get("tokens")
    if not isinstance(tokens, dict):
        raise SystemExit(f"Auth file is missing a 'tokens' object: {auth_path}")

    token = tokens.get("access_token")
    if not token:
        raise SystemExit(f"Auth file is missing tokens.access_token: {auth_path}")

    account_id = tokens.get("account_id")
    return str(token), str(account_id) if account_id else None


def fetch_credits(
    endpoint: str,
    token: str,
    account_id: str | None,
    timeout: float,
) -> Any:
    headers = {
        "Authorization": f"Bearer {token}",
        "originator": "Codex Desktop",
        "User-Agent": "codex-usage-monitor-cli/1.0",
    }
    if account_id:
        headers["ChatGPT-Account-ID"] = account_id

    request = urllib.request.Request(endpoint, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            body = response.read().decode("utf-8")
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace")
        raise SystemExit(f"Request failed with HTTP {exc.code}: {detail}") from exc
    except urllib.error.URLError as exc:
        raise SystemExit(f"Request failed: {exc.reason}") from exc

    try:
        return json.loads(body)
    except json.JSONDecodeError:
        return body


def load_mock_response(path: str) -> Any:
    try:
        return json.loads(Path(path).expanduser().read_text())
    except FileNotFoundError as exc:
        raise SystemExit(f"Mock response not found: {path}") from exc
    except json.JSONDecodeError as exc:
        raise SystemExit(f"Mock response is not valid JSON: {path}") from exc


def color(text: str, code: str, enabled: bool) -> str:
    if not enabled:
        return text
    return f"\033[{code}m{text}\033[0m"


def first_present(item: dict[str, Any], names: tuple[str, ...]) -> Any:
    for name in names:
        if name in item and item[name] not in (None, ""):
            return item[name]
    return None


def format_time(value: Any) -> str | None:
    if value in (None, ""):
        return None
    if isinstance(value, (int, float)):
        seconds = float(value)
        if seconds > 10_000_000_000:
            seconds = seconds / 1000
        return dt.datetime.fromtimestamp(seconds, tz=dt.timezone.utc).astimezone().strftime(
            "%b %d, %Y at %I:%M %p %Z"
        )
    if isinstance(value, str):
        normalized = value.replace("Z", "+00:00")
        try:
            parsed = dt.datetime.fromisoformat(normalized)
        except ValueError:
            return value
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=dt.timezone.utc)
        return parsed.astimezone().strftime("%b %d, %Y at %I:%M %p %Z")
    return str(value)


def walk_json(value: Any) -> list[dict[str, Any]]:
    """Find likely credit objects without depending on one exact response shape."""
    found: list[dict[str, Any]] = []

    def visit(node: Any) -> None:
        if isinstance(node, dict):
            keys = {str(key).lower() for key in node}
            has_reset_text = any(
                "reset" in str(v).lower()
                for v in node.values()
                if isinstance(v, (str, int, float))
            )
            has_credit_fields = bool(
                keys
                & {
                    "granted_at",
                    "granted",
                    "expires_at",
                    "expires",
                    "expiration",
                    "details",
                    "detail",
                }
            )
            if has_reset_text or has_credit_fields:
                found.append(node)
            for child in node.values():
                visit(child)
        elif isinstance(node, list):
            for child in node:
                visit(child)

    visit(value)

    deduped: list[dict[str, Any]] = []
    seen: set[str] = set()
    for item in found:
        marker = json.dumps(item, sort_keys=True, default=str)
        if marker not in seen:
            seen.add(marker)
            deduped.append(item)
    return deduped


def count_credits(response: Any, credits: list[dict[str, Any]]) -> int:
    if isinstance(response, dict):
        for key in (
            "available_resets",
            "availableResets",
            "available_reset_count",
            "availableResetCount",
            "count",
        ):
            value = response.get(key)
            if isinstance(value, int):
                return value
    return len(credits)


def pretty_print(response: Any, use_color: bool) -> None:
    credits = walk_json(response)
    print(color("RATE LIMIT CREDITS", "30;46;1", use_color))
    print()
    print(f"Available Resets: {count_credits(response, credits)}")
    print()

    if not credits:
        print("No reset credit details were found in the response.")
        print("Run with --json to inspect the raw response shape.")
        return

    for item in credits:
        title = first_present(
            item,
            ("title", "name", "label", "type", "kind", "description"),
        )
        granted = first_present(item, ("granted_at", "grantedAt", "granted"))
        expires = first_present(
            item,
            ("expires_at", "expiresAt", "expires", "expiration", "expired_at"),
        )
        detail = first_present(item, ("detail", "details", "message", "reason"))

        if not title:
            title = "Rate limit reset credit"

        print(color(f"* {title}", "36;1", use_color))
        if granted:
            print(f"  Granted: {format_time(granted)}")
        if expires:
            print(f"  Expires: {format_time(expires)}")
        if detail:
            print(f"  Detail:  {detail}")
        print()


def main() -> int:
    args = parse_args()
    if args.mock_response:
        response = load_mock_response(args.mock_response)
    else:
        token, account_id = load_auth(args.auth_file)
        response = fetch_credits(args.endpoint, token, account_id, args.timeout)

    if args.json:
        print(json.dumps(response, indent=2, sort_keys=True))
    else:
        pretty_print(response, use_color=not args.no_color)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
