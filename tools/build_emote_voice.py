#!/usr/bin/env python3
"""Build German or English emote data and optional speech clips.

Select --manifest for the desired voice. Export EmotesText, EmotesTextSound
and EmotesTextData in its locale for the
manifest's build from wago.tools/db2 into --tables. Pass Blizzard's
ChatEmoteConstants.lua with --constants. Add --reference and --model to render
speech with mlx-audio. Reference recordings and model caches stay outside the
addon. Requires ffmpeg for MP3 output and external Praat for optional prosody.
"""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "tools" / "emote_voice_deDE.json"
SKYBORNE_RACES = (95, 96)
VOICE_RACES = {1: "Human", 2: "Orc", 3: "Dwarf", 4: "NightElf", 7: "Gnome", **dict.fromkeys(SKYBORNE_RACES, "Skyborne")}
VOICE_SEXES = {0: "Male", 1: "Female"}


def clip_lines(manifest):
    """Expand spoken alternatives while keeping existing base filenames stable."""
    lines = dict(manifest["lines"])
    for token, alternatives in manifest.get("variants", {}).items():
        if token not in manifest["lines"] or not re.fullmatch(r"[A-Z0-9]+", token):
            raise ValueError(f"Unknown variant emote: {token}")
        if not isinstance(alternatives, list) or not alternatives:
            raise ValueError(f"Missing alternatives: {token}")
        seen = {manifest["lines"][token].strip().casefold()}
        for index, text in enumerate(alternatives, 2):
            if not isinstance(text, str) or not text.strip() or text.strip().casefold() in seen:
                raise ValueError(f"Empty or duplicate alternative: {token}_{index}")
            seen.add(text.strip().casefold())
            lines[f"{token}_{index}"] = text
    return lines


def variant_data(manifest):
    clip_lines(manifest)
    name = "EmoteVoiceVariantsEN" if manifest.get("locale", "deDE") == "enUS" else "EmoteVoiceVariants"
    output = ["", "-- Number of speech recordings per emote; base clip remains variant 1.",
              f"ns.{name} = {{"]
    for token, alternatives in manifest.get("variants", {}).items():
        output.append(f"\t{token} = {len(alternatives) + 1},")
    output.extend(["}", ""])
    return "\n".join(output)


def pending_clips(manifest, destination, only=None, overwrite=False, reference=None, exact=False):
    """Preserve an approved reference clip, including explicit overwrite runs."""
    pinned = manifest.get("reference_token")
    if pinned:
        if pinned not in manifest["lines"] or not re.fullmatch(r"[A-Z0-9_]+", pinned):
            raise ValueError("Invalid approved reference token")
        clip = destination / f"{pinned}.mp3"
        expected = manifest.get("reference_sha256")
        if not clip.is_file() or hashlib.sha256(clip.read_bytes()).hexdigest() != expected:
            raise ValueError(f"Approved {pinned} reference clip is missing or changed")
    expected = manifest.get("reference_sha256")
    if reference is not None and expected and hashlib.sha256(Path(reference).read_bytes()).hexdigest() != expected:
        raise ValueError("The supplied reference does not match this voice profile")
    return [
        token for token in clip_lines(manifest)
        if token != pinned and (not only or token in only or (not exact and token.rsplit("_", 1)[0] in only))
        and (overwrite or not (destination / f"{token}.mp3").exists())
    ]


def prepare_pcm(audio):
    """Keep waveform ratios intact while leaving headroom before PCM export."""
    import numpy as np

    samples = np.asarray(audio, dtype=np.float32)
    peak = float(np.max(np.abs(samples)))
    if peak > 0.98:
        samples = samples * (0.98 / peak)
    return samples


