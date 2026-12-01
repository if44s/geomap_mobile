class FeatureVersionModel {
  const FeatureVersionModel({
    required this.id,
    required this.projectId,
    required this.featureId,
    required this.version,
    required this.name,
    required this.geometryType,
    required this.geometryJson,
    required this.attributesJson,
    required this.changedBy,
    this.changeSummary,
    required this.createdAt,
  });

  final String id;
  final String projectId;
  final String featureId;
  final int version;
  final String name;
  final String geometryType;
  final String geometryJson;
  final String attributesJson;
  final String changedBy;
  final String? changeSummary;
  final String createdAt;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'feature_id': featureId,
        'version': version,
        'name': name,
        'geometry_type': geometryType,
        'geometry_json': geometryJson,
        'attributes_json': attributesJson,
        'changed_by': changedBy,
        'change_summary': changeSummary,
        'created_at': createdAt,
      };

  factory FeatureVersionModel.fromMap(Map<String, Object?> map) {
    return FeatureVersionModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      featureId: map['feature_id'] as String,
      version: (map['version'] as num).toInt(),
      name: map['name'] as String,
      geometryType: map['geometry_type'] as String,
      geometryJson: map['geometry_json'] as String,
      attributesJson: map['attributes_json'] as String,
      changedBy: map['changed_by'] as String,
      changeSummary: map['change_summary'] as String?,
      createdAt: map['created_at'] as String,
    );
  }
}
