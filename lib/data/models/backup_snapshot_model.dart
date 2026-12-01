class BackupSnapshotModel {
  const BackupSnapshotModel({
    required this.id,
    required this.projectId,
    required this.scope,
    required this.createdBy,
    required this.filePath,
    required this.fileSizeBytes,
    required this.featureCount,
    required this.photoCount,
    required this.pendingSyncCount,
    required this.createdAt,
  });

  final String id;
  final String projectId;
  final String scope;
  final String createdBy;
  final String filePath;
  final int fileSizeBytes;
  final int featureCount;
  final int photoCount;
  final int pendingSyncCount;
  final String createdAt;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'scope': scope,
        'created_by': createdBy,
        'file_path': filePath,
        'file_size_bytes': fileSizeBytes,
        'feature_count': featureCount,
        'photo_count': photoCount,
        'pending_sync_count': pendingSyncCount,
        'created_at': createdAt,
      };

  factory BackupSnapshotModel.fromMap(Map<String, Object?> map) {
    return BackupSnapshotModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      scope: map['scope'] as String,
      createdBy: map['created_by'] as String,
      filePath: map['file_path'] as String,
      fileSizeBytes: (map['file_size_bytes'] as num?)?.toInt() ?? 0,
      featureCount: (map['feature_count'] as num?)?.toInt() ?? 0,
      photoCount: (map['photo_count'] as num?)?.toInt() ?? 0,
      pendingSyncCount: (map['pending_sync_count'] as num?)?.toInt() ?? 0,
      createdAt: map['created_at'] as String,
    );
  }
}
