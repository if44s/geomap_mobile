import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/offline_tile_package_model.dart';

class MbtilesTileProvider extends TileProvider {
  MbtilesTileProvider(this.mbtilesPath);

  final String mbtilesPath;
  Database? _db;

  Future<Database> _open() async {
    if (_db != null && _db!.isOpen) return _db!;
    _db = await openDatabase(mbtilesPath, readOnly: true, singleInstance: false);
    return _db!;
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return _MbtilesImageProvider(this, coordinates);
  }

  Future<Uint8List?> readTile(int z, int x, int y) async {
    final Database db = await _open();
    final int tmsY = (1 << z) - 1 - y;
    final List<Map<String, Object?>> rows = await db.query(
      'tiles',
      columns: <String>['tile_data'],
      where: 'zoom_level = ? AND tile_column = ? AND tile_row = ?',
      whereArgs: <Object?>[z, x, tmsY],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final Object? blob = rows.first['tile_data'];
    return blob is Uint8List ? blob : null;
  }
}

class _MbtilesImageProvider extends ImageProvider<_MbtilesImageProvider> {
  const _MbtilesImageProvider(this.provider, this.coords);

  final MbtilesTileProvider provider;
  final TileCoordinates coords;

  @override
  Future<_MbtilesImageProvider> obtainKey(ImageConfiguration configuration) =>
      Future<_MbtilesImageProvider>.value(this);

  @override
  ImageStreamCompleter loadImage(
    _MbtilesImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(decode),
      scale: 1.0,
    );
  }

  Future<ui.Codec> _loadAsync(ImageDecoderCallback decode) async {
    final Uint8List? bytes = await provider.readTile(coords.z, coords.x, coords.y);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Tile MBTiles kosong');
    }
    final ui.ImmutableBuffer buffer =
        await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is _MbtilesImageProvider &&
      other.coords == coords &&
      other.provider.mbtilesPath == provider.mbtilesPath;

  @override
  int get hashCode => Object.hash(provider.mbtilesPath, coords);
}

class OfflineBasemapRepository {
  OfflineBasemapRepository._();

  static final OfflineBasemapRepository instance = OfflineBasemapRepository._();

  Future<List<OfflineTilePackageModel>> listPackages(String projectId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'offline_tile_packages',
      where: 'project_id = ?',
      whereArgs: <Object?>[projectId],
      orderBy: 'created_at DESC',
    );
    return rows.map(OfflineTilePackageModel.fromMap).toList();
  }

  Future<OfflineTilePackageModel> downloadMbtilesArea({
    required String projectId,
    required String name,
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    required int minZoom,
    required int maxZoom,
    void Function(int done, int total)? onProgress,
  }) async {
    throw UnsupportedError(
      'Unduhan tile dinonaktifkan sampai hak cache offline sumber dapat diverifikasi. Gunakan MBTiles dari sumber yang mengizinkan penggunaan offline.',
    );
  }
}
