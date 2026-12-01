import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../models/activity_log_model.dart';

class ActivityLogRepository {
  ActivityLogRepository._();

  static final ActivityLogRepository instance = ActivityLogRepository._();

  Future<List<ActivityLogModel>> listLogs(String projectId) async {
    final Database db = await AppDatabase.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'activity_logs',
      where: 'project_id = ?',
      whereArgs: <Object?>[projectId],
      orderBy: 'created_at DESC',
      limit: 200,
    );
    return rows.map(ActivityLogModel.fromMap).toList();
  }
}
