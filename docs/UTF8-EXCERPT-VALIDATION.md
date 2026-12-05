# UTF-8 excerpt validation and performance

**Runtime version: 0.1.1.** This host-only utility accepts an already available
UTF-8 buffer and explicitly chosen byte ranges. It does not open a file, fetch a
source, or infer what the user wants to read.

## What stays strict

The function still copies the bounded input and validates **all** bytes, including
unselected regions. Only selected ranges are decoded to text. Invalid UTF-8 is
rejected before any excerpt is compiled. Byte offsets, BOM and CRLF handling,
slice round-tripping, and hashes of both the source and selected bytes are unchanged.
The regression cases include a surrogate encoding, an out-of-range Unicode value,
and an incomplete trailing scalar after a long valid prefix.

## Reproduce the checks

From the repository root with Node.js 24:

```sh
node --test runtime/test/utf8-excerpt.test.js
baseline="$(mktemp -d)"
git archive cadd3902c6794e98b5f7e45d133db602df26bff1 | tar -x -C "$baseline"
node runtime/bench/utf8-excerpt.mjs "$baseline/runtime/src/utf8-excerpt.js"
```

A shallow clone may first need to fetch the baseline commit. The benchmark verifies
equal outputs, warms each implementation, then alternates order across nine paired
rounds of six calls per case. It reports median milliseconds per call. It includes the
snapshot/copy, validation, hashing and excerpt compilation, not disk I/O or rendering.

On one cloud Linux run (Node 24.22.3, Intel Xeon Platinum 8370C), a 21-byte excerpt
from an approximately 8 MiB synthetic mixed Unicode input went from 16.72 to 11.05 ms
per call (34% lower). A 16-byte excerpt from an 8 MiB synthetic ASCII input went from
12.08 to 10.44 ms (14% lower). These are local microbenchmark results, not phone, UI,
or memory-footprint measurements. Small source files may see little practical benefit.
