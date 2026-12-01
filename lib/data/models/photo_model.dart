class PhotoModel {
  const PhotoModel({
    required this.id,
    required this.projectId,
    this.featureId,
    required this.localPath,
    this.remotePath,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
    this.altitudeMeters,
    required this.caption,
    required this.createdBy,
    required this.createdAt,
  });

  final String id;
  final String projectId;
  final String? featureId;
  final String localPath;
  final String? remotePath;
  final double? latitude;
  final double? longitude;
  final double? accuracyMeters;
  final double? altitudeMeters;
  final String caption;
  final String createdBy;
  final String createdAt;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'feature_id': featureId,
        'local_path': localPath,
        'remote_path': remotePath,
        'latitude': latitude,
        'longitude': longitude,
        'accuracy_meters': accuracyMeters,
        'altitude_meters': altitudeMeters,
        'caption': caption,
        'created_by': createdBy,
        'created_at': createdAt,
      };

  factory PhotoModel.fromMap(Map<String, Object?> map) {
    return PhotoModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      featureId: map['feature_id'] as String?,
      localPath: map['local_path'] as String,
      remotePath: map['remote_path'] as String?,
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      accuracyMeters: (map['accuracy_meters'] as num?)?.toDouble(),
      altitudeMeters: (map['altitude_meters'] as num?)?.toDouble(),
      caption: (map['caption'] as String?) ?? '',
      createdBy: (map['created_by'] as String?) ?? 'local',
      createdAt: map['created_at'] as String,
    );
  }
}
