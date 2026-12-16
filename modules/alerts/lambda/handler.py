"""Forwards a CloudWatch alarm from SNS to the platform's Discord channel.

The pipelines post their own failures to Discord directly, from the task that
failed. Infrastructure alarms have no such task -- the scheduler being *absent*
is the thing being reported -- so they arrive through SNS, and this puts them in
the same channel. One place to look is the only thing that makes an alert
channel useful.

AWS Chatbot does not support Discord, which is why this exists at all. It uses
nothing but the standard library, so there is no dependency to package or
patch.
"""

from __future__ import annotations

import json
import os
import urllib.error
import urllib.request
from typing import Any

COLOUR_ALARM = 0xD64550
COLOUR_OK = 0x3BA55D
COLOUR_UNKNOWN = 0xE3A008

COLOURS = {
    "ALARM": COLOUR_ALARM,
    "OK": COLOUR_OK,
    "INSUFFICIENT_DATA": COLOUR_UNKNOWN,
}


def build_embed(message: dict[str, Any], environment: str) -> dict[str, Any]:
    state = message.get("NewStateValue", "UNKNOWN")
    name = message.get("AlarmName", "unknown alarm")
    reason = message.get("NewStateReason", "")
    return {
        "title": f"[{environment}] {state}: {name}",
        "description": reason[:1500],
        "color": COLOURS.get(state, COLOUR_UNKNOWN),
        "fields": [
            {
                "name": "Description",
                "value": (message.get("AlarmDescription") or "none")[:500],
                "inline": False,
            },
            {
                "name": "Region",
                "value": message.get("Region", "unknown"),
                "inline": True,
            },
        ],
    }


def post(webhook: str, payload: dict[str, Any]) -> None:
    request = urllib.request.Request(  # noqa: S310 - a configured webhook URL
        webhook,
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=10) as response:  # noqa: S310
        if response.status >= 300:
            raise RuntimeError(f"Discord returned {response.status}")


def handler(event: dict[str, Any], _context: object = None) -> dict[str, Any]:
    webhook = os.environ.get("DISCORD_WEBHOOK_URL", "")
    environment = os.environ.get("ENVIRONMENT", "unknown")

    if not webhook or webhook == "replace-me":
        # The secret is seeded with a placeholder and filled in by hand. Until
        # then, log and succeed: a missing webhook must not make SNS retry an
        # alarm forty times.
        print("No Discord webhook configured; alarm not forwarded.")
        return {"forwarded": 0}

    forwarded = 0
    for record in event.get("Records", []):
        raw = record.get("Sns", {}).get("Message", "{}")
        try:
            message = json.loads(raw)
        except json.JSONDecodeError:
            message = {"AlarmName": "raw SNS message", "NewStateReason": raw}

        try:
            post(webhook, {"username": "AWS", "embeds": [build_embed(message, environment)]})
        except (urllib.error.URLError, RuntimeError) as exc:
            print(f"Could not post to Discord: {exc}")
            continue
        forwarded += 1

    return {"forwarded": forwarded}
