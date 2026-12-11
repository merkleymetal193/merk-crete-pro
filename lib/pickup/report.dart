import 'models.dart';

String _appleMapsUrl(double lat, double lon) {
  return 'https://maps.apple.com/?ll=${Uri.encodeQueryComponent('$lat,$lon')}&q=Specimen+pickup';
}

String _googleMapsUrl(double lat, double lon) {
  return 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeQueryComponent('$lat,$lon')}';
}

/// Builds the specimen pickup request text.
String buildReport({required Pickup pickup, required Project project}) {
  final buf = StringBuffer();
  buf.writeln('SPECIMEN PICKUP REQUEST');
  buf.writeln('Sample 1');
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
      buf.writeln('Sample ${i + 1}');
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
