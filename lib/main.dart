import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'aci_colors.dart';
import 'cad_painter.dart';
import 'dimension_tool.dart';
import 'dwg_native.dart';
import 'dxf_parser.dart';
import 'splash_screen.dart';

void main() {
  runApp(const VisorCadDwgApp());
}

class VisorCadDwgApp extends StatelessWidget {
  const VisorCadDwgApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Lector para Chavín',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00BFA5),
          brightness: Brightness.dark,
        ),
      ),
      home: const SplashScreen(
        nextScreen: CadViewerScreen(),
      ),
    );
  }
}

class CadViewerScreen extends StatefulWidget {
  const CadViewerScreen({super.key});

  @override
  State<CadViewerScreen> createState() => _CadViewerScreenState();
}

class _CadViewerScreenState extends State<CadViewerScreen> {
  static const MethodChannel _openFileChannel =
      MethodChannel('lector_chavin/open_file');

  CadDocument _doc = CadDocument.sample();
  bool _isLoading = false;
  String _loadingLabel = '';

  // Estado del color de fondo (por defecto Negro AutoCAD clásico)
  Color _backgroundColor = const Color(0xFF000000);

  // Estado de grosores (LWT)
  bool _showLineweights = true;
  bool _useCtbMode = false;
  double _lineweightScale = 1.2;

  // Tabla CTB editable por color ACI (mm)
  final Map<int, double> _ctbWeights = {
    1: 0.13, // Rojo
    2: 0.20, // Amarillo
    3: 0.25, // Verde
    4: 0.35, // Cian
    5: 0.50, // Azul
    6: 0.70, // Magenta
    7: 0.30, // Blanco / Negro
    8: 0.15, // Gris oscuro
    9: 0.18, // Gris claro
  };

  // Estado del acotado lineal (solo longitudes)
  final List<LinearDimension> _dimensions = [
    const LinearDimension(
      p1: Offset(0, 0),
      p2: Offset(120, 0),
      dimLinePoint: Offset(60, -10),
      mode: LinearDimMode.horizontal,
    ),
  ];
  bool _isDimensionMode = false;
  LinearDimMode _activeDimMode = LinearDimMode.aligned;
  int _dimStep = 0; // 0 = P1, 1 = P2, 2 = Posición cota
  Offset? _draftP1;
  Offset? _draftP2;
  Offset? _hoverWorldPoint;
  SnapCandidate? _activeSnap;
  bool _isSingleFingerDimDrag = false;

  // Configuración de cotas lineales
  Color _dimensionColor = const Color(0xFF00E5FF);
  double _dimScaleFactor = 1.0;
  int _dimDecimals = 2;
  String _dimUnitSuffix = 'm';
  bool _osnapEnabled = true;

  // Navegación táctil (Pan & Zoom)
  Offset _pan = Offset.zero;
  double _zoom = 1.0;
  double _baseZoom = 1.0;
  Offset _baseFocalPoint = Offset.zero;
  Offset _basePan = Offset.zero;
  Size _viewportSize = Size.zero;
  bool _initialFitDone = false;

  @override
  void initState() {
    super.initState();
    _setupExternalFileReceiver();
  }

  Future<void> _setupExternalFileReceiver() async {
    _openFileChannel.setMethodCallHandler((call) async {
      if (call.method == 'onOpenFile' && call.arguments is Map) {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final path = args['path']?.toString();
        final name = args['name']?.toString() ?? 'Plano.dwg';
        if (path != null && path.isNotEmpty) {
          await _loadCadFromPath(path, name, deleteSourceAfter: true);
        }
      }
    });

    try {
      final initial =
          await _openFileChannel.invokeMethod<dynamic>('getInitialFile');
      if (initial is Map) {
        final args = Map<String, dynamic>.from(initial);
        final path = args['path']?.toString();
        final name = args['name']?.toString() ?? 'Plano.dwg';
        if (path != null && path.isNotEmpty) {
          await _loadCadFromPath(path, name, deleteSourceAfter: true);
        }
      }
    } catch (_) {}
  }

  Offset _screenToWorld(Offset screen) =>
      Offset((screen.dx - _pan.dx) / _zoom, (_pan.dy - screen.dy) / _zoom);

