import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../remote/remote_ui.dart';
import '../hub/hub_config.dart';
import '../pickup/store.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Hub sign-in for tests: replace the real Supabase call.
typedef SignInFn = Future<void> Function(String email, String password);

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.store, required this.pickups, this.signIn, this.signedInOverride});
  final FieldStore store;
  final PickupStore pickups;
  final SignInFn? signIn;
  final bool? signedInOverride;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _user = TextEditingController();
  final _pin = TextEditingController();
  late final _dispatch = TextEditingController(text: widget.pickups.settings.dispatchEmail);
  String? _error;
  bool _busy = false;
  bool? _signedInLocal;

  @override
  void dispose() {
    _user.dispose();
    _pin.dispose();
    _dispatch.dispose();
    super.dispose();
  }

  bool get _signedIn {
    if (_signedInLocal != null) return _signedInLocal!;
    if (widget.signedInOverride != null) return widget.signedInOverride!;
    try {
      return Supabase.instance.client.auth.currentUser != null;
    } catch (_) {
      return false;
    }
  }

  String get _username {
    try {
      final email = Supabase.instance.client.auth.currentUser?.email ?? '';
      if (email.endsWith('@$merkHubEmailDomain')) return email.split('@').first;
      return email;
    } catch (_) {
      return _user.text.trim().toLowerCase();
    }
  }

  Future<void> _signInPressed() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final u = _user.text.trim().toLowerCase();
    final pin = _pin.text; // exact digits: leading zeros kept
    if (!merkIsUsername(u) || !merkIsPin(pin)) {
      setState(() => _error = 'Enter your username and 4-digit PIN.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final email = merkHubEmail(u);
      final password = merkHubPinPassword(pin);
      if (widget.signIn != null) {
        await widget.signIn!(email, password);
      } else {
        await Supabase.instance.client.auth.signInWithPassword(email: email, password: password);
      }
      _pin.clear();
      setState(() {
        _busy = false;
        _signedInLocal = true;
      });
      widget.store.retryOutbox();
    } catch (_) {
      setState(() {
        _busy = false;
        _error = "Couldn't sign in. Check the username and PIN.";
      });
    }
  }

  Widget _input(String label, TextEditingController c, {bool pin = false, Key? key}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 8, 2, 5),
        child: Text(label, style: const TextStyle(fontSize: 13, color: MerkColors.muted)),
      ),
      TextField(
        key: key,
        controller: c,
        obscureText: pin,
        autocorrect: false,
        enableSuggestions: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
        textCapitalization: TextCapitalization.none,
        keyboardType: pin ? TextInputType.number : TextInputType.text,
        inputFormatters: pin ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)] : null,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        style: const TextStyle(fontSize: 17, color: MerkColors.ink),
        decoration: merkInputDecoration(hint: pin ? '4-digit PIN' : 'username').copyWith(contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.pickups;
    return FieldPage(children: [
      const TopBar(title: 'Settings'),
      const SectionTitle('Master'),
      FieldCard(children: [
        if (_signedIn) ...[
          const SizedBox(height: 10),
          Text('Signed in as $_username.', style: const TextStyle(fontSize: 16, color: MerkColors.ink)),
          BigButton('Sign out', style: BtnStyle.outline, onPressed: () async {
            try {
              await Supabase.instance.client.auth.signOut();
            } catch (_) {}
            setState(() => _signedInLocal = false);
          }),
        ] else ...[
          _input('Username', _user, key: const ValueKey('hub-user')),
          _input('PIN', _pin, pin: true, key: const ValueKey('hub-pin')),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: MerkColors.fail))),
          BigButton(_busy ? 'Signing in…' : 'Sign in to Master', key: const ValueKey('hub-signin'), busy: _busy, onPressed: _signInPressed),
        ],
      ]),
      const SectionTitle('Default dispatch email'),
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 5),
        child: const Text('The pickup request is sent to', style: TextStyle(fontSize: 13, color: MerkColors.muted)),
      ),
      TextField(
        key: const ValueKey('dispatch-email'),
        controller: _dispatch,
        keyboardType: TextInputType.emailAddress,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.none,
        onChanged: (v) {
          p.settings.dispatchEmail = v.trim();
          p.saveSettings();
        },
        onSubmitted: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        style: const TextStyle(fontSize: 17, color: MerkColors.ink),
        decoration: merkInputDecoration(hint: 'name@company.com').copyWith(contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
      ),
      const SectionTitle('Bluetooth remote'),
      RemoteCard(remote: widget.store.remote),
    ]);
  }
}
