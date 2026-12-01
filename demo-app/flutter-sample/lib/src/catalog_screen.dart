import 'dart:ui';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/material.dart';

/// Scrollable catalog showcasing Flutter's UI vs Raster jank attribution.
///
/// - Turning on **UI Stress** burns synchronous Dart CPU inside `itemBuilder`,
///   elevating `ui_jank_rate_pct`.
/// - Turning on **Raster Stress** stacks `BackdropFilter` + `Opacity` saveLayers,
///   elevating `raster_jank_rate_pct`.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  bool _uiStress = false;
  bool _rasterStress = false;

  int _burnUiThread(int seed) {
    var acc = seed;
    for (var i = 0; i < 250000; i++) {
      acc = ((acc * 1103515245) + 12345) & 0x7fffffff;
    }
    return acc;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Catalog (UI vs Raster Fluency)')),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: FilterChip(
                    label: const Text('UI Stress'),
                    selected: _uiStress,
                    onSelected: (bool v) {
                      CaliperFlutter.addBreadcrumb('chaos', 'catalog_ui_stress:$v');
                      setState(() => _uiStress = v);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilterChip(
                    label: const Text('Raster Stress'),
                    selected: _rasterStress,
                    onSelected: (bool v) {
                      CaliperFlutter.addBreadcrumb('chaos', 'catalog_raster_stress:$v');
                      setState(() => _rasterStress = v);
                    },
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: 120,
              itemBuilder: (BuildContext context, int index) {
                final checksum = _uiStress ? _burnUiThread(index) : index;
                Widget card = Card(
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: ListTile(
                    leading: CircleAvatar(child: Text('${index + 1}')),
                    title: Text('Catalog Item #${index + 1}'),
                    subtitle: Text('Checksum $checksum'),
                  ),
                );
                if (_rasterStress) {
                  card = ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                      child: Opacity(opacity: 0.92, child: card),
                    ),
                  );
                }
                return card;
              },
            ),
          ),
        ],
      ),
    );
  }
}
