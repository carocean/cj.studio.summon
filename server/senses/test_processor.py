"""Offline processor smoke/limits tests; no microphone/camera or network access.
Optional real speech fixture: SENSE_TEST_AUDIO=/path/file.wav and
SENSE_TEST_LANGUAGE=zh|en. Fixture audio is never copied into the repository.
"""
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import wave
from unittest.mock import patch
from PIL import Image, ImageDraw, ImageFont

import processor

PROCESSOR = Path(__file__).with_name('processor.py')


class ProcessorTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def call(self, path, kind='vision', mime='image/png', language='en', env=None):
        result = subprocess.run([sys.executable, str(PROCESSOR), '--modality', kind,
                                 '--input', str(path), '--input-root', str(self.root),
                                 '--mime', mime, '--language', language],
                                capture_output=True, timeout=30, env=env)
        return result.returncode, json.loads(result.stdout)

    def test_real_ocr_and_type_boundary(self):
        image = Image.new('RGB', (1000, 180), 'white')
        font_path = os.environ.get('SENSE_TEST_FONT', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf')
        ImageDraw.Draw(image).text((20, 40), 'SUMMON VISION 42', fill='black',
                                   font=ImageFont.truetype(font_path, 58))
        path = self.root / 'text.png'
        image.save(path)
        code, result = self.call(path)
        self.assertEqual(code, 0, result)
        self.assertEqual(result['text'], 'SUMMON VISION 42')
        self.assertTrue(result['realProcessing'])
        code, result = self.call(path, mime='image/jpeg')
        self.assertNotEqual(code, 0)
        self.assertEqual(result['error'], 'media_type_mismatch')

    def test_transparent_foreground_text_is_read_on_white(self):
        font_path = os.environ.get('SENSE_TEST_FONT', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf')
        font = ImageFont.truetype(font_path, 58)
        image = Image.new('RGBA', (1000, 180), (0, 0, 0, 0))
        ImageDraw.Draw(image).text((20, 40), 'VISIBLE TEXT 42', fill=(0, 0, 0, 255), font=font)
        path = self.root / 'visible.png'
        image.save(path)
        self.assertEqual(self.call(path)[1]['text'], 'VISIBLE TEXT 42')

    def test_fully_transparent_rgb_is_not_ocr_input(self):
        font_path = os.environ.get('SENSE_TEST_FONT', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf')
        font = ImageFont.truetype(font_path, 58)
        image = Image.new('RGBA', (1000, 180), (255, 255, 255, 0))
        ImageDraw.Draw(image).text((20, 40), 'HIDDEN TEXT 83', fill=(0, 0, 0, 0), font=font)
        path = self.root / 'hidden.png'
        image.save(path)
        code, result = self.call(path)
        self.assertEqual(code, 0, result)
        self.assertTrue(result['empty'], result)

    def test_palette_transparency(self):
        font_path = os.environ.get('SENSE_TEST_FONT', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf')
        image = Image.new('P', (1000, 180), 0)
        image.putpalette([0, 0, 0] * 256)
        draw = ImageDraw.Draw(image)
        draw.fontmode = '1'
        draw.text((20, 40), 'VISIBLE TEXT 42', fill=1, font=ImageFont.truetype(font_path, 58))
        path = self.root / 'palette.png'
        image.save(path, transparency=0)
        self.assertEqual(self.call(path)[1]['text'], 'VISIBLE TEXT 42')

    def test_jpeg_exif_orientation(self):
        font_path = os.environ.get('SENSE_TEST_FONT', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf')
        upright = Image.new('RGB', (1000, 180), 'white')
        ImageDraw.Draw(upright).text((20, 40), 'UPRIGHT TEXT 42', fill='black',
                                     font=ImageFont.truetype(font_path, 58))
        path = self.root / 'rotated.jpg'
        exif = upright.getexif()
        exif[274] = 6
        upright.transpose(Image.Transpose.ROTATE_90).save(path, exif=exif)
        code, result = self.call(path, mime='image/jpeg')
        self.assertEqual(code, 0, result)
        self.assertEqual(result['text'], 'UPRIGHT TEXT 42')
        self.assertEqual((result['width'], result['height']), upright.size)

    def test_sanitized_pixels_exclude_icc_and_metadata(self):
        image = Image.new('RGB', (24, 8), (5, 100, 200))
        original = io.BytesIO()
        image.save(original, format='PNG', icc_profile=b'fixture-profile')
        with Image.open(io.BytesIO(original.getvalue())) as source:
            self.assertEqual(source.info['icc_profile'], b'fixture-profile')
        with patch.object(processor, 'run', return_value=b'') as run:
            processor.vision(original.getvalue(), 'en', 'image/png')
        with Image.open(io.BytesIO(run.call_args.args[1])) as sanitized:
            self.assertEqual(sanitized.info, {})
            self.assertEqual(sanitized.mode, 'RGB')
            self.assertEqual(sanitized.tobytes(), image.tobytes())

    def test_upright_rgb_and_rgba_need_no_full_image_copy(self):
        for mode, color, expected in (
            ('RGB', (12, 24, 48), (12, 24, 48)),
            ('RGBA', (0, 0, 0, 128), (127, 127, 127)),
        ):
            with self.subTest(mode=mode):
                fixture = io.BytesIO()
                Image.new(mode, (18, 6), color).save(fixture, format='PNG')
                with patch.object(Image.Image, 'copy', side_effect=AssertionError('redundant full copy')):
                    png, dimensions = processor.sanitized_vision_png(fixture.getvalue(), 'image/png')
                self.assertEqual(dimensions, (18, 6))
                with Image.open(io.BytesIO(png)) as cleaned:
                    self.assertEqual(cleaned.mode, 'RGB')
                    self.assertEqual(cleaned.info, {})
                    self.assertEqual(cleaned.getpixel((5, 3)), expected)

    def test_rgb_color_key_is_not_treated_as_opaque(self):
        image = Image.new('RGB', (4, 2), (181, 32, 91))
        image.putpixel((0, 0), (12, 34, 56))
        raw = io.BytesIO()
        image.save(raw, format='PNG', transparency=(181, 32, 91))
        png, _ = processor.sanitized_vision_png(raw.getvalue(), 'image/png')
        with Image.open(io.BytesIO(png)) as sanitized:
            self.assertEqual(sanitized.info, {})
            self.assertEqual(sanitized.getpixel((0, 0)), (12, 34, 56))
            self.assertEqual(sanitized.getpixel((3, 1)), (255, 255, 255))

    def test_size_pixels_invalid_and_path_limits(self):
        oversized = self.root / 'large.bin'
        oversized.write_bytes(b'x' * (4 * 1024 * 1024 + 1))
        self.assertEqual(self.call(oversized)[1]['error'], 'invalid_media_size')
        malformed = self.root / 'bad.png'
        malformed.write_bytes(b'not an image')
        self.assertEqual(self.call(malformed)[1]['error'], 'invalid_image')
        pixels = self.root / 'pixels.png'
        Image.new('RGB', (4000, 2100)).save(pixels)
        self.assertNotEqual(self.call(pixels)[0], 0)
        outside = Path(self.temp.name).parent / 'definitely-not-a-summon-file'
        # The worker must fail without exposing filesystem details.
        self.assertNotEqual(self.call(outside)[0], 0)
        target = self.root / 'symlink.png'
        target.symlink_to(malformed)
        self.assertNotEqual(self.call(target)[0], 0)

    def test_no_engine_autodownload_or_language_fallback(self):
        path = self.root / 'audio.wav'
        with wave.open(str(path), 'wb') as out:
            out.setnchannels(1); out.setsampwidth(2); out.setframerate(16000)
            out.writeframes(b'\0' * 32000)
        env = dict(os.environ)
        env.pop('SENSE_VOSK_MODEL', None)
        env.pop('SENSE_VOSK_LANGUAGE', None)
        code, result = self.call(path, 'hearing', 'audio/wav', env=env)
        self.assertNotEqual(code, 0)
        self.assertIn(result['error'], ['speech_model_missing', 'speech_language_not_configured', 'speech_engine_missing'])

    @unittest.skipUnless(os.environ.get('SENSE_VOSK_MODEL'), 'configure a local Vosk model for bounded audio tests')
    def test_long_audio_is_rejected_before_recognition(self):
        path = self.root / 'long.wav'
        with wave.open(str(path), 'wb') as out:
            out.setnchannels(1); out.setsampwidth(2); out.setframerate(16000)
            out.writeframes(b'\0' * 32000 * 16)
        language = os.environ.get('SENSE_TEST_LANGUAGE', 'zh')
        code, result = self.call(path, 'hearing', 'audio/wav', language)
        self.assertNotEqual(code, 0)
        self.assertEqual(result['error'], 'audio_duration_out_of_range')

    @unittest.skipUnless(os.environ.get('SENSE_TEST_AUDIO'), 'provide a public/local permitted speech fixture')
    def test_real_speech_fixture(self):
        original = Path(os.environ['SENSE_TEST_AUDIO'])
        path = self.root / 'speech.wav'
        path.write_bytes(original.read_bytes())
        language = os.environ.get('SENSE_TEST_LANGUAGE', 'zh')
        code, result = self.call(path, 'hearing', 'audio/wav', language)
        self.assertEqual(code, 0, result)
        self.assertEqual(result['engine'], 'vosk')
        self.assertTrue(result['realProcessing'])
        self.assertTrue(result['text'])
        self.assertLessEqual(result['durationSeconds'], 15)
        if os.environ.get('SENSE_TEST_EXPECT'):
            self.assertIn(os.environ['SENSE_TEST_EXPECT'], result['text'])


if __name__ == '__main__':
    unittest.main()
