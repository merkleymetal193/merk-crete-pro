import 'package:flutter/material.dart';

import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'day_screen.dart';

/// 1.0.0+13: a project with no number shows "Waiting on project · date ·
/// N samples" (its newest day). Null for a project that has its number.
String? waitingProjectLine(FieldStore store, FieldProject p) {
  if (p.number.trim().isNotEmpty || (p.hubProjectId ?? '').isNotEmpty) return null;
  final days = store.daysNewestFirst(p);
  if (days.isEmpty) return 'Waiting on project';
  final d = days.first;
  return 'Waiting on project · ${mdy(d.date)} · ${d.samples.length} ${d.samples.length == 1 ? 'sample' : 'samples'}';
}

class ProjectsScreen extends StatelessWidget {
  const ProjectsScreen({super.key, required this.store});
  final FieldStore store;

  Future<void> _new(BuildContext context) async {
    var name = '', number = '';
    String? err;
    final ok = await showFieldDialog<bool>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          const Text('New Project', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          LabeledField(key: const ValueKey('proj-name'), label: 'Project name', capitalization: TextCapitalization.words, onChanged: (v) => name = v),
          LabeledField(key: const ValueKey('proj-number'), label: 'Project number', autocorrect: false, keyboard: TextInputType.text, onChanged: (v) => number = v),
          if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: const TextStyle(color: Color(0xFFC0392B)))),
          Row(children: [
            Expanded(child: BigButton('Cancel', style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, false))),
            const SizedBox(width: 10),
            Expanded(
              child: BigButton('Save', key: const ValueKey('proj-save'), onPressed: () {
                if (name.trim().isEmpty && number.trim().isEmpty) {
                  setD(() => err = 'Type a project name or project number.');
                  return;
                }
                Navigator.pop(ctx, true);
              }),
            ),
          ]),
        ]),
      ),
    );
    if (ok != true || !context.mounted) return;
    final p = await store.addProject(name: name, number: number);
    if (context.mounted) Navigator.of(context).push(fieldRoute(ProjectDaysScreen(store: store, project: p)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => FieldPage(children: [
        const TopBar(title: 'Projects'),
        BigButton('New Project', key: const ValueKey('projects-new'), onPressed: () => _new(context)),
        const SectionTitle('Projects · newest on top'),
        if (store.activeProjects.isEmpty) const Muted('No projects yet. Tap New Project, or Pick from Master on the home screen.', size: 15),
        for (final p in store.activeProjects)
          ListRow(
            title: p.displayName,
            lines: [if (p.name.trim().isNotEmpty) waitingProjectLine(store, p) ?? p.number],
            onTap: () => Navigator.of(context).push(fieldRoute(ProjectDaysScreen(store: store, project: p))),
            onLongPress: () async {
              if (!await confirm(context, title: 'Delete this project?', body: 'Its days and samples are removed from this phone. Anything already sent stays in Master.')) return;
              p.deletedAt = DateTime.now();
              await store.changed();
            },
          ),
      ]),
    );
  }
}

class ProjectDaysScreen extends StatelessWidget {
  const ProjectDaysScreen({super.key, required this.store, required this.project});
  final FieldStore store;
  final FieldProject project;

