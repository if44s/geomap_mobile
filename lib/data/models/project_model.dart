class ProjectModel {
  const ProjectModel({
    required this.id,
    required this.name,
    required this.description,
    required this.mode,
    required this.crsCode,
    required this.ownerId,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.deletedBy,
    this.deleteReason,
  });

  final String id;
  final String name;
  final String description;
  final String mode; // 'personal' | 'collaborative' | 'individual_local'
  final String crsCode;
  final String ownerId;
  final String createdAt;
  final String updatedAt;
  final String? deletedAt;
  final String? deletedBy;
  final String? deleteReason;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'name': name,
        'description': description,
        'mode': mode,
        'crs_code': crsCode,
        'owner_id': ownerId,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
        'deleted_by': deletedBy,
        'delete_reason': deleteReason,
      };

  factory ProjectModel.fromMap(Map<String, Object?> map) {
    return ProjectModel(
      id: map['id'] as String,
      name: map['name'] as String,
      description: (map['description'] as String?) ?? '',
      mode: (map['mode'] as String?) ?? 'personal',
      crsCode: (map['crs_code'] as String?) ?? 'EPSG:4326',
      ownerId: map['owner_id'] as String,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      deletedAt: map['deleted_at'] as String?,
      deletedBy: map['deleted_by'] as String?,
      deleteReason: map['delete_reason'] as String?,
    );
  }
}
