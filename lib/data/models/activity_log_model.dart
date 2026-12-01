class ActivityLogModel {
  const ActivityLogModel({
    required this.id,
    required this.projectId,
    required this.userId,
    required this.actionType,
    required this.targetType,
    required this.targetId,
    required this.description,
    required this.createdAt,
  });

  final String id;
  final String projectId;
  final String userId;
  final String actionType;
  final String targetType;
  final String targetId;
  final String description;
  final String createdAt;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'user_id': userId,
        'action_type': actionType,
        'target_type': targetType,
        'target_id': targetId,
        'description': description,
        'created_at': createdAt,
      };

  factory ActivityLogModel.fromMap(Map<String, Object?> map) {
    return ActivityLogModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      userId: map['user_id'] as String,
      actionType: map['action_type'] as String,
      targetType: map['target_type'] as String,
      targetId: map['target_id'] as String,
      description: map['description'] as String,
      createdAt: map['created_at'] as String,
    );
  }
}
