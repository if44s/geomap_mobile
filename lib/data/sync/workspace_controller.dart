import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../core/utils/geo_math.dart';
import '../models/feature_model.dart';
import '../models/folder_model.dart';
import '../models/layer_model.dart';
import '../models/photo_model.dart';
import '../repositories/feature_repository.dart';
import '../repositories/folder_layer_repository.dart';
import '../repositories/photo_repository.dart';
import '../services/gps_service.dart';
import 'sync_engine.dart';

enum WorkspaceTool {
  pan,
  digitizePoint,
  digitizeLine,
  digitizePolygon,
  buffer,
  measureDistance,
  measureArea,
}

enum WorkspaceBasemap { openStreetMap, esriWorldImagery }

class WorkspaceController extends ChangeNotifier {
  WorkspaceController({required this.syncEngine});

  final SyncEngine syncEngine;
  final ValueNotifier<GpsTelemetry?> gpsNotifier =
      ValueNotifier<GpsTelemetry?>(null);

  String? _projectId;
  LatLng _cameraCenter = const LatLng(-2.6, 119.15);
  double _cameraZoom = 12.0;
  WorkspaceTool _activeTool = WorkspaceTool.pan;
  WorkspaceBasemap _basemap = WorkspaceBasemap.openStreetMap;
  String? _activeMbtilesPath;
  String? _selectedFolderId;
  String? _activeLayerId;
  String? _selectedFeatureId;
  bool _gpsTracking = false;

  List<FolderModel> _folders = <FolderModel>[];
  List<LayerModel> _layers = <LayerModel>[];
  List<FeatureModel> _features = <FeatureModel>[];
  List<PhotoModel> _photos = <PhotoModel>[];
  final List<LatLng> _draftVertices = <LatLng>[];
  final Set<String> _hiddenFeatureIds = <String>{};

  String? get projectId => _projectId;
  LatLng get cameraCenter => _cameraCenter;
  double get cameraZoom => _cameraZoom;
  WorkspaceTool get activeTool => _activeTool;
  WorkspaceBasemap get basemap => _basemap;
  String? get activeMbtilesPath => _activeMbtilesPath;
  String? get selectedFolderId => _selectedFolderId;
  String? get activeLayerId => _activeLayerId;
  String? get selectedFeatureId => _selectedFeatureId;
  bool get gpsTracking => _gpsTracking;

  List<FolderModel> get folders => _folders;
  List<LayerModel> get layers => _layers;
  List<FeatureModel> get visibleFeatures => _features;
  Set<String> get hiddenFeatureIds =>
      Set<String>.unmodifiable(_hiddenFeatureIds);
  List<PhotoModel> get photos => _photos;
  List<LatLng> get draftVertices => List<LatLng>.unmodifiable(_draftVertices);
  bool get isDigitizing =>
      _activeTool == WorkspaceTool.digitizePoint ||
      _activeTool == WorkspaceTool.digitizeLine ||
      _activeTool == WorkspaceTool.digitizePolygon ||
      _activeTool == WorkspaceTool.buffer;

  Future<void> loadProject(String projectId) async {
    _projectId = projectId;
    await reloadCurrentProject();
    await GpsService.instance.startListening(_onGpsTick);
  }

  Future<void> clearProject() async {
    _projectId = null;
    _folders = <FolderModel>[];
    _layers = <LayerModel>[];
    _features = <FeatureModel>[];
    _photos = <PhotoModel>[];
    _draftVertices.clear();
    _selectedFolderId = null;
    _activeLayerId = null;
    _selectedFeatureId = null;
    _activeTool = WorkspaceTool.pan;
    _gpsTracking = false;
    await GpsService.instance.stopListening();
    gpsNotifier.value = null;
    notifyListeners();
  }

  Future<void> reloadCurrentProject() async {
    final String? pid = _projectId;
    if (pid == null) return;
    _folders = await FolderLayerRepository.instance.listActiveFolders(pid);
    _layers = await FolderLayerRepository.instance.listActiveLayers(pid);
    _features = await FeatureRepository.instance.listActiveFeatures(pid);
    _photos = await PhotoRepository.instance.listPhotos(pid);
    if (_activeLayerId == null && _layers.isNotEmpty) {
      _activeLayerId = _layers.first.id;
    }
    notifyListeners();
  }