  void _zoomExtents() {
    if (_viewportSize.isEmpty) return;
    final b = _doc.bounds;
    final double docW = math.max(b.width, 1.0);
    final double docH = math.max(b.height, 1.0);

    final double scaleX = (_viewportSize.width * 0.86) / docW;
    final double scaleY = (_viewportSize.height * 0.78) / docH;
    final double newZoom = math.min(scaleX, scaleY);

    final double centerX = b.left + b.width / 2.0;
    final double centerY = b.top + b.height / 2.0;

    setState(() {
      _zoom = newZoom;
      _pan = Offset(
        _viewportSize.width / 2.0 - centerX * _zoom,
        _viewportSize.height / 2.0 + centerY * _zoom,
      );
    });
  }

  void _updateHoverTarget(Offset localScreenPos) {
    final adjustedScreen = Offset(localScreenPos.dx, localScreenPos.dy - 24.0);
    SnapCandidate? snap;
    if (_osnapEnabled && _dimStep < 2) {
      snap = CadSnapEngine.findNearestSnap(
        screenTouch: adjustedScreen,
        document: _doc,
        pan: _pan,
        zoom: _zoom,
      );
    }
    _activeSnap = snap;
    _hoverWorldPoint =
        snap != null ? snap.point : _screenToWorld(adjustedScreen);
  }

  void _commitCurrentDimPoint() {
    final target = _hoverWorldPoint;
    if (target == null) return;

    if (_dimStep == 0) {
      _draftP1 = target;
      _dimStep = 1;
    } else if (_dimStep == 1) {
      if ((target - _draftP1!).distance < 1e-6) return;
      _draftP2 = target;
      _dimStep = 2;
    } else if (_dimStep == 2) {
      _dimensions.add(
        LinearDimension(
          p1: _draftP1!,
          p2: _draftP2!,
          dimLinePoint: target,
          mode: _activeDimMode,
        ),
      );
      _draftP1 = null;
      _draftP2 = null;
      _activeSnap = null;
      _dimStep = 0;
    }
  }

  void _cancelCurrentDimStep() {
    setState(() {
      _dimStep = 0;
      _draftP1 = null;
      _draftP2 = null;
      _hoverWorldPoint = null;
      _activeSnap = null;
    });
  }