def shape_prosody(audio, sample_rate, settings, praat="praat"):
    """Run the optional pitch-contour stage in a separate Praat process."""
    if not settings:
        return audio
    import numpy as np
    from scipy.io import wavfile

    spread = float(settings["pitch_spread"])
    limit = float(settings["max_shift_semitones"])
    if not np.isfinite([spread, limit]).all() or not 1 <= spread <= 1.25 or not 0 <= limit <= 1:
        raise ValueError("Prosody requires pitch_spread 1–1.25 and max_shift_semitones 0–1")
    if spread == 1 or limit == 0:
        return audio
    with tempfile.TemporaryDirectory(prefix="emote-prosody-") as folder:
        source, target = Path(folder) / "input.wav", Path(folder) / "output.wav"
        wavfile.write(source, sample_rate, audio.astype(np.float32))
        process = subprocess.run([
            str(praat), "--no-pref-files", "--no-plugins", "--FULL-TRUST", "--run", str(ROOT / "tools/process_emote_prosody.praat"),
            str(source), str(target), str(spread), str(limit),
        ], capture_output=True, text=True)
        if process.returncode or process.stderr.strip():
            raise RuntimeError(process.stderr.strip() or "Praat prosody processing failed")
        if process.stdout.strip() == "unchanged":
            return audio
        rate, result = wavfile.read(target)
    if rate != sample_rate or len(result) != len(audio) or not np.isfinite(result).all():
        raise ValueError("Invalid prosody resynthesis")
    if np.issubdtype(result.dtype, np.signedinteger):
        result = result.astype(np.float32) / (np.iinfo(result.dtype).max + 1)
    return result.astype(np.float32)


def read_table(folder, name):
    with (folder / (name + ".csv")).open(encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))


def delivery_manifest(manifest, expressive):
    style = manifest.get("expressive")
    if not style:
        if expressive:
            raise ValueError("This profile has no expressive recordings")
        return manifest
    tokens = set(style["emotes"])
    if not tokens or not tokens <= manifest["lines"].keys():
        raise ValueError("Invalid expressive emote list")
    selected = tokens if expressive else manifest["lines"].keys() - tokens
    result = dict(manifest)
    if expressive:
        for key in ("reference_file_ids", "reference_text", "reference_sha256", "seed", "temperature", "voice_filter", "prosody"):
            result[key] = style[key]
    for key in ("lines", "variants"):
        result[key] = {token: value for token, value in manifest[key].items() if token in selected}
    return result


