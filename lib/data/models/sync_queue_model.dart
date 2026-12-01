class SyncQueueModel {
  const SyncQueueModel({
    required this.id,
    required this.projectId,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payloadJson,
    required this.baseVersion,
    required this.retryCount,
    required this.status,
    this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String projectId;
  final String entityType;
  final String entityId;
  final String operation;
  final String payloadJson;
  final int baseVersion;
  final int retryCount;
  final String status;
  final String? lastError;
  final String createdAt;
  final String updatedAt;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'entity_type': entityType,
        'entity_id': entityId,
        'operation': operation,
        'payload_json': payloadJson,
        'base_version': baseVersion,
        'retry_count': retryCount,
        'status': status,
        'last_error': lastError,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory SyncQueueModel.fromMap(Map<String, Object?> map) {
    return SyncQueueModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      entityType: map['entity_type'] as String,
      entityId: map['entity_id'] as String,
      operation: map['operation'] as String,
      payloadJson: map['payload_json'] as String,
      baseVersion: (map['base_version'] as num?)?.toInt() ?? 1,
      retryCount: (map['retry_count'] as num?)?.toInt() ?? 0,
      status: (map['status'] as String?) ?? 'pending',
      lastError: map['last_error'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
    );
  }
}
