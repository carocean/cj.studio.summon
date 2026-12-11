"""Offline structural checks for the diagnostic splitter (no ASR models)."""
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import struct
import unittest

spec = spec_from_file_location('pause_pair', Path(__file__).with_name('hearing-pause-pair.py'))
pause = module_from_spec(spec)
spec.loader.exec_module(pause)


def frames(*segments):
    return b''.join(struct.pack('<h', amplitude) * pause.FRAME * length
                    for amplitude, length in segments)


class TestQuietSplit(unittest.TestCase):
    def test_silence_and_edge_padding_never_split(self):
        self.assertIsNone(pause.split_offset(frames((0, 100))))
        self.assertIsNone(pause.split_offset(frames((0, 80), (1200, 25), (0, 80))))

    def test_short_internal_pause_never_splits(self):
        self.assertIsNone(pause.split_offset(frames((1200, 25), (0, 29), (1200, 25))))

    def test_midpoint_of_longest_qualifying_pause(self):
        audio = frames((1200, 25), (4, 30), (1200, 25), (4, 40), (1200, 25))
        split = pause.split_offset(audio)
        self.assertEqual(split, 100 * pause.FRAME * 2)
        self.assertEqual(audio[:split] + audio[split:], audio)

    def test_ties_choose_the_earliest_pause(self):
        audio = frames((1200, 25), (0, 40), (1200, 25), (0, 40), (1200, 25))
        self.assertEqual(pause.split_offset(audio), 45 * pause.FRAME * 2)


if __name__ == '__main__':
    unittest.main()
