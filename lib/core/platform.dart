// Связь с Windows: отпечаток компьютера, защита пароля (DPAPI) и открытие файлов.
// На macOS (для разработки) — простые заменители, чтобы программу можно было запускать и проверять.
// Перенесено из программы «Заправка А-Групп» (gsm_app).
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

class _Win {
  _Win._();

  static final _Win i = _Win._();

  late final _kernel32 = DynamicLibrary.open('kernel32.dll');
  late final _advapi32 = DynamicLibrary.open('advapi32.dll');
  late final _crypt32 = DynamicLibrary.open('crypt32.dll');

  late final cryptProtectData = _crypt32.lookupFunction<
      Int32 Function(Pointer<_DataBlob>, Pointer<Utf16>, Pointer<_DataBlob>, Pointer, Pointer, Uint32, Pointer<_DataBlob>),
      int Function(Pointer<_DataBlob>, Pointer<Utf16>, Pointer<_DataBlob>, Pointer, Pointer, int,
          Pointer<_DataBlob>)>('CryptProtectData');

  late final cryptUnprotectData = _crypt32.lookupFunction<
      Int32 Function(
          Pointer<_DataBlob>, Pointer<Pointer<Utf16>>, Pointer<_DataBlob>, Pointer, Pointer, Uint32, Pointer<_DataBlob>),
      int Function(Pointer<_DataBlob>, Pointer<Pointer<Utf16>>, Pointer<_DataBlob>, Pointer, Pointer, int,
          Pointer<_DataBlob>)>('CryptUnprotectData');

  late final localFree =
      _kernel32.lookupFunction<Pointer Function(Pointer), Pointer Function(Pointer)>('LocalFree');

  late final getLastError = _kernel32.lookupFunction<Uint32 Function(), int Function()>('GetLastError');

  late final regGetValue = _advapi32.lookupFunction<
      Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer, Pointer<Uint32>),
      int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer, Pointer<Uint32>)>('RegGetValueW');

  late final getVolumeInformation = _kernel32.lookupFunction<
      Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>,
          Pointer<Utf16>, Uint32),
      int Function(Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>,
          Pointer<Utf16>, int)>('GetVolumeInformationW');
}

// HKEY_LOCAL_MACHINE = (HKEY)(ULONG_PTR)(LONG)0x80000002 — на 64-битной Windows со знаком.
const _hkeyLocalMachine = -2147483646;
const _rrfRtRegSz = 0x00000002;
const _rrfSubkeyWow6464Key = 0x00010000;
const _cryptprotectUiForbidden = 0x1;

/// SHA-256 (hex) от «MachineGuid|серийный номер тома системного диска». Уходит на сервер в заголовке
/// X-Machine-Id: по нему в журнале сайта видно, с какого компьютера выдан ПЛ.
Future<String> machineId() async {
  final source = Platform.isWindows ? _windowsMachineSource() : await _otherMachineSource();
  return sha256.convert(utf8.encode(source)).toString();
}

String _windowsMachineSource() => '${_machineGuid()}|${_systemVolumeSerial()}';

String _machineGuid() {
  final w = _Win.i;
  return using((arena) {
    final size = arena<Uint32>()..value = 256 * 2;
    final buf = arena.allocate<Uint16>(256 * 2).cast<Utf16>();
    final rc = w.regGetValue(_hkeyLocalMachine, r'SOFTWARE\Microsoft\Cryptography'.toNativeUtf16(allocator: arena),
        'MachineGuid'.toNativeUtf16(allocator: arena), _rrfRtRegSz | _rrfSubkeyWow6464Key, nullptr, buf.cast(), size);
    if (rc != 0) throw PlatformFailure('Не удалось прочитать MachineGuid (код $rc).');
    return buf.toDartString().trim().toLowerCase();
  });
}

