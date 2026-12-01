class ImportHistoryModel {
  const ImportHistoryModel({
    required this.id,
    required this.projectId,
    required this.layerId,
    required this.fileName,
    required this.format,
    required this.sourceCrs,
    required this.totalFeatures,
    required this.importedCount,
    required this.skippedCount,
    required this.createdBy,
    required this.createdAt,
  });

  final String id;
  final String projectId;
  final String layerId;
  final String fileName;
  final String format;
  final String sourceCrs;
  final int totalFeatures;
  final int importedCount;
  final int skippedCount;
  final String createdBy;
  final String createdAt;

  factory ImportHistoryModel.fromMap(Map<String, Object?> map) {
    return ImportHistoryModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      layerId: map['layer_id'] as String,
      fileName: map['file_name'] as String,
      format: map['format'] as String,
      sourceCrs: map['source_crs'] as String,
      totalFeatures: (map['total_features'] as num?)?.toInt() ?? 0,
      importedCount: (map['imported_count'] as num?)?.toInt() ?? 0,
      skippedCount: (map['skipped_count'] as num?)?.toInt() ?? 0,
      createdBy: map['created_by'] as String,
      createdAt: map['created_at'] as String,
    );
  }
}
