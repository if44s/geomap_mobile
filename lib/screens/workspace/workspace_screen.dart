import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

import '../../core/utils/geo_math.dart';
import '../../data/models/feature_model.dart';
import '../../data/models/layer_model.dart';
import '../../data/models/photo_model.dart';
import '../../data/repositories/offline_basemap_repository.dart';
import '../../data/repositories/photo_repository.dart';
import '../../data/services/gps_service.dart';
import '../../data/sync/app_state.dart';
import '../../data/sync/workspace_controller.dart';
import '../../widgets/bottom_status_bar.dart';
import '../../widgets/feature_attribute_sheet.dart';
import '../../widgets/feature_save_sheet.dart';
import '../../widgets/feature_action_sheet.dart';
import '../../widgets/layer_folder_drawer.dart';
import '../../widgets/measure_tool_panel.dart';
import 'import_wizard_screen.dart';
import 'offline_basemap_screen.dart';

class WorkspaceScreen extends StatefulWidget {
  const WorkspaceScreen({super.key});

  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  final MapController _mapController = MapController();

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  void _onMapTap(TapPosition tapPos, LatLng latLng, WorkspaceController ctrl) {
    if (ctrl.activeTool == WorkspaceTool.digitizePoint) {
      ctrl.addDraftVertex(latLng);
      _finishDraft(ctrl);
      return;
    }

    if (ctrl.activeTool == WorkspaceTool.digitizeLine ||
        ctrl.activeTool == WorkspaceTool.digitizePolygon ||
        ctrl.activeTool == WorkspaceTool.measureDistance ||
        ctrl.activeTool == WorkspaceTool.measureArea) {
      ctrl.addDraftVertex(latLng);
      return;
    }

    if (ctrl.activeTool == WorkspaceTool.pan) {
      _trySelectFeatureNear(latLng, ctrl);
    }
  }

