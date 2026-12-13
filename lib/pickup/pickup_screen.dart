import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';

import 'models.dart';
import '../models.dart' show woHeadline;
import 'share_out.dart';
import 'store.dart';
import 'decimal_input.dart';
import 'hooks.dart';
import 'pickup_map.dart';
import 'precise_location.dart';
import 'theme.dart';

class PickupScreen extends StatefulWidget {
  const PickupScreen({super.key, required this.store, required this.pickupId});
  final PickupStore store;
  final String pickupId;

  @override
  State<PickupScreen> createState() => _PickupScreenState();
}

class _PickupScreenState extends State<PickupScreen> {
  final _jobSite = TextEditingController();
  final _projectNumber = TextEditingController();
  final _workOrder = TextEditingController();
  final _instructions = TextEditingController();
  final _sampleCtrls = <String, _SampleCtrls>{};
  bool _ready = false;
  bool _locating = false;
  String? _sendNote;

  /// True while an Email tap is still opening the mail form (and sending to
  /// the hub). Another Email tap in that time does nothing.
  bool _emailBusy = false;

  Pickup? get pickup => widget.store.pickupById(widget.pickupId);
  Project? get project {
    final p = pickup;
    if (p == null) return null;
    return widget.store.projectById(p.projectId);
  }

  /// The traced route picture (`route_<id>.png`), shown under "Trace pickup
  /// route" once a trace is kept. Null when nothing traced.
  Uint8List? _routeImage;

