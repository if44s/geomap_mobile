class OfflineTilePackageModel {
  const OfflineTilePackageModel({
    required this.id,
    required this.projectId,
    required this.name,
    required this.filePath,
    required this.minLat,
    required this.minLon,
    required this.maxLat,
    required this.maxLon,
    required this.minZoom,
    required this.maxZoom,
    required this.tileCount,
    required this.sizeBytes,
    required this.createdAt,
  });

  final String id;
  final String projectId;
  final String name;
  final String filePath;
  final double minLat;
  final double minLon;
  final double maxLat;
  final double maxLon;
  final int minZoom;
  final int maxZoom;
  final int tileCount;
  final int sizeBytes;
  final String createdAt;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'name': name,
        'file_path': filePath,
        'min_lat': minLat,
        'min_lon': minLon,
        'max_lat': maxLat,
        'max_lon': maxLon,
        'min_zoom': minZoom,
        'max_zoom': maxZoom,
        'tile_count': tileCount,
        'size_bytes': sizeBytes,
        'created_at': createdAt,
      };

  factory OfflineTilePackageModel.fromMap(Map<String, Object?> map) {
    return OfflineTilePackageModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      name: map['name'] as String,
      filePath: map['file_path'] as String,
      minLat: (map['min_lat'] as num).toDouble(),
      minLon: (map['min_lon'] as num).toDouble(),
      maxLat: (map['max_lat'] as num).toDouble(),
      maxLon: (map['max_lon'] as num).toDouble(),
      minZoom: (map['min_zoom'] as num).toInt(),
      maxZoom: (map['max_zoom'] as num).toInt(),
      tileCount: (map['tile_count'] as num?)?.toInt() ?? 0,
      sizeBytes: (map['size_bytes'] as num?)?.toInt() ?? 0,
      createdAt: map['created_at'] as String,
    );
  }
}
