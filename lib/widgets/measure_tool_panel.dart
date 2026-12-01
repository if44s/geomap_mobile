import 'package:flutter/material.dart';

import '../core/utils/geo_math.dart';
import '../data/sync/app_state.dart';
import '../data/sync/workspace_controller.dart';

class MeasureToolPanel extends StatelessWidget {
  const MeasureToolPanel({super.key, required this.controller});

  final WorkspaceController controller;

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final pts = controller.draftVertices;
    final bool isArea = controller.activeTool == WorkspaceTool.measureArea;
    final double distMeters = isArea
        ? GeoMath.polygonPerimeterMeters(pts)
        : GeoMath.polylineLengthMeters(pts);
    final double areaSqM = isArea ? GeoMath.polygonAreaSqMeters(pts) : 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    isArea ? 'Ukur Luas & Keliling (Tertutup)' : 'Ukur Jarak',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Keliling/Jarak: ${GeoMath.formatDistance(distMeters, appState.distanceUnit)}',
                  ),
                  if (isArea)
                    Text(
                      'Luas: ${GeoMath.formatArea(areaSqM, appState.areaUnit)}',
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Undo Titik',
              icon: const Icon(Icons.undo),
              onPressed: controller.undoDraftVertex,
            ),
            IconButton(
              tooltip: 'Bersihkan',
              icon: const Icon(Icons.close),
              onPressed: controller.clearDraft,
            ),
          ],
        ),
      ),
    );
  }
}
