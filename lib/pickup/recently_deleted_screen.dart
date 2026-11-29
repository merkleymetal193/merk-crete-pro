import 'package:flutter/material.dart';

import 'store.dart';
import 'theme.dart';

class RecentlyDeletedScreen extends StatelessWidget {
  const RecentlyDeletedScreen({super.key, required this.store});
  final PickupStore store;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final projects = store.deletedProjects;
        final pickups = store.deletedPickups;
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MerkHeader(
                      title: 'Recently Deleted',
                      onBack: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: (projects.isEmpty && pickups.isEmpty)
                          ? const Padding(
                              padding: EdgeInsets.all(20),
                              child: Text(
                                'Nothing in Recently Deleted.',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w500,
                                  color: MerkColors.muted,
                                ),
                              ),
                            )
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                              children: [
                                if (projects.isNotEmpty) ...[
                                  const Text('Projects', style: merkSectionStyle),
                                  const SizedBox(height: 8),
                                  ...projects.map(
                                    (p) => _DeletedTile(
                                      title: p.name,
                                      subtitle: p.number.isEmpty
                                          ? 'Project'
                                          : p.number,
                                      onRecover: () => store.restoreProject(p),
                                      onDelete: () => store
                                          .permanentlyDeleteProject(p),
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                ],
                                if (pickups.isNotEmpty) ...[
                                  const Text('Pickups', style: merkSectionStyle),
                                  const SizedBox(height: 8),
                                  ...pickups.map((p) {
                                    final project = store.projectById(p.projectId);
                                    return _DeletedTile(
                                      title: p.title,
                                      subtitle: project?.name ?? '',
                                      onRecover: () => store.restorePickup(p),
                                      onDelete: () =>
                                          store.permanentlyDeletePickup(p),
                                    );
                                  }),
                                ],
                              ],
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

class _DeletedTile extends StatelessWidget {
  const _DeletedTile({
    required this.title,
    required this.subtitle,
    required this.onRecover,
    required this.onDelete,
  });
  final String title;
  final String subtitle;
  final VoidCallback onRecover;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MerkCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: MerkColors.muted,
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton(
                  onPressed: onRecover,
                  child: const Text(
                    'Recover',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: MerkColors.accent,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Delete forever?'),
                        content: const Text(
                          'This cannot be undone.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancel'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) onDelete();
                  },
                  child: const Text(
                    'Delete forever',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
