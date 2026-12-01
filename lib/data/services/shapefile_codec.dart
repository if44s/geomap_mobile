import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

class ArchiveSafetyLimits {
  ArchiveSafetyLimits._();

  static const int maxCompressedFileBytes = 50 * 1024 * 1024;
  static const int maxEntryCount = 500;
  static const int maxSingleEntryUncompressedBytes = 100 * 1024 * 1024;
  static const int maxTotalUncompressedBytes = 150 * 1024 * 1024;

  static Future<Map<String, Uint8List>> readSafeZipFile(
    String zipPath, {
    Set<String>? allowedExtensions,
  }) async {
    final File file = File(zipPath);
    if (!await file.exists()) {
      throw const FormatException('File arsip ZIP/KMZ tidak ditemukan.');
    }

    final int compressedLength = await file.length();
    if (compressedLength > maxCompressedFileBytes) {
      throw const FormatException(
        'Ukuran file arsip melebihi batas aman 50 MB.',
      );
    }

    final Uint8List rawBytes = await file.readAsBytes();
    return decodeSafeZipBytes(
      rawBytes,
      allowedExtensions: allowedExtensions,
    );
  }

  static Map<String, Uint8List> decodeSafeZipBytes(
    Uint8List rawBytes, {
    Set<String>? allowedExtensions,
  }) {
    if (rawBytes.length > maxCompressedFileBytes) {
      throw const FormatException(
        'Ukuran file arsip melebihi batas aman 50 MB.',
      );
    }

    final Archive archive = ZipDecoder().decodeBytes(rawBytes);
    if (archive.length > maxEntryCount) {
      throw const FormatException(
        'Jumlah file di dalam arsip melebihi batas aman 500 entri.',
      );
    }

    int totalHeaderSize = 0;
    int totalActualSize = 0;
    final Map<String, Uint8List> result = <String, Uint8List>{};

    for (final ArchiveFile entry in archive) {
      if (!entry.isFile) continue;

      final String lowerName = entry.name.toLowerCase();
      if (allowedExtensions != null &&
          !allowedExtensions.any((ext) => lowerName.endsWith(ext))) {
        continue;
      }

      if (entry.size > maxSingleEntryUncompressedBytes) {
        throw FormatException(
          'Entri "${entry.name}" melebihi batas aman 100 MB.',
        );
      }

      totalHeaderSize += entry.size;
      if (totalHeaderSize > maxTotalUncompressedBytes) {
        throw const FormatException(
          'Total ukuran isi arsip melebihi batas aman 150 MB.',
        );
      }

      final dynamic rawContent = entry.content;
      final Uint8List contentBytes = rawContent is Uint8List
          ? rawContent
          : Uint8List.fromList(List<int>.from(rawContent as List<dynamic>));

      if (contentBytes.length > maxSingleEntryUncompressedBytes) {
        throw FormatException(
          'Ukuran aktual "${entry.name}" melebihi batas aman 100 MB.',
        );
      }
      totalActualSize += contentBytes.length;
      if (totalActualSize > maxTotalUncompressedBytes) {
        throw const FormatException(
          'Total ukuran aktual isi arsip melebihi batas aman 150 MB.',
        );
      }

      result[entry.name] = contentBytes;
    }

    return result;
  }
}

class ShapefileRecord {
  const ShapefileRecord({
    required this.geometryType,
    required this.geometryJsonMap,
    required this.attributes,
  });

  final String geometryType;
  final Map<String, dynamic> geometryJsonMap;
  final Map<String, dynamic> attributes;
}

class ShapefileReadResult {
  const ShapefileReadResult({
    required this.records,
    this.detectedPrjText,
  });

  final List<ShapefileRecord> records;
  final String? detectedPrjText;
}

class ShapefileCodec {
  ShapefileCodec._();

  static Future<ShapefileReadResult> readZipFile(String zipPath) async {
    final Map<String, Uint8List> entries =
        await ArchiveSafetyLimits.readSafeZipFile(
      zipPath,
      allowedExtensions: <String>{'.shp', '.dbf', '.prj'},
    );
    return decodeEntries(entries);
  }