def build_data(manifest, tables, constants):
    tokens = set(re.findall(r'EMOTE\d+_TOKEN\s*=\s*"([^"]+)"', constants.read_text()))
    sounds = [row for row in read_table(tables, "EmotesTextSound") if int(row["SoundID"]) > 0]
    emote_rows = [row for row in read_table(tables, "EmotesText") if row["Name"] in tokens]
    catalogues = {}
    for race in VOICE_RACES:
        for sex in VOICE_SEXES:
            voiced = {
                int(row["EmotesTextID"]) for row in sounds
                if int(row["RaceID"]) in (0, race) and int(row["SexID"]) in (-1, sex)
            }
            catalogues[race, sex] = [row for row in emote_rows if int(row["ID"]) not in voiced]
    profile = manifest["race_id"], manifest["sex_id"]
    if profile not in catalogues:
        raise ValueError("Unsupported race or sex for the emote catalogue")
    shared = catalogues[1, 0]
    if any(catalogue != shared for (race, _), catalogue in catalogues.items() if race not in SKYBORNE_RACES):
        raise ValueError("Supported races or sexes differ in native voice coverage; separate catalogues required")
    skyborne = manifest["race_id"] in SKYBORNE_RACES
    emotes = shared
    if skyborne:
        silent_ids = set.intersection(*(
            {row["ID"] for row in catalogue}
            for (race, _), catalogue in catalogues.items() if race in SKYBORNE_RACES
        ))
        emotes = [row for row in shared if row["ID"] in silent_ids]
        if len(emotes) != len(silent_ids):
            raise ValueError("Skyborne need an emote outside the shared catalogue")
    selected = {row["Name"] for row in emotes}
    if selected != set(manifest["lines"]):
        raise ValueError(f"Missing lines: {selected - set(manifest['lines'])}; "
                         f"unexpected lines: {set(manifest['lines']) - selected}")
    if skyborne:
        if set(manifest.get("variants", {})) != selected or any(len(lines) != 2 for lines in manifest["variants"].values()):
            raise ValueError("Skyborne emotes must have the shared catalogue's three recordings")
        clip_lines(manifest)
        output = [
            "-- Generated by tools/build_emote_voice.py from the Forever client tables.",
            f"-- Build {manifest['build']}; additional native emotes across both Skyborne factions and sexes.",
            "local _, ns = ...",
            "",
            "ns.EmoteVoiceSkyborneNative = {",
            *(f"\t{token} = true," for token in sorted({row["Name"] for row in shared} - selected)),
            "}",
            "",
        ]
        (ROOT / "Data/EmoteVoiceSkyborne.lua").write_text("\n".join(output), encoding="utf-8")
        print(f"{len(emotes)} common silent Skyborne emotes", flush=True)
        return
    formats = {}
    for row in read_table(tables, "EmotesTextData-" + manifest["locale"]):
        if int(row["RelationshipFlags"]) in (2, 6) and row["Text_lang"]:
            formats.setdefault(int(row["EmotesTextID"]), []).append(row["Text_lang"])
    output = [
        "-- Generated by tools/build_emote_voice.py from the Forever client tables.",
        f"-- Build {manifest['build']}, {manifest['locale']}; human, orc, dwarf, night elf and gnome catalogues verified equal for both sexes.",
        "-- Emotes with an existing native voice are excluded.",
        "local _, ns = ...",
        "",
        "ns.EmoteVoiceDataEN = {" if manifest["locale"] == "enUS" else "ns.EmoteVoiceData = {",
    ]
    for row in emotes:
        text_formats = list(dict.fromkeys(formats.get(int(row["ID"]), [])))
        if not text_formats and row["Name"] not in {"SIT", "STAND"}:
            raise ValueError(f"No {manifest['locale']} self-emote text for {row['Name']}")
        values = [row["Name"], *text_formats]
        output.append("\t{ " + ", ".join(json.dumps(value, ensure_ascii=False)
                                         for value in values) + " },")
    output.extend(["}", variant_data(manifest)])
    name = "EmoteVoiceEN.lua" if manifest["locale"] == "enUS" else "EmoteVoice.lua"
    (ROOT / "Data" / name).write_text("\n".join(output), encoding="utf-8")
    print(f"{len(emotes)} silent emotes, {len(emote_rows) - len(emotes)} registered native voiced emotes excluded", flush=True)


