#!/usr/bin/env python3
"""Audit independent camera fixture reports. Does not certify app integration."""
import argparse
import json
import math
import sys
from pathlib import Path

MODES = ('1', '2', '3', 'vector', 'abrupt', 'complexabrupt')


def audit(report, mode, hardware):
    errors = []

    def require(condition, message):
        if not condition:
            errors.append(message)

    def metric(name):
        value = report.get(name)
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
            errors.append(f'missing or invalid metric: {name}')
            return float('nan')
        return value

    require(report.get('scene') is True, 'scene failed')
    require(metric('revision') == 4 and metric('revision_changes') == 3, 'edit/erase/undo revision sequence failed')
    require(bool(report.get('stale_revision_rejected')), 'stale revision accepted')
    require(bool(report.get('final_camera_completed')), 'final camera did not complete')
    require(1 <= metric('settle_submitted_frames') <= 2, 'unexpected stationary submission count')
    require(bool(report.get('raster_pdf')) == (mode not in ('vector', 'abrupt')), 'wrong PDF mode')
    require(bool(report.get('abrupt_reversals')) == (mode in ('abrupt', 'complexabrupt')), 'wrong gesture mode')
    require(metric('test_duration_seconds') >= 4, 'test interval too short')
    require(metric('completed_gpu_commands') > 0, 'no completed GPU commands')
    require(metric('failed_gpu_commands') == 0, 'GPU command failed')
    require(0 < metric('peak_in_flight_frames') <= 2, 'GPU backlog exceeded limit')
    require(0 < metric('distinct_submitted_cameras') <= metric('camera_updates'), 'invalid unique camera count')
    require(metric('distinct_submitted_cameras') <= metric('submitted_frames'), 'invalid submission count')
    failures = report.get('encoding_failures')
    require(isinstance(failures, dict) and bool(failures) and all(type(x) is int and x == 0 for x in failures.values()), 'encoding failure or missing breakdown')
    if hardware:
        require(bool(report.get('display_timestamps_available')), 'no real presentation timestamps')
        # A 0.5 FPS tolerance accounts for boundary/timestamp jitter, not missed refreshes.
        require(metric('presented_fps') >= 59.5, 'presentation rate below 60 FPS target')
        require(metric('maximum_display_gap_ms') <= 17.7, 'display refresh deadline missed')
        require(metric('display_gaps_over_17_7ms') == 0, 'missed display refreshes')
        require(metric('minimum_distinct_displayed_cameras_per_second') >= 59, 'camera updates not sustained at display cadence')
        require(metric('zero_timestamps') == 0, 'invalid presentation timestamp')
        revisions = report.get('displayed_revisions', {})
        require(isinstance(revisions, dict) and all(revisions.get(str(i), 0) > 0 for i in range(1, 5)), 'not all edit revisions presented')
    return errors


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('reports', type=Path, help='directory containing VectorCameraResults-*.json')
    p.add_argument('--hardware', action='store_true', help='require presentation metrics; use only for reports collected on physical hardware')
    args = p.parse_args()
    failures = 0
    for mode in MODES:
        path = args.reports / f'VectorCameraResults-{mode}.json'
        try:
            report = json.loads(path.read_text())
            if not isinstance(report, dict):
                raise ValueError('report is not an object')
            errors = audit(report, mode, args.hardware)
        except (OSError, ValueError, TypeError) as exc:
            errors = [str(exc)]
        failures += bool(errors)
        print(f'{mode}: {"FAIL" if errors else "PASS"}')
        for error in errors:
            print(f'  {error}')
    print('Independent fixture only; live app integration and pixel fidelity require separate evidence.')
    if not args.hardware:
        print('Simulator/functional audit only; no hardware FPS certification.')
    return int(bool(failures))


if __name__ == '__main__':
    sys.exit(main())
