import 'dart:convert';
import 'dart:io';

class RecentPlanEntry {
  final String id;
  final String name;
  final String storedPath;
  final int sizeBytes;
  final DateTime openedAt;

  const RecentPlanEntry({
    required this.id,
    required this.name,
    required this.storedPath,
    required this.sizeBytes,
    required this.openedAt,
  });

  String get extensionLabel {
    final lower = name.toLowerCase();
    if (lower.endsWith('.dxf')) return 'DXF';
    return 'DWG';
  }

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String get formattedDate {
    final now = DateTime.now();
    final sameDay = now.year == openedAt.year &&
        now.month == openedAt.month &&
        now.day == openedAt.day;
    final hh = openedAt.hour.toString().padLeft(2, '0');
    final mm = openedAt.minute.toString().padLeft(2, '0');
    if (sameDay) {
      return 'Hoy $hh:$mm';
    }
    final dd = openedAt.day.toString().padLeft(2, '0');
    final mo = openedAt.month.toString().padLeft(2, '0');
    return '$dd/$mo $hh:$mm';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'storedPath': storedPath,
        'sizeBytes': sizeBytes,
        'openedAt': openedAt.toIso8601String(),
      };

  factory RecentPlanEntry.fromJson(Map<String, dynamic> json) {
    return RecentPlanEntry(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Plano.dwg',
      storedPath: json['storedPath']?.toString() ?? '',
      sizeBytes: (json['sizeBytes'] is int)
          ? json['sizeBytes'] as int
          : int.tryParse(json['sizeBytes']?.toString() ?? '0') ?? 0,
      openedAt: DateTime.tryParse(json['openedAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

/// Administra el historial persistente de los últimos 10 planos abiertos (incluso desde WhatsApp).
/// Guarda copias internas en el almacenamiento propio de la app sin requerir paquetes externos.
class RecentPlansManager {
  static const int maxEntries = 10;
  static const String _folderName = 'recientes_chavin';
  static const String _indexFileName = 'recientes_index.json';

  static Future<Directory> _getStorageDir() async {
    try {
      final parent = Directory.systemTemp.parent;
      final filesDir = Directory('${parent.path}${Platform.pathSeparator}files');
      final target = Directory(
        '${filesDir.path}${Platform.pathSeparator}$_folderName',
      );
      if (!await target.exists()) {
        await target.create(recursive: true);
      }
      return target;
    } catch (_) {
      final fallback = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}$_folderName',
      );
      if (!await fallback.exists()) {
        await fallback.create(recursive: true);
      }
      return fallback;
    }
  }

  static Future<File> _getIndexFile() async {
    final dir = await _getStorageDir();
    return File('${dir.path}${Platform.pathSeparator}$_indexFileName');
  }

  static Future<List<RecentPlanEntry>> loadAll() async {
    try {
      final indexFile = await _getIndexFile();
      if (!await indexFile.exists()) return [];
      final raw = await indexFile.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];

      final valid = <RecentPlanEntry>[];
      for (final item in decoded) {
        if (item is Map) {
          final entry =
              RecentPlanEntry.fromJson(Map<String, dynamic>.from(item));
          if (entry.storedPath.isNotEmpty &&
              await File(entry.storedPath).exists()) {
            valid.add(entry);
          }
        }
      }
      valid.sort((a, b) => b.openedAt.compareTo(a.openedAt));
      return valid;
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveIndex(List<RecentPlanEntry> entries) async {
    try {
      final indexFile = await _getIndexFile();
      final encoded = jsonEncode(entries.map((e) => e.toJson()).toList());
      await indexFile.writeAsString(encoded);
    } catch (_) {}
  }

  /// Registra o actualiza un plano en el historial, guardando una copia local segura.
  static Future<List<RecentPlanEntry>> recordOpenedPlan({
    required String sourcePath,
    required String fileName,
  }) async {
    try {
      final srcFile = File(sourcePath);
      if (!await srcFile.exists()) return await loadAll();

      final dir = await _getStorageDir();
      final entries = await loadAll();
      final int sizeBytes = await srcFile.length();

      // Si ya existe en el historial (mismo nombre y tamaño o misma ruta), lo subimos al inicio
      final existingIdx = entries.indexWhere(
        (e) =>
            e.storedPath == sourcePath ||
            (e.name.toLowerCase() == fileName.toLowerCase() &&
                e.sizeBytes == sizeBytes),
      );

      String finalStoredPath;
      String entryId;

      if (existingIdx >= 0 &&
          await File(entries[existingIdx].storedPath).exists()) {
        final existing = entries.removeAt(existingIdx);
        finalStoredPath = existing.storedPath;
        entryId = existing.id;
      } else {
        entryId = DateTime.now().millisecondsSinceEpoch.toString();
        final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_');
        finalStoredPath =
            '${dir.path}${Platform.pathSeparator}${entryId}_$safeName';
        await srcFile.copy(finalStoredPath);
      }

      entries.insert(
        0,
        RecentPlanEntry(
          id: entryId,
          name: fileName,
          storedPath: finalStoredPath,
          sizeBytes: sizeBytes,
          openedAt: DateTime.now(),
        ),
      );

      // Mantener solo los últimos [maxEntries] planos y borrar los más antiguos del disco
      while (entries.length > maxEntries) {
        final removed = entries.removeLast();
        try {
          final f = File(removed.storedPath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }

      await _saveIndex(entries);
      return entries;
    } catch (_) {
      return await loadAll();
    }
  }

  static Future<List<RecentPlanEntry>> removeEntry(String id) async {
    final entries = await loadAll();
    final idx = entries.indexWhere((e) => e.id == id);
    if (idx >= 0) {
      final removed = entries.removeAt(idx);
      try {
        final f = File(removed.storedPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
      await _saveIndex(entries);
    }
    return entries;
  }

  static Future<void> clearAll() async {
    final entries = await loadAll();
    for (final e in entries) {
      try {
        final f = File(e.storedPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    await _saveIndex([]);
  }
}
