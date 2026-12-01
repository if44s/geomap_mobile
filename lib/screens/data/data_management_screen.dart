import 'package:flutter/material.dart';

import '../../data/models/feature_model.dart';
import '../../data/sync/app_state.dart';
import '../../widgets/feature_action_sheet.dart';

class DataManagementScreen extends StatefulWidget {
  const DataManagementScreen({super.key});

  @override
  State<DataManagementScreen> createState() => _DataManagementScreenState();
}

class _DataManagementScreenState extends State<DataManagementScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.of(context);
    final String? currentUserId = appState.currentUser?.id;
    final bool isAdmin = appState.currentUser?.role == 'admin';
    final controller = appState.workspaceController;

    return Scaffold(
      appBar: AppBar(title: const Text('Data')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final String query = _searchController.text.trim().toLowerCase();
          final List<FeatureModel> features = controller.visibleFeatures
              .where(
                (feature) =>
                    (isAdmin || feature.createdBy == currentUserId) &&
                    (query.isEmpty ||
                        feature.name.toLowerCase().contains(query) ||
                        feature.geometryType.toLowerCase().contains(query)),
              )
              .toList();

          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Cari hasil digitasi',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Hapus pencarian',
                            onPressed: () {
                              _searchController.clear();
                              setState(() {});
                            },
                            icon: const Icon(Icons.close),
                          ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              Expanded(
                child: features.isEmpty
                    ? const Center(
                        child: Text('Belum ada hasil digitasi.'),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        itemCount: features.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 4),
                        itemBuilder: (context, index) {
                          final FeatureModel feature = features[index];
                          return Card(
                            child: ListTile(
                              minTileHeight: 64,
                              leading:
                                  Icon(_geometryIcon(feature.geometryType)),
                              title: Text(feature.name),
                              subtitle: Text(feature.geometryType),
                              trailing: Icon(
                                controller.hiddenFeatureIds.contains(feature.id)
                                    ? Icons.visibility_off_outlined
                                    : Icons.more_horiz,
                              ),
                              onTap: () => FeatureActionSheet.show(
                                context,
                                feature: feature,
                                onChanged: controller.reloadCurrentProject,
                              ),
                              onLongPress: () => FeatureActionSheet.show(
                                context,
                                feature: feature,
                                onChanged: controller.reloadCurrentProject,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  static IconData _geometryIcon(String type) {
    return switch (type) {
      'Point' => Icons.location_on_outlined,
      'LineString' || 'MultiLineString' => Icons.show_chart,
      'Polygon' || 'MultiPolygon' => Icons.pentagon_outlined,
      _ => Icons.place_outlined,
    };
  }
}
