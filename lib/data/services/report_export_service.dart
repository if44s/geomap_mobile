import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:image/image.dart' as img;
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:sqflite/sqflite.dart';

import '../../core/utils/geo_math.dart';
import '../db/app_database.dart';
import 'import_export_service.dart';

class ReportFilterCriteria {
  const ReportFilterCriteria({
    required this.projectId,
    required this.projectName,
    this.createdBy,
    this.geometryType,
    this.syncStatus,
    this.dateFromUtc,
    this.dateToUtc,
  });

  final String projectId;
  final String projectName;
  final String? createdBy;
  final String? geometryType;
  final String? syncStatus;
  final String? dateFromUtc;
  final String? dateToUtc;
}

class SurveyorReportSummary {
  const SurveyorReportSummary({
    required this.userId,
    required this.username,
    required this.fullName,
    required this.workArea,
    required this.pointCount,
    required this.lineCount,
    required this.polygonCount,
    required this.polygonAreaSqMeters,
    required this.lineLengthMeters,
    required this.photoCount,
    required this.lastActivityUtc,
  });

  final String userId;
  final String username;
  final String fullName;
  final String workArea;
  final int pointCount;
  final int lineCount;
  final int polygonCount;
  final double polygonAreaSqMeters;
  final double lineLengthMeters;
  final int photoCount;
  final String? lastActivityUtc;

  int get featureCount => pointCount + lineCount + polygonCount;
}

class SurveyReportData {
  const SurveyReportData({required this.surveyors});

  final List<SurveyorReportSummary> surveyors;

  int get featureCount =>
      surveyors.fold<int>(0, (total, row) => total + row.featureCount);
  int get pointCount =>
      surveyors.fold<int>(0, (total, row) => total + row.pointCount);
  int get lineCount =>
      surveyors.fold<int>(0, (total, row) => total + row.lineCount);
  int get polygonCount =>
      surveyors.fold<int>(0, (total, row) => total + row.polygonCount);
  double get polygonAreaSqMeters => surveyors.fold<double>(
        0,
        (total, row) => total + row.polygonAreaSqMeters,
      );
  double get lineLengthMeters => surveyors.fold<double>(
        0,
        (total, row) => total + row.lineLengthMeters,
      );
  int get photoCount =>
      surveyors.fold<int>(0, (total, row) => total + row.photoCount);
}

class _SurveyorReportBuilder {
  _SurveyorReportBuilder({
    required this.userId,
    required this.username,
    required this.fullName,
    required this.workArea,
  });

  final String userId;
  final String username;
  final String fullName;
  final String workArea;
  int pointCount = 0;
  int lineCount = 0;
  int polygonCount = 0;
  double polygonAreaSqMeters = 0;
  double lineLengthMeters = 0;
  int photoCount = 0;
  String? lastActivityUtc;

  void updateActivity(String? value) {
    if (value != null &&
        (lastActivityUtc == null || value.compareTo(lastActivityUtc!) > 0)) {
      lastActivityUtc = value;
    }
  }

  SurveyorReportSummary build() => SurveyorReportSummary(
        userId: userId,
        username: username,
        fullName: fullName,
        workArea: workArea,
        pointCount: pointCount,
        lineCount: lineCount,
        polygonCount: polygonCount,
        polygonAreaSqMeters: polygonAreaSqMeters,
        lineLengthMeters: lineLengthMeters,
        photoCount: photoCount,
        lastActivityUtc: lastActivityUtc,
      );
}

class ReportExportService {
  ReportExportService._();

