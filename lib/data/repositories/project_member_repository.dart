import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/project_member_model.dart';

class ProjectMemberRepository {
  ProjectMemberRepository._();

  static final ProjectMemberRepository instance = ProjectMemberRepository._();

  Future<List<ProjectMemberModel>> listMembers(String projectId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'project_members',
      where: 'project_id = ?',
      whereArgs: <Object?>[projectId],
      orderBy: 'role ASC, full_name ASC',
    );
    return rows.map(ProjectMemberModel.fromMap).toList();
  }

  Future<void> cacheRemoteMembers(List<ProjectMemberModel> members) async {
    final Database db = await AppDatabase.instance.database;
    await db.transaction((txn) async {
      for (final ProjectMemberModel member in members) {
        await txn.insert(
          'project_members',
          member.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await txn.insert(
          'users',
          <String, Object?>{
            'id': member.userId,
            'email': member.syntheticEmail,
            'full_name': member.fullName,
            'password_hash': '',
            'role': member.role,
            'created_at': member.createdAt,
            'updated_at': member.updatedAt,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  Future<void> removeCachedMember(String memberId) async {
    final Database db = await AppDatabase.instance.database;
    await db.delete(
      'project_members',
      where: 'id = ?',
      whereArgs: <Object?>[memberId],
    );
  }
}
