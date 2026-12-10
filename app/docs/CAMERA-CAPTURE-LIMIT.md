# Bounded camera capture (Unreleased)

The explicit camera route checks the captured file's length before reading its
payload. A file larger than 4 MiB is rejected without loading its contents into
Dart. An accepted capture is read only up to the checked byte count; a short
read or a changed length is rejected rather than returned as a partial photo.
The route discards late results after close or backgrounding and retains native
temporary-file cleanup in all cases. An accepted image still goes to the
existing preview and requires explicit submission. Camera-side capture work
happens before this limit, so this is not a bound on peak process memory.

Run the Flutter camera lifecycle tests from `app/`:

```sh
flutter test test/camera_lifecycle_test.dart
```

The tests drive the camera page with controlled file sizes, short chunks and
lifecycle transitions. They verify zero payload reads on rejection before
reading, bounded ranges on acceptance, exact bytes at 4 MiB and rejection when
the stream shrinks or metadata reports growth. They do not measure native
camera memory, verify device captures, or change the downstream image format
checks.
