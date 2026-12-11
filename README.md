# MERK Crete Pro

Concrete field sampling for MERK inspectors (Flutter, iOS first).

- Bundle ID (iOS): `com.merkleymetal.merkCretePro` · Android: `com.merkleymetal.merk_crete_pro`
- Hub: MERK Supabase hub, publishable key + the inspector's own sign-in (username + 4-digit PIN). No server keys in the app.
- AI reading of truck tickets / mix designs goes through the hub function `read-ticket`.
- Build: Codemagic workflow "MERK Crete Pro (iOS)" in `codemagic.yaml`.

## Screens
Home (New Project, Master Mix, UW Measure, Pickup Request, Pick from Master) · Settings (Master sign-in, dispatch email, Bluetooth remote) ·
Projects → Days (WO) → Day (samples, Day Notes, Send to Master) → Sample (details, mix, timeline, results, unit weight, tiles) → Test Info.

## Bluetooth remote
1 click = next truck time (stamped on button-down) · 2 clicks = voice record the next test · hold = voice command (any test + value, no truck times).
Pairing lives in Settings.

## Tests
`flutter test` — mandatory checks (`test/checks_test.dart`) and storyboard screenshots (`test/ui_shots_test.dart` → `screenshots/`).
`python3 tool_compare.py` builds side-by-side images in `compare/`.
