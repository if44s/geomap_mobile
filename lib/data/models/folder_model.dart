class FolderModel {
  const FolderModel({
    required this.id,
    required this.projectId,
    this.parentId,
    required this.name,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.deletedBy,
    this.deleteReason,
  });

  final String id;
  final String projectId;
  final String? parentId;
  final String name;
  final String createdBy;
  final String createdAt;
  final String updatedAt;
  final String? deletedAt;
  final String? deletedBy;
  final String? deleteReason;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'parent_id': parentId,
        'name': name,
        'created_by': createdBy,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
        'deleted_by': deletedBy,
        'delete_reason': deleteReason,
      };

  factory FolderModel.fromMap(Map<String, Object?> map) {
    return FolderModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      parentId: map['parent_id'] as String?,
      name: map['name'] as String,
      createdBy: (map['created_by'] as String?) ?? 'local',
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      deletedAt: map['deleted_at'] as String?,
      deletedBy: map['deleted_by'] as String?,
      deleteReason: map['delete_reason'] as String?,
    );
  }
}
