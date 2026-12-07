#!/usr/bin/env python3
"""Offline, independent screenshot gate for the Noteful V4 renderer project.
Requires Python 3, numpy, Pillow. Does not patch or run the app.
All images must use identical viewport geometry, display scale and color mode.
Reference captures must come from unmodified native rendering, not NFInvokePage.
"""
import argparse
import json
import sys
from pathlib import Path
import numpy as np
from PIL import Image


def read_rgb(path):
    with Image.open(path) as im:
        if im.width * im.height > 16_000_000:
            raise ValueError('Capture exceeds 16 million pixels')
        if im.mode not in ('RGB', 'RGBA'):
            raise ValueError('Use RGB or opaque RGBA screenshots')
        if im.mode == 'RGBA' and im.getchannel('A').getextrema() != (255, 255):
            raise ValueError('Screenshot must be opaque')
        return np.asarray(im.convert('RGB'), dtype=np.int16)


def audit(ref_before, ref_after, test_before, test_after, roi, threshold=12):
    frames = (ref_before, ref_after, test_before, test_after)
    if any(a.shape != frames[0].shape for a in frames) or frames[0].ndim != 3 or frames[0].shape[2] != 3:
        raise ValueError('All four captures must have identical RGB dimensions; do not resize')
    h, w, _ = frames[0].shape
    x0, y0, x1, y1 = roi
    if not (0 <= x0 < x1 <= w and 0 <= y0 < y1 <= h):
        raise ValueError('ROI must be a nonempty rectangle inside the screenshot')
    a, b, c, d = (np.asarray(f[y0:y1, x0:x1], dtype=np.int16) for f in frames)
    native_delta = b - a
    candidate_delta = d - c
    native_strength = np.max(np.abs(native_delta), axis=2)
    candidate_strength = np.max(np.abs(candidate_delta), axis=2)
    edit = native_strength >= threshold
    candidate_edit = candidate_strength >= threshold
    edit_count = int(edit.sum())
    # A reference showing no change is not evidence of a successful edit.
    if edit_count < 4:
        return {'pass': False, 'reason': 'independent reference edit is absent or too small', 'reference_edit_pixels': edit_count}
    # Signed RGB differences detect wrong-color and inverse edits. Compare in
    # the affected region rather than averaging over a mostly unchanged page.
    delta_error = np.max(np.abs(candidate_delta - native_delta), axis=2)
    missing = edit & (candidate_strength < native_strength * 0.5)
    wrong = edit & (delta_error > np.maximum(20, native_strength * 0.35))
    extra = candidate_edit & ~edit & (delta_error >= 24)
    before_error = np.max(np.abs(c - a), axis=2)
    after_error = np.max(np.abs(d - b), axis=2)
    # These are deliberately conservative provisional thresholds, not validated
    # production fidelity limits. Inspect failures for AA/color-space differences.
    tiles = []
    for y in range(0, y1 - y0, 32):
        for x in range(0, x1 - x0, 32):
            sl = np.s_[y:y+32, x:x+32]
            n = int(edit[sl].sum())
            m = int(missing[sl].sum())
            q = int(wrong[sl].sum())
            e = int(extra[sl].sum())
            if (m >= 4 and m / max(1, n) > 0.10) or (q >= 4 and q / max(1, n) > 0.20) or e >= 8:
                tiles.append({'x': x0+x, 'y': y0+y, 'native_edit': n, 'missing': m, 'wrong': q, 'extra': e})
    report = {
        'reference_edit_pixels': edit_count,
        'candidate_edit_pixels': int(candidate_edit.sum()),
        'missing_fraction': float(missing.sum() / edit_count),
        'wrong_delta_fraction': float(wrong.sum() / edit_count),
        'extra_pixels': int(extra.sum()),
        'before_bad_pixels': int((before_error >= 24).sum()),
        'after_bad_pixels': int((after_error >= 24).sum()),
        'failed_tiles': tiles,
    }
    report['pass'] = (not tiles and report['missing_fraction'] <= 0.02 and
                      report['wrong_delta_fraction'] <= 0.05 and
                      report['extra_pixels'] <= max(3, edit_count * 0.02) and
                      report['before_bad_pixels'] <= max(3, edit_count * 0.02) and
                      report['after_bad_pixels'] <= max(3, edit_count * 0.02))
    return report


def selftest():
    # Large unchanged canvas with a small but clearly visible colored stroke.
    a = np.full((384, 512, 3), 255, dtype=np.int16)
    a[20:28, 20:160] = 0  # existing PDF content
    b = a.copy(); b[160:164, 200:240] = (12, 70, 180)
    roi = (0, 0, 512, 384)
    duplicate = b.copy(); duplicate[170:174, 200:240] = (12, 70, 180)
    wrong_color = b.copy(); wrong_color[160:164, 200:240] = (180, 70, 12)
    stale = a.copy(); stale[20:28, 20:160] = 255
    partial = b.copy(); partial[160:164, 224:240] = 255
    cases = [
        ('correct stroke', a,b,a,b,True),
        ('missing stroke', a,b,a,a,False),
        ('partial stroke', a,b,a,partial,False),
        ('duplicated stroke', a,b,a,duplicate,False),
        ('wrong stroke color', a,b,a,wrong_color,False),
        ('unchanged reference', a,a,a,a,False),
        ('erasure', b,a,b,a,True),
        ('missed erasure', b,a,b,b,False),
        ('stale background', a,b,stale,b,False),
        ('undo restores stroke', a,b,a,b,True),
    ]
    for name, r0,r1,t0,t1,expected in cases:
        observed = audit(r0,r1,t0,t1,roi)['pass']
        if observed != expected:
            raise AssertionError(f'{name}: {observed} != {expected}')
    print(f'{len(cases)}/{len(cases)} synthetic checks passed')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--selftest', action='store_true')
    parser.add_argument('--native-before', type=Path)
    parser.add_argument('--native-after', type=Path)
    parser.add_argument('--candidate-before', type=Path)
    parser.add_argument('--candidate-after', type=Path)
    parser.add_argument('--roi', nargs=4, type=int, metavar=('X0','Y0','X1','Y1'))
    parser.add_argument('--confirm-independent-native-reference', action='store_true')
    args = parser.parse_args()
    if args.selftest:
        selftest(); return 0
    paths = (args.native_before, args.native_after, args.candidate_before, args.candidate_after)
    if not all(paths) or not args.roi or not args.confirm_independent_native_reference:
        parser.error('Supply four captures, a fixed ROI and explicit independent-native-reference confirmation')
    if len({p.resolve() for p in paths}) != 4:
        parser.error('Use four separately captured files')
    result = audit(*(read_rgb(p) for p in paths), args.roi)
    print(json.dumps(result, indent=2))
    return 0 if result['pass'] else 1


if __name__ == '__main__':
    sys.exit(main())
