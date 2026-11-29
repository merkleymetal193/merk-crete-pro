import 'package:flutter/material.dart';

import '../models.dart';
import '../store.dart';
import '../widgets/common.dart';
import 'day_screen.dart';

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
            lines: [if (p.name.trim().isNotEmpty) p.number],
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
    String? err;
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
          if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: const TextStyle(color: Color(0xFFC0392B)))),
          Row(children: [
            Expanded(child: BigButton('Cancel', style: BtnStyle.outlineInk, onPressed: () => Navigator.pop(ctx, false))),
            const SizedBox(width: 10),
            Expanded(
              child: BigButton('Save', key: const ValueKey('day-save'), onPressed: () {
                if (wo.trim().isEmpty) {
                  setD(() => err = 'Type the work order number.');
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
    final d = await store.addDay(project, date: date, woNumber: wo);
    if (context.mounted) Navigator.of(context).push(fieldRoute(DayScreen(store: store, day: d)));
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
            title: mdy(d.date),
            lines: ['${d.woNumber.isEmpty ? '' : 'WO ${d.woNumber} · '}${d.samples.length} ${d.samples.length == 1 ? 'sample' : 'samples'}'],
            onTap: () => Navigator.of(context).push(fieldRoute(DayScreen(store: store, day: d))),
          ),
      ]),
    );
  }
}
