class LayerModel {
  const LayerModel({
    required this.id,
    required this.projectId,
    this.folderId,
    required this.name,
    required this.geometryType,
    required this.colorHex,
    required this.opacity,
    required this.isVisible,
    required this.sortOrder,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.deletedBy,
    this.deleteReason,
  });

  final String id;
  final String projectId;
  final String? folderId;
  final String name;
  final String geometryType;
  final String colorHex;
  final double opacity;
  final bool isVisible;
  final int sortOrder;
  final String createdBy;
  final String createdAt;
  final String updatedAt;
  final String? deletedAt;
  final String? deletedBy;
  final String? deleteReason;

  LayerModel copyWith({
    String? folderId,
    String? name,
    String? colorHex,
    double? opacity,
    bool? isVisible,
    int? sortOrder,
  }) {
    return LayerModel(
      id: id,
      projectId: projectId,
      folderId: folderId ?? this.folderId,
      name: name ?? this.name,
      geometryType: geometryType,
      colorHex: colorHex ?? this.colorHex,
      opacity: opacity ?? this.opacity,
      isVisible: isVisible ?? this.isVisible,
      sortOrder: sortOrder ?? this.sortOrder,
      createdBy: createdBy,
      createdAt: createdAt,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
      deletedBy: deletedBy,
      deleteReason: deleteReason,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'folder_id': folderId,
        'name': name,
        'geometry_type': geometryType,
        'color_hex': colorHex,
        'opacity': opacity,
        'is_visible': isVisible ? 1 : 0,
        'sort_order': sortOrder,
        'created_by': createdBy,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted_at': deletedAt,
        'deleted_by': deletedBy,
        'delete_reason': deleteReason,
      };

  factory LayerModel.fromMap(Map<String, Object?> map) {
    return LayerModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      folderId: map['folder_id'] as String?,
      name: map['name'] as String,
      geometryType: map['geometry_type'] as String,
      colorHex: (map['color_hex'] as String?) ?? '#2E7D32',
      opacity: (map['opacity'] as num?)?.toDouble() ?? 0.85,
      isVisible: ((map['is_visible'] as num?)?.toInt() ?? 1) == 1,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      createdBy: (map['created_by'] as String?) ?? 'local',
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      deletedAt: map['deleted_at'] as String?,
      deletedBy: map['deleted_by'] as String?,
      deleteReason: map['delete_reason'] as String?,
    );
  }
}
