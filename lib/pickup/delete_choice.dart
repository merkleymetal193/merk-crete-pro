import 'package:flutter/material.dart';

import 'theme.dart';

enum DeleteChoice { recentlyDeleted, permanent }

/// Lets the inspector choose, without forcing either option.
Future<DeleteChoice?> askDeleteChoice(
  BuildContext context, {
  required String title,
}) {
  return showDialog<DeleteChoice>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'You can move it to Recently Deleted and recover it later, or delete it permanently. The choice is yours.',
            style: TextStyle(fontSize: 16, height: 1.35),
          ),
          const SizedBox(height: 18),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: MerkColors.accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: () => Navigator.pop(ctx, DeleteChoice.recentlyDeleted),
            child: const Text('Move to Recently Deleted'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: MerkColors.ink,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: () => Navigator.pop(ctx, DeleteChoice.permanent),
            child: const Text('Delete permanently'),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ),
  );
}
