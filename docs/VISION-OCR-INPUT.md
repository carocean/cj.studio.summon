# Offline OCR input normalization (Unreleased)

The legacy local perception server reads visible text with Tesseract. It does
not recognize objects or interpret general scenes. It accepts one bounded
PNG/JPEG image at a time, applies EXIF orientation, composites transparency on a
white surface, and passes a metadata-free RGB PNG to the OCR engine over stdin.
The white surface is an explicit rendering convention for OCR, not a claim
about the original app background. Text designed to be visible only against a
dark background may need an opaque image with that background.

Previously, conversion to RGB dropped alpha without compositing. As a result,
opaque dark glyphs on transparent dark pixels could disappear and fully
transparent colored glyphs could be read as if visible. The new normalization
does not recover invisible text. It retains the existing size, format, pixel,
authorization, and retention rules. OCR output remains untrusted data and does
not authorize any action.

## Worker memory

Upright RGB inputs are encoded directly after metadata removal instead of being
copied twice. Upright RGBA inputs are composited using their decoded pixels
without first duplicating the RGBA buffer. JPEG orientation, PNG color-key
transparency and alpha compositing are unchanged. Decoded images are no longer
held in the Python caller while it waits for Tesseract. The worker still
decodes the entire bounded image; this is not streaming OCR or a change to
size, pixel, format, or timeout limits.

## Reproduce

With the offline Python dependencies, English Tesseract data, and a DejaVu Sans
font installed, run:

```sh
python -m unittest discover -s server/senses -p 'test_processor.py' -v
```

Tests generate their own RGBA, indexed transparency, and EXIF orientation
fixtures. The sanitizer test checks the exact pixel bytes and absence of
metadata in the PNG passed to the engine. The optional authenticated HTTP test
accepts a synthetic PNG containing `SUMMON VISION 42`; set
`SENSE_REAL_TESTS=1` and `SENSE_TEST_IMAGE=/absolute/path/to/fixture.png`, then
run `node --test server/test/perception-real.test.js`. Speech tests require
separate local settings; no models or fonts are downloaded by the tests.

These tests cover the Python worker and authenticated localhost endpoint, not
camera hardware, native app permission UX, or iPhone acceptance.