  void _onGpsTick(GpsTelemetry telemetry) {
    // Hanya memperbarui gpsNotifier (TIDAK memanggil notifyListeners) agar peta dasar tidak rebuild.
    gpsNotifier.value = telemetry;

    if (_gpsTracking && telemetry.accuracyMeters <= 20.0) {
      final LatLng pt = LatLng(telemetry.latitude, telemetry.longitude);
      if (_draftVertices.isEmpty ||
          GeoMath.haversineMeters(_draftVertices.last, pt) >= 3.0) {
        _draftVertices.add(pt);
        notifyListeners();
      }
    }
  }

  void updateCamera(LatLng center, double zoom) {
    _cameraCenter = center;
    _cameraZoom = zoom;
  }

  void setActiveTool(WorkspaceTool tool) {
    if (_activeTool != tool) _draftVertices.clear();
    _activeTool = tool;
    _gpsTracking = false;
    notifyListeners();
  }

  void setBasemap(WorkspaceBasemap basemap) {
    _basemap = basemap;
    notifyListeners();
  }

  void setActiveLayer(String layerId) {
    _activeLayerId = layerId;
    notifyListeners();
  }

  void setSelectedFolder(String? folderId) {
    _selectedFolderId = folderId;
    notifyListeners();
  }

  void selectFeature(String? featureId) {
    _selectedFeatureId = featureId;
    notifyListeners();
  }

  void setFeatureVisibility(String featureId, bool visible) {
    if (visible) {
      _hiddenFeatureIds.remove(featureId);
    } else {
      _hiddenFeatureIds.add(featureId);
    }
    notifyListeners();
  }

  void setActiveMbtilesPath(String? path) {
    _activeMbtilesPath = path;
    notifyListeners();
  }

  void toggleGpsTracking(bool active) {
    _gpsTracking = active;
    notifyListeners();
  }

  void addDraftVertex(LatLng rawPoint) {
    _draftVertices.add(rawPoint);
    notifyListeners();
  }

  void createBufferDraft(LatLng center, double radiusMeters) {
    if (radiusMeters <= 0) {
      throw ArgumentError.value(
          radiusMeters, 'radiusMeters', 'Must be positive.');
    }
    _draftVertices
      ..clear()
      ..addAll(
        List<LatLng>.generate(
          36,
          (index) => GeoMath.destinationPoint(
            center,
            radiusMeters,
            index * 10.0,
          ),
        ),
      );
    _draftVertices.add(_draftVertices.first);
    _activeTool = WorkspaceTool.digitizePolygon;
    notifyListeners();
  }

  void undoDraftVertex() {
    if (_draftVertices.isNotEmpty) {
      _draftVertices.removeLast();
      notifyListeners();
    }
  }

  void clearDraft() {
    _draftVertices.clear();
    _gpsTracking = false;
    notifyListeners();
  }

