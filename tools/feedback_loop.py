#!/usr/bin/env python3
"""Starlapse loss: one number for how far the app is from where it has already been.

Reads superduper-analytics (Analytics Engine, blob1='starlapse'); targets and weights live in
docs/feedback/targets.json. A term's gap is (target - value) / target, capped at 1 (for a
lower_is_better term, (value - target) / (bad - target)); loss = sum of weight * gap.

Cohort terms follow installs: an install is an anon id (blob8) whose first event falls in the
window, and its steps count when they happen within 48 h of that first event. The window ends
2 days ago so every install in it has had its 48 h.

    python3 tools/feedback_loop.py            # loss now and 7 days before
    python3 tools/feedback_loop.py --weeks 8  # every 7-day window, to set targets from the best
    python3 tools/feedback_loop.py --json
"""

import argparse
import json
import urllib.request
from datetime import UTC, datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGETS = ROOT / "docs" / "feedback" / "targets.json"
ANALYTICS = Path.home() / "startups" / "active" / "superduper-analytics" / ".dev.vars"
BASE = "blob1='starlapse' AND blob2='ios'"
FOLLOW = timedelta(hours=48)
LAG = timedelta(days=2)


def sql(query: str) -> list[dict]:
    env = dict(
        line.split("=", 1) for line in ANALYTICS.read_text().splitlines() if "=" in line and not line.startswith("#")
    )
    account, token = env["CF_ACCOUNT_ID"].strip('"'), env["CF_API_TOKEN"].strip('"')
    req = urllib.request.Request(
        f"https://api.cloudflare.com/client/v4/accounts/{account}/analytics_engine/sql",
        data=(query + " FORMAT JSON").encode(),
        headers={"Authorization": f"Bearer {token}"},
    )
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)["data"]


def ts(s: str) -> datetime:
    return datetime.fromisoformat(s.replace(" ", "T") + "+00:00")


def first_times(days: int) -> dict[str, dict[str, datetime]]:
    """anon -> event name -> first time seen in the last `days` days."""
    rows = sql(
        f"SELECT blob8 AS a, blob3 AS e, min(timestamp) AS t FROM superduper_events WHERE {BASE} "
        f"AND timestamp > NOW() - INTERVAL '{days}' DAY GROUP BY a, e"
    )
    out: dict[str, dict[str, datetime]] = {}
    for r in rows:
        out.setdefault(r["a"], {})[r["e"]] = ts(r["t"])
    return out


def timelapse_rows(days: int) -> list[tuple[datetime, bool, int]]:
    """(day, empty) per timelapse capture_finished row; sampled rows weighted by _sample_interval."""
    rows = sql(
        "SELECT toStartOfInterval(timestamp, INTERVAL '1' DAY) AS d, "
        "blob10 LIKE '%\"outcome\":\"empty\"%' AS empty, sum(_sample_interval) AS n FROM superduper_events "
        f"WHERE {BASE} AND blob3='capture_finished' AND blob10 LIKE '%\"mode\":\"timelapse\"%' "
        f"AND blob10 NOT LIKE '%\"outcome\":\"discarded\"%' AND blob10 NOT LIKE '%\"outcome\":\"save_failed\"%' "
        f"AND timestamp > NOW() - INTERVAL '{days}' DAY GROUP BY d, empty"
    )
    return [(ts(r["d"]), str(r["empty"]) in ("1", "true"), int(r["n"])) for r in rows]


def measure(people: dict, lapses: list, end: datetime) -> dict[str, dict]:
    """The terms for the 7 days before `end`."""
    start = end - timedelta(days=7)
    installs = [ev for ev in people.values() if start <= min(ev.values()) < end]

    def within(ev: dict, name: str, since: datetime) -> bool:
        return name in ev and since <= ev[name] <= since + FOLLOW

    started = [ev for ev in installs if within(ev, "capture_started", min(ev.values()))]
    saved = [ev for ev in started if within(ev, "capture_saved", min(ev.values()))]
    shown = [ev for ev in people.values() if "paywall_shown" in ev and start <= ev["paywall_shown"] < end]
    bought = [ev for ev in shown if within(ev, "pro_purchased", ev["paywall_shown"])]
    lapse = [(e, n) for d, e, n in lapses if start <= d < end]
    return {
        "installs_per_day": {"value": len(installs) / 7, "den": len(installs)},
        "start": {"num": len(started), "den": len(installs)},
        "save": {"num": len(saved), "den": len(started)},
        "paid": {"num": len(bought), "den": len(shown)},
        "timelapse_empty": {"num": sum(n for e, n in lapse if e), "den": sum(n for _, n in lapse)},
    }


def score(measured: dict, cfg: dict) -> tuple[float, list[dict]]:
    total, terms = 0.0, []
    for name, spec in cfg["terms"].items():
        m = measured[name]
        value = m["value"] if "value" in m else (m["num"] / m["den"] if m["den"] else None)
        if value is None or ("num" in m and m["den"] < cfg["min_base"]):
            terms.append({"term": name, "value": value, "n": m["den"], "loss": None})
            continue
        target = spec["target"]
        if spec.get("lower_is_better"):
            bad = spec.get("bad", min(1.0, 4 * target))
            gap = max(0.0, (value - target) / (bad - target))
        else:
            gap = max(0.0, (target - value) / target)
        loss = spec["weight"] * min(gap, 1.0)
        total += loss
        terms.append({"term": name, "value": round(value, 3), "target": target, "n": m["den"], "loss": round(loss, 3)})
    return round(total, 3), terms


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--weeks", type=int, default=2, help="7-day windows to print, newest first")
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()
    cfg = json.loads(TARGETS.read_text())
    days = 7 * args.weeks + 7 + LAG.days
    # 90 d (all AE keeps): an anon whose earlier events fall outside the lookback would read as new.
    people, lapses = first_times(90), timelapse_rows(days)
    now = datetime.now(UTC)
    out = []
    for k in range(args.weeks):
        end = now - LAG - timedelta(days=7 * k)
        total, terms = score(measure(people, lapses, end), cfg)
        out.append({"window_end": end.strftime("%Y-%m-%d"), "loss": total, "terms": terms})
    if args.json:
        print(json.dumps(out, indent=1))
        return 0
    print(f"max possible {sum(s['weight'] for s in cfg['terms'].values())}")
    for w in out:
        cells = "  ".join(f"{t['term']} {t['value']}/{t.get('target', '-')} n={t['n']}" for t in w["terms"])
        print(f"to {w['window_end']}  loss {w['loss']:.3f}  |  {cells}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
