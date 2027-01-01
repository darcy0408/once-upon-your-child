// lib/coloring_screen.dart

import 'package:flutter/material.dart';
import 'package:story_weaver_app/theme/app_theme.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'coloring_book_service.dart';

class ColoringScreen extends StatefulWidget {
  final ColoringPage coloringPage;
  final int childAge;

  const ColoringScreen({
    super.key,
    required this.coloringPage,
    this.childAge = 8,
  });

  @override
  State<ColoringScreen> createState() => _ColoringScreenState();
}

class _ColoringScreenState extends State<ColoringScreen> {
  final _userColoringService = UserColoringService();
  final GlobalKey _paintKey = GlobalKey();

  Color _selectedColor = Colors.red;
  final List<DrawingPoint> _drawingPoints = [];
  bool _isLoading = true;
  late double _brushSize;

  double get _defaultBrush =>
      widget.childAge <= 6 ? 30.0 : widget.childAge <= 10 ? 20.0 : 15.0;

  static const List<Color> _colorPalette = [
    Colors.red,
    Colors.orange,
    Colors.yellow,
    Colors.green,
    Colors.blue,
    Colors.purple,
    Colors.pink,
    Colors.brown,
    Colors.black,
    Colors.grey,
    Color(0xFFFFB6C1), // Light pink
    Color(0xFF87CEEB), // Sky blue
    Color(0xFFFFD700), // Gold
    Color(0xFF90EE90), // Light green
    Color(0xFFFFA07A), // Light salmon
    Colors.white,
  ];

  @override
  void initState() {
    super.initState();
    _brushSize = _defaultBrush;
    _loadSavedColoring();
  }

  Future<void> _loadSavedColoring() async {
    setState(() {
      _isLoading = false;
    });
  }

