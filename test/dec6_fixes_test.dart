// GB-78 (Dec 6): Pending WO, edit a day's date / WO, delete a day
// (Recently Deleted first), re-upload a saved mix.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/field_hub.dart';
import 'package:merk_field/hub/work_orders.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/screens/day_screen.dart';
import 'package:merk_field/screens/home_screen.dart';
import 'package:merk_field/screens/mix_form_screen.dart';
import 'package:merk_field/screens/projects_screen.dart';
import 'package:merk_field/store.dart';
import 'package:merk_field/test_info.dart';
import 'package:merk_field/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

/// Review pictures are written only when MERK_SHOTS_OUT is set.
final String _out = Platform.environment['MERK_SHOTS_OUT'] ?? '';

/// FakeHub that remembers how each send was routed.
class RoutingHub extends FakeHub {
  final calls = <(String?, String)>[];
  @override
  Future<HubTarget> resolve({String? workOrderId, String woNumber = '', bool requireWorkOrder = true}) {
    calls.add((workOrderId, woNumber));
    return super.resolve(workOrderId: workOrderId, woNumber: woNumber, requireWorkOrder: requireWorkOrder);
  }
}

MasterWorkOrder pendingWo({String id = 'wo-dec7', DateTime? date}) => MasterWorkOrder(
      id: id,
      number: '260347.3-${isoDay(date ?? DateTime(2026, 12, 7))}',
      projectId: 'hub-p',
      projectNumber: '260347.3',
      projectName: 'Prado',
      workDate: date ?? DateTime(2026, 12, 7),
    );

Future<FieldSample> filledSample(FieldStore store, FieldDay d) async {
  final s = await store.addSample(d);
  s.truck = '12';
  s.results[ResultField.slump] = '4.0';
  await store.changed();
  return s;
}

