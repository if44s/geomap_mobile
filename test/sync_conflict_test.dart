import 'package:flutter_test/flutter_test.dart';
import 'package:geomap_mobile/data/models/feature_model.dart';
import 'package:geomap_mobile/data/sync/sync_engine.dart';

void main() {
  group('Model & Sync Tests', () {
    test('FeatureModel toMap dan fromMap menjaga semua atribut kunci', () {
      const FeatureModel original = FeatureModel(
        id: 'ftr_1',
        projectId: 'prj_1',
        layerId: 'lyr_1',
        folderId: 'fld_1',
        name: 'Patok A1',
        geometryType: 'Point',
        geometryJson: '{"type":"Point","coordinates":[118.887,-2.677]}',
        attributesJson: '{"kondisi":"Baik"}',
        syncStatus: 'conflict_detected',
        version: 3,
        createdBy: 'usr_1',
        updatedBy: 'usr_2',
        createdAt: '2026-01-01T00:00:00Z',
        updatedAt: '2026-01-02T00:00:00Z',
      );

      final FeatureModel restored = FeatureModel.fromMap(original.toMap());
      expect(restored.id, original.id);
      expect(restored.syncStatus, 'conflict_detected');
      expect(restored.version, 3);
      expect(original.toMap().containsKey('region_id'), isFalse);
      expect(original.toMap().containsKey('out_of_assignment'), isFalse);
    });

    test('SyncEngine melaporkan status offline saat inisialisasi awal', () {
      final SyncEngine engine = SyncEngine();
      expect(engine.connectionState, SyncConnectionState.offline);
      expect(engine.pendingCount, 0);
      expect(engine.conflictCount, 0);
      engine.dispose();
    });
  });
}