  Future<void> _openCadFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
      );
      if (result == null || result.files.single.path == null) return;

      await _loadCadFromPath(
        result.files.single.path!,
        result.files.single.name,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo seleccionar el plano: $e'),
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  Future<void> _loadCadFromPath(
    String selectedPath,
    String name, {
    bool deleteSourceAfter = false,
  }) async {
    try {
      final String lower = name.toLowerCase();
      final srcFile = File(selectedPath);
      final int sizeBytes = await srcFile.exists() ? await srcFile.length() : 0;
      final String sizeMb = (sizeBytes / (1024 * 1024)).toStringAsFixed(1);

      if (!mounted) return;
      setState(() {
        _isLoading = true;
        _loadingLabel = lower.endsWith('.dwg')
            ? 'Paso 1/2: Decodificando $name ($sizeMb MB)...'
            : 'Cargando $name ($sizeMb MB)...';
      });

      await Future.delayed(const Duration(milliseconds: 60));

      String targetDxfPath = selectedPath;
      bool isTempFile = false;

      if (lower.endsWith('.dwg')) {
        targetDxfPath = await DwgNativeBridge.decodeDwgToTempDxf(selectedPath);
        isTempFile = true;
      }

      if (!mounted) return;
      setState(() {
        _loadingLabel = 'Paso 2/2: Procesando capas, grosores y entidades...';
      });

      await Future.delayed(const Duration(milliseconds: 40));

      // Lectura por flujo (Streaming) en Isolate separado para no congelar la pantalla
      final parsed = await DxfParser.parseFileInBackground(
        targetDxfPath,
        fileName: name,
      );

      if (isTempFile) {
        final tmpFile = File(targetDxfPath);
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      }
      if (deleteSourceAfter && await srcFile.exists()) {
        await srcFile.delete();
      }

      if (!mounted) return;
      setState(() {
        _doc = parsed;
        _dimensions.clear();
        _cancelCurrentDimStep();
        _isLoading = false;
      });
      _zoomExtents();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo abrir el plano: $e'),
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  void _openDimensionSettings() {
    final unitOptions = ['m', 'cm', 'mm', ''];
    final dimColors = [
      const Color(0xFF00E5FF),
      const Color(0xFFFFEA00),
      const Color(0xFF00E676),
      const Color(0xFFFF5252),
      const Color(0xFFE040FB),
      const Color(0xFF1565C0),
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Ajustes de Acotado Lineal',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Imán de precisión (OSNAP)'),
                subtitle: const Text(
                    'Ajusta automáticamente a puntos finales y medios'),
                value: _osnapEnabled,
                onChanged: (v) {
                  setState(() => _osnapEnabled = v);
                  setModalState(() {});
                },
              ),
              const SizedBox(height: 8),
              const Text('Unidad mostrada:',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: unitOptions.map((u) {
                  final label = u.isEmpty ? 'Sin unidad' : u;
                  return ChoiceChip(
                    label: Text(label),
                    selected: _dimUnitSuffix == u,
                    onSelected: (_) {
                      setState(() => _dimUnitSuffix = u);
                      setModalState(() {});
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              const Text('Escala de medida:',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  (1.0, '1:1 (m -> m)'),
                  (0.001, '÷1000 (mm -> m)'),
                  (0.01, '÷100 (cm -> m)'),
                  (100.0, '×100 (m -> cm)'),
                ].map((item) {
                  return ChoiceChip(
                    label: Text(item.$2),
                    selected: (_dimScaleFactor - item.$1).abs() < 1e-6,
                    onSelected: (_) {
                      setState(() => _dimScaleFactor = item.$1);
                      setModalState(() {});
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Decimales:',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('0')),
                      ButtonSegment(value: 1, label: Text('0.0')),
                      ButtonSegment(value: 2, label: Text('0.00')),
                      ButtonSegment(value: 3, label: Text('0.000')),
                    ],
                    selected: {_dimDecimals},
                    onSelectionChanged: (sel) {
                      setState(() => _dimDecimals = sel.first);
                      setModalState(() {});
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text('Color de cotas:',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Row(
                children: dimColors.map((c) {
                  final selected = _dimensionColor.value == c.value;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _dimensionColor = c);
                      setModalState(() {});
                    },
                    child: Container(
                      margin: const EdgeInsets.only(right: 12),
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? Colors.white : Colors.white24,
                          width: selected ? 3.0 : 1.0,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openBackgroundPicker() {
    final presets = <MapEntry<String, Color>>[
      const MapEntry('Negro AutoCAD', Color(0xFF000000)),
      const MapEntry('Gris Model', Color(0xFF212830)),
      const MapEntry('Blanco Paper', Color(0xFFFFFFFF)),
      const MapEntry('Papel Crema', Color(0xFFF4EFE6)),
      const MapEntry('Azul Blueprint', Color(0xFF0B1E38)),
      const MapEntry('Verde Pizarra', Color(0xFF142622)),
    ];

    int r = _backgroundColor.red;
    int g = _backgroundColor.green;
    int b = _backgroundColor.blue;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Color de Fondo del Plano',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              const Text(
                'Las líneas blancas/negras (Color 7) se invierten automáticamente para mantener el contraste.',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: presets.map((p) {
                  final selected = _backgroundColor.value == p.value.value;
                  return InkWell(
                    onTap: () {
                      setState(() => _backgroundColor = p.value);
                      setModalState(() {
                        r = p.value.red;
                        g = p.value.green;
                        b = p.value.blue;
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: p.value,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected
                              ? Colors.tealAccent
                              : Colors.grey.shade600,
                          width: selected ? 2.5 : 1.0,
                        ),
                      ),
                      child: Text(
                        p.key,
                        style: TextStyle(
                          color: p.value.computeLuminance() > 0.45
                              ? Colors.black
                              : Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 18),
              const Text('Color personalizado (RGB)',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              Row(
                children: [
                  const SizedBox(width: 24, child: Text('R')),
                  Expanded(
                    child: Slider(
                      value: r.toDouble(),
                      min: 0,
                      max: 255,
                      activeColor: Colors.redAccent,
                      onChanged: (v) {
                        r = v.round();
                        final c = Color.fromARGB(255, r, g, b);
                        setState(() => _backgroundColor = c);
                        setModalState(() {});
                      },
                    ),
                  ),
                  SizedBox(width: 34, child: Text('$r')),
                ],
              ),
              Row(
                children: [
                  const SizedBox(width: 24, child: Text('G')),
                  Expanded(
                    child: Slider(
                      value: g.toDouble(),
                      min: 0,
                      max: 255,
                      activeColor: Colors.greenAccent,
                      onChanged: (v) {
                        g = v.round();
                        final c = Color.fromARGB(255, r, g, b);
                        setState(() => _backgroundColor = c);
                        setModalState(() {});
                      },
                    ),
                  ),
                  SizedBox(width: 34, child: Text('$g')),
                ],
              ),
              Row(
                children: [
                  const SizedBox(width: 24, child: Text('B')),
                  Expanded(
                    child: Slider(
                      value: b.toDouble(),
                      min: 0,
                      max: 255,
                      activeColor: Colors.lightBlueAccent,
                      onChanged: (v) {
                        b = v.round();
                        final c = Color.fromARGB(255, r, g, b);
                        setState(() => _backgroundColor = c);
                        setModalState(() {});
                      },
                    ),
                  ),
                  SizedBox(width: 34, child: Text('$b')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openLineweightSettings() {
    final aciNames = <int, String>{
      1: 'Color 1 (Rojo)',
      2: 'Color 2 (Amarillo)',
      3: 'Color 3 (Verde)',
      4: 'Color 4 (Cian)',
      5: 'Color 5 (Azul)',
      6: 'Color 6 (Magenta)',
      7: 'Color 7 (Blanco/Negro)',
      8: 'Color 8 (Gris Oscuro)',
      9: 'Color 9 (Gris Claro)',
    };

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          maxChildSize: 0.9,
          builder: (_, scrollCtrl) => ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                'Control de Grosores AutoCAD (LWT / CTB)',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              SwitchListTile(
                title: const Text('Mostrar Grosores Reales (LWT)'),
                subtitle: const Text('Equivale al botón LWDISPLAY de AutoCAD'),
                value: _showLineweights,
                onChanged: (v) {
                  setState(() => _showLineweights = v);
                  setModalState(() {});
                },
              ),
              ListTile(
                title: Text(
                    'Escala visual en pantalla: ${_lineweightScale.toStringAsFixed(1)}x'),
                subtitle: Slider(
                  value: _lineweightScale,
                  min: 0.5,
                  max: 4.0,
                  divisions: 14,
                  onChanged: (v) {
                    setState(() => _lineweightScale = v);
                    setModalState(() {});
                  },
                ),
              ),
              const Divider(),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                      value: false, label: Text('Grosor del Plano (LWT)')),
                  ButtonSegment(
                      value: true, label: Text('Por Color (Estilo CTB)')),
                ],
                selected: {_useCtbMode},
                onSelectionChanged: (sel) {
                  setState(() => _useCtbMode = sel.first);
                  setModalState(() {});
                },
              ),
              const SizedBox(height: 12),
              if (_useCtbMode) ...[
                const Text(
                  'Tabla de plumillas por color (mm):',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                ...aciNames.entries.map((entry) {
                  final aci = entry.key;
                  final currentMm = _ctbWeights[aci] ?? 0.20;
                  return ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 12,
                      backgroundColor:
                          resolveAciColor(aci, const Color(0xFF1E1E1E)),
                    ),
                    title: Text(entry.value),
                    trailing: DropdownButton<double>(
                      value: currentMm,
                      items: [
                        0.05,
                        0.09,
                        0.13,
                        0.15,
                        0.18,
                        0.20,
                        0.25,
                        0.30,
                        0.35,
                        0.40,
                        0.50,
                        0.60,
                        0.70,
                        0.80,
                        1.00
                      ]
                          .map((w) => DropdownMenuItem(
                                value: w,
                                child: Text('${w.toStringAsFixed(2)} mm'),
                              ))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _ctbWeights[aci] = val);
                          setModalState(() {});
                        }
                      },
                    ),
                  );
                }),
              ] else
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Leyendo los grosores asignados por capa o por objeto directamente desde el archivo DWG/DXF.',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _openLayersSheet() {
    final layerList = _doc.layers.values.toList();
    showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Capas del Plano (${layerList.length})',
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        for (final l in layerList) {
                          l.isVisible = true;
                        }
                      });
                      setModalState(() {});
                    },
                    child: const Text('Encender todas'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: layerList.length,
                itemBuilder: (_, idx) {
                  final layer = layerList[idx];
                  return ListTile(
                    leading: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: resolveAciColor(
                            layer.aciColor, const Color(0xFF1E1E1E)),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white38),
                      ),
                    ),
                    title: Text(layer.name),
                    subtitle: Text(
                      'Grosor capa: ${layer.lineweightMm.toStringAsFixed(2)} mm',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: IconButton(
                      icon: Icon(
                        layer.isVisible
                            ? Icons.visibility
                            : Icons.visibility_off,
                        color:
                            layer.isVisible ? Colors.tealAccent : Colors.grey,
                      ),
                      onPressed: () {
                        setState(() {
                          layer.isVisible = !layer.isVisible;
                        });
                        setModalState(() {});
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String get _dimInstructionBanner {
    if (_dimStep == 0) {
      return 'Paso 1/3: Toca o arrastra hasta el PRIMER punto de longitud';
    } else if (_dimStep == 1) {
      return 'Paso 2/3: Toca o arrastra hasta el SEGUNDO punto';
    } else {
      return 'Paso 3/3: Desliza y suelta donde quieres ubicar la cota';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_doc.fileName, style: const TextStyle(fontSize: 15)),
            Text(
              'Lector para Chavín | ${_doc.entities.length} obj | LWT: ${_showLineweights ? "ON" : "OFF"}',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Cargar plano demo',
            icon: const Icon(Icons.architecture),
            onPressed: () {
              setState(() {
                _doc = CadDocument.sample();
              });
              _zoomExtents();
            },
          ),
          IconButton(
            tooltip: 'Abrir archivo DWG o DXF',
            icon: const Icon(Icons.folder_open),
            onPressed: _isLoading ? null : _openCadFile,
          ),
        ],
      ),
      body: Stack(
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              _viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
              if (!_initialFitDone && !_viewportSize.isEmpty) {
                _initialFitDone = true;
                WidgetsBinding.instance
                    .addPostFrameCallback((_) => _zoomExtents());
              }
              return GestureDetector(
                onDoubleTap: _isDimensionMode ? null : _zoomExtents,
                onTapUp: _isDimensionMode
                    ? (details) {
                        setState(() {
                          _updateHoverTarget(details.localPosition);
                          _commitCurrentDimPoint();
                        });
                      }
                    : null,
                onScaleStart: (details) {
                  if (_isDimensionMode && details.pointerCount == 1) {
                    _isSingleFingerDimDrag = true;
                    setState(() {
                      _updateHoverTarget(details.localFocalPoint);
                    });
                    return;
                  }
                  _isSingleFingerDimDrag = false;
                  _baseZoom = _zoom;
                  _baseFocalPoint = details.localFocalPoint;
                  _basePan = _pan;
                },
                onScaleUpdate: (details) {
                  if (_isDimensionMode &&
                      details.pointerCount == 1 &&
                      _isSingleFingerDimDrag) {
                    setState(() {
                      _updateHoverTarget(details.localFocalPoint);
                    });
                    return;
                  }
                  _isSingleFingerDimDrag = false;
                  setState(() {
                    final newZoom =
                        (_baseZoom * details.scale).clamp(0.0001, 50000.0);
                    final focalDelta =
                        details.localFocalPoint - _baseFocalPoint;
                    _pan = details.localFocalPoint -
                        (_baseFocalPoint - _basePan) * (newZoom / _baseZoom) +
                        focalDelta;
                    _zoom = newZoom;
                  });
                },
                onScaleEnd: (_) {
                  if (_isDimensionMode && _isSingleFingerDimDrag) {
                    _isSingleFingerDimDrag = false;
                    setState(() {
                      _commitCurrentDimPoint();
                    });
                  }
                },
                child: CustomPaint(
                  size: _viewportSize,
                  painter: CadPainter(
                    document: _doc,
                    backgroundColor: _backgroundColor,
                    showLineweights: _showLineweights,
                    useCtbMode: _useCtbMode,
                    ctbLineweights: _ctbWeights,
                    lineweightScale: _lineweightScale,
                    pan: _pan,
                    zoom: _zoom,
                    dimensions: _dimensions,
                    dimensionColor: _dimensionColor,
                    dimScaleFactor: _dimScaleFactor,
                    dimDecimals: _dimDecimals,
                    dimUnitSuffix: _dimUnitSuffix,
                    isDimensionMode: _isDimensionMode,
                    dimStep: _dimStep,
                    draftP1: _draftP1,
                    draftP2: _draftP2,
                    hoverWorldPoint: _hoverWorldPoint,
                    activeSnap: _activeSnap,
                    activeDimMode: _activeDimMode,
                  ),
                ),
              );
            },
          ),
          if (_isDimensionMode)
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: Card(
                color: const Color(0xFF161B22).withOpacity(0.94),
                elevation: 6,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: SegmentedButton<LinearDimMode>(
                              style: const ButtonStyle(
                                visualDensity: VisualDensity.compact,
                              ),
                              segments: const [
                                ButtonSegment(
                                  value: LinearDimMode.aligned,
                                  label: Text('Alineada',
                                      style: TextStyle(fontSize: 11)),
                                ),
                                ButtonSegment(
                                  value: LinearDimMode.horizontal,
                                  label: Text('Horiz.',
                                      style: TextStyle(fontSize: 11)),
                                ),
                                ButtonSegment(
                                  value: LinearDimMode.vertical,
                                  label: Text('Vert.',
                                      style: TextStyle(fontSize: 11)),
                                ),
                              ],
                              selected: {_activeDimMode},
                              onSelectionChanged: (sel) {
                                setState(() => _activeDimMode = sel.first);
                              },
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Deshacer última cota',
                            icon: const Icon(Icons.undo, size: 20),
                            onPressed: _dimensions.isEmpty
                                ? null
                                : () =>
                                    setState(() => _dimensions.removeLast()),
                          ),
                          IconButton(
                            tooltip: 'Borrar todas las cotas',
                            icon: const Icon(Icons.delete_sweep, size: 20),
                            onPressed: _dimensions.isEmpty
                                ? null
                                : () => setState(() {
                                      _dimensions.clear();
                                      _cancelCurrentDimStep();
                                    }),
                          ),
                          IconButton(
                            tooltip: 'Ajustes de unidades y escala',
                            icon: const Icon(Icons.settings, size: 20),
                            onPressed: _openDimensionSettings,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              _dimInstructionBanner,
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.tealAccent),
                            ),
                          ),
                          if (_dimStep > 0)
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: _cancelCurrentDimStep,
                              child: const Text('Cancelar trazo',
                                  style: TextStyle(fontSize: 11)),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_isLoading)
            Container(
              color: Colors.black87,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: Colors.tealAccent),
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        _loadingLabel,
                        textAlign: TextAlign.center,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          color: const Color(0xFF161B22),
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _BottomAction(
                icon: Icons.straighten,
                label: 'Acotar',
                active: _isDimensionMode,
                onTap: () {
                  setState(() {
                    _isDimensionMode = !_isDimensionMode;
                    if (!_isDimensionMode) {
                      _cancelCurrentDimStep();
                    }
                  });
                },
                onLongPress: _openDimensionSettings,
              ),
              _BottomAction(
                icon: Icons.palette_outlined,
                label: 'Fondo',
                onTap: _openBackgroundPicker,
              ),
              _BottomAction(
                icon: Icons.line_weight,
                label: _showLineweights ? 'LWT: ON' : 'LWT: OFF',
                active: _showLineweights,
                onTap: () =>
                    setState(() => _showLineweights = !_showLineweights),
                onLongPress: _openLineweightSettings,
              ),
              _BottomAction(
                icon: Icons.tune,
                label: 'Plumillas',
                onTap: _openLineweightSettings,
              ),
              _BottomAction(
                icon: Icons.layers_outlined,
                label: 'Capas',
                onTap: _openLayersSheet,
              ),
              _BottomAction(
                icon: Icons.fit_screen,
                label: 'Encuadrar',
                onTap: _zoomExtents,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool active;

  const _BottomAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? Colors.tealAccent : Colors.white;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 21),
            const SizedBox(height: 3),
            Text(label, style: TextStyle(color: color, fontSize: 10.5)),
          ],
        ),
      ),
    );
  }
}
