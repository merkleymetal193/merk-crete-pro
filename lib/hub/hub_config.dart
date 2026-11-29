/// Public hub connection. The publishable key is safe to ship in the app; it
/// only works together with a signed-in person. Never put the server key here.
const merkHubUrl = 'https://ykfopwbjcqjqoisdaodw.supabase.co';
const merkHubPublishableKey = 'sb_publishable__MkvtK2XvgZW6GCwrCzz1g_7IYkGjn0';

/// Hidden email used by Supabase Auth. Not a real mailbox.
const merkHubEmailDomain = 'merk.example.com';

final merkUsernamePattern = RegExp(r'^[a-z][a-z0-9]{1,31}$');
final merkPinPattern = RegExp(r'^\d{4}$');

String merkHubEmail(String username) =>
    '${username.trim().toLowerCase()}@$merkHubEmailDomain';

/// Supabase needs a password of at least 6 characters, so the 4-digit PIN
/// is stored as "merk-" plus the PIN. The person only ever types the digits.
String merkHubPinPassword(String pin) => 'merk-$pin';

bool merkIsPin(String value) => merkPinPattern.hasMatch(value);

bool merkIsUsername(String value) =>
    merkUsernamePattern.hasMatch(value.trim().toLowerCase());
