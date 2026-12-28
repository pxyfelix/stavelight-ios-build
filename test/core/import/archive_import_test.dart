import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stavelight/core/import/import_types.dart';
import 'package:stavelight/core/import/musicxml_parser.dart';
import 'package:stavelight/data/import_archive.dart';

Uint8List _zip(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

List<int> _xml(String title, String pitchStep) => utf8.encode('''
<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="4.0">
  <work><work-title>$title</work-title></work>
  <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
  <part id="P1">
    <measure number="1">
      <attributes><divisions>1</divisions><key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef></attributes>
      <note><pitch><step>$pitchStep</step><octave>4</octave></pitch><duration>4</duration><type>whole</type></note>
    </measure>
  </part>
</score-partwise>
''');

void main() {
  test('a zip containing separate scores expands into one piece per score', () {
    final bundle = _zip({
      'songs/01-Twinkle.musicxml': _xml('Twinkle', 'C'),
      'songs/02-Ode.musicxml': _xml('Ode', 'E'),
      'songs/README.txt': utf8.encode('ignore me'),
      'songs/__MACOSX/._01-Twinkle.musicxml': utf8.encode('junk'),
    });
    final expanded = expandImportBundle([('pack.zip', bundle)]);
    expect(expanded.length, 2);
    expect(expanded.map((e) => e.$1), ['01-Twinkle.musicxml', '02-Ode.musicxml']);
    expect(parseMusicXml(utf8.decode(expanded[0].$2)).title, 'Twinkle');
    expect(parseMusicXml(utf8.decode(expanded[1].$2)).title, 'Ode');
  });

  test('a standard single-song .mxl keeps its archive bytes and sniff format', () {
    final mxl = _zip({
      'META-INF/container.xml': utf8.encode(
        '<?xml version="1.0"?><container><rootfiles><rootfile full-path="score.xml"/></rootfiles></container>',
      ),
      'score.xml': _xml('Single', 'G'),
    });
    final expanded = expandImportBundle([('Single.mxl', mxl)]);
    expect(expanded.length, 1);
    expect(expanded.single.$1, 'Single.mxl');
    expect(expanded.single.$2, mxl);
    expect(sniffFormat(expanded.single.$2, fileName: expanded.single.$1), ImportFormat.mxl);
  });

  test('supported archive formats are recognized by magic bytes', () {
    expect(sniffFormat(Uint8List.fromList([0x50, 0x4B, 0x03, 0x04])), ImportFormat.mxl);
    expect(sniffFormat(Uint8List.fromList([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])), ImportFormat.rar);
    expect(sniffFormat(Uint8List.fromList([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00])), ImportFormat.rar);
    expect(sniffFormat(Uint8List.fromList([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])), ImportFormat.sevenZip);
  });

  test('password-protected, empty, and oversized archives report clear errors', () {
    final rar = Uint8List.fromList([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]);
    expect(() => expandImportBundle([('songs.rar', rar)]), throwsA(isA<ImportException>()));
    expect(() => expandImportBundle([('empty.zip', _zip({}))]), throwsA(isA<ImportException>()));

    final huge = _zip({'a.musicxml': Uint8List.fromList(List<int>.filled(16 * 1024 * 1024 + 1, 0x20))});
    expect(() => expandImportBundle([('huge.zip', huge)]), throwsA(isA<ImportException>()));
  });

  test('unsupported archive formats give an actionable message', () {
    expect(
      () => expandImportBundle([('songs.7z', Uint8List.fromList([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]))]),
      throwsA(isA<ImportException>().having((e) => e.message, 'message', contains('7z'))),
    );
  });
}