def render(manifest, args):
    locale, voice = manifest["locale"], manifest.get("voice", "DwarfMale")
    race = VOICE_RACES.get(manifest["race_id"])
    sex = VOICE_SEXES.get(manifest["sex_id"])
    if locale not in {"deDE", "enUS"} or not race or not sex or voice != race + sex:
        raise ValueError("Voice profile does not match its language, race or sex")
    destination = ROOT / "Media" / "EmoteVoice" / locale / voice
    destination.mkdir(parents=True, exist_ok=True)
    pending = pending_clips(manifest, destination, args.only, args.overwrite, args.reference, args.exact)
    if not pending:
        note = "; approved reference retained" if manifest.get("reference_token") else ""
        print("No speech clips require rendering" + note, flush=True)
        return
    import mlx.core as mx
    import numpy as np
    from mlx_audio.audio_io import write
    from mlx_audio.tts.utils import load_model

    model = load_model(str(args.model))
    lines = clip_lines(manifest)
    voice_filter = manifest.get("voice_filter", "anull")
    with tempfile.TemporaryDirectory(prefix=".render-", dir=destination) as folder:
        source = Path(folder) / "speech.wav"
        encoded = Path(folder) / "speech.mp3"
        for offset in range(0, len(pending), args.batch_size):
            batch = pending[offset:offset + args.batch_size]
            mx.random.seed(manifest["seed"] + offset)
            # 12 seconds exceeds the 140-token limit at 12.5 frames/second.
            # Return one complete target-only chunk without decoding the reference again.
            results = model.batch_generate(
                texts=[lines[token] for token in batch],
                ref_audio=str(args.reference), ref_text=manifest["reference_text"],
                lang_code="German" if locale == "deDE" else "English",
                max_tokens=140, temperature=manifest.get("temperature", 0.7),
                repetition_penalty=1.05, verbose=False, stream=True, streaming_interval=12.0,
            )
            for result in results:
                token = batch[result.sequence_idx]
                if result.token_count >= 140:
                    raise ValueError(f"Speech reached its token limit: {token}")
                audio = np.asarray(result.audio)
                if not np.isfinite(audio).all() or not 0.25 < len(audio) / result.sample_rate < 10:
                    raise ValueError(f"Invalid speech audio: {token}")
                audio = shape_prosody(audio, result.sample_rate, manifest.get("prosody"), args.praat)
                audio = prepare_pcm(audio)
                write(str(source), audio, result.sample_rate)
                target = destination / f"{token}.mp3"
                # Trim only leading/trailing silence. Interior speech pauses remain.
                filters = (
                    "silenceremove=start_periods=1:start_duration=0.015:start_threshold=-45dB,"
                    "areverse,silenceremove=start_periods=1:start_duration=0.015:start_threshold=-45dB,"
                    f"areverse,highpass=f=60,{voice_filter},loudnorm=I=-20:TP=-2:LRA=7,"
                    "afade=t=in:d=0.005,apad=pad_dur=0.08"
                )
                subprocess.run([
                    "ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-i", str(source),
                    "-af", filters, "-ac", "1", "-ar", "24000", "-c:a", "libmp3lame",
                    "-q:a", "3", str(encoded),
                ], check=True)
                encoded.replace(target)
                print(f"{offset + result.sequence_idx + 1}/{len(pending)} {token} "
                      f"{len(audio) / result.sample_rate:.2f}s", flush=True)
            mx.clear_cache()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, default=MANIFEST)
    parser.add_argument("--tables", type=Path)
    parser.add_argument("--constants", type=Path)
    references = parser.add_mutually_exclusive_group()
    references.add_argument("--reference", type=Path)
    references.add_argument("--expressive-reference", type=Path, help="reference for the profile's expressive emotes")
    parser.add_argument("--model", type=Path)
    parser.add_argument("--praat", default="praat", help="external Praat executable for optional prosody")
    parser.add_argument("--batch-size", type=int, default=4)
    parser.add_argument("--only", nargs="+")
    parser.add_argument("--exact", action="store_true", help="select named recordings only, without their alternatives")
    parser.add_argument("--overwrite", action="store_true")
    args = parser.parse_args()
    if bool(args.tables) != bool(args.constants):
        parser.error("--tables and --constants must be supplied together")
    reference = args.reference or args.expressive_reference
    if bool(reference) != bool(args.model):
        parser.error("a reference and --model must be supplied together")
    if not args.tables and not reference:
        parser.error("supply --tables/--constants, --reference/--model, or both")
    if args.batch_size < 1:
        parser.error("--batch-size must be positive")
    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    if args.only and not set(args.only) <= clip_lines(manifest).keys():
        parser.error("--only contains an unknown emote token")
    if args.tables:
        build_data(manifest, args.tables, args.constants)
    if reference:
        try:
            manifest = delivery_manifest(manifest, bool(args.expressive_reference))
        except ValueError as error:
            parser.error(str(error))
        if args.only and not set(args.only) <= clip_lines(manifest).keys():
            parser.error("--only must match the emotes for the selected reference")
        args.reference = reference
        render(manifest, args)


if __name__ == "__main__":
    main()
