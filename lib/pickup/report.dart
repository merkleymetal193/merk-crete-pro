import 'models.dart';

String _appleMapsUrl(double lat, double lon) {
  return 'https://maps.apple.com/?ll=${Uri.encodeQueryComponent('$lat,$lon')}&q=Specimen+pickup';
}

String _googleMapsUrl(double lat, double lon) {
  return 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeQueryComponent('$lat,$lon')}';
}

/// 1.0.0+14 r4: a line's label is its field sample ID's number (WO-C03 ->
/// 3), so the lab email matches the field IDs; position when it has none.
int _sampleNo(Pickup pickup, int i) {
  if (i < pickup.samples.length) {
    final m = RegExp(r'C(\d+)$').firstMatch(pickup.samples[i].setId.trim());
    if (m != null) return int.parse(m.group(1)!);
    // 1.0.0+22: Field sample ID defaults to the plain sample number ("3").
    final plain = RegExp(r'^\d+$').firstMatch(pickup.samples[i].setId.trim());
    if (plain != null) return int.parse(plain.group(0)!);
  }
  return i + 1;
}

/// Builds the specimen pickup request text.
String buildReport({required Pickup pickup, required Project project}) {
  final buf = StringBuffer();
  buf.writeln('SPECIMEN PICKUP REQUEST');
  buf.writeln('Sample ${_sampleNo(pickup, 0)}');
  buf.writeln('Job site: ${pickup.jobSite}');
  buf.writeln(
    'Project number: ${project.number.isNotEmpty ? project.number : ''}',
  );
  buf.writeln('Work order: ${pickup.workOrder}');
  buf.writeln('Date: ${shortDate(pickup.date)}');
  buf.writeln('');

  for (var i = 0; i < pickup.samples.length; i++) {
    final s = pickup.samples[i];
    if (i > 0) {
      buf.writeln('Sample ${_sampleNo(pickup, i)}');
      buf.writeln('');
    }
    buf.writeln('INFORMATION');
    buf.writeln('Mix ID: ${s.mixId}');
    buf.writeln(
      'Date & time cast: ${s.castAt == null ? '' : shortDateTime(s.castAt!)}',
    );
    buf.writeln('Specimen type: ${s.type.label}');
    buf.writeln('Number of sets: ${s.sets ?? ''}');
    buf.writeln('Specimens per set: ${s.perSet ?? ''}');
    buf.writeln('');
  }

  if (pickup.totalCylinders > 0 && pickup.totalBeams > 0) {
    buf.writeln('Total cylinders: ${pickup.totalCylinders}');
    buf.writeln('Total beams: ${pickup.totalBeams}');
  } else if (pickup.totalBeams > 0) {
    buf.writeln('Total beams: ${pickup.totalBeams}');
  } else {
    buf.writeln('Total cylinders: ${pickup.totalCylinders}');
  }
  buf.writeln('');
  buf.writeln('PICKUP INSTRUCTIONS');
  buf.writeln(pickup.instructions.trim().isEmpty ? '' : pickup.instructions.trim());
  buf.writeln('');
  buf.writeln('MAP PINS');
  if (pickup.hasLocation) {
    buf.writeln('Apple Maps: ${_appleMapsUrl(pickup.lat!, pickup.lon!)}');
    buf.writeln('Google Maps: ${_googleMapsUrl(pickup.lat!, pickup.lon!)}');
  }
  return '${buf.toString().trimRight()}\n';
}

String emailSubject({required Pickup pickup, required Project project}) {
  final name = project.name.isEmpty ? pickup.title : project.name;
  return 'Specimen Pickup Request — $name — ${shortDate(pickup.date)}';
}
