import 'package:flutter/material.dart';

import 'pickup_screen.dart';
import 'store.dart';
import 'theme.dart';

class NewPickupScreen extends StatefulWidget {
  const NewPickupScreen({super.key, required this.store});
  final PickupStore store;

  @override
  State<NewPickupScreen> createState() => _NewPickupScreenState();
}

class _NewPickupScreenState extends State<NewPickupScreen> {
  final _name = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _startExisting(String projectId) async {
    final project = widget.store.projectById(projectId);
    if (project == null) return;
    final pickup = await widget.store.addPickup(project);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      _route(PickupScreen(store: widget.store, pickupId: pickup.id)),
    );
  }

  Future<void> _startNew() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Project name is required.');
      return;
    }
    final project = await widget.store.addProject(name: name);
    final pickup = await widget.store.addPickup(project);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      _route(PickupScreen(store: widget.store, pickupId: pickup.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.store.activeProjects;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MerkHeader(
                  title: 'New Pickup',
                  onBack: () => Navigator.of(context).maybePop(),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                    children: [
                      const Text('Choose a project', style: merkSectionStyle),
                      const SizedBox(height: 10),
                      if (existing.isEmpty)
                        const Text(
                          'No projects yet. Make a new one below.',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: MerkColors.muted,
                          ),
                        )
                      else
                        ...existing.map((p) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Material(
                              color: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                                side: const BorderSide(
                                  color: MerkColors.outline,
                                ),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: () => _startExisting(p.id),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    14,
                                    16,
                                    14,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              p.name,
                                              style: const TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            if (p.number.isNotEmpty)
                                              Text(
                                                p.number,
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
                      const SizedBox(height: 24),
                      const Text('Or make a new project', style: merkSectionStyle),
                      const SizedBox(height: 10),
                      const MerkLabel('Project name'),
                      TextField(
                        controller: _name,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: MerkColors.ink,
                        ),
                        decoration: merkInputDecoration(
                          hint: 'Required',
                        ),
                        onChanged: (_) {
                          if (_error != null) setState(() => _error = null);
                        },
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFB3261E),
                            ),
                          ),
                        ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 56,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: MerkColors.accent,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                            textStyle: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          onPressed: _startNew,
                          child: const Text('Start pickup'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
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
