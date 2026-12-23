import 'dart:async';

import 'package:flutter/material.dart';

import '../hub/wo_autofill.dart';
import '../hub/work_orders.dart';
import '../models.dart';
import '../pickup/home_screen.dart' as pickup;
import '../pickup/store.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'day_screen.dart';
import 'measure_screen.dart';
import 'mix_list_screen.dart';
import 'projects_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.store, required this.pickups});
  final FieldStore store;
  final PickupStore pickups;

  Widget _bubble(BuildContext context, String label, IconData icon, Widget Function() page, String key) {
    return AspectRatio(
      aspectRatio: 1,
      child: Material(
        color: MerkColors.mintButton,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          key: ValueKey(key),
          borderRadius: BorderRadius.circular(22),
          onTap: () => Navigator.of(context).push(fieldRoute(page())),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 34, color: MerkColors.ink),
            const SizedBox(height: 10),
            Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: MerkColors.ink)),
          ]),
        ),
      ),
    );
  }

  Future<void> _pickFromMaster(BuildContext context) async {
    if (!WorkOrderSource().signedIn) {
      toast(context, 'Sign in to Master in Settings first.');
      return;
    }
    final wo = await pickMasterWorkOrder(context);
    if (wo == null || !context.mounted) return;
    // A Pending day on this project and date takes the picked work order.
    await autoFillPendingDays(store, [wo]);
    final day = await openWorkOrderDay(store, wo);
    if (!context.mounted) return;
    Navigator.of(context).push(fieldRoute(DayScreen(store: store, day: day)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MerkColors.scaffold,
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              key: const ValueKey('gear'),
              tooltip: 'Settings',
              icon: const Icon(Icons.settings, color: MerkColors.accent, size: 28),
              onPressed: () => Navigator.of(context).push(fieldRoute(SettingsScreen(store: store, pickups: pickups))),
            ),
          ),
          const SizedBox(height: 4),
          const Center(child: Text('MERK', style: TextStyle(fontSize: 44, fontWeight: FontWeight.w700, letterSpacing: 1, color: MerkColors.ink))),
          const SizedBox(height: 4),
          const Center(child: Text('Crete Pro', style: TextStyle(fontSize: 17, color: MerkColors.muted, fontWeight: FontWeight.w500))),
          const SizedBox(height: 26),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(children: [
              Row(children: [
                Expanded(child: _bubble(context, 'New Project', Icons.folder_outlined, () => ProjectsScreen(store: store), 'home-projects')),
                const SizedBox(width: 12),
                Expanded(child: _bubble(context, 'Master Mix', Icons.science_outlined, () => MixListScreen(store: store), 'home-mix')),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _bubble(context, 'UW Measure', Icons.scale_outlined, () => MeasureScreen(store: store), 'home-uw')),
                const SizedBox(width: 12),
                Expanded(child: _bubble(context, 'Pickup Request', Icons.local_shipping_outlined, () => pickup.HomeScreen(store: pickups), 'home-pickup')),
              ]),
            ]),
          ),
          BigButton('Pick from Master', key: const ValueKey('home-pick-master'), top: 22, onPressed: () => _pickFromMaster(context)),
        ]),
      ),
    );
  }
}

/// Finds (or makes) the project and the day for a Master work order, so
/// picking the same work order twice never makes a second day.
Future<FieldDay> openWorkOrderDay(FieldStore store, MasterWorkOrder wo) async {
  FieldProject? project;
  for (final p in store.activeProjects) {
    if ((p.hubProjectId != null && p.hubProjectId == wo.projectId) || sameProjectNumber(p.number, wo.projectNumber)) {
      project = p;
      break;
    }
  }
  project ??= await store.addProject(name: wo.projectName.isEmpty ? 'Project ${wo.projectNumber}' : wo.projectName, number: wo.projectNumber, hubProjectId: wo.projectId);
  project.hubProjectId ??= wo.projectId;
  // Only a real WO (WO1-26-12345) goes in the WO field; a dispatch number or
  // a project number + date is Pending until the inspector types the real one.
  final pending = isPendingWo(wo.number);
  for (final d in project.days) {
    if (d.workOrderId == wo.id || (d.woNumber.isNotEmpty && d.woNumber == wo.number)) {
      d.workOrderId ??= wo.id;
      if (d.contractor.isEmpty) d.contractor = wo.contractor;
      if (pending && d.woNumber == wo.number) d.woNumber = '';
      await store.changed();
      unawaited(store.pullHubMixes()); // ADD (1.0.0+20)
      return d;
    }
  }
  return store.addDay(project, date: wo.workDate ?? DateTime.now(), woNumber: pending ? '' : wo.number, workOrderId: wo.id, contractor: wo.contractor);
}
