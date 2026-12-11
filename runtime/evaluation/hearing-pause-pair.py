#!/usr/bin/env python3
"""Pinned offline segmentation experiment. This never changes product ASR."""
import array
import hashlib
import io
import json
import importlib.util
import os
import math
import subprocess
import sys
import tarfile
import time
import zipfile
from pathlib import Path

RATE = 16000
FRAME = 320  # 20 ms at 16 kHz
QUIET_RMS = 48
MIN_GAP = 30  # 600 ms
EDGE = 18  # at least 360 ms on either side
MODEL_DIGEST = '3af8b0e7e0f835ae9d414ce5df580237a3cfb08d586c9fbbb0f7ff29ad5b14ba'
ARCHIVE_DIGESTS = (
    'dd47037bd9958a33a0924009eecf1c711a3a3b84aa22f0571a40ad08a8898970',
    '1b7c43232e664b1acb71139cfaecd6368ba220a6460045d5986bdca095676033',
)


def checked(data, expected):
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError('Unexpected archived fixture bytes.')
    return data


def fixtures(primary, holdout):
    with zipfile.ZipFile(io.BytesIO(primary)) as z:
        for item in json.loads(z.read('manifest.json')):
            name = item['file']
            wav = checked(z.read('wav/' + name), item['sha256'])
            prior = json.loads(z.read('baseline/' + name[:-4] + '.json'))['text']
            yield ('paired', name, name in ('withdraw-short.wav', 'withdraw-long.wav'), wav, prior)
    with tarfile.open(fileobj=io.BytesIO(holdout), mode='r:gz') as t:
        def read(name):
            return t.extractfile('./' + name).read()
        for item in json.loads(read('wav-manifest.json')):
            name = item['case'] + '.wav'
            wav = checked(read('wav/' + name), item['sha256'])
            prior = json.loads(read('asr/' + item['case'] + '.vosk.json'))['text']
            yield ('held-out', name, item['case'] == 'withdraw', wav, prior)


def pcm(wav):
    return subprocess.run(
        ['ffmpeg', '-v', 'error', '-nostdin', '-threads', '1',
         '-protocol_whitelist', 'pipe', '-f', 'wav', '-i', 'pipe:0',
         '-ac', '1', '-ar', str(RATE), '-f', 's16le', 'pipe:1'],
        input=wav, capture_output=True, check=True, timeout=10,
    ).stdout


def split_offset(data):
    xs = array.array('h', data)
    if sys.byteorder != 'little':
        xs.byteswap()
    rms = [math.sqrt(sum(v*v for v in frame) / FRAME)
           for i in range(0, len(xs) - FRAME + 1, FRAME)
           for frame in [xs[i:i + FRAME]]]
    loud = [i for i, n in enumerate(rms) if n > QUIET_RMS]
    if not loud:
        return None
    gaps = [(b - a - 1, a + 1, b) for a, b in zip(loud, loud[1:])
            if b - a - 1 >= MIN_GAP and a - loud[0] >= EDGE and loud[-1] - b >= EDGE]
    if not gaps:
        return None
    # Use the longest quiet interval; ties keep the earliest interval.
    _, start, stop = max(gaps, key=lambda gap: gap[0])
    return ((start + stop) // 2) * FRAME * 2


def main(argv):
    from vosk import KaldiRecognizer, Model, SetLogLevel
    if len(argv) != 5:
        raise SystemExit('Usage: hearing-pause-pair.py PRIMARY.zip HOLDOUT.tar.gz MODEL.zip WORKDIR')
    primary, holdout, model_zip, work = map(Path, argv[1:])
    checked(model_zip.read_bytes(), MODEL_DIGEST)
    work.mkdir(parents=True, exist_ok=True)
    # Model is pinned by its archive, not assumed from the directory name.
    with zipfile.ZipFile(model_zip) as z:
        z.extractall(work)
    SetLogLevel(-1)
    model_dir = work / 'vosk-model-small-cn-0.22'
    model = Model(str(model_dir))
    os.environ['SENSE_ASR_ENGINE'] = 'vosk'
    os.environ['SENSE_VOSK_MODEL'] = str(model_dir.resolve())
    os.environ['SENSE_VOSK_LANGUAGE'] = 'zh'
    provider = Path(__file__).resolve().parents[2] / 'server/senses/processor.py'
    spec = importlib.util.spec_from_file_location('summon_archive_asr', provider)
    processor = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(processor)

    def decode(data):
        r = KaldiRecognizer(model, RATE)
        pieces = []
        for i in range(0, len(data), 8000):
            if r.AcceptWaveform(data[i:i + 8000]):
                pieces.append(json.loads(r.Result()).get('text', ''))
        pieces.append(json.loads(r.FinalResult()).get('text', ''))
        return ' '.join(p.strip() for p in pieces if p.strip())

    rows = []
    archives = [checked(path.read_bytes(), digest)
                for path, digest in zip((primary, holdout), ARCHIVE_DIGESTS)]
    for dataset, name, cancel, wav, prior in fixtures(*archives):
        data = pcm(wav)
        offset = split_offset(data)
        t = time.perf_counter()
        baseline = processor.hearing(wav, 'zh', 'audio/wav')['text']
        base_ms = (time.perf_counter() - t) * 1000
        reuse_start = time.perf_counter()
        reused_whole = decode(data) if offset else None
        reuse_ms = (time.perf_counter() - reuse_start) * 1000
        t = time.perf_counter()
        parts = [x for x in
                 ([decode(data[:offset]), decode(data[offset:])] if offset else [baseline])
                 if x]
        candidate = '。'.join(parts)
        split_ms = (time.perf_counter() - t) * 1000 if offset else None
        rows.append(dict(dataset=dataset, name=name, expectedWithdrawal=cancel,
                         seconds=len(data)/32000, splitAt=offset/32000 if offset else None,
                         baseline=baseline, reusedModelWhole=reused_whole, segmented=candidate,
                         segmentedWithoutSeparator=' '.join(parts),
                         archivedBaselineMatches=(baseline == prior),
                         baselineProcessorMs=round(base_ms, 3),
                         reusedModelWholeMs=round(reuse_ms, 3) if offset else None,
                         segmentedReuseModelDecodeMs=round(split_ms, 3) if offset else None))
    # Run the exact unchanged production classifier, not a Python recreation.
    helper = Path(__file__).resolve().parents[1] / 'src' / 'hearing-withdrawal.js'
    driver = """
import fs from 'node:fs';
import {pathToFileURL} from 'node:url';
const {explicitHearingFormWithdrawal: stop}=await import(pathToFileURL(process.argv[1]));
const rows=JSON.parse(fs.readFileSync(0,'utf8'));
for (const r of rows)
 console.log(JSON.stringify({...r,baselineStops:stop(r.baseline),
  reusedModelWholeStops:r.reusedModelWhole===null?null:stop(r.reusedModelWhole),
  segmentedStops:stop(r.segmented),
  segmentedWithoutSeparatorStops:stop(r.segmentedWithoutSeparator)}));
"""
    subprocess.run(['node', '--input-type=module', '-e', driver, str(helper)],
                   input=json.dumps(rows), text=True, check=True, timeout=10)


if __name__ == '__main__':
    main(sys.argv)