  static ShapefileReadResult decodeEntries(Map<String, Uint8List> entries) {
    Uint8List? shpBytes;
    Uint8List? dbfBytes;
    String? prjText;

    for (final MapEntry<String, Uint8List> entry in entries.entries) {
      final String lower = entry.key.toLowerCase();
      if (lower.endsWith('.shp') && shpBytes == null) {
        shpBytes = entry.value;
      } else if (lower.endsWith('.dbf') && dbfBytes == null) {
        dbfBytes = entry.value;
      } else if (lower.endsWith('.prj') && prjText == null) {
        prjText = utf8.decode(entry.value, allowMalformed: true).trim();
      }
    }

    if (shpBytes == null || shpBytes.length < 100) {
      throw const FormatException(
        'Arsip ZIP tidak berisi file .shp yang valid.',
      );
    }

    final List<Map<String, dynamic>> dbfRows =
        dbfBytes != null ? _parseDbf(dbfBytes) : <Map<String, dynamic>>[];

    final ByteData bd = ByteData.sublistView(shpBytes);
    final int fileCode = bd.getInt32(0, Endian.big);
    if (fileCode != 9994) {
      throw const FormatException('Header file .shp tidak valid (bukan 9994).');
    }

    final List<ShapefileRecord> records = <ShapefileRecord>[];
    int offset = 100;
    int recordIndex = 0;

    while (offset + 8 <= shpBytes.length) {
      final int contentLengthWords = bd.getInt32(offset + 4, Endian.big);
      final int contentBytes = contentLengthWords * 2;
      final int contentStart = offset + 8;
      if (contentBytes < 4 || contentStart + contentBytes > shpBytes.length) {
        break;
      }

      final int shapeType = bd.getInt32(contentStart, Endian.little);
      final Map<String, dynamic> attrs = recordIndex < dbfRows.length
          ? dbfRows[recordIndex]
          : <String, dynamic>{};

      final ({String type, Map<String, dynamic> geoJson})? parsed =
          _parseShapeGeometry(bd, contentStart, shapeType);

      if (parsed != null) {
        records.add(
          ShapefileRecord(
            geometryType: parsed.type,
            geometryJsonMap: parsed.geoJson,
            attributes: attrs,
          ),
        );
      }

      offset = contentStart + contentBytes;
      recordIndex++;
    }

    return ShapefileReadResult(records: records, detectedPrjText: prjText);
  }

