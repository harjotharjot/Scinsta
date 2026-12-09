#!/usr/bin/env python3
"""Analyze physical-device viewport traces. Never infer visual fidelity from FPS."""
import argparse
import csv
import json
import math
import statistics
from collections import Counter, defaultdict
from pathlib import Path

FIELDS = ("time_s", "frame", "event", "layer", "a", "b", "c", "d")


def load(path):
    lines = path.read_text().splitlines()
    header = next((s for s in lines if s.startswith("# NFViewport diagnostic,")), "")
    meta = dict(p.split("=", 1) for p in header.split(",")[1:] if "=" in p)
    reader = csv.DictReader(s for s in lines if not s.startswith("#"))
    if tuple(reader.fieldnames or ()) != FIELDS:
        raise ValueError("Unexpected viewport CSV schema")
    rows = []
    for row in reader:
        for k in ("time_s", "a", "b", "c", "d"):
            row[k] = float(row[k])
            if not math.isfinite(row[k]):
                raise ValueError("Nonfinite trace measurement")
        row["frame"] = int(row["frame"])
        rows.append(row)
    return meta, rows


def zoom_windows(rows):
    # Use observed scale changes, independently of renderer eligibility.
    last = {}
    windows = defaultdict(list)
    for r in rows:
        if r["event"] != "coverage_state":
            continue
        layer, sx, sy, t = r["layer"], r["a"], r["b"], r["time_s"]
        old = last.get(layer)
        last[layer] = (sx, sy, t)
        if not old or min(sx, sy, old[0], old[1]) <= 0:
            continue
        if max(abs(math.log(sx/old[0])), abs(math.log(sy/old[1]))) <= .0003:
            continue
        group = windows[layer]
        if group and t-group[-1][1] <= .12:
            group[-1][1] = t
        else:
            group.append([old[2], t])
    return [(layer, a, b) for layer, group in windows.items() for a,b in group if b-a >= .5]


