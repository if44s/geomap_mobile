class ProjectMemberModel {
  const ProjectMemberModel({
    required this.id,
    required this.projectId,
    required this.userId,
    required this.username,
    required this.fullName,
    required this.syntheticEmail,
    required this.role,
    required this.isActive,
    required this.createdAt,
    required this.updatedAt,
    this.workArea = '',
  });

  final String id;
  final String projectId;
  final String userId;
  final String username;
  final String fullName;
  final String syntheticEmail;
  final String role;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final String workArea;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'project_id': projectId,
        'user_id': userId,
        'username': username,
        'full_name': fullName,
        'synthetic_email': syntheticEmail,
        'role': role,
        'is_active': isActive ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'work_area': workArea,
      };

  factory ProjectMemberModel.fromMap(Map<String, Object?> map) {
    final Object? active = map['is_active'];
    return ProjectMemberModel(
      id: map['id'] as String,
      projectId: map['project_id'] as String,
      userId: map['user_id'] as String,
      username: map['username'] as String,
      fullName: map['full_name'] as String,
      syntheticEmail: map['synthetic_email'] as String,
      role: (map['role'] as String?) ?? 'member',
      isActive: active is bool ? active : ((active as num?)?.toInt() ?? 1) == 1,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      workArea: (map['work_area'] as String?) ?? '',
    );
  }
}
