import 'dart:async';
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
import 'recent_plans.dart';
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
        scaffoldBackgroundColor: const Color(0xFF0D1117),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF12171F),
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Color(0xFF161B22),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
        ),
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
  CadGpuSnapshot? _gpuSnapshot;
  bool _isInteracting = false;
  Timer? _snapshotDebounce;
  int _snapshotTicket = 0;

  // Historial de planos recientes
  List<RecentPlanEntry> _recentPlans = [];

  bool _isLoading = false;
  String _loadingLabel = '';
  bool _isFullscreen = false;

  // Color de fondo (por defecto Negro AutoCAD clásico)
  Color _backgroundColor = const Color(0xFF000000);

  // Color único global para TODOS los textos (null = color original del plano)
  Color? _overrideTextColor;

  // Estado de grosores (por defecto OFF = mínimo uniforme para todo el plano y bloques)
  bool _showLineweights = false;
  bool _useCtbMode = false;
  double _lineweightScale = 1.0;

  // Tabla CTB editable por color ACI (mm)
  final Map<int, double> _ctbWeights = {
    1: 0.13,
    2: 0.20,
    3: 0.25,
    4: 0.35,
    5: 0.50,
    6: 0.70,
    7: 0.30,
    8: 0.15,
    9: 0.18,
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
  int _dimStep = 0;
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
    _loadRecentPlans();
    _setupExternalFileReceiver();
  }

  @override
  void dispose() {
    _snapshotDebounce?.cancel();
    _gpuSnapshot?.dispose();
    super.dispose();
  }

  Future<void> _loadRecentPlans() async {
    final list = await RecentPlansManager.loadAll();
    if (!mounted) return;
    setState(() {
      _recentPlans = list;
    });
  }

  /// Regenera la textura GPU nítida para la vista actual (con debounce opcional para gestos)
  void _scheduleGpuRefresh({bool immediate = false}) {
    _snapshotDebounce?.cancel();
    if (immediate) {
      _rebuildGpuSnapshot();
    } else {
      _snapshotDebounce = Timer(const Duration(milliseconds: 90), () {
        _rebuildGpuSnapshot();
      });
    }
  }

  Future<void> _rebuildGpuSnapshot() async {
    if (!mounted || _viewportSize.isEmpty) return;
    final int ticket = ++_snapshotTicket;
    final double dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.5;

    final snap = await CadBatchRenderer.renderSnapshot(
      viewportSize: _viewportSize,
      pixelRatio: dpr,
      document: _doc,
      backgroundColor: _backgroundColor,
      overrideTextColor: _overrideTextColor,
      showLineweights: _showLineweights,
      useCtbMode: _useCtbMode,
      ctbLineweights: _ctbWeights,
      lineweightScale: _lineweightScale,
      pan: _pan,
      zoom: _zoom,
    );

    if (!mounted || ticket != _snapshotTicket) {
      snap?.dispose();
      return;
    }

    final old = _gpuSnapshot;
    setState(() {
      _gpuSnapshot = snap;
    });
    old?.dispose();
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
    _scheduleGpuRefresh(immediate: true);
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
      if (!await srcFile.exists()) {
        throw Exception('El archivo ya no existe en el dispositivo.');
      }
      final int sizeBytes = await srcFile.length();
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
        _loadingLabel = 'Paso 2/2: Procesando capas, bloques y textos...';
      });

      await Future.delayed(const Duration(milliseconds: 40));

      final parsed = await DxfParser.parseFileInBackground(
        targetDxfPath,
        fileName: name,
      );

      // Guardar en historial de recientes ANTES de limpiar el archivo temporal de WhatsApp
      final updatedRecents = await RecentPlansManager.recordOpenedPlan(
        sourcePath: selectedPath,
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
      final oldSnap = _gpuSnapshot;
      setState(() {
        _doc = parsed;
        _recentPlans = updatedRecents;
        _gpuSnapshot = null;
        _dimensions.clear();
        _showLineweights = false;
        _cancelCurrentDimStep();
        _isLoading = false;
      });
      oldSnap?.dispose();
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

  Widget _buildSheetHandle() {
    return Center(
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        width: 40,
        height: 4,
        decoration: BoxDecoration(
          color: Colors.white24,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }

  void _openRecentPlansSheet() async {
    await _loadRecentPlans();
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.58,
          maxChildSize: 0.88,
          minChildSize: 0.35,
          builder: (_, scrollCtrl) => Column(
            children: [
              const SizedBox(height: 10),
              _buildSheetHandle(),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 12, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Planos Recientes (${_recentPlans.length}/${RecentPlansManager.maxEntries})',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Text(
                          'Se guardan automáticamente al abrir desde WhatsApp o carpetas',
                          style: TextStyle(fontSize: 11.5, color: Colors.white60),
                        ),
                      ],
                    ),
                    if (_recentPlans.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          await RecentPlansManager.clearAll();
                          setState(() => _recentPlans = []);
                          setModalState(() {});
                        },
                        child: const Text(
                          'Limpiar',
                          style: TextStyle(color: Colors.redAccent),
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: _recentPlans.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.history,
                                size: 44,
                                color: Colors.white24,
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Aún no hay planos recientes',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Cada archivo .dwg o .dxf que abras quedará guardado aquí para volver a abrirlo con un toque.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.white60,
                                ),
                              ),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  _openCadFile();
                                },
                                icon: const Icon(Icons.folder_open, size: 18),
                                label: const Text('Abrir un plano ahora'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        controller: scrollCtrl,
                        itemCount: _recentPlans.length,
                        separatorBuilder: (_, __) =>
                            const Divider(height: 1, indent: 68),
                        itemBuilder: (_, idx) {
                          final entry = _recentPlans[idx];
                          final isCurrent = _doc.fileName == entry.name;
                          return ListTile(
                            leading: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? Colors.tealAccent.withOpacity(0.18)
                                    : const Color(0xFF212832),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isCurrent
                                      ? Colors.tealAccent
                                      : Colors.white12,
                                ),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                entry.extensionLabel,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: isCurrent
                                      ? Colors.tealAccent
                                      : Colors.white70,
                                ),
                              ),
                            ),
                            title: Text(
                              entry.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: isCurrent
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isCurrent
                                    ? Colors.tealAccent
                                    : Colors.white,
                              ),
                            ),
                            subtitle: Text(
                              '${entry.formattedSize} · ${entry.formattedDate}${isCurrent ? " · Abierto" : ""}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Colors.white60,
                              ),
                            ),
                            trailing: IconButton(
                              tooltip: 'Quitar del historial',
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 20,
                                color: Colors.white54,
                              ),
                              onPressed: () async {
                                final updated =
                                    await RecentPlansManager.removeEntry(
                                        entry.id);
                                setState(() => _recentPlans = updated);
                                setModalState(() {});
                              },
                            ),
                            onTap: _isLoading
                                ? null
                                : () {
                                    Navigator.pop(ctx);
                                    _loadCadFromPath(
                                      entry.storedPath,
                                      entry.name,
                                      deleteSourceAfter: false,
                                    );
                                  },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openTextColorPicker() {
    final presets = <MapEntry<String, Color>>[
      const MapEntry('Rojo', Color(0xFFFF1744)),
      const MapEntry('Negro', Color(0xFF000000)),
      const MapEntry('Azul', Color(0xFF2979FF)),
      const MapEntry('Blanco', Color(0xFFFFFFFF)),
      const MapEntry('Verde', Color(0xFF00E676)),
      const MapEntry('Amarillo', Color(0xFFFFEA00)),
      const MapEntry('Cian', Color(0xFF00E5FF)),
      const MapEntry('Magenta', Color(0xFFE040FB)),
      const MapEntry('Naranja', Color(0xFFFF9100)),
    ];

    int r = (_overrideTextColor ?? const Color(0xFFFF1744)).red;
    int g = (_overrideTextColor ?? const Color(0xFFFF1744)).green;
    int b = (_overrideTextColor ?? const Color(0xFFFF1744)).blue;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSheetHandle(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Color de Textos del Plano',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  if (_overrideTextColor != null)
                    TextButton.icon(
                      icon: const Icon(Icons.restore, size: 17),
                      label: const Text('Original'),
                      onPressed: () {
                        setState(() => _overrideTextColor = null);
                        setModalState(() {});
                        _scheduleGpuRefresh(immediate: true);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Cambia automáticamente todos los textos existentes (sueltos, MTEXT, cotas, atributos y dentro de bloques).',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      setState(() => _overrideTextColor = null);
                      setModalState(() {});
                      _scheduleGpuRefresh(immediate: true);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF263238),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _overrideTextColor == null
                              ? Colors.tealAccent
                              : Colors.white24,
                          width: _overrideTextColor == null ? 2.2 : 1.0,
                        ),
                      ),
                      child: const Text(
                        'Original del plano',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                  ...presets.map((p) {
                    final selected = _overrideTextColor != null &&
                        _overrideTextColor!.value == p.value.value;
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        setState(() => _overrideTextColor = p.value);
                        setModalState(() {
                          r = p.value.red;
                          g = p.value.green;
                          b = p.value.blue;
                        });
                        _scheduleGpuRefresh(immediate: true);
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
                                : Colors.white24,
                            width: selected ? 2.4 : 1.0,
                          ),
                        ),
                        child: Text(
                          p.key,
                          style: TextStyle(
                            color: p.value.computeLuminance() > 0.45
                                ? Colors.black
                                : Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Text('Color personalizado (RGB)',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 10),
                  if (_overrideTextColor != null)
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: _overrideTextColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white54),
                      ),
                    ),
                ],
              ),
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
                        setState(() => _overrideTextColor = c);
                        setModalState(() {});
                        _scheduleGpuRefresh();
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
                        setState(() => _overrideTextColor = c);
                        setModalState(() {});
                        _scheduleGpuRefresh();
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
                        setState(() => _overrideTextColor = c);
                        setModalState(() {});
                        _scheduleGpuRefresh();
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
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSheetHandle(),
              const Text(
                'Ajustes de Acotado Lineal',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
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
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSheetHandle(),
              const Text(
                'Color de Fondo del Plano',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              const Text(
                'Las líneas blancas/negras (Color 7) se invierten automáticamente para mantener el contraste.',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: presets.map((p) {
                  final selected = _backgroundColor.value == p.value.value;
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      setState(() => _backgroundColor = p.value);
                      setModalState(() {
                        r = p.value.red;
                        g = p.value.green;
                        b = p.value.blue;
                      });
                      _scheduleGpuRefresh(immediate: true);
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
                              : Colors.white24,
                          width: selected ? 2.4 : 1.0,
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
              const SizedBox(height: 16),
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
                        _scheduleGpuRefresh();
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
                        _scheduleGpuRefresh();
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
                        _scheduleGpuRefresh();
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
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              _buildSheetHandle(),
              const Text(
                'Control de Grosores AutoCAD (LWT / CTB)',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              const Text(
                'Todos los planos abren con grosor mínimo uniforme. Activa LWT para mostrar grosores proporcionales en líneas y bloques.',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Activar Grosores (LWT)'),
                subtitle: const Text('OFF = mínimo uniforme (1 px) en todo el plano'),
                value: _showLineweights,
                onChanged: (v) {
                  setState(() => _showLineweights = v);
                  setModalState(() {});
                  _scheduleGpuRefresh(immediate: true);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                    'Escala de grosor en pantalla: ${_lineweightScale.toStringAsFixed(1)}x'),
                subtitle: Slider(
                  value: _lineweightScale,
                  min: 0.5,
                  max: 3.5,
                  divisions: 12,
                  onChanged: (v) {
                    setState(() {
                      _lineweightScale = v;
                      if (!_showLineweights) _showLineweights = true;
                    });
                    setModalState(() {});
                    _scheduleGpuRefresh();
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
                  _scheduleGpuRefresh(immediate: true);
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
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 11,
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
                          _scheduleGpuRefresh(immediate: true);
                        }
                      },
                    ),
                  );
                }),
              ] else
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Los bloques respetan la misma escala de grosor que el resto del plano sin deformarse.',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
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
            const SizedBox(height: 10),
            _buildSheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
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
                      _scheduleGpuRefresh(immediate: true);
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
                        _scheduleGpuRefresh(immediate: true);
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
      appBar: _isFullscreen
          ? null
          : AppBar(
              toolbarHeight: 54,
              titleSpacing: 14,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _doc.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    'Lector para Chavín · GPU · ${_doc.entities.length} obj · ${_showLineweights ? (_useCtbMode ? "CTB ${_lineweightScale.toStringAsFixed(1)}x" : "LWT ${_lineweightScale.toStringAsFixed(1)}x") : "Grosor mínimo"}',
                    style: const TextStyle(fontSize: 11, color: Colors.white60),
                  ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: 'Planos recientes',
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      const Icon(Icons.history, size: 22),
                      if (_recentPlans.isNotEmpty)
                        Positioned(
                          right: -4,
                          top: -3,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.tealAccent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${_recentPlans.length}',
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  onPressed: _isLoading ? null : _openRecentPlansSheet,
                ),
                IconButton(
                  tooltip: 'Pantalla completa',
                  icon: const Icon(Icons.fullscreen, size: 22),
                  onPressed: () {
                    setState(() => _isFullscreen = true);
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _scheduleGpuRefresh(immediate: true),
                    );
                  },
                ),
                IconButton(
                  tooltip: 'Abrir archivo DWG o DXF',
                  icon: const Icon(Icons.folder_open, size: 21),
                  onPressed: _isLoading ? null : _openCadFile,
                ),
              ],
            ),
      body: Stack(
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final newSize = Size(constraints.maxWidth, constraints.maxHeight);
              final bool sizeChanged = newSize != _viewportSize;
              _viewportSize = newSize;

              if (!_initialFitDone && !_viewportSize.isEmpty) {
                _initialFitDone = true;
                WidgetsBinding.instance
                    .addPostFrameCallback((_) => _zoomExtents());
              } else if (sizeChanged && !_viewportSize.isEmpty) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _scheduleGpuRefresh(immediate: true),
                );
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
                  _snapshotDebounce?.cancel();
                  setState(() => _isInteracting = true);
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
                    return;
                  }
                  setState(() => _isInteracting = false);
                  _scheduleGpuRefresh();
                },
                child: CustomPaint(
                  size: _viewportSize,
                  painter: CadPainter(
                    document: _doc,
                    gpuSnapshot: _gpuSnapshot,
                    isInteracting: _isInteracting,
                    backgroundColor: _backgroundColor,
                    overrideTextColor: _overrideTextColor,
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
          if (!_isDimensionMode &&
              !_isFullscreen &&
              (_overrideTextColor != null || _showLineweights))
            Positioned(
              top: 10,
              left: 10,
              child: Wrap(
                spacing: 6,
                children: [
                  if (_overrideTextColor != null)
                    _StatusPill(
                      label: 'Texto unificado',
                      dotColor: _overrideTextColor!,
                      onTap: _openTextColorPicker,
                      onClear: () {
                        setState(() => _overrideTextColor = null);
                        _scheduleGpuRefresh(immediate: true);
                      },
                    ),
                  if (_showLineweights)
                    _StatusPill(
                      label: _useCtbMode
                          ? 'CTB ${_lineweightScale.toStringAsFixed(1)}x'
                          : 'LWT ${_lineweightScale.toStringAsFixed(1)}x',
                      dotColor: Colors.tealAccent,
                      onTap: _openLineweightSettings,
                      onClear: () {
                        setState(() => _showLineweights = false);
                        _scheduleGpuRefresh(immediate: true);
                      },
                    ),
                ],
              ),
            ),
          if (_isFullscreen)
            Positioned(
              top: MediaQuery.of(context).padding.top + 10,
              right: 12,
              child: Material(
                color: const Color(0xFF161B22).withOpacity(0.88),
                borderRadius: BorderRadius.circular(24),
                elevation: 4,
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: () {
                    setState(() => _isFullscreen = false);
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _scheduleGpuRefresh(immediate: true),
                    );
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.fullscreen_exit,
                            size: 18, color: Colors.tealAccent),
                        SizedBox(width: 5),
                        Text('Mostrar menú',
                            style:
                                TextStyle(fontSize: 12, color: Colors.white)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (_isDimensionMode)
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF161B22).withOpacity(0.95),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white12),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
                              : () => setState(() => _dimensions.removeLast()),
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
          if (_isLoading)
            Container(
              color: Colors.black87,
              child: Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 28),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
                  decoration: BoxDecoration(
                    color: const Color(0xFF161B22),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(
                          color: Colors.tealAccent),
                      const SizedBox(height: 16),
                      Text(
                        _loadingLabel,
                        textAlign: TextAlign.center,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13.5),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: _isFullscreen
          ? null
          : SafeArea(
              child: Container(
                decoration: const BoxDecoration(
                  color: Color(0xFF12171F),
                  border: Border(top: BorderSide(color: Colors.white12)),
                ),
                padding:
                    const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: MediaQuery.of(context).size.width - 12,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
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
                          icon: Icons.text_fields,
                          label: 'Texto',
                          active: _overrideTextColor != null,
                          badgeColor: _overrideTextColor,
                          onTap: _openTextColorPicker,
                        ),
                        _BottomAction(
                          icon: Icons.line_weight,
                          label: _showLineweights ? 'LWT: ON' : 'LWT: OFF',
                          active: _showLineweights,
                          onTap: () {
                            setState(
                                () => _showLineweights = !_showLineweights);
                            _scheduleGpuRefresh(immediate: true);
                          },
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
              ),
            ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color dotColor;
  final VoidCallback onTap;
  final VoidCallback onClear;

  const _StatusPill({
    required this.label,
    required this.dotColor,
    required this.onTap,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF161B22).withOpacity(0.90),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(20),
              ),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white54, width: 0.8),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style:
                          const TextStyle(fontSize: 11, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
            InkWell(
              borderRadius: const BorderRadius.horizontal(
                right: Radius.circular(20),
              ),
              onTap: onClear,
              child: const Padding(
                padding: EdgeInsets.fromLTRB(4, 5, 8, 5),
                child: Icon(Icons.close, size: 13, color: Colors.white60),
              ),
            ),
          ],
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
  final Color? badgeColor;

  const _BottomAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
    this.badgeColor,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? Colors.tealAccent : Colors.white.withOpacity(0.88);
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: active ? Colors.tealAccent.withOpacity(0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon, color: color, size: 20),
                if (badgeColor != null)
                  Positioned(
                    right: -4,
                    top: -2,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: badgeColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.2),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
