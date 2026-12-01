class FeatureModel {
  const FeatureModel({
    required this.id,
    required this.projectId,
    required this.layerId,
    this.folderId,
    required this.name,
    required this.geometryType,
    required this.geometryJson,
    required this.attributesJson,
    required this.syncStatus,
    required this.version,
    required this.createdBy,
    required this.updatedBy,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.deletedBy,
    this.deleteReason,
    this.restoreStatus,
    this.serverConflictJson,
  });

  final String id;
  final String projectId;
  final String layerId;
  final String? folderId;
  final String name;
  final String geometryType;
  final String geometryJson;
  final String attributesJson;
  final String syncStatus;
  final int version;
  final String createdBy;
  final String updatedBy;
  final String createdAt;
  final String updatedAt;
  final String? deletedAt;
  final String? deletedBy;
  final String? deleteReason;
  final String? restoreStatus;
  final String? serverConflictJson;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'layer_id': layerId,
        'folder_id': folderId,
        'name': name,
        'geometry_type': geometryType,
        'geometry_json': geometryJson,
        'attributes_json': attributesJson,
        'sync_status': syncStatus,
        'version': version,
        'created_by': createdBy,
        'updated_by': updatedBy,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
        'deleted_by': deletedBy,
        'delete_reason': deleteReason,
        'restore_status': restoreStatus,
        'server_conflict_json': serverConflictJson,
      };

  factory FeatureModel.fromMap(Map<String, Object?> map) {
    return FeatureModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      layerId: map['layer_id'] as String,
      folderId: map['folder_id'] as String?,
      name: map['name'] as String,
      geometryType: map['geometry_type'] as String,
      geometryJson: map['geometry_json'] as String,
      attributesJson: (map['attributes_json'] as String?) ?? '{}',
      syncStatus: (map['sync_status'] as String?) ?? 'pending_sync',
      version: (map['version'] as num?)?.toInt() ?? 1,
      createdBy: (map['created_by'] as String?) ?? 'local',
      updatedBy: (map['updated_by'] as String?) ?? 'local',
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      deletedAt: map['deleted_at'] as String?,
      deletedBy: map['deleted_by'] as String?,
      deleteReason: map['delete_reason'] as String?,
      restoreStatus: map['restore_status'] as String?,
      serverConflictJson: map['server_conflict_json'] as String?,
    );
  }
}