  static ({String type, Map<String, dynamic> geoJson})? _parseShapeGeometry(
    ByteData bd,
    int start,
    int shapeType,
  ) {
    if (shapeType == 0) return null;

    if (shapeType == 1 || shapeType == 11 || shapeType == 21) {
      final double x = bd.getFloat64(start + 4, Endian.little);
      final double y = bd.getFloat64(start + 12, Endian.little);
      return (
        type: 'Point',
        geoJson: <String, dynamic>{
          'type': 'Point',
          'coordinates': <double>[x, y],
        },
      );
    }

    if (shapeType == 8 || shapeType == 18 || shapeType == 28) {
      final int numPoints = bd.getInt32(start + 36, Endian.little);
      final List<List<double>> pts = <List<double>>[];
      int pos = start + 40;
      for (int i = 0; i < numPoints; i++) {
        pts.add(<double>[
          bd.getFloat64(pos, Endian.little),
          bd.getFloat64(pos + 8, Endian.little),
        ]);
        pos += 16;
      }
      if (pts.isEmpty) return null;
      return (
        type: pts.length == 1 ? 'Point' : 'MultiPoint',
        geoJson: pts.length == 1
            ? <String, dynamic>{'type': 'Point', 'coordinates': pts.first}
            : <String, dynamic>{'type': 'MultiPoint', 'coordinates': pts},
      );
    }

    if (shapeType == 3 ||
        shapeType == 13 ||
        shapeType == 23 ||
        shapeType == 5 ||
        shapeType == 15 ||
        shapeType == 25) {
      final bool isPolygon =
          shapeType == 5 || shapeType == 15 || shapeType == 25;
      final int numParts = bd.getInt32(start + 36, Endian.little);
      final int numPoints = bd.getInt32(start + 40, Endian.little);
      if (numParts <= 0 || numPoints <= 0) return null;

      final List<int> parts = <int>[];
      int pos = start + 44;
      for (int i = 0; i < numParts; i++) {
        parts.add(bd.getInt32(pos, Endian.little));
        pos += 4;
      }

      final List<List<double>> allPoints = <List<double>>[];
      for (int i = 0; i < numPoints; i++) {
        allPoints.add(<double>[
          bd.getFloat64(pos, Endian.little),
          bd.getFloat64(pos + 8, Endian.little),
        ]);
        pos += 16;
      }

      final List<List<List<double>>> partCoords = <List<List<double>>>[];
      for (int i = 0; i < parts.length; i++) {
        final int begin = parts[i];
        final int end = i + 1 < parts.length ? parts[i + 1] : numPoints;
        if (begin >= 0 && end <= allPoints.length && end > begin) {
          partCoords.add(allPoints.sublist(begin, end));
        }
      }
      if (partCoords.isEmpty) return null;

      if (!isPolygon) {
        if (partCoords.length == 1) {
          return (
            type: 'LineString',
            geoJson: <String, dynamic>{
              'type': 'LineString',
              'coordinates': partCoords.first,
            },
          );
        }
        return (
          type: 'MultiLineString',
          geoJson: <String, dynamic>{
            'type': 'MultiLineString',
            'coordinates': partCoords,
          },
        );
      }

      final List<List<List<List<double>>>> polygons =
          <List<List<List<double>>>>[];
      for (final List<List<double>> ring in partCoords) {
        final bool isClockwise = _signedRingArea(ring) < 0;
        if (isClockwise || polygons.isEmpty) {
          polygons.add(<List<List<double>>>[ring]);
        } else {
          polygons.last.add(ring);
        }
      }

      if (polygons.length == 1) {
        return (
          type: 'Polygon',
          geoJson: <String, dynamic>{
            'type': 'Polygon',
            'coordinates': polygons.first,
          },
        );
      }
      return (
        type: 'MultiPolygon',
        geoJson: <String, dynamic>{
          'type': 'MultiPolygon',
          'coordinates': polygons,
        },
      );
    }

    return null;
  }

  static double _signedRingArea(List<List<double>> ring) {
    if (ring.length < 3) return 0;
    double sum = 0;
    for (int i = 0; i < ring.length; i++) {
      final List<double> a = ring[i];
      final List<double> b = ring[(i + 1) % ring.length];
      sum += (a[0] * b[1]) - (b[0] * a[1]);
    }
    return sum * 0.5;
  }

  static List<Map<String, dynamic>> _parseDbf(Uint8List bytes) {
    if (bytes.length < 32) return <Map<String, dynamic>>[];
    final ByteData bd = ByteData.sublistView(bytes);
    final int numRecords = bd.getInt32(4, Endian.little);
    final int headerLength = bd.getInt16(8, Endian.little);
    final int recordLength = bd.getInt16(10, Endian.little);

    final List<({String name, String type, int length})> fields =
        <({String name, String type, int length})>[];
    int offset = 32;
    while (offset + 32 <= headerLength && bytes[offset] != 0x0D) {
      final String rawName = latin1
          .decode(bytes.sublist(offset, offset + 11), allowInvalid: true)
          .split('\x00')
          .first
          .trim();
      final String fieldType = String.fromCharCode(bytes[offset + 11]);
      final int fieldLength = bytes[offset + 16];
      fields.add((name: rawName, type: fieldType, length: fieldLength));
      offset += 32;
    }

    final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
    int rowOffset = headerLength;
    for (int i = 0; i < numRecords; i++) {
      if (rowOffset + recordLength > bytes.length) break;
      final bool isDeleted = bytes[rowOffset] == 0x2A;
      if (!isDeleted) {
        final Map<String, dynamic> row = <String, dynamic>{};
        int colOffset = rowOffset + 1;
        for (final ({String name, String type, int length}) f in fields) {
          if (colOffset + f.length > bytes.length) break;
          final String raw = utf8
              .decode(
                bytes.sublist(colOffset, colOffset + f.length),
                allowMalformed: true,
              )
              .trim();
          if (f.type == 'N' || f.type == 'F') {
            row[f.name] = num.tryParse(raw) ?? raw;
          } else if (f.type == 'L') {
            row[f.name] = raw.toUpperCase() == 'T' || raw.toUpperCase() == 'Y';
          } else {
            row[f.name] = raw;
          }
          colOffset += f.length;
        }
        rows.add(row);
      }
      rowOffset += recordLength;
    }
    return rows;
  }