  Future<void> _saveColoring() async {
    // Convert drawing points to a simplified format for storage
    final coloredAreas = <String, String>{};
    for (int i = 0; i < _drawingPoints.length; i++) {
      final point = _drawingPoints[i];
      if (point.offset != null) {
        coloredAreas['point_$i'] =
            '#${point.color.toARGB32().toRadixString(16).padLeft(8, '0')}';
      }
    }

    final coloring = UserColoring(
      coloringPageId: widget.coloringPage.id,
      coloredAreas: coloredAreas,
      lastModified: DateTime.now(),
      isCompleted: false, // User can mark as completed
    );

    await _userColoringService.saveColoring(coloring);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ Coloring saved!'),
          backgroundColor: AppColors.successDeep,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  void _clearDrawing() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Coloring?'),
        content: const Text('This will erase all your coloring. Are you sure?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              setState(() {
                _drawingPoints.clear();
              });
              Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportImage() async {
    try {
      final boundary = _paintKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return;

      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;

      // In a real app, you would save this to the device or share it
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('🎨 Image ready! (Print functionality coming soon)'),
            backgroundColor: Colors.blue,
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error exporting: $e'),
            backgroundColor: AppColors.errorDeep,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Loading...'),
          backgroundColor: Colors.purple,
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.coloringPage.pageTitle),
        backgroundColor: Colors.purple,
        actions: [
          IconButton(
            icon: const Icon(Icons.save),
            tooltip: 'Save',
            onPressed: _saveColoring,
          ),
          IconButton(
            icon: const Icon(Icons.print),
            tooltip: 'Print/Export',
            onPressed: _exportImage,
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep),
            tooltip: 'Clear All',
            onPressed: _clearDrawing,
          ),
        ],
      ),
      body: Column(
        children: [
          // Color palette
          Container(
            height: 80,
            color: AppColors.deepSurface,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              itemCount: _colorPalette.length,
              itemBuilder: (context, index) {
                final color = _colorPalette[index];
                final isSelected = _selectedColor == color;

                return GestureDetector(
                  onTap: () {
                    setState(() {
                      _selectedColor = color;
                    });
                  },
                  child: Container(
                    width: 56,
                    height: 56,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSelected
                                  ? AppColors.gold
                                  : AppColors.lilacOnDark.withValues(alpha: 0.5),
                        width: isSelected ? 4 : 2,
                      ),
                      boxShadow: isSelected
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.3),
                                blurRadius: 8,
                                spreadRadius: 2,
                              ),
                            ]
                          : null,
                    ),
                  ),
                );
              },
            ),
          ),

          // Brush size picker
          Container(
            height: 52,
            color: AppColors.deepSurface,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('Brush:',
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.lilacOnDark)),
                const SizedBox(width: 8),
                ...[
                  {
                    'size': widget.childAge <= 6 ? 30.0 : 15.0,
                    'label': '•',
                    'fontSize': 12.0
                  },
                  {
                    'size': widget.childAge <= 6 ? 45.0 : 25.0,
                    'label': '●',
                    'fontSize': 18.0
                  },
                  {
                    'size': widget.childAge <= 6 ? 65.0 : 40.0,
                    'label': '⬤',
                    'fontSize': 26.0
                  },
                ].map((opt) {
                  final sz = opt['size'] as double;
                  final isSelected = (_brushSize - sz).abs() < 1;
                  return GestureDetector(
                    onTap: () => setState(() => _brushSize = sz),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.gold.withValues(alpha: 0.2)
                            : Colors.transparent,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected
                              ? AppColors.gold
                              : AppColors.lilacOnDark.withValues(alpha: 0.4),
                          width: isSelected ? 2 : 1,
                        ),
                      ),
                      child: Text(opt['label'] as String,
                          style: TextStyle(
                              color: AppColors.lilacOnDark,
                              fontSize: opt['fontSize'] as double)),
                    ),
                  );
                }),
              ],
            ),
          ),

          // Drawing canvas
          Expanded(
            child: RepaintBoundary(
              key: _paintKey,
              child: Container(
                color: Colors.white,
                child: Stack(
                  children: [
                    // Background image (coloring page)
                    Positioned.fill(
                      child: Image.network(
                        widget.coloringPage.imageUrl,
                        fit: BoxFit.contain,
                        loadingBuilder: (context, child, loadingProgress) {
                          if (loadingProgress == null) return child;
                          return Center(
                            child: CircularProgressIndicator(
                              value: loadingProgress.expectedTotalBytes != null
                                  ? loadingProgress.cumulativeBytesLoaded /
                                      loadingProgress.expectedTotalBytes!
                                  : null,
                            ),
                          );
                        },
                        errorBuilder: (context, error, stackTrace) {
                          return Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.error,
                                    size: 60, color: Colors.red),
                                const SizedBox(height: 16),
                                Text('Failed to load image',
                                    style:
                                        TextStyle(color: Colors.grey.shade600)),
                              ],
                            ),
                          );
                        },
                      ),
                    ),

                    // Drawing layer
                    Positioned.fill(
                      child: GestureDetector(
                        onPanStart: (details) {
                          setState(() {
                            _drawingPoints.add(
                              DrawingPoint(
                                offset: details.localPosition,
                                color: _selectedColor,
                                strokeWidth: _brushSize,
                              ),
                            );
                          });
                        },
                        onPanUpdate: (details) {
                          setState(() {
                            _drawingPoints.add(
                              DrawingPoint(
                                offset: details.localPosition,
                                color: _selectedColor,
                                strokeWidth: _brushSize,
                              ),
                            );
                          });
                        },
                        onPanEnd: (details) {
                          setState(() {
                            _drawingPoints.add(
                              DrawingPoint(
                                offset: null,
                                color: _selectedColor,
                                strokeWidth: _brushSize,
                              ),
                            );
                          });
                        },
                        child: CustomPaint(
                          painter:
                              DrawingPainter(drawingPoints: _drawingPoints),
                          size: Size.infinite,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Instructions
          Container(
            padding: const EdgeInsets.all(16),
            color: AppColors.deepSurface,
            child: Row(
              children: [
                const Icon(Icons.touch_app, color: AppColors.gold),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Tap a color above, then draw with your finger to color!',
                    style: const TextStyle(fontSize: 14, color: AppColors.lilacOnDark),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Drawing point model
class DrawingPoint {
  final Offset? offset;
  final Color color;
  final double strokeWidth;

  DrawingPoint({
    this.offset,
    required this.color,
    this.strokeWidth = 15.0,
  });
}

/// Custom painter for drawing
class DrawingPainter extends CustomPainter {
  final List<DrawingPoint> drawingPoints;

  DrawingPainter({required this.drawingPoints});

  @override
  void paint(Canvas canvas, Size size) {
    for (int i = 0; i < drawingPoints.length - 1; i++) {
      if (drawingPoints[i].offset != null &&
          drawingPoints[i + 1].offset != null) {
        final paint = Paint()
          ..color = drawingPoints[i].color
          ..strokeWidth = drawingPoints[i].strokeWidth
          ..strokeCap = StrokeCap.round;

        canvas.drawLine(
          drawingPoints[i].offset!,
          drawingPoints[i + 1].offset!,
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return true;
  }
}
