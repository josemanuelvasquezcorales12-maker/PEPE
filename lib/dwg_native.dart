import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';

typedef _ConvertDwgC = Int32 Function(Pointer<Utf8> dwgPath, Pointer<Utf8> dxfPath);
typedef _ConvertDwgDart = int Function(Pointer<Utf8> dwgPath, Pointer<Utf8> dxfPath);

class DwgNativeBridge {
  static Future<String> decodeDwgToTempDxf(String dwgFilePath) async {
    final tempDir = await getTemporaryDirectory();
    final outDxfPath =
        '${tempDir.path}/decoded_${DateTime.now().millisecondsSinceEpoch}.dxf';

    final int resultCode = await Isolate.run(() {
      final DynamicLibrary lib = Platform.isAndroid
          ? DynamicLibrary.open('libdwg_bridge.so')
          : DynamicLibrary.process();

      final convertFn =
          lib.lookupFunction<_ConvertDwgC, _ConvertDwgDart>('convert_dwg_to_dxf');

      final dwgPtr = dwgFilePath.toNativeUtf8();
      final dxfPtr = outDxfPath.toNativeUtf8();
      try {
        return convertFn(dwgPtr, dxfPtr);
      } finally {
        calloc.free(dwgPtr);
        calloc.free(dxfPtr);
      }
    });

    if (resultCode != 0) {
      throw Exception('Error nativo LibreDWG (código $resultCode) al leer el archivo .dwg');
    }

    final dxfFile = File(outDxfPath);
    if (!await dxfFile.exists() || await dxfFile.length() == 0) {
      throw Exception('No se pudo extraer geometría válida del archivo .dwg');
    }

    return outDxfPath;
  }
}