  Future<void> _newDay(BuildContext context) async {
    var date = DateTime.now();
    var wo = '';
    final ok = await showFieldDialog<bool>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          const Text('New Date / Work Session', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          LabeledField(
            label: 'Date',
            value: mdy(date),
            onTap: () async {
              final d = await showDatePicker(context: ctx, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2100));
              if (d != null) setD(() => date = d);
            },
          ),
          LabeledField(key: const ValueKey('day-wo'), label: 'Work order', autocorrect: false, capitalization: TextCapitalization.characters, onChanged: (v) => wo = v),
          Row(children: [
            Expanded(child: BigButton('Cancel', style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, false))),
            const SizedBox(width: 10),
            Expanded(
              // The WO may stay blank (Pending) until the office sends it.
              child: BigButton('Save', key: const ValueKey('day-save'), onPressed: () => Navigator.pop(ctx, true)),
            ),
          ]),
        ]),
      ),
    );
    if (ok != true || !context.mounted) return;
    final d = await store.addDay(project, date: date, woNumber: normalizeWo(wo));
    if (context.mounted) Navigator.of(context).push(fieldRoute(DayScreen(store: store, day: d)));
  }

  /// Long-press a day: same choice as Delete Sample (Recently Deleted first).
  Future<void> _deleteDay(BuildContext context, FieldDay d) async {
    final inMaster = d.samples.any((s) => s.sentAt != null || s.hubTouched) || d.notesSentHash != null;
    final choice = await askSampleDelete(context, title: 'Delete ${dayTitle(project, d)}?', inMaster: inMaster);
    if (choice == null || !context.mounted) return;
    if (choice == SampleDeleteChoice.recentlyDeleted) {
      await store.moveDayToRecentlyDeleted(project, d);
      if (context.mounted) toast(context, 'Moved to Recently Deleted.');
      return;
    }
    final r = await store.deleteDayPermanently(project, d);
    final t = permanentDeleteToast(r);
    if (t != null && context.mounted) toast(context, t);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => FieldPage(children: [
        TopBar(title: project.displayName, subtitle: project.name.trim().isEmpty ? null : project.number),
        BigButton('New Date / Work Session', key: const ValueKey('days-new'), onPressed: () => _newDay(context)),
        const SectionTitle('Days · newest on top'),
        if (project.days.isEmpty) const Muted('No days yet.', size: 15),
        for (final d in store.daysNewestFirst(project))
          ListRow(
            key: ValueKey('day-row-${d.id}'),
            title: dayTitle(project, d),
            lines: ['${woHeadline(dayWoLabel(d))} · ${d.samples.length} ${d.samples.length == 1 ? 'sample' : 'samples'}'],
            onTap: () => Navigator.of(context).push(fieldRoute(DayScreen(store: store, day: d))),
            onLongPress: () => _deleteDay(context, d),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('days-recently-deleted'),
            onPressed: () => Navigator.of(context).push(fieldRoute(RecentlyDeletedDaysScreen(store: store, project: project))),
            child: Text(
              project.deletedDays.isEmpty ? 'Recently Deleted' : 'Recently Deleted (${project.deletedDays.length})',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: MerkColors.accent),
            ),
          ),
        ),
      ]),
    );
  }
}

/// A project's Recently Deleted days: Restore, or Delete forever.
class RecentlyDeletedDaysScreen extends StatelessWidget {
  const RecentlyDeletedDaysScreen({super.key, required this.store, required this.project});
  final FieldStore store;
  final FieldProject project;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final list = [...project.deletedDays];
        return FieldPage(children: [
          TopBar(title: 'Recently Deleted', subtitle: project.displayName),
          if (list.isEmpty) const Muted('Nothing in Recently Deleted.', size: 17, top: 20),
          for (final d in list)
            FieldCard(key: ValueKey('deleted-day-${d.id}'), children: [
              const SizedBox(height: 8),
              Text(dayTitle(project, d), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Muted([woHeadline(dayWoLabel(d)), '${d.samples.length} ${d.samples.length == 1 ? 'sample' : 'samples'}', if (d.samples.any((s) => s.sentAt != null)) 'In Master'].join(' · '), size: 15),
              Wrap(spacing: 8, children: [
                TextButton(
                  key: ValueKey('restore-day-${d.id}'),
                  onPressed: () async {
                    await store.restoreDay(project, d);
                    if (context.mounted) toast(context, 'Restored ${mdy(d.date)}.');
                  },
                  child: const Text('Restore', style: TextStyle(fontWeight: FontWeight.w700, color: MerkColors.accent)),
                ),
                TextButton(
                  key: ValueKey('forever-day-${d.id}'),
                  onPressed: () async {
                    final inMaster = d.samples.any((s) => s.sentAt != null || s.hubTouched) || d.notesSentHash != null;
                    final ok = await confirm(context,
                        title: 'Delete ${dayTitle(project, d)} forever?',
                        body: inMaster ? 'Its samples are also removed from Master and Review. This cannot be undone.' : 'This cannot be undone.');
                    if (!ok) return;
                    final r = await store.deleteDayPermanently(project, d);
                    final t = permanentDeleteToast(r);
                    if (t != null && context.mounted) toast(context, t);
                  },
                  child: const Text('Delete forever', style: TextStyle(fontWeight: FontWeight.w700, color: MerkColors.ink)),
                ),
              ]),
            ]),
        ]);
      },
    );
  }
}
