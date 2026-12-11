"""Offline audio checks; run with the renderer's NumPy/SciPy/Praat environment."""

import importlib.util
import hashlib
import json
from pathlib import Path
import re
import tempfile
import unittest
import os

import numpy as np


spec = importlib.util.spec_from_file_location(
    "emote_builder", Path(__file__).resolve().parents[1] / "tools/build_emote_voice.py"
)
builder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builder)


class ProsodyTests(unittest.TestCase):
    rate = 24000
    settings = {"pitch_spread": 1.15, "max_shift_semitones": 0.75}

    def peak(self, audio, start, end):
        part = audio[int(start * self.rate):int(end * self.rate)]
        spectrum = abs(np.fft.rfft(part * np.hanning(len(part)), n=65536))
        return np.fft.rfftfreq(65536, 1 / self.rate)[np.argmax(spectrum)]

    def test_disabled_and_unvoiced_audio_stay_unchanged(self):
        noise = np.random.default_rng(17).normal(0, 0.03, self.rate).astype(np.float32)
        np.testing.assert_array_equal(builder.shape_prosody(noise, self.rate, None, os.environ.get("PRAAT", "praat")), noise)
        np.testing.assert_array_equal(builder.shape_prosody(noise, self.rate, self.settings, os.environ.get("PRAAT", "praat")), noise)

    def test_melody_expands_without_a_global_pitch_or_duration_change(self):
        time = np.arange(self.rate * 2) / self.rate
        frequency = np.where(time < 0.6, 140, np.where(time < 1.3, 180, 225))
        audio = (0.15 * np.sin(2 * np.pi * np.cumsum(frequency) / self.rate)).astype(np.float32)
        result = builder.shape_prosody(audio, self.rate, self.settings, os.environ.get("PRAAT", "praat"))
        self.assertEqual(len(result), len(audio))
        self.assertTrue(np.isfinite(result).all())
        peaks = np.array([self.peak(result, a, b) for a, b in [(0.2, 0.45), (0.85, 1.1), (1.55, 1.8)]])
        shifts = 12 * np.log2(peaks / [140, 180, 225])
        self.assertLess(shifts[0], -0.3)
        self.assertGreater(shifts[2], 0.3)
        self.assertLess(abs(shifts[1]), 0.15)
        self.assertLessEqual(abs(shifts).max(), 0.8)

    def test_invalid_controls_are_rejected(self):
        audio = np.zeros(self.rate, dtype=np.float32)
        for spread, limit in [(float("nan"), 0.75), (1.5, 0.75), (1.15, -1)]:
            with self.subTest(spread=spread, limit=limit), self.assertRaises(ValueError):
                builder.shape_prosody(audio, self.rate, {"pitch_spread": spread, "max_shift_semitones": limit}, os.environ.get("PRAAT", "praat"))

    def test_pcm_headroom_preserves_the_waveform_instead_of_clipping(self):
        time = np.arange(self.rate) / self.rate
        loud = (2 * np.sin(2 * np.pi * 180 * time)).astype(np.float32)
        result = builder.prepare_pcm(loud)
        self.assertLessEqual(abs(result).max(), 0.980001)
        self.assertGreater(np.corrcoef(loud, result)[0, 1], 0.999999)
        quiet = loud * 0.1
        np.testing.assert_array_equal(builder.prepare_pcm(quiet), quiet)

    def test_resynthesis_cannot_clip_the_intermediate_pcm(self):
        time = np.arange(self.rate) / self.rate
        audio = (2 * np.sin(2 * np.pi * 180 * time)).astype(np.float32)
        result = builder.shape_prosody(audio, self.rate, self.settings, os.environ.get("PRAAT", "praat"))
        self.assertLessEqual(abs(result).max(), 0.981)
        self.assertGreater(abs(result).max(), 0.95)
        self.assertLess(np.mean(abs(result) > 0.97), 0.2)


