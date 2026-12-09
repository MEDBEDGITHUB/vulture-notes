import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pre-identity note opens and exports without content changes', () async {
    final fixture = File('test/fixtures/pre_identity.bfly');
    final bytes = await fixture.readAsBytes();
    final file = decodeNoteFile(bytes);
    expect(encodeNoteFile(file), bytes);
    final data = file.load();
    expect(data, isNotNull);
    expect(data!.getPages(), hasLength(2));
    for (final name in data.getPages()) {
      final page = data.getPage(name)!;
      expect(page.content.whereType<PenElement>(), isNotEmpty);
      expect(page.content.whereType<ImageElement>(), hasLength(1));
      expect(
        page.content
            .whereType<PenElement>()
            .first
            .points
            .map((point) => point.pressure)
            .toSet()
            .length,
        greaterThan(1),
      );
    }
    final exported = encodeNoteData(data);
    final original = ZipDecoder().decodeBytes(bytes);
    final codec = await ui.instantiateImageCodec(
      original.findFile('BFLY/images/pixel.png')!.content,
    );
    final frame = await codec.getNextFrame();
    expect(frame.image.width, 1);
    frame.image.dispose();
    codec.dispose();
    final result = ZipDecoder().decodeBytes(exported);
    expect(
      result.map((entry) => entry.name).toSet(),
      original.map((entry) => entry.name).toSet(),
    );
    // The existing v12 migrator upgrades metadata and paint JSON. Compare the
    // complete baseline export with only its pre-existing timestamp normalized.
    Map<String, Object> payloads(Archive archive) => {
      for (final entry in archive)
        entry.name: entry.name == 'META-INF/butterfly.json'
            ? (jsonDecode(utf8.decode(entry.content)) as Map<String, dynamic>
                ..remove('updatedAt'))
            : entry.content,
    };
    final baseline = File('test/fixtures/pre_identity_export.bfly');
    expect(
      payloads(result),
      payloads(ZipDecoder().decodeBytes(await baseline.readAsBytes())),
    );
    expect(decodeNoteFile(exported).load()!.getPages(), data.getPages());
    expect(await fixture.readAsBytes(), bytes);
  });
}