  Future<FeatureModel> commitDraftFeature({
    required String userId,
    required String name,
    required String? folderId,
    required Map<String, dynamic> attributes,
  }) async {
    final String? projectId = _projectId;
    if (projectId == null) {
      throw StateError('Tidak ada ruang kerja yang sedang dibuka.');
    }
    if (name.trim().isEmpty) {
      throw ArgumentError.value(name, 'name', 'Nama fitur wajib diisi.');
    }

    final String geometryType = switch (_activeTool) {
      WorkspaceTool.digitizePoint => 'Point',
      WorkspaceTool.digitizeLine => 'LineString',
      WorkspaceTool.digitizePolygon || WorkspaceTool.buffer => 'Polygon',
      _ => throw StateError('Pilih alat digitasi sebelum menyimpan fitur.'),
    };
    final int minimumVertices = geometryType == 'Point'
        ? 1
        : geometryType == 'LineString'
            ? 2
            : 3;
    if (_draftVertices.length < minimumVertices) {
      throw StateError(
        geometryType == 'Point'
            ? 'Tentukan lokasi titik pada peta.'
            : geometryType == 'LineString'
                ? 'Garis memerlukan minimal dua titik.'
                : 'Poligon memerlukan minimal tiga titik.',
      );
    }

    final LayerModel? targetLayer = _layers
            .where(
              (layer) =>
                  layer.geometryType == geometryType &&
                  (folderId == null || layer.folderId == folderId),
            )
            .firstOrNull ??
        _layers
            .where((layer) => layer.geometryType == geometryType)
            .firstOrNull;
    if (targetLayer == null) {
      throw StateError('Layer geometri $geometryType belum tersedia.');
    }

    late Map<String, dynamic> geoJson;
    if (geometryType == 'Point') {
      final LatLng pt = _draftVertices.first;
      geoJson = <String, dynamic>{
        'type': 'Point',
        'coordinates': <double>[pt.longitude, pt.latitude],
      };
    } else if (geometryType == 'LineString') {
      geoJson = <String, dynamic>{
        'type': 'LineString',
        'coordinates': _draftVertices
            .map((p) => <double>[p.longitude, p.latitude])
            .toList(),
      };
    } else {
      final List<LatLng> ring = List<LatLng>.from(_draftVertices);
      if (ring.first != ring.last) ring.add(ring.first);
      geoJson = <String, dynamic>{
        'type': 'Polygon',
        'coordinates': <List<List<double>>>[
          ring.map((p) => <double>[p.longitude, p.latitude]).toList(),
        ],
      };
    }

    final FeatureModel created = await FeatureRepository.instance.createFeature(
      projectId: projectId,
      layerId: targetLayer.id,
      folderId: folderId,
      name: name,
      geometryType: geoJson['type'] as String,
      geometryJson: jsonEncode(geoJson),
      attributes: attributes,
      userId: userId,
    );

    await syncEngine.recordFeatureMutation(
      feature: created,
      operation: 'upsert',
      userId: userId,
      summary: 'Digitasi fitur baru',
    );

    _draftVertices.clear();
    _gpsTracking = false;
    await reloadCurrentProject();
    return created;
  }

  void previewLayerOpacity(String layerId, double opacity) {
    _layers = _layers
        .map((l) => l.id == layerId ? l.copyWith(opacity: opacity) : l)
        .toList();
    notifyListeners();
  }

  Future<void> persistLayerOpacity(String layerId, double opacity) async {
    await FolderLayerRepository.instance
        .updateLayerStyle(layerId: layerId, opacity: opacity);
    await reloadCurrentProject();
  }

  Future<void> toggleLayerVisibility(String layerId, bool visible) async {
    await FolderLayerRepository.instance
        .updateLayerStyle(layerId: layerId, isVisible: visible);
    await reloadCurrentProject();
  }

  Future<void> moveLayerOrder(String layerId, int delta) async {
    if (_projectId == null) return;
    final int idx = _layers.indexWhere((l) => l.id == layerId);
    final int targetIdx = idx + delta;
    if (idx < 0 || targetIdx < 0 || targetIdx >= _layers.length) return;
    await FolderLayerRepository.instance.swapLayerSortOrders(
      projectId: _projectId!,
      layerIdA: _layers[idx].id,
      layerIdB: _layers[targetIdx].id,
    );
    await reloadCurrentProject();
  }

  Future<void> duplicateFolder(String folderId, String userId) async {
    if (_projectId == null) return;
    await FolderLayerRepository.instance.duplicateFolderTree(
      sourceFolderId: folderId,
      projectId: _projectId!,
      userId: userId,
    );
    await reloadCurrentProject();
  }

  Future<void> moveFolder(String folderId, String? newParentId) async {
    if (_projectId == null) return;
    await FolderLayerRepository.instance.moveFolder(
      folderId: folderId,
      newParentId: newParentId,
      projectId: _projectId!,
    );
    await reloadCurrentProject();
  }

  @override
  void dispose() {
    GpsService.instance.stopListening();
    gpsNotifier.dispose();
    super.dispose();
  }
}
