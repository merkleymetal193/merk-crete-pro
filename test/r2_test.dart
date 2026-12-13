// r2 (Dec 10 review): one project-number rule for auto-fill and home Pick,
// a partial WO counts as Pending, deleted days still hold their work order,
// auto-fill never writes over a day that got linked meanwhile, and a new WO
// drops the old Master link.
import 'package:flutter_test/flutter_test.dart';
import 'package:merk_field/hub/wo_autofill.dart';
import 'package:merk_field/hub/work_orders.dart';
import 'package:merk_field/models.dart';
import 'package:merk_field/screens/home_screen.dart';
import 'package:merk_field/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

class _Src extends WorkOrderSource {
  _Src(this.wos);
  final List<MasterWorkOrder> wos;
  @override
  bool get signedIn => true;
  @override
  Future<List<MasterWorkOrder>> list() async => wos;
}

MasterWorkOrder _wo(String id, String number, {String project = '26-0412', DateTime? date}) =>
    MasterWorkOrder(id: id, number: number, projectId: 'hub-prado', projectNumber: project, projectName: 'Prado Dam Spillway', workDate: date ?? DateTime(2026, 12, 10), contractor: 'Ortiz Concrete');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(FieldStore, FieldProject, FieldDay)> pending({String number = '26-0412'}) async {
    final store = testStore(hub: FakeHub());
    final p = FieldProject(id: 'p1', name: 'Prado Dam Spillway', number: number);
    store.projects = [p];
    final d = await store.addDay(p, date: DateTime(2026, 12, 10));
    return (store, p, d);
  }

  test('project numbers: trim, any case, inner spaces and dashes ignored', () {
    expect(projectKey('  26-0412 '), '260412');
    expect(sameProjectNumber('26 - 0412', '260412'), isTrue);
    expect(sameProjectNumber('ab-12', 'AB12'), isTrue);
    expect(sameProjectNumber('26-0412', '26-0413'), isFalse);
    expect(sameProjectNumber('', ''), isFalse, reason: 'a blank number never matches');
  });

  test('auto-fill matches a project number written another way', () async {
    final (store, _, d) = await pending(number: ' 26 - 0412 ');
    expect(await autoFillFromMaster(store, source: _Src([_wo('wo-a', 'WO3-26-03715', project: '260412')])), 1);
    expect(d.workOrderId, 'wo-a');
  });

  test('home Pick uses the same rule: no second project', () async {
    final (store, p, d) = await pending(number: '26 0412');
    final picked = await openWorkOrderDay(store, _wo('wo-a', 'WO3-26-03715'));
    expect(store.projects, hasLength(1));
    expect(p.days, contains(picked));
    expect(p.days, contains(d));
  });

  test('a work order on a deleted day is still used', () async {
    final (store, p, d) = await pending();
    final gone = await store.addDay(p, date: DateTime(2026, 12, 9), workOrderId: 'wo-a');
    gone.deletedAt = DateTime.now();
    expect(await autoFillFromMaster(store, source: _Src([_wo('wo-a', 'WO3-26-03715')])), 0);
    expect(d.workOrderId, isNull);
  });

  test('a partial WO like "3715" is Pending and is replaced by the one match', () async {
    final (store, _, d) = await pending();
    d.woNumber = '3715';
    expect(dayAwaitsWo(d), isTrue);
    expect(await autoFillFromMaster(store, source: _Src([_wo('wo-a', 'WO3-26-03715')])), 1);
    expect(d.woNumber, 'WO3-26-03715');
    expect(d.workOrderId, 'wo-a');
  });

  test('fill never writes over a day linked meanwhile', () async {
    final (store, p, d) = await pending();
    d
      ..workOrderId = 'hand'
      ..woNumber = 'WO3-26-03999';
    await store.fillDayFromMaster(p, d, workOrderId: 'wo-a', woNumber: 'WO3-26-03715');
    expect(d.workOrderId, 'hand');
    expect(d.woNumber, 'WO3-26-03999');
  });

  test('1.0.0+13: editing the WO keeps the Master link, and so does a date-only edit', () async {
    final (store, _, d) = await pending();
    d
      ..workOrderId = 'wo-a'
      ..woNumber = 'WO3-26-03715';
    await store.editDay(d, date: DateTime(2026, 12, 11), woNumber: 'WO3-26-03715');
    expect(d.workOrderId, 'wo-a');
    await store.editDay(d, date: DateTime(2026, 12, 11), woNumber: 'WO3-26-03720');
    expect(d.workOrderId, 'wo-a');
  });

  test('a Pending day linked from Master keeps its link when the real WO is typed', () async {
    final (store, _, d) = await pending();
    d.workOrderId = 'wo-d';
    await store.editDay(d, date: d.date, woNumber: 'WO3-26-03715');
    expect(d.workOrderId, 'wo-d');
  });
}
