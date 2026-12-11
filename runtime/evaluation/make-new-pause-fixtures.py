"""Synthesize frozen utterance pairs; record resulting WAV digests."""
import hashlib
import json
import subprocess
import sys
import wave
from pathlib import Path
from piper import PiperVoice

MODEL_SHA = '9929917bf8cabb26fd528ea44d3a6699c11e87317a14765312420be230be0f3d'
CONFIG_SHA = 'd521dc45504a8ccc99e325822b35946dd701840bfb07e3dbb31a40929ed6a82b'


def main(model, output):
    model, output = Path(model), Path(output)
    for p, check in ((model, MODEL_SHA), (Path(str(model) + '.json'), CONFIG_SHA)):
        if hashlib.sha256(p.read_bytes()).hexdigest() != check:
            raise ValueError('Expected the pinned Mandarin synthetic voice.')
    output.mkdir()
    voice = PiperVoice.load(str(model))
    rows = []
    for case in json.loads(Path(__file__).with_name('new-pause-fixtures.json').read_text()):
        parts = []
        for key in ('prefix', 'ending'):
            raw = output / 'speech-part.wav'
            with wave.open(str(raw), 'wb') as out:
                voice.synthesize_wav(case[key], out)
            parts.append(subprocess.check_output(
                ['ffmpeg', '-v', 'error', '-i', str(raw), '-ac', '1', '-ar',
                 '16000', '-f', 's16le', '-'], timeout=10))
            raw.unlink()
        for label, milliseconds in (('short', 120), ('long', 1250)):
            name = case['id'] + '-' + label + '.wav'
            file = output / name
            with wave.open(str(file), 'wb') as w:
                w.setparams((1, 2, 16000, 0, 'NONE', 'not compressed'))
                w.writeframes(parts[0] + b'\0\0' * (milliseconds * 16) + parts[1])
            rows.append(dict(id=case['id'], file=name, pauseMs=milliseconds,
                             withdrawal=case['withdrawal'],
                             sha256=hashlib.sha256(file.read_bytes()).hexdigest()))
    (output/'manifest.json').write_text(json.dumps(rows, indent=2) + '\n')


if __name__ == '__main__':
    main(*sys.argv[1:])