  Future<void> _loadRouteImage() async {
    final p = pickup;
    final load = pickupHooks.routeImage;
    if (p == null || load == null) return;
    Uint8List? bytes;
    try {
      bytes = await load(p);
    } catch (_) {
      bytes = null;
    }
    if (bytes != null && bytes.isEmpty) bytes = null;
    if (!mounted) return;
    setState(() => _routeImage = bytes);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadFields());
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRouteImage());
  }

  void _loadFields() {
    final p = pickup;
    final proj = project;
    if (p == null || proj == null) return;
    _jobSite.text = p.jobSite;
    _projectNumber.text = proj.number;
    _workOrder.text = p.workOrder;
    _instructions.text = p.instructions;
    _syncSampleCtrls(p);
    setState(() => _ready = true);
  }

  void _syncSampleCtrls(Pickup p) {
    for (final s in p.samples) {
      _sampleCtrls.putIfAbsent(s.id, () {
        final c = _SampleCtrls();
        c.mix.text = s.mixId;
        c.sets.text = s.sets?.toString() ?? '';
        c.perSet.text = s.perSet?.toString() ?? '';
        c.mix.addListener(_save);
        c.sets.addListener(_save);
        c.perSet.addListener(_save);
        return c;
      });
    }
    final live = p.samples.map((s) => s.id).toSet();
    final stale = _sampleCtrls.keys.where((k) => !live.contains(k)).toList();
    for (final k in stale) {
      _sampleCtrls.remove(k)?.dispose();
    }
  }

  Future<void> _save() async {
    final p = pickup;
    final proj = project;
    if (p == null || proj == null) return;
    p.jobSite = _jobSite.text;
    p.workOrder = _workOrder.text;
    p.instructions = _instructions.text;
    proj.number = _projectNumber.text;
    for (final s in p.samples) {
      final c = _sampleCtrls[s.id];
      if (c == null) continue;
      s.mixId = c.mix.text;
      s.sets = int.tryParse(c.sets.text.trim());
      s.perSet = int.tryParse(c.perSet.text.trim());
    }
    await widget.store.updateProject(proj);
    await widget.store.updatePickup(p);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _jobSite.dispose();
    _projectNumber.dispose();
    _workOrder.dispose();
    _instructions.dispose();
    for (final c in _sampleCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate() async {
    final p = pickup;
    if (p == null) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: p.date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    p.date = DateTime(picked.year, picked.month, picked.day);
    await widget.store.updatePickup(p);
    if (mounted) setState(() {});
  }

  Future<void> _castTime(Sample s) async {
    if (s.castAt == null) {
      s.castAt = DateTime.now();
      await widget.store.updatePickup(pickup!);
      if (mounted) setState(() {});
      return;
    }
    final d = await showDatePicker(
      context: context,
      initialDate: s.castAt!,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(s.castAt!),
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: false),
          child: child!,
        );
      },
    );
    if (t == null) return;
    s.castAt = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    await widget.store.updatePickup(pickup!);
    if (mounted) setState(() {});
  }

  Future<void> _addSample() async {
    final p = pickup;
    if (p == null) return;
    p.samples.add(Sample(id: newId()));
    _syncSampleCtrls(p);
    await widget.store.updatePickup(p);
    if (mounted) setState(() {});
  }

  Future<void> _removeSample(Sample s) async {
    final p = pickup;
    if (p == null || p.samples.length <= 1) return;
    p.samples.removeWhere((x) => x.id == s.id);
    _syncSampleCtrls(p);
    await widget.store.updatePickup(p);
    if (mounted) setState(() {});
  }

  Future<void> _setLocation() async {
    setState(() => _locating = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Location permission is off. You can enter coordinates instead.',
              ),
            ),
          );
        }
        return;
      }
      // 1.0.0+13: iPhone set to approximate location: ask for precise first.
      await requestPreciseLocation();
      final pos = await Geolocator.getCurrentPosition();
      pickup!.lat = pos.latitude;
      pickup!.lon = pos.longitude;
      await widget.store.updatePickup(pickup!);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not get your location. You can enter coordinates instead.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _enterCoordinates() async {
    final p = pickup;
    if (p == null) return;
    final latC = TextEditingController(
      text: p.lat?.toString() ?? '',
    );
    final lonC = TextEditingController(
      text: p.lon?.toString() ?? '',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enter coordinates'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: latC,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              inputFormatters: const [SingleDecimalFormatter(allowNegative: true)],
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Latitude'),
            ),
            TextField(
              controller: lonC,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              inputFormatters: const [SingleDecimalFormatter(allowNegative: true)],
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(labelText: 'Longitude'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      p.lat = double.tryParse(latC.text.trim());
      p.lon = double.tryParse(lonC.text.trim());
      await widget.store.updatePickup(p);
      if (mounted) setState(() {});
    }
    latC.dispose();
    lonC.dispose();
  }

  Future<void> _onPinMoved(double lat, double lon) async {
    final p = pickup;
    if (p == null) return;
    p.lat = lat;
    p.lon = lon;
    await widget.store.updatePickup(p);
    if (mounted) setState(() {});
  }

  Future<void> _addPhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_outlined),
              title: const Text('Choose from photos'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    final file = await ImagePicker().pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 2400,
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    pickup!.photos.add(
      PickupPhoto(id: newId(), bytes: bytes, name: file.name),
    );
    await widget.store.updatePickup(pickup!);
    if (mounted) setState(() {});
  }

  String _totalLabel(Pickup p) {
    if (p.totalCylinders > 0 && p.totalBeams > 0) {
      return 'Total cylinders: ${p.totalCylinders}   Total beams: ${p.totalBeams}';
    }
    if (p.totalBeams > 0) return 'Total beams: ${p.totalBeams}';
    return 'Total cylinders: ${p.totalCylinders}';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final p = pickup;
        final proj = project;
        if (p == null || proj == null) {
          return Scaffold(
            body: SafeArea(
              child: MerkHeader(
                title: 'Pickup',
                onBack: () => Navigator.of(context).maybePop(),
              ),
            ),
          );
        }
        if (_ready) _syncSampleCtrls(p);
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  children: [
                    MerkHeader(
                      title: p.title,
                      onBack: () => Navigator.of(context).maybePop(),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            [
                              if (proj.name.isNotEmpty) proj.name,
                              if (proj.number.isNotEmpty) proj.number,
                            ].join('  •  '),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: MerkColors.muted,
                            ),
                          ),
                          Text(
                            [
                              if (p.workOrder.isNotEmpty) woHeadline(p.workOrder),
                              shortDate(p.date),
                            ].join('  •  '),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: MerkColors.muted,
                            ),
                          ),
                          if (p.isSample)
                            const Padding(
                              padding: EdgeInsets.only(top: 2),
                              child: Text(
                                'Sample data',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: MerkColors.accent,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                        children: [
                          const Text('Pickup Details', style: merkSectionStyle),
                          const SizedBox(height: 8),
                          MerkCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const MerkLabel('Job site'),
                                TextField(
                                  controller: _jobSite,
                                  onChanged: (_) => _save(),
                                  style: _fieldStyle,
                                  decoration: merkInputDecoration(),
                                ),
                                const SizedBox(height: 10),
                                const MerkLabel('Project number'),
                                TextField(
                                  controller: _projectNumber,
                                  onChanged: (_) => _save(),
                                  style: _fieldStyle,
                                  decoration: merkInputDecoration(),
                                ),
                                const SizedBox(height: 10),
                                const MerkLabel('Work order'),
                                TextField(
                                  controller: _workOrder,
                                  onChanged: (_) => _save(),
                                  style: _fieldStyle,
                                  decoration: merkInputDecoration(hint: p.dayId.isEmpty ? null : 'Pending'),
                                ),
                                const SizedBox(height: 10),
                                const MerkLabel('Date'),
                                InkWell(
                                  onTap: _pickDate,
                                  borderRadius: BorderRadius.circular(12),
                                  child: InputDecorator(
                                    decoration: merkInputDecoration(),
                                    child: Text(
                                      shortDate(p.date),
                                      style: _fieldStyle,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          const Text('Samples', style: merkSectionStyle),
                          const SizedBox(height: 8),
                          for (var i = 0; i < p.samples.length; i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _SampleCard(
                              index: i,
                              sample: p.samples[i],
                              ctrls: _sampleCtrls[p.samples[i].id] ??
                                  _SampleCtrls(),
                              canRemove: p.samples.length > 1,
                              onType: (t) async {
                                p.samples[i].type = t;
                                await widget.store.updatePickup(p);
                                if (mounted) setState(() {});
                              },
                              onCast: () => _castTime(p.samples[i]),
                              onRemove: () => _removeSample(p.samples[i]),
                            ),
                          ],
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 52,
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: MerkColors.accent,
                                side: const BorderSide(
                                  color: MerkColors.accent,
                                  width: 2,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              onPressed: _addSample,
                              icon: const Icon(Icons.add),
                              label: const Text('Add another sample'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          _TotalLine(label: _totalLabel(p)),
                          const SizedBox(height: 18),
                          const Text('Location', style: merkSectionStyle),
                          const SizedBox(height: 8),
                          PickupMapTile(
                            lat: p.lat,
                            lon: p.lon,
                            onPinMoved: _onPinMoved,
                            onSnapshot: pickupHooks.saveMapImage == null ? null : (png) => pickupHooks.saveMapImage!(p, png),
                          ),
                          if (p.hasLocation) ...[
                            const SizedBox(height: 6),
                            const Text(
                              'Drag the pin to adjust. Pinch or use + / − to zoom.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: MerkColors.muted,
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 48,
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: MerkColors.mintButton,
                                foregroundColor: MerkColors.ink,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              onPressed: _locating ? null : _setLocation,
                              icon: _locating
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.location_on_outlined,
                                      color: MerkColors.accent,
                                    ),
                              label: Text(
                                _locating
                                    ? 'Finding location…'
                                    : 'Set pickup location',
                              ),
                            ),
                          ),
                          if (pickupHooks.routePage != null) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              height: 48,
                              child: OutlinedButton(
                                key: const ValueKey('trace-route'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                  textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 17, fontWeight: FontWeight.w700),
                                ),
                                onPressed: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute<void>(builder: (_) => pickupHooks.routePage!(p, proj)),
                                  );
                                  await _loadRouteImage();
                                },
                                child: const Text('Trace pickup route'),
                              ),
                            ),
                            if (_routeImage != null) ...[
                              const SizedBox(height: 10),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: Image.memory(
                                  _routeImage!,
                                  key: const ValueKey('pickup-route-picture'),
                                  width: double.infinity,
                                  fit: BoxFit.fitWidth,
                                  gaplessPlayback: true,
                                ),
                              ),
                            ],
                          ],
                          const SizedBox(height: 6),
                          if (p.hasLocation)
                            Text(
                              'Location set',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: MerkColors.muted,
                              ),
                            ),
                          TextButton(
                            onPressed: _enterCoordinates,
                            child: const Text(
                              'Enter coordinates',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: MerkColors.accent,
                              ),
                            ),
                          ),
                          const Text(
                            'Pickup instructions',
                            style: merkSectionStyle,
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _instructions,
                            onChanged: (_) => _save(),
                            minLines: 3,
                            maxLines: 6,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              height: 1.4,
                            ),
                            decoration: merkInputDecoration(),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 72,
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: MerkColors.mintButton,
                                      foregroundColor: MerkColors.ink,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      textStyle: const TextStyle(
                                        fontFamily: 'Inter',
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    onPressed: _addPhoto,
                                    icon: const Icon(Icons.add),
                                    label: const Text('Add photo'),
                                  ),
                                ),
                              ),
                              ...p.photos.take(3).map((photo) {
                                return Padding(
                                  padding: const EdgeInsets.only(left: 10),
                                  child: GestureDetector(
                                    onLongPress: () async {
                                      final ok = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text('Remove photo?'),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, false),
                                              child: const Text('Cancel'),
                                            ),
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, true),
                                              child: const Text('Remove'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (ok == true) {
                                        p.photos.removeWhere(
                                          (x) => x.id == photo.id,
                                        );
                                        await widget.store.updatePickup(p);
                                        if (mounted) setState(() {});
                                      }
                                    },
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: photo.hasBytes
                                          ? Image.memory(
                                              Uint8List.fromList(photo.bytes!),
                                              width: 64,
                                              height: 72,
                                              fit: BoxFit.cover,
                                            )
                                          : const SizedBox(width: 64, height: 72),
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 60,
                                  child: FilledButton.icon(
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
                                    onPressed: () {
                                      final email = widget
                                          .store
                                          .settings
                                          .dispatchEmail;
                                      if (email.isEmpty) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Set a default dispatch email in Settings first, or use Share.',
                                            ),
                                          ),
                                        );
                                        return;
                                      }
                                      if (_emailBusy) return;
                                      _emailBusy = true;
                                      () async {
                                        try {
                                        final opened = await emailPickup(
                                          context: context,
                                          pickup: p,
                                          project: proj,
                                          dispatchEmail: email,
                                        );
                                        if (!opened || pickupHooks.onSend == null) return;
                                        final note = await pickupHooks.onSend!(p, proj, emailed: true);
                                        if (mounted) setState(() => _sendNote = note);
                                        } finally {
                                          _emailBusy = false;
                                        }
                                      }();
                                    },
                                    icon: const Icon(Icons.email_outlined),
                                    label: const Text('Email'),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: SizedBox(
                                  height: 60,
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: MerkColors.mintButton,
                                      foregroundColor: MerkColors.ink,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      textStyle: const TextStyle(
                                        fontFamily: 'Inter',
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    onPressed: () => sharePickup(
                                      context: context,
                                      pickup: p,
                                      project: proj,
                                    ),
                                    icon: const Icon(Icons.ios_share),
                                    label: const Text('Share'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_sendNote != null)
                            Container(
                              key: const ValueKey('pickup-send-note'),
                              margin: const EdgeInsets.only(top: 12),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(color: MerkColors.slate, borderRadius: BorderRadius.circular(12)),
                              child: Text(_sendNote!, style: const TextStyle(color: Colors.white, fontSize: 14)),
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
      },
    );
  }
}