def audit(meta, rows):
    by = defaultdict(list)
    for row in rows:
        by[row["event"]].append(row)
    counts = Counter(r["event"] for r in rows)
    problems = []
    if meta.get("init_status") != "5":
        problems.append("Renderer initialization not established")
    if meta.get("dropped") != "0" or meta.get("events") != str(len(rows)):
        problems.append("Trace incomplete or dropped events")
    if counts["record_start"] != 1 or counts["record_stop"] != 1:
        problems.append("Missing start or stop")
    keys = lambda r: (r["layer"], r["a"], r["b"])
    requests = {keys(r):r for r in by["drawable_submitted"]}
    presentations = defaultdict(list)
    latencies = []
    unmatched = 0
    for r in by["drawable_presented"]:
        q = requests.get(keys(r))
        if not q or r["c"] <= 0 or r["c"] < r["b"]:
            unmatched += 1
            continue
        delay = r["c"]-r["b"]
        # Project the actual display timestamp onto the trace clock using
        # its own request event, not the delayed presented-handler callback.
        presentations[r["layer"]].append(q["time_s"]+delay)
        latencies.append(delay*1000)
    if unmatched:
        problems.append("Unmatched or invalid presentation timestamps")
    windows = []
    for layer, a, b in zoom_windows(rows):
        ts = sorted(set(t for t in presentations[layer] if a <= t <= b))
        gaps = [v-u for u,v in zip(ts,ts[1:])]
        # Include window boundaries so a late startup cannot hide a long gap.
        gaps += [ts[0]-a, b-ts[-1]] if ts else [b-a]
        fallback = sum(1 for r in rows if r["layer"] == layer and a <= r["time_s"] <= b
                       and r["event"] in ("drawable_behind_native","drawable_hidden","drawable_fallback","drawable_unavailable","drawable_discarded"))
        fps = (len(ts)-1)/(ts[-1]-ts[0]) if len(ts)>1 and ts[-1]>ts[0] else 0
        windows.append(dict(layer=layer,start_s=a,end_s=b,duration_s=b-a,
                            displayed=len(ts),fps=round(fps,3),
                            maximum_gap_ms=round(max(gaps)*1000,3),fallback_events=fallback,
                            passes=bool(fps>=59.5 and max(gaps)<=.0177 and fallback==0)))
    if not windows:
        problems.append("No sustained scale-changing window")
    if any(not w["passes"] for w in windows):
        problems.append("At least one zoom window missed cadence or recorded fallback")
    verdicts = by["whole_page_verdict"]
    if not any(r["a"]==1 for r in verdicts):
        problems.append("No successful whole-page comparison")
    if any(r["a"]!=1 for r in verdicts):
        problems.append("At least one whole-page comparison rejected")
    resets = Counter("preview_only" if r["a"]==0 and r["b"] else "snapshot_or_other"
                     for r in by["revision_components"] if r["c"] and r["d"])
    if resets:
        problems.append("Previously approved page invalidated during zoom")
    edits = [r for r in by["edit_transition"] if r["d"]]
    recoveries = [r["a"] for r in by["edit_recovery_presented"] if r["a"]>=0]
    if not edits or not recoveries:
        problems.append("No edit recovery evidence")
    return {
        "telemetry_gate": "FAIL_OR_INCOMPLETE" if problems else "PASS_OBSERVED_METRICS",
        "problems": problems,
        "zoom_windows": windows,
        "total_zoom_seconds": round(sum(w["duration_s"] for w in windows),3),
        "reference_attempts": counts["whole_page_reference"],
        "complete_reference_attempts": sum(r["b"]==1 for r in by["whole_page_reference"]),
        "whole_page_comparisons": len(verdicts),
        "approved_page_comparisons": sum(r["a"]==1 for r in verdicts),
        "zoom_revision_resets": dict(resets),
        "presented_frames": len(latencies),
        "median_request_to_present_ms": round(statistics.median(latencies),3) if latencies else None,
        "possible_edit_ends":len(edits),
        "edit_recovery_events":len(recoveries),
        "edit_recovery_ms":recoveries,
        "manual_evidence_required":["visible sharpness","live stroke fidelity","erasing/undo/redo","persistence","startup popup","crash and memory checks"],
        "limitations":"Scale-change windows and fallback events are observations, not proof of complete frame coverage. Possible edit ends include non-edit touches. This is not a release certification."
    }


def self_test():
    # Validate the parser's decision logic, not renderer performance.
    def r(t,event,a=0,b=0,c=0,d=0):
        return dict(time_s=t,frame=round(t*60),event=event,layer="1",a=a,b=b,c=c,d=d)
    rows=[r(0,"record_start"),r(0,"whole_page_reference",1,1),r(0,"whole_page_verdict",1,1)]
    for i in range(61):
        t=i/60
        rows.extend([r(t,"coverage_state",1+i*.01,1+i*.01),
                     r(t,"drawable_submitted",i,100+t),
                     r(t+.001,"drawable_presented",i,100+t,100+t+.001)])
    rows.extend([r(1.1,"edit_transition",0,0,0,1),r(1.2,"edit_recovery_presented",100),r(1.3,"record_stop")])
    meta=dict(init_status="5",dropped="0",events=str(len(rows)))
    assert audit(meta,rows)["telemetry_gate"]=="PASS_OBSERVED_METRICS"
    rows.append(r(.3,"drawable_behind_native"))
    meta["events"]=str(len(rows))
    assert audit(meta,rows)["telemetry_gate"]=="FAIL_OR_INCOMPLETE"
    print("Telemetry audit self-test passed")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("trace",type=Path,nargs="?")
    p.add_argument("--self-test",action="store_true")
    a=p.parse_args()
    if a.self_test:
        self_test()
        return 0
    if not a.trace:
        p.error("trace required")
    meta,rows=load(a.trace)
    report=audit(meta,rows)
    print(json.dumps(report,indent=2))
    return int(report["telemetry_gate"]!="PASS_OBSERVED_METRICS")


if __name__=="__main__":
    raise SystemExit(main())
