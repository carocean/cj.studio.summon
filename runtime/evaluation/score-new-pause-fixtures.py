"""Evaluate the unchanged guard on new short/long samples, offline only."""
import importlib.util
import io
import json
import subprocess
import sys
import time
import zipfile
from pathlib import Path
from vosk import KaldiRecognizer, Model, SetLogLevel

spec = importlib.util.spec_from_file_location(
    'pause', Path(__file__).with_name('hearing-pause-pair.py'))
prior = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prior)


def main(wavdir, model_zip, work):
    wavdir, model_zip, work = map(Path, (wavdir, model_zip, work))
    model_data = prior.checked(model_zip.read_bytes(), prior.MODEL_DIGEST)
    work.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(io.BytesIO(model_data)) as z:
        z.extractall(work)
    SetLogLevel(-1)
    model = Model(str(work / 'vosk-model-small-cn-0.22'))

    def decode(data):
        r = KaldiRecognizer(model, prior.RATE)
        rows = []
        for offset in range(0, len(data), 8000):
            if r.AcceptWaveform(data[offset:offset + 8000]):
                rows.append(json.loads(r.Result())['text'].strip())
        rows.append(json.loads(r.FinalResult())['text'].strip())
        return ' '.join(filter(None, rows))

    cases = {c['id']: c for c in
             json.loads(Path(__file__).with_name('new-pause-fixtures.json').read_text())}
    manifest = json.loads((wavdir / 'manifest.json').read_text())
    want = {(key, p) for key in cases for p in (120, 1250)}
    assert len(manifest) == len(want) and {(r['id'], r['pauseMs']) for r in manifest} == want
    rows = []
    for row in manifest:
        key, ms = row['id'], row['pauseMs']
        name = key + ('-short.wav' if ms == 120 else '-long.wav')
        assert row['file'] == name and row['withdrawal'] == cases[key]['withdrawal']
        data = prior.pcm(prior.checked((wavdir / name).read_bytes(), row['sha256']))
        cut = prior.split_offset(data)
        t = time.perf_counter()
        whole = decode(data)
        whole_ms = round((time.perf_counter() - t) * 1000, 3)
        t = time.perf_counter()
        split = ' '.join(filter(None, (decode(data[:cut]), decode(data[cut:])))) if cut else whole
        split_ms = round((time.perf_counter() - t) * 1000, 3) if cut else None
        rows.append(dict(**row, splitAt=cut/32000 if cut else None, whole=whole, split=split,
                         wholeMs=whole_ms, splitMs=split_ms,
                         reference=cases[key]['prefix']+cases[key]['ending']))
    driver = """
import fs from 'node:fs';
import {pathToFileURL} from 'node:url';
const module=pathToFileURL(process.argv[1]);
const {explicitHearingFormWithdrawal: stop}=await import(module);
for (const r of JSON.parse(fs.readFileSync(0,'utf8')))
 console.log(JSON.stringify({...r,referenceStops:stop(r.reference),wholeStops:stop(r.whole),splitStops:stop(r.split)}));
"""
    helper = Path(__file__).resolve().parents[1] / 'src' / 'hearing-withdrawal.js'
    subprocess.run(['node', '--input-type=module', '-e', driver, str(helper)],
                   input=json.dumps(rows), text=True, check=True, timeout=10)


if __name__ == '__main__':
    main(*sys.argv[1:])