class ReferenceClipTests(unittest.TestCase):
    def fixture(self, folder):
        clip = Path(folder) / "BOW.mp3"
        clip.write_bytes(b"approved reference")
        manifest = {
            "lines": {"BOW": "Zu euren Diensten!", "ANGRY": "Jetzt reicht es mir aber!"},
            "reference_token": "BOW",
            "reference_sha256": hashlib.sha256(clip.read_bytes()).hexdigest(),
        }
        return clip, manifest

    def test_approved_clip_is_preserved_even_when_overwriting(self):
        with tempfile.TemporaryDirectory() as folder:
            clip, manifest = self.fixture(folder)
            self.assertEqual(builder.pending_clips(manifest, Path(folder), overwrite=True, reference=clip), ["ANGRY"])
            self.assertEqual(builder.pending_clips(manifest, Path(folder), only=["BOW"], overwrite=True, reference=clip), [])
            self.assertEqual(clip.read_bytes(), b"approved reference")

    def test_changed_reference_and_conditioning_audio_are_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            clip, manifest = self.fixture(folder)
            other = Path(folder) / "other.mp3"
            other.write_bytes(b"different voice")
            with self.assertRaises(ValueError):
                builder.pending_clips(manifest, Path(folder), overwrite=True, reference=other)
            clip.write_bytes(b"changed approved clip")
            with self.assertRaises(ValueError):
                builder.pending_clips(manifest, Path(folder), overwrite=True, reference=clip)

    def test_legacy_profiles_can_still_regenerate_bow(self):
        with tempfile.TemporaryDirectory() as folder:
            _, manifest = self.fixture(folder)
            manifest.pop("reference_token")
            self.assertEqual(builder.pending_clips(manifest, Path(folder), overwrite=True), ["BOW", "ANGRY"])

    def test_variants_expand_and_selected_emotes_keep_the_approved_base(self):
        with tempfile.TemporaryDirectory() as folder:
            clip, manifest = self.fixture(folder)
            manifest["variants"] = {"BOW": ["Meinen Respekt!", "Es ist mir eine Ehre."]}
            lines = builder.clip_lines(manifest)
            self.assertEqual(lines["BOW"], manifest["lines"]["BOW"])
            self.assertEqual(lines["BOW_2"], "Meinen Respekt!")
            self.assertEqual(builder.pending_clips(manifest, Path(folder), only=["BOW"],
                                                 overwrite=True, reference=clip), ["BOW_2", "BOW_3"])
            self.assertEqual(builder.pending_clips(manifest, Path(folder), only=["BOW_3"],
                                                 overwrite=True, reference=clip), ["BOW_3"])
            self.assertIn("BOW = 3,", builder.variant_data(manifest))
            self.assertEqual(builder.pending_clips(manifest, Path(folder), only=["BOW"],
                                                 overwrite=True, reference=clip, exact=True), [])
            manifest["variants"]["ANGRY"] = ["Es reicht!"]
            self.assertEqual(builder.pending_clips(manifest, Path(folder), only=["ANGRY"],
                                                 overwrite=True, reference=clip, exact=True), ["ANGRY"])
            self.assertEqual(builder.pending_clips(manifest, Path(folder), only=["ANGRY"],
                                                 overwrite=True, reference=clip), ["ANGRY", "ANGRY_2"])

    def test_invalid_alternatives_are_rejected(self):
        for variants in [{"UNKNOWN": ["Hello"]}, {"BOW": []}, {"BOW": [""]},
                         {"BOW": ["Zu euren Diensten!"]}, {"BOW": ["Guten Tag", "GUTEN TAG"]}]:
            with self.subTest(variants=variants), self.assertRaises(ValueError):
                builder.clip_lines({"lines": {"BOW": "Zu euren Diensten!"}, "variants": variants})

    def test_runtime_catalogue_matches_the_complete_manifest(self):
        root = Path(__file__).resolve().parents[1]
        manifest = json.loads((root / "tools/emote_voice_deDE.json").read_text())
        self.assertEqual(len(manifest["lines"]), 217)
        self.assertEqual(set(manifest["variants"]), set(manifest["lines"]))
        self.assertTrue(all(len(lines) == 2 for lines in manifest["variants"].values()))
        self.assertEqual(len(builder.clip_lines(manifest)), 651)
        self.assertTrue((root / "Data/EmoteVoice.lua").read_text().endswith(builder.variant_data(manifest)))
        clip = root / "Media/EmoteVoice/deDE/DwarfMale/BOW.mp3"
        self.assertEqual(hashlib.sha256(clip.read_bytes()).hexdigest(), manifest["reference_sha256"])

    def test_voice_manifests_match_their_catalogue_race_and_sex(self):
        root = Path(__file__).resolve().parents[1]
        base = json.loads((root / "tools/emote_voice_deDE.json").read_text())
        references = set()
        profiles = (
            (locale, race_id, sex_id, race + sex)
            for locale in ("deDE", "enUS")
            for race_id, race in ((1, "Human"), (2, "Orc"), (3, "Dwarf"), (4, "NightElf"), (7, "Gnome"), (95, "Skyborne"))
            for sex_id, sex in ((0, "Male"), (1, "Female"))
        )
        for locale, race_id, sex_id, voice in profiles:
            name = "emote_voice_deDE.json" if (locale, voice) == ("deDE", "DwarfMale") else f"emote_voice_{locale}_{voice}.json"
            manifest = json.loads((root / "tools" / name).read_text())
            self.assertEqual((manifest["locale"], manifest["race_id"], manifest["sex_id"]),
                             (locale, race_id, sex_id))
            self.assertEqual(manifest.get("voice", "DwarfMale"), voice)
            tokens = set(base["lines"])
            variants = manifest["variants"]
            if race_id == 95:
                exclusions = (root / "Data/EmoteVoiceSkyborne.lua").read_text()
                tokens.difference_update(re.findall(r"^\s+([A-Z0-9]+) = true,", exclusions, re.M))
                self.assertEqual(len(tokens), 200)
            else:
                data = root / "Data" / ("EmoteVoiceEN.lua" if locale == "enUS" else "EmoteVoice.lua")
                self.assertTrue(data.read_text().endswith(builder.variant_data(manifest)))
            self.assertEqual(set(manifest["lines"]), tokens)
            self.assertEqual(set(variants), tokens)
            self.assertTrue(all(len(choices) == 2 for choices in variants.values()))
            self.assertEqual(len(builder.clip_lines(manifest)), 3 * len(tokens))
            references.add(manifest["reference_sha256"])
        self.assertEqual(len(references), 24, "each profile has its own reference")

    def test_expressive_recordings_are_rendered_only_with_their_own_reference(self):
        root = Path(__file__).resolve().parents[1]
        for sex in ("Male", "Female"):
            profile = json.loads((root / "tools" / f"emote_voice_deDE_Gnome{sex}.json").read_text())
            normal = builder.delivery_manifest(profile, False)
            expressive = builder.delivery_manifest(profile, True)
            self.assertEqual(set(expressive["lines"]), set(profile["expressive"]["emotes"]))
            self.assertEqual(set(normal["lines"].keys() | expressive["lines"].keys()), set(profile["lines"]))
            self.assertFalse(normal["lines"].keys() & expressive["lines"].keys())
            self.assertNotEqual(normal["reference_sha256"], expressive["reference_sha256"])
            self.assertEqual(set(builder.clip_lines(normal)) | set(builder.clip_lines(expressive)),
                             set(builder.clip_lines(profile)))

    def test_external_profile_reference_is_checked_without_pinning_a_runtime_clip(self):
        with tempfile.TemporaryDirectory() as folder:
            clip, manifest = self.fixture(folder)
            manifest.pop("reference_token")
            self.assertEqual(builder.pending_clips(manifest, Path(folder), reference=clip), ["ANGRY"])
            other = Path(folder) / "other.wav"
            other.write_bytes(b"wrong gender or language")
            with self.assertRaises(ValueError):
                builder.pending_clips(manifest, Path(folder), reference=other)


if __name__ == "__main__":
    unittest.main()