  static Uint8List encodeToZipBytes({
    required String layerName,
    required String shapeGeometryType,
    required List<Map<String, dynamic>> items,
    String? prjWkt,
  }) {
    final int shpTypeCode = switch (shapeGeometryType) {
      'Point' || 'MultiPoint' => shapeGeometryType == 'MultiPoint' ? 8 : 1,
      'LineString' || 'MultiLineString' => 3,
      'Polygon' || 'MultiPolygon' => 5,
      _ => 1,
    };

    final BytesBuilder shpBody = BytesBuilder();
    final BytesBuilder shxBody = BytesBuilder();

    double minX = double.infinity;
    double minY = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;

    final List<String> attrKeys = <String>{
      'name',
      for (final item in items)
        ...(item['attributes'] as Map<String, dynamic>).keys,
    }.toList();

    int shpWordOffset = 50;

    for (int i = 0; i < items.length; i++) {
      final Map<String, dynamic> geo =
          items[i]['geometry'] as Map<String, dynamic>;
      final Uint8List content = _encodeShapeContent(
        shpTypeCode: shpTypeCode,
        geoJson: geo,
        onBounds: (x, y) {
          if (x < minX) minX = x;
          if (y < minY) minY = y;
          if (x > maxX) maxX = x;
          if (y > maxY) maxY = y;
        },
      );

      final int wordLen = content.length ~/ 2;
      final ByteData recHeader = ByteData(8)
        ..setInt32(0, i + 1, Endian.big)
        ..setInt32(4, wordLen, Endian.big);
      shpBody.add(recHeader.buffer.asUint8List());
      shpBody.add(content);

      final ByteData shxRec = ByteData(8)
        ..setInt32(0, shpWordOffset, Endian.big)
        ..setInt32(4, wordLen, Endian.big);
      shxBody.add(shxRec.buffer.asUint8List());
      shpWordOffset += 4 + wordLen;
    }

    if (minX == double.infinity) {
      minX = 0;
      minY = 0;
      maxX = 0;
      maxY = 0;
    }

    final Uint8List shpHeader = _buildShpHeader(
      totalWords: shpWordOffset,
      shapeType: shpTypeCode,
      minX: minX,
      minY: minY,
      maxX: maxX,
      maxY: maxY,
    );
    final Uint8List shxHeader = _buildShpHeader(
      totalWords: 50 + items.length * 4,
      shapeType: shpTypeCode,
      minX: minX,
      minY: minY,
      maxX: maxX,
      maxY: maxY,
    );

    final Uint8List shpAll = Uint8List.fromList(<int>[
      ...shpHeader,
      ...shpBody.takeBytes(),
    ]);
    final Uint8List shxAll = Uint8List.fromList(<int>[
      ...shxHeader,
      ...shxBody.takeBytes(),
    ]);
    final Uint8List dbfAll = _encodeDbf(attrKeys, items);
    final String safeName =
        layerName.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');

    final Archive archive = Archive()
      ..addFile(ArchiveFile('$safeName.shp', shpAll.length, shpAll))
      ..addFile(ArchiveFile('$safeName.shx', shxAll.length, shxAll))
      ..addFile(ArchiveFile('$safeName.dbf', dbfAll.length, dbfAll))
      ..addFile(
        ArchiveFile.string(
          '$safeName.prj',
          prjWkt ??
              'GEOGCS["GCS_WGS_1984",DATUM["D_WGS_1984",SPHEROID["WGS_1984",6378137.0,298.257223563]],PRIMEM["Greenwich",0.0],UNIT["Degree",0.0174532925199433]]',
        ),
      );

    return Uint8List.fromList(ZipEncoder().encode(archive)!);
  }