  static Future<List<Map<String, Object?>>> queryFilteredFeatures(
    ReportFilterCriteria filter,
  ) async {
    final Database db = await AppDatabase.instance.database;
    final List<String> clauses = <String>[
      'project_id = ?',
      'deleted_at IS NULL',
    ];
    final List<Object?> args = <Object?>[filter.projectId];

    if (filter.createdBy != null && filter.createdBy!.isNotEmpty) {
      clauses.add('created_by = ?');
      args.add(filter.createdBy);
    }
    if (filter.geometryType != null && filter.geometryType!.isNotEmpty) {
      clauses.add('geometry_type = ?');
      args.add(filter.geometryType);
    }
    if (filter.syncStatus != null && filter.syncStatus!.isNotEmpty) {
      clauses.add('sync_status = ?');
      args.add(filter.syncStatus);
    }
    if (filter.dateFromUtc != null && filter.dateFromUtc!.isNotEmpty) {
      clauses.add('created_at >= ?');
      args.add(filter.dateFromUtc);
    }
    if (filter.dateToUtc != null && filter.dateToUtc!.isNotEmpty) {
      clauses.add('created_at <= ?');
      args.add(filter.dateToUtc);
    }

    return db.query(
      'features',
      where: clauses.join(' AND '),
      whereArgs: args,
      orderBy: 'created_at DESC',
    );
  }

  static Future<SurveyReportData> loadSurveyReport(
    ReportFilterCriteria filter,
  ) async {
    final Database db = await AppDatabase.instance.database;
    final Map<String, _SurveyorReportBuilder> builders =
        <String, _SurveyorReportBuilder>{};

    _SurveyorReportBuilder ensureBuilder(
      String userId, {
      String? username,
      String? fullName,
      String? workArea,
    }) {
      return builders.putIfAbsent(
        userId,
        () => _SurveyorReportBuilder(
          userId: userId,
          username: username ?? userId,
          fullName: fullName ?? username ?? userId,
          workArea: workArea ?? '-',
        ),
      );
    }

    final List<Map<String, Object?>> memberRows = await db.query(
      'project_members',
      where: filter.createdBy == null
          ? 'project_id = ?'
          : 'project_id = ? AND user_id = ?',
      whereArgs: filter.createdBy == null
          ? <Object?>[filter.projectId]
          : <Object?>[filter.projectId, filter.createdBy],
      orderBy: 'username COLLATE NOCASE ASC',
    );
    for (final Map<String, Object?> member in memberRows) {
      final String id = member['user_id'] as String;
      ensureBuilder(
        id,
        username: member['username'] as String?,
        fullName: member['full_name'] as String?,
        workArea: member['work_area'] as String?,
      );
    }

    final List<Map<String, Object?>> features =
        await queryFilteredFeatures(filter);
    for (final Map<String, Object?> feature in features) {
      final String userId = feature['created_by'] as String? ?? 'unknown';
      final _SurveyorReportBuilder row = ensureBuilder(userId);
      final Map<String, dynamic> geometry =
          jsonDecode(feature['geometry_json'] as String)
              as Map<String, dynamic>;
      final String type =
          geometry['type'] as String? ?? feature['geometry_type'] as String;
      final dynamic coordinates = geometry['coordinates'];
      switch (type) {
        case 'Point':
          row.pointCount++;
        case 'LineString':
          row.lineCount++;
          row.lineLengthMeters += _lineLength(coordinates);
        case 'MultiLineString':
          row.lineCount++;
          for (final dynamic part in coordinates as List<dynamic>) {
            row.lineLengthMeters += _lineLength(part);
          }
        case 'Polygon':
          row.polygonCount++;
          row.polygonAreaSqMeters += _polygonArea(coordinates);
        case 'MultiPolygon':
          row.polygonCount++;
          for (final dynamic polygon in coordinates as List<dynamic>) {
            row.polygonAreaSqMeters += _polygonArea(polygon);
          }
      }
      row.updateActivity(feature['updated_at'] as String?);
    }

    final List<String> photoClauses = <String>[
      'project_id = ?',
      'latitude IS NOT NULL',
      'longitude IS NOT NULL',
    ];
    final List<Object?> photoArgs = <Object?>[filter.projectId];
    if (filter.createdBy != null && filter.createdBy!.isNotEmpty) {
      photoClauses.add('created_by = ?');
      photoArgs.add(filter.createdBy);
    }
    if (filter.dateFromUtc != null && filter.dateFromUtc!.isNotEmpty) {
      photoClauses.add('created_at >= ?');
      photoArgs.add(filter.dateFromUtc);
    }
    if (filter.dateToUtc != null && filter.dateToUtc!.isNotEmpty) {
      photoClauses.add('created_at <= ?');
      photoArgs.add(filter.dateToUtc);
    }
    final List<Map<String, Object?>> photos = await db.query(
      'photos',
      columns: <String>['created_by', 'created_at'],
      where: photoClauses.join(' AND '),
      whereArgs: photoArgs,
    );
    for (final Map<String, Object?> photo in photos) {
      final String userId = photo['created_by'] as String? ?? 'unknown';
      final _SurveyorReportBuilder row = ensureBuilder(userId);
      row.photoCount++;
      row.updateActivity(photo['created_at'] as String?);
    }

    final List<String> activityClauses = <String>['project_id = ?'];
    final List<Object?> activityArgs = <Object?>[filter.projectId];
    if (filter.createdBy != null && filter.createdBy!.isNotEmpty) {
      activityClauses.add('user_id = ?');
      activityArgs.add(filter.createdBy);
    }
    if (filter.dateFromUtc != null && filter.dateFromUtc!.isNotEmpty) {
      activityClauses.add('created_at >= ?');
      activityArgs.add(filter.dateFromUtc);
    }
    if (filter.dateToUtc != null && filter.dateToUtc!.isNotEmpty) {
      activityClauses.add('created_at <= ?');
      activityArgs.add(filter.dateToUtc);
    }
    final List<Map<String, Object?>> activityRows = await db.query(
      'activity_logs',
      columns: <String>['user_id', 'created_at'],
      where: activityClauses.join(' AND '),
      whereArgs: activityArgs,
    );
    for (final Map<String, Object?> activity in activityRows) {
      final String userId = activity['user_id'] as String? ?? 'unknown';
      ensureBuilder(userId).updateActivity(activity['created_at'] as String?);
    }

    final List<SurveyorReportSummary> surveyors = builders.values
        .map((builder) => builder.build())
        .toList()
      ..sort((a, b) =>
          a.username.toLowerCase().compareTo(b.username.toLowerCase()));
    return SurveyReportData(surveyors: surveyors);
  }