Future<void> _fonts() async {
  final inter = FontLoader('Inter');
  for (final w in [500, 600, 700]) {
    inter.addFont(rootBundle.load('assets/fonts/Inter-$w.ttf'));
  }
  await inter.load();
  final iconFile = File('/home/box/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (iconFile.existsSync()) {
    final icons = FontLoader('MaterialIcons');
    icons.addFont(Future.value(ByteData.sublistView(iconFile.readAsBytesSync())));
    await icons.load();
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a valid WO is WO + 1 digit - 2 digits - 5 digits; everything else is Pending', () {
    for (final ok in ['WO1-26-12345', 'W01-26-12345', 'wo1-26-12345', ' WO1-26-12345 ', 'W01-26-31540', 'WO3-26-03708', 'W03-26-03708', 'w03-26-03708', 'WO1-26-30418']) {
      expect(isValidWo(ok), isTrue, reason: ok);
      expect(isPendingWo(ok), isFalse, reason: ok);
      // One written form: upper case, the letter O after the W.
      expect(woShown(ok), 'WO${ok.trim().toUpperCase().substring(2)}', reason: ok);
      expect(normalizeWo(ok), woShown(ok), reason: ok);
    }
    expect(normalizeWo('w03-26-03708'), 'WO3-26-03708');
    expect(normalizeWo('WO3-26-03708'), 'WO3-26-03708');
    expect(normalizeWo('W01-26-30418'), 'WO1-26-30418');
    expect(normalizeWo(' 120726-097 '), '120726-097', reason: 'not a WO: kept as typed');
    expect(woHeadline('Pending'), 'WO Pending');
    expect(woHeadline('WO3-26-03708'), 'WO3-26-03708');
    expect(woHeadline('WO3-26-03708, Pending'), 'WO3-26-03708, Pending');
    expect(woHeadline('120726-097'), 'WO 120726-097');

    for (final no in ['', '120726-097', '113026-120', '260347.3-2026-12-07', 'W12-26-30202', 'W12-26-03588', 'WO1-26-1234', 'WO1-26-123456', 'WO11-26-12345', 'WO1-2026-12345', 'WX1-26-12345', 'WO1/26/12345', 'pending']) {
      expect(isValidWo(no), isFalse, reason: no);
      expect(isPendingWo(no), isTrue, reason: no);
      expect(woShown(no), 'Pending', reason: no);
    }
    // The old two-argument calls still work.
    expect(isPendingWo('260347.3-2026-12-07', '260347.3'), isTrue);
    expect(woShown('WO1-26-12345', '260347.3'), 'WO1-26-12345');
  });

  testWidgets('legacy day that still stores the placeholder shows Pending', (tester) async {
    final store = testStore();
    final p = FieldProject(id: 'p', name: 'Prado', number: '260347.3');
    final d = FieldDay(
      id: 'legacy',
      date: DateTime(2026, 12, 7),
      woNumber: '260347.3-2026-12-07',
      workOrderId: 'wo-dec7',
    );
    p.days.add(d);
    store.projects.add(p);

    await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: ProjectDaysScreen(store: store, project: p)));
    await tester.pump();
    expect(find.text('12/07/26 · 260347.3'), findsOneWidget);
    expect(find.text('WO Pending · 0 samples'), findsOneWidget);
    expect(find.textContaining('260347.3-2026-12-07'), findsNothing);

    await tester.pumpWidget(MaterialApp(theme: merkTheme(), home: DayScreen(store: store, day: d)));
    await tester.pump();
    expect(find.text('WO Pending · Prado'), findsOneWidget);
    expect(find.text('Pending'), findsWidgets);
    expect(find.textContaining('260347.3-2026-12-07'), findsNothing);
    // Stored value is unchanged (display only).
    expect(d.woNumber, '260347.3-2026-12-07');
  });

  test('Pick from Master: only a real WO lands in the WO field (placeholder and dispatch number stay Pending); same WO twice = same day', () async {
    final store = testStore();
    final d = await openWorkOrderDay(store, pendingWo());
    expect(d.woNumber, '');
    expect(d.workOrderId, 'wo-dec7');
    expect(dayTitle(store.projectOfDay(d), d), '12/07/26 · 260347.3');
    final again = await openWorkOrderDay(store, pendingWo());
    expect(identical(again, d), isTrue);
    expect(store.projects.single.days.length, 1);
    // A day picked by an older build (placeholder stored in the WO) is cleared.
    d.woNumber = '260347.3-2026-12-07';
    await openWorkOrderDay(store, pendingWo());
    expect(d.woNumber, '');
    // A real WO is kept as is.
    final real = await openWorkOrderDay(
        store, const MasterWorkOrder(id: 'wo-r', number: 'W01-26-03588', projectId: 'hub-p', projectNumber: '260347.3', projectName: 'Prado'));
    expect(real.woNumber, 'W01-26-03588');
    // A dispatch number is not a WO: the field stays empty (Pending).
    final dispatch = await openWorkOrderDay(
        store, const MasterWorkOrder(id: 'wo-disp', number: '120726-097', projectId: 'hub-p', projectNumber: '260347.3', projectName: 'Prado'));
    expect(dispatch.woNumber, '');
    expect(dispatch.workOrderId, 'wo-disp');
    expect(woShown(dispatch.woNumber), 'Pending');
  });

  test('type the WO into a Pending day: same Master work order, resent once, sample ID follows', () async {
    final hub = RoutingHub();
    final store = testStore(hub: hub);
    final d = await openWorkOrderDay(store, pendingWo());
    final s = await filledSample(store, d);
    expect(autoInfo(s, 'field_sample_id', day: d), '1'); // Pending: no WO-based ID // +22 (Chris OK, Dec 23): plain sample number
    expect(hub.calls, isEmpty);
    await store.sendSample(s);
    expect(hub.calls.single.$1, 'wo-dec7', reason: 'sent to the picked Master work order');
    expect(hub.inserts, 2); // full + Review rows
    final linked = d.workOrderId;
    await store.editDay(d, date: d.date, woNumber: ' WO1-26-12345 ');
    expect(d.woNumber, 'WO1-26-12345');
    expect(d.workOrderId, linked, reason: 'Pending day keeps its Master work order');
    expect(store.outbox.where((o) => o.kind == 'sample' && o.id == s.id).length, 1);
    await store.retryOutbox();
    expect(store.outbox, isEmpty);
    expect(hub.inserts, 2, reason: 'no second copy');
    expect(hub.updates, 2);
    expect(hub.calls.last, (linked, 'WO1-26-12345'));
    final row = hub.rows['concrete_sample|${s.id}']!;
    expect(row.details['work_order_number'], 'WO1-26-12345');
    expect(row.sampleId, '1'); // +22 (Chris OK, Dec 23): plain sample number
  });

  test('fix a wrong date (and WO): Master row updated in place, no duplicate', () async {
    final hub = RoutingHub();
    final store = testStore(hub: hub);
    final p = await store.addProject(name: 'Prado', number: '260347.3');
    final d = await store.addDay(p, date: DateTime(2026, 12, 7), woNumber: 'W01-26-00007', workOrderId: 'wo-7');
    final s = await filledSample(store, d);
    d.notes = 'Pour started late.';
    await store.sendDay(d);
    expect(hub.rows['concrete_sample|${s.id}']!.testDate, '2026-12-07');
    await store.editDay(d, date: DateTime(2026, 12, 5), woNumber: 'WO1-26-00005');
    // 1.0.0+13 (Chris): the Master link is kept; the send goes to the linked
    // record by its id with the WO shown.
    expect(d.workOrderId, isNotNull);
    final linked = d.workOrderId;
    final n = hub.calls.length;
    await store.retryOutbox();
    expect(hub.calls[n], (linked, 'WO1-26-00005'));
    expect(hub.rows['concrete_sample|${s.id}']!.details['work_order_number'], 'WO1-26-00005');
    expect(hub.count('concrete_sample'), 1);
    expect(hub.count('field_day_notes'), 1);
    expect(hub.rows['concrete_sample|${s.id}']!.testDate, '2026-12-05');
    expect(hub.rows['field_day_notes|daynotes-${d.id}']!.testDate, '2026-12-05');
    // Nothing changed: nothing is queued.
    await store.editDay(d, date: DateTime(2026, 12, 5), woNumber: 'WO1-26-00005');
    expect(store.outbox, isEmpty);
  });

  test('delete a day: Recently Deleted first (Master untouched), Restore, survives restart', () async {
    final hub = FakeHub()..online = false;
    final docs = Directory.systemTemp.createTempSync('dec6');
    final store = testStore(hub: hub, docs: docs);
    final d = await openWorkOrderDay(store, pendingWo());
    final p = store.projectOfDay(d)!;
    final s = await filledSample(store, d);
    await store.sendSample(s); // offline: queued
    expect(store.outbox.length, 1);
    await store.moveDayToRecentlyDeleted(p, d);
    expect(p.days, isEmpty);
    expect(p.deletedDays.single, d);
    expect(store.outbox, isEmpty, reason: 'held while deleted');
    expect(hub.deletes, isEmpty);
    // Restart keeps it in Recently Deleted.
    final b = testStore(hub: hub, docs: docs);
    await b.load();
    final pb = b.projects.single;
    expect(pb.days, isEmpty);
    expect(pb.deletedDays.single.samples.single.queuedAtDelete, isTrue);
    // Pick from Master again: a fresh, empty day for tomorrow.
    final fresh = await openWorkOrderDay(b, pendingWo());
    expect(fresh.samples, isEmpty);
    expect(pb.days.length, 1);
    // Restore puts it back and queues the held send again (once).
    await b.restoreDay(pb, pb.deletedDays.single);
    expect(pb.days.length, 2);
    expect(b.outbox.where((o) => o.kind == 'sample').length, 1);
    hub.online = true;
    await b.retryOutbox();
    expect(b.outbox, isEmpty);
    expect(hub.count('concrete_sample'), 1);
  });

  test('delete a day permanently: its samples and notes leave Master too (offline-safe)', () async {
    final hub = FakeHub();
    final store = testStore(hub: hub);
    final p = await store.addProject(name: 'Prado', number: '260347.3');
    final d = await store.addDay(p, date: DateTime(2026, 12, 7), woNumber: 'W12-26-0007');
    final s = await filledSample(store, d);
    d.notes = 'Note';
    await store.sendDay(d);
    expect(hub.count('concrete_sample'), 1);
    hub.online = false;
    final r = await store.deleteDayPermanently(p, d);
    expect(r.queued, 2);
    expect(p.days, isEmpty);
    expect(p.deletedDays, isEmpty);
    hub.online = true;
    await store.retryOutbox();
    expect(store.outbox, isEmpty);
    expect(hub.count('concrete_sample'), 0);
    expect(hub.count('concrete_sample_review'), 0);
    expect(hub.count('field_day_notes'), 0);
    expect(hub.deletes, containsAll([s.id, 'review-${s.id}', 'daynotes-${d.id}']));
  });

  test('re-upload a mix onto F35-35: same mix updated, blank reads keep old values, nickname kept', () {
    final m = SavedMix(id: 'f35', nickname: 'Prado deck', fields: {'official_name': 'F35-35', 'mix_id': 'F35-35', 'slump_min_in': '3', 'air_max_pct': '6'});
    reuploadOnto(m, {'official_name': 'F35-35', 'slump_min_in': '4', 'slump_max_in': '6', 'air_max_pct': ''}, materials: const ['Cement 564 lb'], sourceFile: 'F35-35 rev2.pdf', photoPath: 'field_photos/x.jpg');
    expect(m.id, 'f35');
    expect(m.nickname, 'Prado deck');
    expect(m.fields['slump_min_in'], '4');
    expect(m.fields['slump_max_in'], '6');
    expect(m.fields['air_max_pct'], '6');
    expect(m.sourceFile, 'F35-35 rev2.pdf');
    expect(m.materials, ['Cement 564 lb']);
  });

  testWidgets('screens: day rows, day header + Date / WO, edit dialog, delete choice, Recently Deleted, Edit Mix', (tester) async {
    await _fonts();
    final store = testStore(hub: FakeHub()..online = false);
    final seed = await seedStoryboard(store);
    late FieldDay pending;
    await tester.runAsync(() async {
      pending = await openWorkOrderDay(store, pendingWo(date: DateTime(2026, 11, 29)));
      await filledSample(store, pending);
    });
    final proj = store.projectOfDay(pending)!;
    // Let real file saves finish between taps.
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> show(Widget child, {double h = 1688}) async {
      tester.view.physicalSize = Size(780, h);
      tester.view.devicePixelRatio = 2;
      await tester.binding.setSurfaceSize(Size(390, h / 2));
      await tester.pumpWidget(RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(key: UniqueKey(), theme: merkTheme(), debugShowCheckedModeBanner: false, home: child),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
    }

    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.binding.setSurfaceSize(null);
    });

    Future<void> shot(String name) async {
      if (_out.isEmpty) return;
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() async {
        final boundary = tester.renderObject(find.byKey(const ValueKey('shot'))) as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(_out).create(recursive: true);
        await File('$_out/$name.png').writeAsBytes(data!.buffer.asUint8List());
      });
    }

    await show(ProjectDaysScreen(store: store, project: seed.project));
    expect(find.text('11/28/26 · 260412.1'), findsOneWidget);
    expect(find.text('WO1-26-31540 · 4 samples'), findsOneWidget);
    await shot('01_days_date_project_number');

    await show(ProjectDaysScreen(store: store, project: proj));
    expect(find.text('11/29/26 · 260347.3'), findsOneWidget);
    expect(find.text('WO Pending · 1 sample'), findsOneWidget);
    await shot('02_days_pending_wo');

    await show(DayScreen(store: store, day: pending));
    expect(find.text('11/29/26 · 260347.3'), findsOneWidget);
    expect(find.text('WO Pending · Prado'), findsOneWidget);
    await shot('03_day_header_date_wo');

    await tester.tap(find.byKey(const ValueKey('day-edit-wo')));
    await tester.pumpAndSettle();
    expect(find.text('Edit Date / Work Order'), findsOneWidget);
    await shot('04_edit_date_wo_dialog');
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('edit-day-wo')), matching: find.byType(TextField)), 'WO1-26-31601');
    // Keyboard dismiss: Done closes it.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.context?.widget is EditableText, isFalse);
    await tester.tap(find.byKey(const ValueKey('edit-day-save')));
    await settle();
    expect(pending.woNumber, 'WO1-26-31601');
    expect(find.text('WO1-26-31601 · Prado'), findsOneWidget);
    await shot('05_day_after_wo_typed');

    await show(ProjectDaysScreen(store: store, project: proj));
    await tester.longPress(find.byKey(ValueKey('day-row-${pending.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Move to Recently Deleted'), findsOneWidget);
    await shot('06_delete_day_choice');
    await tester.tap(find.byKey(const ValueKey('del-recent')));
    await settle();
    expect(proj.days, isEmpty);
    expect(find.text('Recently Deleted (1)'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await shot('07_days_after_delete');

    await show(RecentlyDeletedDaysScreen(store: store, project: proj));
    expect(find.text('Restore'), findsOneWidget);
    await shot('08_recently_deleted_days');

    final f35 = SavedMix(id: 'f35', nickname: '', fields: {'official_name': 'F35-35', 'mix_id': 'F35-35'});
    store.mixes.add(f35);
    await show(MixFormScreen(store: store, mix: f35.copy(), isNew: false), h: 1960);
    expect(find.text('Re-upload Mix'), findsOneWidget);
    await shot('09_edit_mix_reupload_button');
    // Save on an existing mix updates it (no second copy).
    final before = store.mixes.length;
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('mix-slump_min_in')), matching: find.byType(TextField)), '4');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('mix-save')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('mix-save')));
    await settle();
    expect(store.mixes.length, before);
    expect(store.mixById('f35')!.fields['slump_min_in'], '4');
    // New Mix / Upload Mix screens never show Re-upload.
    await show(MixFormScreen(store: store, mix: SavedMix(id: 'new'), isNew: true));
    expect(find.text('Re-upload Mix'), findsNothing);
  });
}