const _fieldStyle = TextStyle(
  fontSize: 18,
  fontWeight: FontWeight.w600,
  color: MerkColors.ink,
);

class _SampleCtrls {
  final mix = TextEditingController();
  final sets = TextEditingController();
  final perSet = TextEditingController();
  void dispose() {
    mix.dispose();
    sets.dispose();
    perSet.dispose();
  }
}

class _SampleCard extends StatelessWidget {
  const _SampleCard({
    required this.index,
    required this.sample,
    required this.ctrls,
    required this.canRemove,
    required this.onType,
    required this.onCast,
    required this.onRemove,
  });

  final int index;
  final Sample sample;
  final _SampleCtrls ctrls;
  final bool canRemove;
  final ValueChanged<SpecimenType> onType;
  final VoidCallback onCast;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return MerkCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Sample ${index + 1}${sample.setId.isEmpty ? '' : ' · ${sample.setId}'}',
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (canRemove)
                IconButton(
                  tooltip: 'Remove sample',
                  onPressed: onRemove,
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
          const MerkLabel('Mix ID'),
          TextField(
            controller: ctrls.mix,
            style: _fieldStyle,
            decoration: merkInputDecoration(),
          ),
          const SizedBox(height: 10),
          const MerkLabel('Type'),
          Row(
            children: [
              Expanded(
                child: _Seg(
                  label: 'Cylinders',
                  on: sample.type == SpecimenType.cylinders,
                  onTap: () => onType(SpecimenType.cylinders),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Seg(
                  label: 'Beams',
                  on: sample.type == SpecimenType.beams,
                  onTap: () => onType(SpecimenType.beams),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const MerkLabel('Sets'),
                    TextField(
                      controller: ctrls.sets,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      style: _fieldStyle,
                      decoration: merkInputDecoration(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const MerkLabel('Per set'),
                    TextField(
                      controller: ctrls.perSet,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      style: _fieldStyle,
                      decoration: merkInputDecoration(),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 48,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: MerkColors.ink,
                side: const BorderSide(color: MerkColors.accent, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: onCast,
              icon: const Icon(Icons.schedule, color: MerkColors.accent),
              label: Text(
                sample.castAt == null
                    ? 'Cast time'
                    : 'Cast time  ${shortDateTime(sample.castAt!)}',
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Sample total: ${sample.total}',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: MerkColors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

class _Seg extends StatelessWidget {
  const _Seg({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Material(
        color: on ? MerkColors.accent : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: on ? MerkColors.accent : MerkColors.outline,
            width: 1.5,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: on ? Colors.white : MerkColors.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TotalLine extends StatelessWidget {
  const _TotalLine({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    // "Total cylinders: 8" — number in green.
    final parts = label.split(RegExp(r'(?=\d)|(?<=\d)(?!\d)'));
    return Text.rich(
      TextSpan(
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: MerkColors.ink,
        ),
        children: [
          for (final part in parts)
            TextSpan(
              text: part,
              style: RegExp(r'^\d+$').hasMatch(part)
                  ? const TextStyle(color: MerkColors.accent)
                  : null,
            ),
        ],
      ),
    );
  }
}
