import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'hub/hub_config.dart';
import 'pickup/store.dart';
import 'screens/home_screen.dart';
import 'screens/route_screen.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'wiring.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.dark, statusBarBrightness: Brightness.light),
  );
  try {
    await Supabase.initialize(url: merkHubUrl, publishableKey: merkHubPublishableKey);
  } catch (_) {
    // Offline or already started: the app works without the hub.
  }
  final store = FieldStore();
  final pickups = PickupStore();
  await store.load();
  await pickups.load();
  wirePickups(store, pickups, routePage: (p, proj) => RouteScreen(store: store, pickup: p, project: proj));
  runApp(MerkCreteProApp(store: store, pickups: pickups));
}

class MerkCreteProApp extends StatefulWidget {
  const MerkCreteProApp({super.key, required this.store, required this.pickups, this.startFlic = true});
  final FieldStore store;
  final PickupStore pickups;
  final bool startFlic;
  @override
  State<MerkCreteProApp> createState() => _MerkCreteProAppState();
}

class _MerkCreteProAppState extends State<MerkCreteProApp> with WidgetsBindingObserver {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.flic.onUnhandled = () {
      _messenger.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Open a sample to use the Flic.')));
    };
    if (widget.startFlic) {
      // Configured once per launch so iOS restores the paired Flic.
      widget.store.startFlic();
      unawaited(widget.store.retryOutbox());
      _retry = Timer.periodic(const Duration(seconds: 60), (_) => widget.store.retryOutbox());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.store.flic.onResume();
      unawaited(widget.store.retryOutbox());
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MERK Crete Pro',
      scaffoldMessengerKey: _messenger,
      debugShowCheckedModeBanner: false,
      theme: merkTheme(),
      builder: (context, child) => KeyboardDismissScope(child: child ?? const SizedBox.shrink()),
      home: HomeScreen(store: widget.store, pickups: widget.pickups),
    );
  }
}