  static Uint8List _buildShpHeader({
    required int totalWords,
    required int shapeType,
    required double minX,
    required double minY,
    required double maxX,
    required double maxY,
  }) {
    final ByteData bd = ByteData(100);
    bd.setInt32(0, 9994, Endian.big);
    bd.setInt32(24, totalWords, Endian.big);
    bd.setInt32(28, 1000, Endian.little);
    bd.setInt32(32, shapeType, Endian.little);
    bd.setFloat64(36, minX, Endian.little);
    bd.setFloat64(44, minY, Endian.little);
    bd.setFloat64(52, maxX, Endian.little);
    bd.setFloat64(60, maxY, Endian.little);
    return bd.buffer.asUint8List();
  }

  static Uint8List _encodeShapeContent({
    required int shpTypeCode,
    required Map<String, dynamic> geoJson,
    required void Function(double x, double y) onBounds,
  }) {
    final String gType = geoJson['type'] as String? ?? 'Point';
    if (shpTypeCode == 1 && gType == 'Point') {
      final List<dynamic> c = geoJson['coordinates'] as List<dynamic>;
      final double x = (c[0] as num).toDouble();
      final double y = (c[1] as num).toDouble();
      onBounds(x, y);
      final ByteData bd = ByteData(20)
        ..setInt32(0, 1, Endian.little)
        ..setFloat64(4, x, Endian.little)
        ..setFloat64(12, y, Endian.little);
      return bd.buffer.asUint8List();
    }

    if (shpTypeCode == 8) {
      final List<List<double>> pts = gType == 'MultiPoint'
          ? (geoJson['coordinates'] as List<dynamic>)
              .map((p) => (p as List<dynamic>)
                  .map((v) => (v as num).toDouble())
                  .toList())
              .toList()
          : <List<double>>[
              (geoJson['coordinates'] as List<dynamic>)
                  .map((v) => (v as num).toDouble())
                  .toList(),
            ];
      double bMinX = double.infinity, bMinY = double.infinity;
      double bMaxX = double.negativeInfinity, bMaxY = double.negativeInfinity;
      for (final pt in pts) {
        onBounds(pt[0], pt[1]);
        if (pt[0] < bMinX) bMinX = pt[0];
        if (pt[1] < bMinY) bMinY = pt[1];
        if (pt[0] > bMaxX) bMaxX = pt[0];
        if (pt[1] > bMaxY) bMaxY = pt[1];
      }
      final ByteData bd = ByteData(40 + pts.length * 16)
        ..setInt32(0, 8, Endian.little)
        ..setFloat64(4, bMinX, Endian.little)
        ..setFloat64(12, bMinY, Endian.little)
        ..setFloat64(20, bMaxX, Endian.little)
        ..setFloat64(28, bMaxY, Endian.little)
        ..setInt32(36, pts.length, Endian.little);
      int pos = 40;
      for (final pt in pts) {
        bd.setFloat64(pos, pt[0], Endian.little);
        bd.setFloat64(pos + 8, pt[1], Endian.little);
        pos += 16;
      }
      return bd.buffer.asUint8List();
    }

    final List<List<List<double>>> parts = <List<List<double>>>[];
    if (gType == 'LineString') {
      parts.add(_toCoordList(geoJson['coordinates'] as List<dynamic>));
    } else if (gType == 'MultiLineString' || gType == 'Polygon') {
      for (final dynamic part in (geoJson['coordinates'] as List<dynamic>)) {
        parts.add(_toCoordList(part as List<dynamic>));
      }
    } else if (gType == 'MultiPolygon') {
      for (final dynamic poly in (geoJson['coordinates'] as List<dynamic>)) {
        for (final dynamic ring in (poly as List<dynamic>)) {
          parts.add(_toCoordList(ring as List<dynamic>));
        }
      }
    }

    final List<int> partStarts = <int>[];
    final List<List<double>> flatPoints = <List<double>>[];
    for (final List<List<double>> part in parts) {
      partStarts.add(flatPoints.length);
      flatPoints.addAll(part);
    }

    double bMinX = double.infinity, bMinY = double.infinity;
    double bMaxX = double.negativeInfinity, bMaxY = double.negativeInfinity;
    for (final pt in flatPoints) {
      onBounds(pt[0], pt[1]);
      if (pt[0] < bMinX) bMinX = pt[0];
      if (pt[1] < bMinY) bMinY = pt[1];
      if (pt[0] > bMaxX) bMaxX = pt[0];
      if (pt[1] > bMaxY) bMaxY = pt[1];
    }

    final ByteData bd =
        ByteData(44 + partStarts.length * 4 + flatPoints.length * 16)
          ..setInt32(0, shpTypeCode, Endian.little)
          ..setFloat64(4, bMinX, Endian.little)
          ..setFloat64(12, bMinY, Endian.little)
          ..setFloat64(20, bMaxX, Endian.little)
          ..setFloat64(28, bMaxY, Endian.little)
          ..setInt32(36, partStarts.length, Endian.little)
          ..setInt32(40, flatPoints.length, Endian.little);
    int pos = 44;
    for (final int s in partStarts) {
      bd.setInt32(pos, s, Endian.little);
      pos += 4;
    }
    for (final List<double> pt in flatPoints) {
      bd.setFloat64(pos, pt[0], Endian.little);
      bd.setFloat64(pos + 8, pt[1], Endian.little);
      pos += 16;
    }
    return bd.buffer.asUint8List();
  }

