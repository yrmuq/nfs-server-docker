# SPDX-License-Identifier: GPL-3.0-or-later

from datetime import datetime
import runpy
from pathlib import Path

script = Path(__file__).resolve().parents[1] / "packaging/release/prerelease.py"
tip_at = runpy.run_path(str(script))["tip_at"]
activity = [
    {"timestamp": "2026-12-04T17:03:00Z", "after": "following-week", "before": "cutoff-tip"},
    {"timestamp": "2026-12-04T17:00:00Z", "after": "cutoff-tip", "before": "last-week"},
    {"timestamp": "2026-11-27T16:59:59Z", "after": "last-week", "before": "initial"},
]
assert tip_at(activity, datetime.fromisoformat("2026-12-04T17:00:00Z")) == "cutoff-tip"
assert tip_at(activity, datetime.fromisoformat("2026-11-27T17:00:00Z")) == "last-week"