  static double _lineLength(dynamic rawCoordinates) {
    final List<LatLng> points = (rawCoordinates as List<dynamic>)
        .map(
          (coordinate) => LatLng(
            ((coordinate as List<dynamic>)[1] as num).toDouble(),
            (coordinate[0] as num).toDouble(),
          ),
        )
        .toList();
    return points.length < 2 ? 0 : GeoMath.polylineLengthMeters(points);
  }

  static double _polygonArea(dynamic rawPolygon) {
    final List<dynamic> rings = rawPolygon as List<dynamic>;
    if (rings.isEmpty) return 0;
    final List<LatLng> outerRing = (rings.first as List<dynamic>)
        .map(
          (coordinate) => LatLng(
            ((coordinate as List<dynamic>)[1] as num).toDouble(),
            (coordinate[0] as num).toDouble(),
          ),
        )
        .toList();
    double area = GeoMath.polygonAreaSqMeters(outerRing);
    for (final dynamic rawHole in rings.skip(1)) {
      final List<LatLng> hole = (rawHole as List<dynamic>)
          .map(
            (coordinate) => LatLng(
              ((coordinate as List<dynamic>)[1] as num).toDouble(),
              (coordinate[0] as num).toDouble(),
            ),
          )
          .toList();
      area -= GeoMath.polygonAreaSqMeters(hole);
    }
    return area < 0 ? 0 : area;
  }