  Future<void> _finishDraft(WorkspaceController ctrl) async {
    final AppState appState = AppScope.of(context);
    final String? userId = appState.currentUser?.id;
    if (userId == null) return;

    final details = await showFeatureSaveSheet(context, folders: ctrl.folders);
    if (details == null || !mounted) return;
    try {
      final FeatureModel created = await ctrl.commitDraftFeature(
        userId: userId,
        name: details.name,
        folderId: details.folderId,
        attributes: <String, dynamic>{
          ...details.attributes,
          if (details.altitudeMeters != null)
            'elevasi_m': details.altitudeMeters,
          if (details.accuracyMeters != null)
            'akurasi_m': details.accuracyMeters,
        },
      );
      if (details.photoPath != null) {
        try {
          await PhotoRepository.instance.addPhoto(
            projectId: created.projectId,
            featureId: created.id,
            localPath: details.photoPath!,
            latitude: details.latitude,
            longitude: details.longitude,
            accuracyMeters: details.accuracyMeters,
            altitudeMeters: details.altitudeMeters,
            caption: 'Foto fitur ${created.name}',
            userId: userId,
          );
          await ctrl.reloadCurrentProject();
        } catch (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Fitur tersimpan, tetapi foto gagal: $error')),
          );
        }
      }
      ctrl.setActiveTool(WorkspaceTool.pan);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fitur belum tersimpan: $error')),
      );
    }
  }

  Future<void> _showToolMenu(WorkspaceController ctrl) async {
    final WorkspaceTool? tool = await showModalBottomSheet<WorkspaceTool>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _toolMenuItem(context, 'Polygon', Icons.pentagon_outlined,
                WorkspaceTool.digitizePolygon),
            _toolMenuItem(
                context, 'Line', Icons.show_chart, WorkspaceTool.digitizeLine),
            _toolMenuItem(context, 'Point', Icons.location_on_outlined,
                WorkspaceTool.digitizePoint),
            _toolMenuItem(context, 'Buffer', Icons.radar, WorkspaceTool.buffer),
            _toolMenuItem(context, 'Ukur jarak', Icons.straighten,
                WorkspaceTool.measureDistance),
            _toolMenuItem(context, 'Ukur luas', Icons.square_foot,
                WorkspaceTool.measureArea),
            ListTile(
              leading: const Icon(Icons.add_a_photo_outlined),
              title: const Text('Foto Geotag (lokasi saat ini)'),
              onTap: () {
                Navigator.of(context).pop();
                _captureStandaloneGeotag(ctrl);
              },
            ),
          ],
        ),
      ),
    );
    if (tool == null || !mounted) return;
    ctrl.setActiveTool(tool);
  }

  Future<void> _captureStandaloneGeotag(WorkspaceController ctrl) async {
    final project = AppScope.of(context).currentProject;
    final String? userId = AppScope.of(context).currentUser?.id;
    if (project == null || userId == null) return;
    try {
      final gps = await GpsService.instance.getCurrentPosition();
      if (gps == null) throw StateError('Lokasi GPS tidak tersedia.');
      final XFile? image = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
      if (image == null || !mounted) return;
      final photo = await PhotoRepository.instance.addPhoto(
        projectId: project.id,
        localPath: image.path,
        latitude: gps.latitude,
        longitude: gps.longitude,
        accuracyMeters: gps.accuracyMeters,
        altitudeMeters: gps.altitudeMeters,
        caption: 'Foto geotag',
        userId: userId,
      );
      await ctrl.reloadCurrentProject();
      if (!mounted) return;
      await _showPhoto(photo);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Foto geotag gagal dibuat: $error')),
      );
    }
  }

  ListTile _toolMenuItem(
    BuildContext context,
    String title,
    IconData icon,
    WorkspaceTool tool,
  ) {
    return ListTile(
      minTileHeight: 56,
      leading: Icon(icon),
      title: Text(title),
      onTap: () => Navigator.of(context).pop(tool),
    );
  }

  Future<void> _createBuffer(WorkspaceController ctrl) async {
    final TextEditingController radiusController =
        TextEditingController(text: '100');
    final String? rawRadius = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Radius buffer'),
        content: TextField(
          controller: radiusController,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Radius dalam meter',
            suffixText: 'm',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(radiusController.text.trim()),
            child: const Text('Lanjut'),
          ),
        ],
      ),
    );
    radiusController.dispose();
    final double? radius = double.tryParse(rawRadius ?? '');
    if (radius == null || radius <= 0 || !mounted) {
      if (rawRadius != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Radius harus lebih besar dari 0.')),
        );
      }
      return;
    }
    try {
      ctrl.createBufferDraft(_mapController.camera.center, radius);
      await _finishDraft(ctrl);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Buffer gagal dibuat: $error')),
      );
    }
  }

  void _trySelectFeatureNear(
    LatLng tapLatLng,
    WorkspaceController ctrl, {
    bool showActions = false,
  }) {
    final AppState appState = AppScope.of(context);
    final String userId = appState.currentUser?.id ?? 'local';
    final Map<String, LayerModel> layerById = <String, LayerModel>{
      for (final l in ctrl.layers) l.id: l,
    };

    FeatureModel? closest;
    double closestMeters = 45.0;

    for (final FeatureModel f in ctrl.visibleFeatures) {
      if (ctrl.hiddenFeatureIds.contains(f.id)) continue;
      final LayerModel? layer = layerById[f.layerId];
      if (layer != null && !layer.isVisible) continue;
      final Map<String, dynamic> geometry =
          jsonDecode(f.geometryJson) as Map<String, dynamic>;
      final String type = geometry['type'] as String? ?? f.geometryType;
      final dynamic coordinates = geometry['coordinates'];
      if (type == 'Polygon' && coordinates is List && coordinates.isNotEmpty) {
        final List<LatLng> ring = _ringToLatLng(coordinates.first as List);
        if (GeoMath.pointInPolygon(tapLatLng, ring)) {
          closest = f;
          closestMeters = 0;
        }
      } else if (type == 'MultiPolygon' && coordinates is List) {
        for (final dynamic polygon in coordinates) {
          if (polygon is List &&
              polygon.isNotEmpty &&
              GeoMath.pointInPolygon(
                tapLatLng,
                _ringToLatLng(polygon.first as List),
              )) {
            closest = f;
            closestMeters = 0;
            break;
          }
        }
      }
      if (closestMeters == 0) break;
      for (final List<LatLng> part in _geometryParts(type, coordinates)) {
        for (int i = 0; i < part.length; i++) {
          final double d = GeoMath.haversineMeters(tapLatLng, part[i]);
          if (d < closestMeters) {
            closestMeters = d;
            closest = f;
          }
          if (i > 0) {
            final double segmentDistance =
                _distanceToSegmentMeters(tapLatLng, part[i - 1], part[i]);
            if (segmentDistance < closestMeters) {
              closestMeters = segmentDistance;
              closest = f;
            }
          }
        }
      }
    }

    if (closest != null) {
      ctrl.selectFeature(closest.id);
      if (showActions) {
        FeatureActionSheet.show(
          context,
          feature: closest,
          onChanged: ctrl.reloadCurrentProject,
        );
      } else {
        FeatureAttributeSheet.show(
          context,
          feature: closest,
          userId: userId,
          onChanged: ctrl.reloadCurrentProject,
        );
      }
    }
  }

  Future<void> _goToCurrentLocation(WorkspaceController ctrl) async {
    try {
      final gps = ctrl.gpsNotifier.value ??
          await GpsService.instance.getCurrentPosition();
      if (gps == null) throw StateError('Lokasi GPS tidak tersedia.');
      _mapController.move(LatLng(gps.latitude, gps.longitude), 17);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Lokasi saat ini tidak tersedia: $error')),
      );
    }
  }

  static List<List<LatLng>> _geometryParts(String type, dynamic coordinates) {
    if (type == 'Point' && coordinates is List) {
      return <List<LatLng>>[
        _ringToLatLng(<dynamic>[coordinates])
      ];
    }
    if ((type == 'LineString' || type == 'Polygon') && coordinates is List) {
      final dynamic points = type == 'Polygon' && coordinates.isNotEmpty
          ? coordinates.first
          : coordinates;
      return points is List
          ? <List<LatLng>>[_ringToLatLng(points)]
          : <List<LatLng>>[];
    }
    if (type == 'MultiLineString' && coordinates is List) {
      return coordinates.whereType<List>().map(_ringToLatLng).toList();
    }
    if (type == 'MultiPolygon' && coordinates is List) {
      return coordinates
          .whereType<List>()
          .where((polygon) => polygon.isNotEmpty)
          .map((polygon) => _ringToLatLng(polygon.first as List))
          .toList();
    }
    return <List<LatLng>>[];
  }

  static double _distanceToSegmentMeters(
      LatLng point, LatLng start, LatLng end) {
    final double scaleX = 111320 * math.cos(point.latitude * math.pi / 180);
    const double scaleY = 110540;
    final double sx = (start.longitude - point.longitude) * scaleX;
    final double sy = (start.latitude - point.latitude) * scaleY;
    final double ex = (end.longitude - point.longitude) * scaleX;
    final double ey = (end.latitude - point.latitude) * scaleY;
    final double dx = ex - sx;
    final double dy = ey - sy;
    final double denominator = dx * dx + dy * dy;
    final double t = denominator == 0
        ? 0
        : ((-sx * dx - sy * dy) / denominator).clamp(0, 1).toDouble();
    return math.sqrt(math.pow(sx + t * dx, 2) + math.pow(sy + t * dy, 2));
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final WorkspaceController ctrl = appState.workspaceController;
    final project = appState.currentProject;
    final String userId = appState.currentUser?.id ?? 'local';

    return Scaffold(
      appBar: AppBar(
        title: Text(project?.name ?? 'Peta Kerja'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Impor data',
            icon: const Icon(Icons.file_upload_outlined),
            onPressed: project == null
                ? null
                : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ImportWizardScreen(
                          projectId: project.id,
                          userId: userId,
                          onImported: ctrl.reloadCurrentProject,
                        ),
                      ),
                    ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Peta dasar',
            icon: const Icon(Icons.layers_outlined),
            onSelected: (action) async {
              if (project == null) return;
              switch (action) {
                case 'osm':
                  ctrl.setActiveMbtilesPath(null);
                  ctrl.setBasemap(WorkspaceBasemap.openStreetMap);
                case 'imagery':
                  ctrl.setActiveMbtilesPath(null);
                  ctrl.setBasemap(WorkspaceBasemap.esriWorldImagery);
                case 'sentinel':
                  await showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Sentinel-2 belum tersedia'),
                      content: const Text(
                        'Sumber tile Sentinel-2 resmi beserta ketentuan akses dan lisensinya belum diverifikasi. Aplikasi tidak menebak URL. Gunakan Esri World Imagery sebagai alternatif.',
                      ),
                      actions: <Widget>[
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Tutup'),
                        ),
                      ],
                    ),
                  );
                case 'offline':
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          OfflineBasemapScreen(projectId: project.id),
                    ),
                  );
              }
            },
            itemBuilder: (_) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'osm',
                child: Text('OpenStreetMap'),
              ),
              PopupMenuItem<String>(
                value: 'imagery',
                child: Text('Esri World Imagery'),
              ),
              PopupMenuItem<String>(
                value: 'sentinel',
                child: Text('Sentinel-2 (belum tersedia)'),
              ),
              PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'offline',
                child: Text('Paket offline berlisensi'),
              ),
            ],
          ),
        ],
      ),
      drawer: LayerFolderDrawer(controller: ctrl),
      body: Column(
        children: <Widget>[
          Expanded(
            child: Stack(
              children: <Widget>[
                // Layer peta utama terpisah dari pembangun GPS agar tidak rebuild setiap detik.
                ListenableBuilder(
                  listenable: ctrl,
                  builder: (ctx, _) {
                    final Map<String, LayerModel> layerById =
                        <String, LayerModel>{
                      for (final l in ctrl.layers) l.id: l,
                    };

                    final List<Polygon> polygons = <Polygon>[];
                    final List<Polyline> polylines = <Polyline>[];
                    final List<Marker> pointMarkers = <Marker>[];
                    final List<Marker> photoMarkers = <Marker>[];

                    for (final FeatureModel f in ctrl.visibleFeatures) {
                      if (ctrl.hiddenFeatureIds.contains(f.id)) continue;
                      final LayerModel? layer = layerById[f.layerId];
                      if (layer != null && !layer.isVisible) continue;
                      final Color color =
                          _parseHex(layer?.colorHex ?? '#2E7D32');
                      final double opacity = layer?.opacity ?? 0.85;
                      final bool isSelected = f.id == ctrl.selectedFeatureId;

                      _addFeatureToLayers(
                        feature: f,
                        color: color,
                        opacity: opacity,
                        isSelected: isSelected,
                        polygons: polygons,
                        polylines: polylines,
                        pointMarkers: pointMarkers,
                        onTapPoint: () {
                          ctrl.selectFeature(f.id);
                          FeatureAttributeSheet.show(
                            context,
                            feature: f,
                            userId: userId,
                            onChanged: ctrl.reloadCurrentProject,
                          );
                        },
                      );
                    }

                    for (final PhotoModel photo in ctrl.photos) {
                      final double? latitude = photo.latitude;
                      final double? longitude = photo.longitude;
                      if (latitude == null || longitude == null) continue;
                      photoMarkers.add(
                        Marker(
                          point: LatLng(latitude, longitude),
                          width: 42,
                          height: 42,
                          child: IconButton(
                            tooltip: 'Lihat foto geotag',
                            padding: EdgeInsets.zero,
                            onPressed: () => _showPhoto(photo),
                            icon: const Icon(
                              Icons.photo_camera,
                              color: Colors.deepPurple,
                            ),
                          ),
                        ),
                      );
                    }

                    final List<LatLng> draft = ctrl.draftVertices;

                    return FlutterMap(
                      mapController: _mapController,
                      options: MapOptions(
                        initialCenter: ctrl.cameraCenter,
                        initialZoom: ctrl.cameraZoom,
                        onTap: (pos, latLng) => _onMapTap(pos, latLng, ctrl),
                        onLongPress: (pos, latLng) => _trySelectFeatureNear(
                            latLng, ctrl,
                            showActions: true),
                        onPositionChanged: (camera, _) =>
                            ctrl.updateCamera(camera.center, camera.zoom),
                      ),
                      children: <Widget>[
                        TileLayer(
                          urlTemplate: ctrl.basemap ==
                                  WorkspaceBasemap.esriWorldImagery
                              ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                              : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'id.geomap.mobile',
                          tileProvider: ctrl.activeMbtilesPath != null
                              ? MbtilesTileProvider(ctrl.activeMbtilesPath!)
                              : null,
                        ),
                        RichAttributionWidget(
                          attributions: <SourceAttribution>[
                            TextSourceAttribution(
                              ctrl.basemap == WorkspaceBasemap.esriWorldImagery
                                  ? 'Tiles © Esri'
                                  : '© OpenStreetMap contributors',
                            ),
                          ],
                        ),
                        if (polygons.isNotEmpty)
                          PolygonLayer(polygons: polygons),
                        if (polylines.isNotEmpty)
                          PolylineLayer(polylines: polylines),
                        if (pointMarkers.isNotEmpty)
                          MarkerLayer(markers: pointMarkers),
                        if (photoMarkers.isNotEmpty)
                          MarkerLayer(markers: photoMarkers),
                        if (draft.length >= 2)
                          PolylineLayer(
                            polylines: <Polyline>[
                              Polyline(
                                points: (ctrl.activeTool ==
                                                WorkspaceTool.measureArea ||
                                            ctrl.activeTool ==
                                                WorkspaceTool
                                                    .digitizePolygon) &&
                                        draft.length >= 3
                                    ? <LatLng>[...draft, draft.first]
                                    : draft,
                                color: Colors.deepOrange,
                                strokeWidth: 3.0,
                              ),
                            ],
                          ),
                        if (draft.isNotEmpty)
                          MarkerLayer(
                            markers: draft
                                .map(
                                  (p) => Marker(
                                    point: p,
                                    width: 14,
                                    height: 14,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: Colors.deepOrange,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        // Overlay lokasi GPS terisolasi di ValueListenableBuilder tersendiri.
                        ValueListenableBuilder(
                          valueListenable: ctrl.gpsNotifier,
                          builder: (_, gps, __) {
                            if (gps == null) return const SizedBox.shrink();
                            return MarkerLayer(
                              markers: <Marker>[
                                Marker(
                                  point: LatLng(gps.latitude, gps.longitude),
                                  width: 22,
                                  height: 22,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: Colors.blue,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 3,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    );
                  },
                ),
                ListenableBuilder(
                  listenable: ctrl,
                  builder: (_, __) {
                    if (ctrl.activeTool != WorkspaceTool.buffer) {
                      return const SizedBox.shrink();
                    }
                    return IgnorePointer(
                      child: Center(
                        child: Icon(
                          Icons.add,
                          size: 40,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    );
                  },
                ),
                ListenableBuilder(
                  listenable: ctrl,
                  builder: (_, __) {
                    if (ctrl.isDigitizing) {
                      return Positioned(
                        left: 12,
                        right: 76,
                        bottom: 12,
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                Text(
                                  ctrl.activeTool == WorkspaceTool.buffer
                                      ? 'Geser peta hingga crosshair berada di lokasi.'
                                      : '${ctrl.draftVertices.length} titik',
                                ),
                                IconButton(
                                  tooltip: 'Undo',
                                  icon: const Icon(Icons.undo),
                                  onPressed: ctrl.draftVertices.isEmpty
                                      ? null
                                      : ctrl.undoDraftVertex,
                                ),
                                TextButton(
                                  onPressed: ctrl.clearDraft,
                                  child: const Text('Batal'),
                                ),
                                if (ctrl.activeTool == WorkspaceTool.buffer)
                                  FilledButton(
                                    onPressed: () => _createBuffer(ctrl),
                                    child: const Text('Pilih radius'),
                                  )
                                else
                                  FilledButton(
                                    onPressed: ctrl.draftVertices.length <
                                            (ctrl.activeTool ==
                                                    WorkspaceTool
                                                        .digitizePolygon
                                                ? 3
                                                : ctrl.activeTool ==
                                                        WorkspaceTool
                                                            .digitizeLine
                                                    ? 2
                                                    : 1)
                                        ? null
                                        : () => _finishDraft(ctrl),
                                    child: const Text('Lanjut'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    if (ctrl.activeTool == WorkspaceTool.measureDistance ||
                        ctrl.activeTool == WorkspaceTool.measureArea) {
                      return Positioned(
                        left: 12,
                        right: 12,
                        bottom: 12,
                        child: MeasureToolPanel(controller: ctrl),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  right: 8,
                  child: _GpsInfoBar(controller: ctrl),
                ),
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      FloatingActionButton.small(
                        heroTag: 'current-location',
                        tooltip: 'Lokasi saat ini',
                        onPressed: () => _goToCurrentLocation(ctrl),
                        child: const Icon(Icons.my_location),
                      ),
                      const SizedBox(height: 8),
                      FloatingActionButton.small(
                        heroTag: 'map-north',
                        tooltip: 'Arahkan ke utara',
                        onPressed: () => _mapController.rotate(0),
                        child: const Icon(Icons.navigation),
                      ),
                      const SizedBox(height: 8),
                      FloatingActionButton(
                        heroTag: 'map-tools',
                        tooltip: 'Alat peta',
                        onPressed:
                            project == null ? null : () => _showToolMenu(ctrl),
                        child: const Icon(Icons.add),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          BottomStatusBar(controller: ctrl),
        ],
      ),
    );
  }

  static void _addFeatureToLayers({
    required FeatureModel feature,
    required Color color,
    required double opacity,
    required bool isSelected,
    required List<Polygon> polygons,
    required List<Polyline> polylines,
    required List<Marker> pointMarkers,
    required VoidCallback onTapPoint,
  }) {
    try {
      final Map<String, dynamic> geo =
          jsonDecode(feature.geometryJson) as Map<String, dynamic>;
      final String type = geo['type'] as String? ?? feature.geometryType;
      final dynamic coords = geo['coordinates'];
      final Color strokeColor = isSelected ? Colors.deepOrange : color;

      if (type == 'Point' && coords is List && coords.length >= 2) {
        final LatLng pt = LatLng(
          (coords[1] as num).toDouble(),
          (coords[0] as num).toDouble(),
        );
        pointMarkers.add(
          Marker(
            point: pt,
            width: 30,
            height: 30,
            child: GestureDetector(
              onTap: onTapPoint,
              child: Icon(
                Icons.location_on,
                color: strokeColor.withValues(alpha: opacity),
                size: 28,
              ),
            ),
          ),
        );
      } else if (type == 'LineString' && coords is List) {
        // Tidak menambahkan marker ekstra untuk fitur garis.
        final List<LatLng> pts = _ringToLatLng(coords);
        if (pts.length >= 2) {
          polylines.add(
            Polyline(
              points: pts,
              color: strokeColor.withValues(alpha: opacity),
              strokeWidth: isSelected ? 4.5 : 3.0,
            ),
          );
        }
      } else if (type == 'MultiLineString' && coords is List) {
        for (final dynamic part in coords) {
          if (part is List) {
            final List<LatLng> pts = _ringToLatLng(part);
            if (pts.length >= 2) {
              polylines.add(
                Polyline(
                  points: pts,
                  color: strokeColor.withValues(alpha: opacity),
                  strokeWidth: isSelected ? 4.5 : 3.0,
                ),
              );
            }
          }
        }
      } else if (type == 'Polygon' && coords is List && coords.isNotEmpty) {
        // Tidak menambahkan marker ekstra untuk fitur poligon.
        final List<LatLng> outer = _ringToLatLng(coords.first as List<dynamic>);
        if (outer.length >= 3) {
          polygons.add(
            Polygon(
              points: outer,
              color: color.withValues(alpha: (opacity * 0.35).clamp(0.05, 0.7)),
              borderColor: strokeColor.withValues(alpha: opacity),
              borderStrokeWidth: isSelected ? 3.0 : 2.0,
            ),
          );
        }
      } else if (type == 'MultiPolygon' && coords is List) {
        for (final dynamic poly in coords) {
          if (poly is List && poly.isNotEmpty) {
            final List<LatLng> outer =
                _ringToLatLng(poly.first as List<dynamic>);
            if (outer.length >= 3) {
              polygons.add(
                Polygon(
                  points: outer,
                  color: color.withValues(
                      alpha: (opacity * 0.35).clamp(0.05, 0.7)),
                  borderColor: strokeColor.withValues(alpha: opacity),
                  borderStrokeWidth: isSelected ? 3.0 : 2.0,
                ),
              );
            }
          }
        }
      }
    } catch (_) {}
  }

  static List<LatLng> _ringToLatLng(List<dynamic> raw) => raw
      .whereType<List<dynamic>>()
      .where((c) => c.length >= 2)
      .map(
        (c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
      )
      .toList();

  static Color _parseHex(String hex) {
    final String clean = hex.replaceAll('#', '');
    if (clean.length == 6) {
      return Color(int.parse('FF$clean', radix: 16));
    }
    return const Color(0xFF2E7D32);
  }

  Future<void> _showPhoto(PhotoModel photo) async {
    final String surveyor = await PhotoRepository.instance.findCreatorName(
      photo.projectId,
      photo.createdBy,
    );
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (File(photo.localPath).existsSync())
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(
                    File(photo.localPath),
                    width: double.infinity,
                    height: 280,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                        height: 120,
                        child: Center(child: Text('Foto tidak dapat dibuka.'))),
                  ),
                )
              else
                const SizedBox(
                  height: 120,
                  child: Center(child: Text('File foto tidak ditemukan.')),
                ),
              const SizedBox(height: 12),
              Text(
                photo.caption.isEmpty ? 'Foto geotag' : photo.caption,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text('Waktu: ${photo.createdAt}'),
              Text(
                'Koordinat: ${photo.latitude?.toStringAsFixed(6) ?? '-'}, ${photo.longitude?.toStringAsFixed(6) ?? '-'}',
              ),
              Text(
                'Elevasi: ${photo.altitudeMeters?.toStringAsFixed(1) ?? '-'} m • Akurasi: ${photo.accuracyMeters?.toStringAsFixed(1) ?? '-'} m',
              ),
              Text('Surveyor: $surveyor'),
            ],
          ),
        ),
      ),
    );
  }
}

class _GpsInfoBar extends StatelessWidget {
  const _GpsInfoBar({required this.controller});

  final WorkspaceController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: controller.gpsNotifier,
      builder: (context, gps, _) {
        final ColorScheme colors = Theme.of(context).colorScheme;
        final String coordinate = gps == null
            ? '-'
            : '${gps.latitude.toStringAsFixed(5)}, ${gps.longitude.toStringAsFixed(5)}';
        final String altitude =
            gps == null ? '-' : '${gps.altitudeMeters.toStringAsFixed(0)} m';
        final String satellites = gps?.satellites?.toString() ?? '-';
        final String accuracy =
            gps == null ? '-' : '${gps.accuracyMeters.toStringAsFixed(0)} m';

        return Card(
          margin: EdgeInsets.zero,
          color: colors.surface.withValues(alpha: 0.96),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: <Widget>[
                _GpsValue(label: 'Koordinat', value: coordinate),
                _GpsValue(label: 'Elevasi', value: altitude),
                _GpsValue(label: 'Satelit', value: satellites),
                _GpsValue(label: 'Akurasi', value: accuracy),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _GpsValue extends StatelessWidget {
  const _GpsValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            value,
            style: Theme.of(context).textTheme.labelMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
