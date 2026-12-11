# Home usage shortcuts after focus changes (v0.4.0)

The home row is based on the latest validated usage history. A focus loss
retires an outstanding history read. On regaining focus the old row is hidden
until a fresh read returns, even if the app was never fully backgrounded.
An empty, invalid, or failed current read leaves the row hidden; an older
success or failure cannot replace the new result.

The automatic refresh only reads history. It does not select a creature,
reopen a draft, record a usage event, retry a write, or query an earlier
receipt. Existing explicit receipt-reconciliation paths are unchanged.

Run `flutter test test/real_usage_test.dart` from `app/`. Widget tests cover
focus loss and full background transitions with reordered synthetic
responses. This does not establish native device behavior or live availability.
