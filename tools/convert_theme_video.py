#!/usr/bin/env python3
"""Create a permanent, silent Ogg Theora background for a Gugu Groove theme."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile


def convert(source: Path, destination: Path, delete_source: bool) -> None:
    if source.suffix.lower() != ".mp4" or not source.is_file():
        raise ValueError("Choose an existing .mp4 file.")
    if destination.suffix.lower() != ".ogv":
        raise ValueError("The output file must have the .ogv extension.")
    if destination.exists():
        raise ValueError(f"Output already exists: {destination}")

    ffmpeg = shutil.which("ffmpeg")
    ffprobe = shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        raise ValueError("Install FFmpeg with ffprobe and libtheora support and add it to PATH.")
    encoders = subprocess.check_output([ffmpeg, "-hide_banner", "-encoders"], text=True)
    if not any(line.split()[1:2] == ["libtheora"] for line in encoders.splitlines()):
        raise ValueError("This FFmpeg build lacks libtheora. Use a build with Theora encoding support.")

    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".theme-video-", dir=destination.parent) as staging:
        temporary = Path(staging) / "video.ogv"
        subprocess.run([
            ffmpeg, "-hide_banner", "-nostdin", "-loglevel", "error", "-xerror",
            "-i", str(source), "-map", "0:v:0", "-an", "-sn", "-dn",
            "-vf", "scale=w='min(iw,1920)':h='min(ih,1080)':force_original_aspect_ratio=decrease:force_divisible_by=2",
            "-fpsmax", "30", "-c:v", "libtheora", "-pix_fmt", "yuv420p",
            "-q:v", "6", "-g", "64", str(temporary),
        ], check=True)
        metadata = subprocess.check_output([
            ffprobe, "-v", "error", "-show_entries", "stream=codec_name,codec_type:format=duration",
            "-of", "json", str(temporary),
        ])
        video = json.loads(metadata)
        if video.get("streams") != [{"codec_name": "theora", "codec_type": "video"}] or float(video["format"]["duration"]) <= 0:
            raise ValueError("Output is not a playable, silent Ogg Theora video.")
        if delete_source:
            subprocess.run([
                ffmpeg, "-nostdin", "-v", "error", "-xerror", "-i", str(temporary),
                "-map", "0:v:0", "-f", "null", "-",
            ], check=True)
        if destination.exists():
            raise ValueError(f"Output already exists: {destination}")
        temporary.replace(destination)

    if delete_source:
        source.unlink()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="source MP4")
    parser.add_argument("output", type=Path, nargs="?", help="destination OGV (default: beside the input)")
    parser.add_argument("--delete-source", action="store_true", help="delete the MP4 after the final OGV is verified and saved")
    args = parser.parse_args()
    output = args.output or args.source.with_suffix(".ogv")
    try:
        convert(args.source.absolute(), output.absolute(), args.delete_source)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Conversion failed: {error}\n")
    print(f"Saved silent theme video: {output}")


if __name__ == "__main__":
    main()