  static Future<String> exportPdf(ReportFilterCriteria filter) async {
    final SurveyReportData report = await loadSurveyReport(filter);
    final pw.Document doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a3.landscape,
        build: (pw.Context context) => <pw.Widget>[
          pw.Header(
            level: 0,
            child: pw.Text('Rekap Hasil Survei - ${filter.projectName}'),
          ),
          pw.Paragraph(
            text:
                'Fitur: ${report.featureCount} | Poligon: ${report.polygonCount} (${report.polygonAreaSqMeters.toStringAsFixed(2)} m²) | Garis: ${report.lineCount} (${report.lineLengthMeters.toStringAsFixed(2)} m) | Titik: ${report.pointCount} | Foto geotag: ${report.photoCount}',
          ),
          pw.Paragraph(
            text: 'Dicetak (UTC): ${DateTime.now().toUtc().toIso8601String()}',
          ),
          pw.TableHelper.fromTextArray(
            headers: <String>[
              'Username',
              'Nama',
              'Wilayah Kerja',
              'Titik',
              'Garis',
              'Poligon',
              'Luas (m²)',
              'Panjang (m)',
              'Foto',
              'Aktivitas Terakhir (UTC)',
            ],
            data: report.surveyors
                .map(
                  (row) => <String>[
                    row.username,
                    row.fullName,
                    row.workArea,
                    row.pointCount.toString(),
                    row.lineCount.toString(),
                    row.polygonCount.toString(),
                    row.polygonAreaSqMeters.toStringAsFixed(2),
                    row.lineLengthMeters.toStringAsFixed(2),
                    row.photoCount.toString(),
                    row.lastActivityUtc ?? '-',
                  ],
                )
                .toList(),
          ),
        ],
      ),
    );

    final Directory dir = await getApplicationDocumentsDirectory();
    final String outPath = p.join(
      dir.path,
      'rekap_${DateTime.now().toUtc().millisecondsSinceEpoch}.pdf',
    );
    await File(outPath).writeAsBytes(await doc.save());
    return outPath;
  }

  static Future<String> exportExcel(ReportFilterCriteria filter) async {
    final SurveyReportData report = await loadSurveyReport(filter);
    final Excel excel = Excel.createExcel();
    final Sheet summary = excel['Ringkasan'];
    excel.setDefaultSheet('Ringkasan');
    summary.appendRow(<CellValue>[
      TextCellValue('Indikator'),
      TextCellValue('Nilai'),
    ]);
    summary.appendRow(<CellValue>[
      TextCellValue('Total fitur'),
      IntCellValue(report.featureCount),
    ]);
    summary.appendRow(<CellValue>[
      TextCellValue('Jumlah poligon'),
      IntCellValue(report.polygonCount),
    ]);
    summary.appendRow(<CellValue>[
      TextCellValue('Total luas poligon (m²)'),
      DoubleCellValue(report.polygonAreaSqMeters),
    ]);
    summary.appendRow(<CellValue>[
      TextCellValue('Jumlah garis'),
      IntCellValue(report.lineCount),
    ]);
    summary.appendRow(<CellValue>[
      TextCellValue('Total panjang garis (m)'),
      DoubleCellValue(report.lineLengthMeters),
    ]);
    summary.appendRow(<CellValue>[
      TextCellValue('Jumlah titik'),
      IntCellValue(report.pointCount),
    ]);
    summary.appendRow(<CellValue>[
      TextCellValue('Jumlah foto geotag'),
      IntCellValue(report.photoCount),
    ]);

    final Sheet users = excel['Per Username'];
    users.appendRow(<CellValue>[
      TextCellValue('Username'),
      TextCellValue('Nama'),
      TextCellValue('Wilayah Kerja'),
      TextCellValue('Titik'),
      TextCellValue('Garis'),
      TextCellValue('Poligon'),
      TextCellValue('Luas (m²)'),
      TextCellValue('Panjang (m)'),
      TextCellValue('Foto Geotag'),
      TextCellValue('Aktivitas Terakhir (UTC)'),
    ]);
    for (final SurveyorReportSummary row in report.surveyors) {
      users.appendRow(<CellValue>[
        TextCellValue(row.username),
        TextCellValue(row.fullName),
        TextCellValue(row.workArea),
        IntCellValue(row.pointCount),
        IntCellValue(row.lineCount),
        IntCellValue(row.polygonCount),
        DoubleCellValue(row.polygonAreaSqMeters),
        DoubleCellValue(row.lineLengthMeters),
        IntCellValue(row.photoCount),
        TextCellValue(row.lastActivityUtc ?? '-'),
      ]);
    }

    final List<Map<String, Object?>> polygonRows = await queryFilteredFeatures(
      ReportFilterCriteria(
        projectId: filter.projectId,
        projectName: filter.projectName,
        createdBy: filter.createdBy,
        geometryType: 'Polygon',
        syncStatus: filter.syncStatus,
        dateFromUtc: filter.dateFromUtc,
        dateToUtc: filter.dateToUtc,
      ),
    );
    final List<Map<String, Object?>> multiPolygonRows =
        await queryFilteredFeatures(
      ReportFilterCriteria(
        projectId: filter.projectId,
        projectName: filter.projectName,
        createdBy: filter.createdBy,
        geometryType: 'MultiPolygon',
        syncStatus: filter.syncStatus,
        dateFromUtc: filter.dateFromUtc,
        dateToUtc: filter.dateToUtc,
      ),
    );
    final List<Map<String, Object?>> allPolygons = <Map<String, Object?>>[
      ...polygonRows,
      ...multiPolygonRows,
    ];
    final List<Map<String, dynamic>> polygonAttributes = allPolygons
        .map(
          (row) => jsonDecode(row['attributes_json'] as String)
              as Map<String, dynamic>,
        )
        .toList();
    final List<String> attributeKeys = polygonAttributes
        .expand((attributes) => attributes.keys)
        .toSet()
        .toList()
      ..sort();
    final Sheet polygons = excel['Atribut Poligon'];
    polygons.appendRow(<CellValue>[
      TextCellValue('Nama'),
      TextCellValue('Tipe'),
      TextCellValue('Waktu Pengambilan (UTC)'),
      TextCellValue('Layer ID'),
      TextCellValue('Luas (m²)'),
      ...attributeKeys.map(TextCellValue.new),
    ]);
    for (int i = 0; i < allPolygons.length; i++) {
      final Map<String, Object?> row = allPolygons[i];
      final Map<String, dynamic> geometry =
          jsonDecode(row['geometry_json'] as String) as Map<String, dynamic>;
      final dynamic coordinates = geometry['coordinates'];
      final String type =
          geometry['type'] as String? ?? row['geometry_type'] as String;
      final double area = type == 'MultiPolygon'
          ? (coordinates as List<dynamic>).fold<double>(
              0,
              (sum, polygon) => sum + _polygonArea(polygon),
            )
          : _polygonArea(coordinates);
      polygons.appendRow(<CellValue>[
        TextCellValue(row['name'] as String? ?? ''),
        TextCellValue(type),
        TextCellValue(row['created_at'] as String? ?? ''),
        TextCellValue(row['layer_id'] as String? ?? ''),
        DoubleCellValue(area),
        ...attributeKeys.map(
          (key) => TextCellValue(polygonAttributes[i][key]?.toString() ?? ''),
        ),
      ]);
    }

    final Directory dir = await getApplicationDocumentsDirectory();
    final String outPath = p.join(
      dir.path,
      'rekap_${DateTime.now().toUtc().millisecondsSinceEpoch}.xlsx',
    );
    final List<int>? bytes = excel.encode();
    if (bytes == null) throw StateError('Berkas Excel gagal dibuat.');
    await File(outPath).writeAsBytes(bytes);
    return outPath;
  }

  static Future<String> exportGeotagPng(ReportFilterCriteria filter) async {
    final Database db = await AppDatabase.instance.database;
    final List<String> clauses = <String>[
      'project_id = ?',
      'latitude IS NOT NULL',
      'longitude IS NOT NULL',
    ];
    final List<Object?> args = <Object?>[filter.projectId];
    if (filter.createdBy != null && filter.createdBy!.isNotEmpty) {
      clauses.add('created_by = ?');
      args.add(filter.createdBy);
    }
    if (filter.dateFromUtc != null) {
      clauses.add('created_at >= ?');
      args.add(filter.dateFromUtc);
    }
    if (filter.dateToUtc != null) {
      clauses.add('created_at <= ?');
      args.add(filter.dateToUtc);
    }
    final List<Map<String, Object?>> photos = await db.query(
      'photos',
      columns: <String>[
        'local_path',
        'latitude',
        'longitude',
        'accuracy_meters',
        'altitude_meters',
        'caption',
        'created_at',
      ],
      where: clauses.join(' AND '),
      whereArgs: args,
      orderBy: 'created_at ASC',
    );
    if (photos.isEmpty) {
      throw StateError('Tidak ada foto geotag pada filter ini.');
    }
    if (photos.length > 300) {
      throw StateError(
        'Ekspor PNG dibatasi 300 foto per berkas. Persempit rentang tanggal terlebih dahulu.',
      );
    }

    const int columns = 3;
    const int cellWidth = 360;
    const int cellHeight = 290;
    const int imageHeight = 220;
    final int rows = (photos.length / columns).ceil();
    final img.Image sheet = img.Image(
      width: columns * cellWidth,
      height: rows * cellHeight,
    );
    img.fill(sheet, color: img.ColorRgb8(255, 255, 255));

    for (int index = 0; index < photos.length; index++) {
      final Map<String, Object?> photo = photos[index];
      final File source = File(photo['local_path'] as String);
      if (!await source.exists()) {
        throw StateError('Foto geotag tidak ditemukan: ${source.path}');
      }
      final img.Image? decoded = img.decodeImage(await source.readAsBytes());
      if (decoded == null) {
        throw StateError('Foto geotag tidak dapat dibaca: ${source.path}');
      }
      final img.Image thumbnail = img.copyResize(
        decoded,
        width: cellWidth,
        height: imageHeight,
      );
      final int x = (index % columns) * cellWidth;
      final int y = (index ~/ columns) * cellHeight;
      img.compositeImage(sheet, thumbnail, dstX: x, dstY: y);
      final String coordinate =
          '${(photo['latitude'] as num).toStringAsFixed(6)}, ${(photo['longitude'] as num).toStringAsFixed(6)}';
      final String accuracy =
          (photo['accuracy_meters'] as num?)?.toStringAsFixed(1) ?? '-';
      final String altitude =
          (photo['altitude_meters'] as num?)?.toStringAsFixed(1) ?? '-';
      img.drawString(
        sheet,
        '${photo['created_at']}\n$coordinate\nElevasi $altitude m • Akurasi $accuracy m',
        font: img.arial14,
        x: x + 6,
        y: y + imageHeight + 8,
        color: img.ColorRgb8(25, 25, 25),
        wrap: true,
      );
    }

    final Directory dir = await getApplicationDocumentsDirectory();
    final String outPath = p.join(
      dir.path,
      'geotag_${DateTime.now().toUtc().millisecondsSinceEpoch}.png',
    );
    await File(outPath).writeAsBytes(img.encodePng(sheet), flush: true);
    return outPath;
  }

  static Future<String> exportGeoPackage(
    ReportFilterCriteria filter,
    List<String> layerIds,
  ) async {
    final Directory dir = await getApplicationDocumentsDirectory();
    final List<Map<String, Object?>> rows = await queryFilteredFeatures(filter);
    return ImportExportService.exportFeatures(
      projectId: filter.projectId,
      projectName: filter.projectName,
      layerIds: layerIds,
      featureIds: rows.map((row) => row['id'] as String).toList(),
      format: ExportFileFormat.geopackage,
      targetCrsCode: 'EPSG:4326',
      outputDirectory: dir.path,
    );
  }
}
