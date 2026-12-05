# Summon runtime changelog

This tracks versions of `runtime/`. The legacy server and microkernel lab retain their
own package versions. Read release documentation from the same Git tag as the code.

## 0.1.1

- Validate the entire UTF-8 source buffer without allocating a full-source JavaScript
  string. Decode only the selected excerpts. Validation of unselected bytes, entry-point
  contracts, byte offsets, and digests are unchanged.
- Add malformed-tail regressions and a paired benchmark for near-limit source files.
  See the [verification and reproduction guide](docs/UTF8-EXCERPT-VALIDATION.md).
- No change to Flutter, online providers, iPhone delivery, or the network exposure of
  the local runtime.
