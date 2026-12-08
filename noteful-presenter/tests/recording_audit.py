#!/usr/bin/env python3
"""Measure changed page frames in an iPad or external camera recording.

Requires ffmpeg, ffprobe, and NumPy. Use a stationary camera and a fixed
page-only crop. Start and end should bound a continuous zoom gesture in the
recording. Calibrate the pixel thresholds against idle capture noise.
"""

import argparse
import json
import math
import subprocess

import numpy as np


def probe(path):
    output = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_streams", "-show_frames",
        "-show_entries", "stream=width,height:frame=best_effort_timestamp_time",
        "-of", "json", path,
    ])
    info = json.loads(output)
    streams = info.get("streams", [])
    frames = info.get("frames", [])
    if len(streams) != 1 or len(frames) < 2:
        raise ValueError("The recording must have a video stream with at least two frames")
    try:
        times = np.array([float(frame["best_effort_timestamp_time"]) for frame in frames])
    except (KeyError, ValueError) as error:
        raise ValueError("Video frames must have individual timestamps") from error
    times -= times[0]
    if not np.isfinite(times).all() or not (np.diff(times) > 0).all():
        raise ValueError("Decoded frame timestamps must be finite and strictly increasing")
    return streams[0]["width"], streams[0]["height"], times


def changed_frames(path, crop, times, start, end, pixel_delta, changed_pixels):
    x, y, width, height = crop
    frame_bytes = width * height * 3
    video_filter = f"format=rgb24,crop={width}:{height}:{x}:{y}:exact=1"
    command = [
        "ffmpeg", "-v", "error", "-nostdin", "-noautorotate", "-i", path,
        "-map", "0:v:0", "-vf", video_filter, "-fps_mode", "passthrough",
        "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1",
    ]
    last_changed = None
    changes = []
    with subprocess.Popen(command, stdout=subprocess.PIPE) as decoder:
        for timestamp in times:
            raw = decoder.stdout.read(frame_bytes)
            if len(raw) != frame_bytes:
                raise ValueError("Decoded frame count or pixel format differs from the video metadata")
            if not start <= timestamp <= end:
                continue
            rgb = np.frombuffer(raw, dtype=np.uint8).reshape(-1, 3).astype(np.int16)
            if last_changed is None:
                last_changed = rgb
                continue
            difference = np.max(np.abs(rgb - last_changed), axis=1)
            if np.count_nonzero(difference >= pixel_delta) >= changed_pixels:
                changes.append(float(timestamp))
                last_changed = rgb
        if decoder.stdout.read(1) or decoder.wait() != 0:
            raise ValueError("Video decoder did not finish with the expected frame count")
    return changes


def audit(path, crop, start, end, pixel_delta, changed_pixels):
    stream_width, stream_height, times = probe(path)
    x, y, width, height = crop
    if not (
        x >= 0 and y >= 0 and width > 0 and height > 0
        and x + width <= stream_width and y + height <= stream_height
    ):
        raise ValueError("Crop must be inside the unrotated, original-size recording")
    if not (1 <= pixel_delta <= 255 and 1 <= changed_pixels <= width * height):
        raise ValueError("Pixel thresholds must be within the RGB and crop dimensions")
    if not (math.isfinite(start) and math.isfinite(end) and 0 <= start < end <= times[-1]):
        raise ValueError("Analysis interval must lie within the recording's frame timestamps")

    sampled = times[(times >= start) & (times <= end)]
    if len(sampled) < 2:
        raise ValueError("Analysis interval must contain at least two captured frames")
    changes = changed_frames(path, crop, times, start, end, pixel_delta, changed_pixels)
    sample_gaps = np.diff(sampled)
    change_gaps = np.diff(changes)
    observed_span = float(sampled[-1] - sampled[0])
    return {
        "recording": path,
        "crop_xywh": crop,
        "sampled_interval_seconds": [float(sampled[0]), float(sampled[-1])],
        "capture_samples": len(sampled),
        "capture_sample_rate_hz": (len(sampled) - 1) / observed_span,
        "capture_largest_gap_ms": float(np.max(sample_gaps)) * 1000,
        "changed_frame_count": len(changes),
        "changed_frames_per_second": len(changes) / observed_span,
        "changed_frame_gap_p95_ms": float(np.percentile(change_gaps, 95)) * 1000 if len(change_gaps) else None,
        "largest_gap_including_boundaries_ms": float(np.max(np.diff([sampled[0], *changes, sampled[-1]]))) * 1000,
        "min_channel_delta": pixel_delta,
        "min_changed_pixels": changed_pixels,
        "scope": "Captured page changes. Sharpness and content fidelity require separate pixel comparisons.",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("recording")
    parser.add_argument("--crop", type=int, nargs=4, required=True, metavar=("X", "Y", "WIDTH", "HEIGHT"))
    parser.add_argument("--start", type=float, required=True)
    parser.add_argument("--end", type=float, required=True)
    parser.add_argument("--pixel-delta", type=int, required=True)
    parser.add_argument("--changed-pixels", type=int, required=True)
    args = parser.parse_args()
    try:
        report = audit(args.recording, args.crop, args.start, args.end, args.pixel_delta, args.changed_pixels)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(2, f"{error}\n")
    print(json.dumps(report, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