  static List<List<double>> _toCoordList(List<dynamic> raw) {
    return raw
        .map((c) => <double>[
              ((c as List<dynamic>)[0] as num).toDouble(),
              (c[1] as num).toDouble(),
            ])
        .toList();
  }

  static Uint8List _encodeDbf(
    List<String> keys,
    List<Map<String, dynamic>> items,
  ) {
    final List<String> safeKeys = keys.isEmpty ? <String>['name'] : keys;
    const int fieldWidth = 64;
    final int headerLength = 32 + safeKeys.length * 32 + 1;
    final int recordLength = 1 + safeKeys.length * fieldWidth;
    final DateTime now = DateTime.now().toUtc();

    final BytesBuilder out = BytesBuilder();
    final ByteData header = ByteData(32)
      ..setUint8(0, 0x03)
      ..setUint8(1, now.year - 1900)
      ..setUint8(2, now.month)
      ..setUint8(3, now.day)
      ..setInt32(4, items.length, Endian.little)
      ..setInt16(8, headerLength, Endian.little)
      ..setInt16(10, recordLength, Endian.little);
    out.add(header.buffer.asUint8List());

    for (final String k in safeKeys) {
      final Uint8List fd = Uint8List(32);
      final List<int> nameBytes = latin1.encode(
        k.length > 10 ? k.substring(0, 10) : k,
      );
      for (int i = 0; i < nameBytes.length; i++) {
        fd[i] = nameBytes[i];
      }
      fd[11] = 'C'.codeUnitAt(0);
      fd[16] = fieldWidth;
      out.add(fd);
    }
    out.addByte(0x0D);

    for (final Map<String, dynamic> item in items) {
      out.addByte(0x20);
      final Map<String, dynamic> attrs =
          item['attributes'] as Map<String, dynamic>;
      for (final String k in safeKeys) {
        final String raw =
            (k == 'name' ? (item['name'] ?? attrs['name'] ?? '') : attrs[k])
                    ?.toString() ??
                '';
        final Uint8List cell = Uint8List(fieldWidth)..fillRange(0, fieldWidth, 0x20);
        final List<int> encoded = utf8.encode(raw);
        final int count = encoded.length < fieldWidth ? encoded.length : fieldWidth;
        for (int i = 0; i < count; i++) {
          cell[i] = encoded[i];
        }
        out.add(cell);
      }
    }
    out.addByte(0x1A);
    return out.takeBytes();
  }
}
