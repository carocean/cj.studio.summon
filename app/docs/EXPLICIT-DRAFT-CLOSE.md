# Explicitly closing a temporary draft (Unreleased)

Hiding the temporary form keeps the current local input and does not issue a
close command. Ending a clean draft uses the existing close operation. If the
form contains unsynced input, the user must choose **Discard and close** in the
form's confirmation dialog. Cancelling the dialog keeps editing unchanged.

Closing sends only the existing command ID, session ID and expected session
revision. It never sends the unsynced input as an edit, saves a note, or removes
an earlier saved copy. A confirmed command clears the unsynced local overlay
only after the host returns its exact acknowledgement. A lost response leaves
the input in place until the original command is queried. Conflicts keep the
input and do not automatically retry. This is not deletion of host data.

This is an explicit in-form action, not an operation inferred from speech,
images, model proposals or a field-narrowing request. The stand-in homepage
has not changed.

From `app/` with Flutter 3.50.2 and the locked dependencies:

```sh
flutter test test/temporary_interaction_test.dart test/text_interaction_live_test.dart
```

The live test uses a deterministic planner over localhost TLS and a temporary
SQLite database. It is not a model, microphone, or native-device test.
