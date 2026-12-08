#!/usr/bin/env python3
"""Make quieter local copies of the original WorldReactions water-splash sounds."""

import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from urllib.parse import urlencode


FILE_IDS = (
    4531307, 4531309, 4531311, 4531313, 4531315,
    4531317, 4531319, 4531321, 4531323, 4531325,
)
DEFAULT_GAIN_DB = -6.0
MEDIA = Path(__file__).resolve().parents[1] / "Media" / "LocalWaterSplash"


def download_clip(file_id, build, path):
    query = urlencode({"version": build})
    subprocess.run(
        [
            "curl", "-fLsS", "--max-time", "30",
            f"https://wago.tools/api/casc/{file_id}?download&{query}", "-o", str(path),
        ],
        check=True,
    )
    with path.open("rb") as audio:
        header = audio.read(4)
    if header != b"OggS":
        raise ValueError(f"FileDataID {file_id} for build {build} did not return Ogg audio")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--source", type=Path, help="Directory containing the original <FileDataID>.ogg files")
    source.add_argument("--build", help="Forever client build to retrieve the originals for from wago.tools")
    parser.add_argument(
        "--gain", type=float, default=DEFAULT_GAIN_DB,
        help=f"Volume adjustment in dB (default: {DEFAULT_GAIN_DB:g})",
    )
    args = parser.parse_args()

    gain_filter = f"volume={args.gain:g}dB"
    with TemporaryDirectory(dir=MEDIA.parent) as temporary:
        directory = Path(temporary)
        for file_id in FILE_IDS:
            source_file = (args.source or directory) / f"{file_id}.ogg"
            if args.build:
                download_clip(file_id, args.build, source_file)
            subprocess.run(
                [
                    "ffmpeg", "-hide_banner", "-loglevel", "error", "-i", str(source_file),
                    "-af", gain_filter, "-c:a", "libmp3lame", "-q:a", "2", str(directory / f"{file_id}.mp3"),
                ],
                check=True,
            )
        MEDIA.mkdir(exist_ok=True)
        for file_id in FILE_IDS:
            (directory / f"{file_id}.mp3").replace(MEDIA / f"{file_id}.mp3")


if __name__ == "__main__":
    main()
