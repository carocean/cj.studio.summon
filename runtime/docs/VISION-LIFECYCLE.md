# Local vision result lifecycle (v0.4.0)

SceneLab's loopback vision endpoint treats OCR as a bounded observation of the
currently selected creature. Recognized text is not an instruction or permission
to generate a scene. A result from an older scene revision is rejected even if
the user returns to the same creature. Turning that creature's vision off and
back on does not restore an in-flight result. Expired OCR results are rejected
before any new reply preparation; the final commit still checks expiry,
context and authority after asynchronous reply preparation.

The HTTP regression delays the real result after Tesseract has recognized a
synthetic transparent PNG and changes the scene or permission over the actual
HTTP control routes. It also exercises the exact expiry boundary with a
synthetic clock. Each original response fails without recognized text or a
reply; a new capture then works. It checks temporary media cleanup, no scene
creation and absence of the marker text in state and the fixture stores.

## Reproduce

With Python/Pillow, Tesseract with English data, and the DejaVu Sans font
installed, run from the repository root:

```sh
SENSE_VISION_LIFECYCLE_REAL=1 node --test runtime/test/vision-lifecycle-real.test.js
node --test runtime/test/perception-bridge.test.js
```

Optionally point `SENSE_PYTHON` to your Python virtual environment. The opt-in
test generates its own fixture, downloads nothing, sends no input over a
non-loopback connection and exercises neither a camera nor a live model.
SceneLab remains a local demo, not a production authorization or iPhone test.

## Navigation coverage (v0.4.0)

A one-shot camera route loses capture ownership when another route covers it,
even if the app stays in the foreground. It requests camera disposal once. A
late capture is cleaned up without reading its payload or passing media to a
different route. Uncovering the original page shows the closed state; the
user must explicitly open a new camera to capture again.

The Flutter regression covers a real route transition with a fake camera
session and a local temporary-file fixture. No camera hardware, cloud
processing, device permission prompt, or continuous sensing is involved.
