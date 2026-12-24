import 'dart:ffi';

import 'package:ffi/ffi.dart';

final class _Rect extends Struct {
  @Double()
  external double x;
  @Double()
  external double y;
  @Double()
  external double width;
  @Double()
  external double height;
}

typedef _Id = Pointer<Void>;

_Id _activity = nullptr;

/// A Mac slows down an app that is covered by another window. The video of that window comes from here, though.
void keepMacAwake(bool awake) {
  if (awake == (_activity != nullptr)) return;
  final lib = DynamicLibrary.process();
  final getClass = lib.lookupFunction<_Id Function(Pointer<Utf8>), _Id Function(Pointer<Utf8>)>('objc_getClass');
  final selector = lib.lookupFunction<_Id Function(Pointer<Utf8>), _Id Function(Pointer<Utf8>)>('sel_registerName');
  final send = lib.lookupFunction<_Id Function(_Id, _Id), _Id Function(_Id, _Id)>('objc_msgSend');
  final sendId = lib.lookupFunction<_Id Function(_Id, _Id, _Id), _Id Function(_Id, _Id, _Id)>('objc_msgSend');
  final begin = lib.lookupFunction<_Id Function(_Id, _Id, Uint64, _Id), _Id Function(_Id, _Id, int, _Id)>(
    'objc_msgSend',
  );
  using((memory) {
    _Id named(String name) => selector(name.toNativeUtf8(allocator: memory));
    _Id type(String name) => getClass(name.toNativeUtf8(allocator: memory));
    final process = send(type('NSProcessInfo'), named('processInfo'));
    if (awake) {
      final reason = sendId(
        type('NSString'),
        named('stringWithUTF8String:'),
        'Playing a channel'.toNativeUtf8(allocator: memory).cast(),
      );
      const userInitiated = 0x00EFFFFF; // NSActivityUserInitiatedAllowingIdleSystemSleep
      _activity = send(
        begin(process, named('beginActivityWithOptions:reason:'), userInitiated, reason),
        named('retain'),
      );
    } else {
      sendId(process, named('endActivity:'), _activity);
      send(_activity, named('release'));
      _activity = nullptr;
    }
  });
}

/// Where the app's window is on a Mac, counted from the top left of the main screen like browsers do, and whether
/// it fills the screen. Null when it can't be told.
({int x, int y, int width, int height, bool full})? macWindow() {
  final lib = DynamicLibrary.process();
  final getClass = lib.lookupFunction<_Id Function(Pointer<Utf8>), _Id Function(Pointer<Utf8>)>('objc_getClass');
  final selector = lib.lookupFunction<_Id Function(Pointer<Utf8>), _Id Function(Pointer<Utf8>)>('sel_registerName');
  final send = lib.lookupFunction<_Id Function(_Id, _Id), _Id Function(_Id, _Id)>('objc_msgSend');
  final sendInt = lib.lookupFunction<UnsignedLong Function(_Id, _Id), int Function(_Id, _Id)>('objc_msgSend');
  return using((memory) {
    _Id named(String name) => selector(name.toNativeUtf8(allocator: memory));
    _Id type(String name) => getClass(name.toNativeUtf8(allocator: memory));
    _Rect frame(_Id of) {
      if (Abi.current() == Abi.macosArm64) {
        return lib.lookupFunction<_Rect Function(_Id, _Id), _Rect Function(_Id, _Id)>('objc_msgSend')(
          of,
          named('frame'),
        );
      }
      // Intel hands large answers over through memory.
      final rect = memory<_Rect>();
      lib.lookupFunction<Void Function(Pointer<_Rect>, _Id, _Id), void Function(Pointer<_Rect>, _Id, _Id)>(
        'objc_msgSend_stret',
      )(rect, of, named('frame'));
      return rect.ref;
    }

    // Windows may only be asked on the main thread, where Flutter runs Dart too.
    if (sendInt(type('NSThread'), named('isMainThread')) & 0xff == 0) return null;
    final app = send(type('NSApplication'), named('sharedApplication'));
    var window = send(app, named('mainWindow'));
    if (window == nullptr) window = send(send(app, named('windows')), named('firstObject'));
    final screen = send(send(type('NSScreen'), named('screens')), named('firstObject'));
    if (window == nullptr || screen == nullptr) return null;
    final at = frame(window);
    return (
      x: at.x.round(),
      y: (frame(screen).height - at.y - at.height).round(),
      width: at.width.round(),
      height: at.height.round(),
      full: sendInt(window, named('styleMask')) & (1 << 14) != 0,
    );
  });
}
