#!/usr/bin/env python3
"""Summarize observed presentation and native pixel disagreements."""

import argparse
import csv
import math
import statistics
from collections import Counter, defaultdict
from pathlib import Path


def read_events(path):
    events = defaultdict(list)
    with path.open(newline="") as stream:
        for row in csv.DictReader(line for line in stream if not line.startswith("#")):
            for field in ("time_s", "a", "b", "c", "d"):
                row[field] = float(row[field])
            row["frame"] = int(row["frame"])
            events[row["event"]].append(row)
    return events


def request_key(row):
    # Sequence numbers restart whenever a page recording is rebuilt.
    return row["layer"], row["a"], row["b"]


def direction_by_frame(events):
    direction = {}
    previous_scale = {}
    for row in events["coverage_state"]:
        layer = row["layer"]
        scale = row["a"]
        old = previous_scale.get(layer, scale)
        previous_scale[layer] = scale
        if old > 0 and scale > 0:
            change = math.log(scale / old)
            direction[layer, row["frame"]] = (
                "in" if change > .0003 else "out" if change < -.0003 else "steady"
            )
    return direction


def longest_presentation_run(timestamps):
    longest = run = 1 if timestamps else 0
    # A 60 Hz interval is 16.667 ms. Allow for timestamp precision and
    # scheduling jitter when grouping neighboring presentation refreshes.
    for left, right in zip(timestamps, timestamps[1:]):
        run = run + 1 if 0 < right - left <= .018 else 1
        longest = max(longest, run)
    return longest


def summarize(events):
    requests = {request_key(row): row for row in events["drawable_submitted"]}
    direction = direction_by_frame(events)

    def count_by_request_direction(rows):
        counter = Counter()
        for row in rows:
            submitted = requests.get(request_key(row))
            if submitted is not None:
                key = submitted["layer"], submitted["frame"]
                counter[direction.get(key, "unknown")] += 1
            else:
                counter["unknown"] += 1
        return dict(counter)

    presented = [row for row in events["drawable_presented"] if row["c"] > 0]
    committed = events["drawable_committed"]
    timestamps = sorted({row["c"] for row in presented})
    latency_ms = [(row["c"] - row["b"]) * 1000 for row in presented]
    disagreement = [(row["time_s"], int(row["a"]), int(row["b"]), int(row["c"]))
                    for row in events["native_grid_checked"] if row["b"] or row["c"]]
    return {
        "committed": len(committed),
        "presented": len(presented),
        "committed_by_direction": count_by_request_direction(committed),
        "presented_by_direction": count_by_request_direction(presented),
        "presentation_latency_median_ms": statistics.median(latency_ms) if latency_ms else None,
        "longest_run_near_60_hz_frames": longest_presentation_run(timestamps),
        "native_grid_checks": len(events["native_grid_checked"]),
        "native_grid_checks_with_disagreement": disagreement,
        "last_presented_callback_s": max((row["time_s"] for row in presented), default=None),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("traces", type=Path, nargs="+")
    args = parser.parse_args()
    for path in args.traces:
        print(path.name)
        for name, value in summarize(read_events(path)).items():
            print(f"  {name}: {value}")