String _systemVolumeSerial() {
  final w = _Win.i;
  final drive = (Platform.environment['SystemDrive'] ?? 'C:').replaceAll(r'\', '');
  return using((arena) {
    final serial = arena<Uint32>();
    final ok = w.getVolumeInformation('$drive\\'.toNativeUtf16(allocator: arena), nullptr, 0, serial, nullptr, nullptr,
        nullptr, 0);
    if (ok == 0) throw PlatformFailure('Не удалось прочитать серийный номер диска $drive (код ${w.getLastError()}).');
    return serial.value.toRadixString(16).toUpperCase().padLeft(8, '0');
  });
}

Future<String> _otherMachineSource() async {
  if (Platform.isMacOS) {
    try {
      final r = await Process.run('/usr/sbin/ioreg', ['-rd1', '-c', 'IOPlatformExpertDevice']);
      final m = RegExp(r'"IOPlatformUUID" = "([^"]+)"').firstMatch('${r.stdout}');
      if (m != null) return 'mac|${m.group(1)}';
    } catch (_) {
      // В песочнице macOS запуск может быть запрещён — ниже запасной вариант.
    }
  }
  final f = File('/etc/machine-id');
  if (f.existsSync()) return 'linux|${f.readAsStringSync().trim()}';
  return 'host|${Platform.localHostname}';
}

String machineName() => Platform.localHostname;

/// Шифрует секрет средствами Windows (DPAPI, область текущего пользователя): расшифровать
/// его можно только на этом ПК под этим пользователем. Результат — base64.
String protectSecret(String plain) {
  if (!Platform.isWindows) return 'plain:${base64Encode(utf8.encode(plain))}';
  final bytes = utf8.encode(plain);
  return using((arena) {
    final input = arena<_DataBlob>();
    final data = arena<Uint8>(bytes.length);
    data.asTypedList(bytes.length).setAll(0, bytes);
    input.ref
      ..cbData = bytes.length
      ..pbData = data;
    final out = arena<_DataBlob>();
    final w = _Win.i;
    final ok = w.cryptProtectData(input, 'agroup-post'.toNativeUtf16(allocator: arena), nullptr, nullptr, nullptr,
        _cryptprotectUiForbidden, out);
    if (ok == 0) throw PlatformFailure('Не удалось защитить пароль (DPAPI, код ${w.getLastError()}).');
    try {
      return 'dpapi:${base64Encode(Uint8List.fromList(out.ref.pbData.asTypedList(out.ref.cbData)))}';
    } finally {
      w.localFree(out.ref.pbData);
    }
  });
}

String? unprotectSecret(String? stored) {
  if (stored == null || stored.isEmpty) return null;
  if (stored.startsWith('plain:')) return utf8.decode(base64Decode(stored.substring(6)));
  if (!stored.startsWith('dpapi:') || !Platform.isWindows) return null;
  final bytes = base64Decode(stored.substring(6));
  return using((arena) {
    final input = arena<_DataBlob>();
    final data = arena<Uint8>(bytes.length);
    data.asTypedList(bytes.length).setAll(0, bytes);
    input.ref
      ..cbData = bytes.length
      ..pbData = data;
    final out = arena<_DataBlob>();
    final w = _Win.i;
    final ok = w.cryptUnprotectData(input, nullptr, nullptr, nullptr, nullptr, _cryptprotectUiForbidden, out);
    if (ok == 0) return null;
    try {
      return utf8.decode(out.ref.pbData.asTypedList(out.ref.cbData));
    } finally {
      w.localFree(out.ref.pbData);
    }
  });
}

/// Открыть файл программой по умолчанию (путевой лист — в Excel).
Future<void> openFile(String path) async {
  try {
    if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', path], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.start('open', [path], mode: ProcessStartMode.detached);
    } else {
      await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
    }
  } catch (e) {
    throw PlatformFailure('Не удалось открыть файл: $path');
  }
}

/// Открыть папку в проводнике.
Future<void> openFolder(String path) => openFile(path);

class PlatformFailure implements Exception {
  PlatformFailure(this.message);

  final String message;

  @override
  String toString() => message;
}
