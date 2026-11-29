import 'package:flutter/material.dart';

import 'delete_choice.dart';
import 'models.dart';
import 'new_pickup_screen.dart';
import 'pickup_screen.dart';
import 'recently_deleted_screen.dart';
import 'hooks.dart';
import 'store.dart';
import 'theme.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.store});
  final PickupStore store;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final projects = store.activeProjects;
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MerkHeader(
                      title: 'Pickup Request',
                      onBack: () => Navigator.of(context).maybePop(),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            height: 56,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: MerkColors.accent,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              onPressed: () {
                                Navigator.of(context).push(
                                  _route(NewPickupScreen(store: store)),
                                );
                              },
                              child: const Text('New Pickup'),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: () {
                                Navigator.of(context).push(
                                  _route(RecentlyDeletedScreen(store: store)),
                                );
                              },
                              child: const Text(
                                'Recently Deleted',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: MerkColors.accent,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
                      child: Text('Pickup history', style: merkSectionStyle),
                    ),
                    Expanded(
                      child: projects.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.all(20),
                              child: Text(
                                'No pickups yet. Tap New Pickup to start.',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w500,
                                  color: MerkColors.muted,
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                              itemCount: projects.length,
                              itemBuilder: (context, i) {
                                final project = projects[i];
                                final items = store.activePickupsFor(project.id);
                                return _ProjectGroup(
                                  store: store,
                                  project: project,
                                  pickups: items,
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProjectGroup extends StatelessWidget {
  const _ProjectGroup({
    required this.store,
    required this.project,
    required this.pickups,
  });
  final PickupStore store;
  final Project project;
  final List<Pickup> pickups;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            project.name,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: MerkColors.ink,
                            ),
                          ),
                        ),
                        if (project.isSample) ...[
                          const SizedBox(width: 8),
                          const _SampleBadge(),
                        ],
                      ],
                    ),
                    if (project.number.isNotEmpty)
                      Text(
                        project.number,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: MerkColors.muted,
                        ),
                      ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Project options',
                onSelected: (v) async {
                  if (v == 'delete') {
                    final choice = await askDeleteChoice(
                      context,
                      title: 'Delete this project?',
                    );
                    if (choice == DeleteChoice.recentlyDeleted) {
                      await store.deleteProject(project);
                    } else if (choice == DeleteChoice.permanent) {
                      await store.permanentlyDeleteProject(project);
                    }
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'delete', child: Text('Delete project')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (pickups.isEmpty)
            const Text(
              'No pickups yet.',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: MerkColors.muted,
              ),
            )
          else
            ...pickups.map((p) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: MerkColors.outline),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      Navigator.of(context).push(
                        _route(PickupScreen(store: store, pickupId: p.id)),
                      );
                    },
                    onLongPress: () => _confirmDelete(context, p),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.title,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: MerkColors.ink,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _pickupSubtitle(p),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: MerkColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right,
                            color: MerkColors.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  String _pickupSubtitle(Pickup p) {
    final bits = <String>[shortDate(p.date)];
    if (p.totalCylinders > 0) {
      bits.add(
        '${p.totalCylinders} ${p.totalCylinders == 1 ? 'cylinder' : 'cylinders'}',
      );
    }
    if (p.totalBeams > 0) {
      bits.add('${p.totalBeams} ${p.totalBeams == 1 ? 'beam' : 'beams'}');
    }
    if (pickupHooks.isSent?.call(p.id) ?? false) bits.add('Sent ✓');
    return bits.join(' · ');
  }

  Future<void> _confirmDelete(BuildContext context, Pickup p) async {
    final choice = await askDeleteChoice(
      context,
      title: 'Delete this pickup?',
    );
    if (choice == DeleteChoice.recentlyDeleted) {
      await store.deletePickup(p);
    } else if (choice == DeleteChoice.permanent) {
      await store.permanentlyDeletePickup(p);
    }
  }
}

class _SampleBadge extends StatelessWidget {
  const _SampleBadge();
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: MerkColors.mintButton,
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Text(
        'Sample',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: MerkColors.ink,
        ),
      ),
    );
  }
}

Route<T> _route<T>(Widget page) => PageRouteBuilder<T>(
  pageBuilder: (_, _, _) => page,
  transitionsBuilder: (_, anim, _, child) => SlideTransition(
    position: Tween(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
    child: child,
  ),
);
