import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The JioTV sign-in of this device. Without tokens only [device] is set.
class JioAccount {
  const JioAccount({
    required this.device,
    this.access = '',
    this.refresh = '',
    this.sso = '',
    this.unique = '',
    this.subscriber = '',
    this.user = '',
    this.balancer = '1',
    this.accessAt = 0,
    this.ssoAt = 0,
  });

  /// 16 hex digits. It stays the same between sign-ins, because JioTV counts devices by it.
  final String device;
  final String access;
  final String refresh;
  final String sso;
  final String unique;
  final String subscriber;
  final String user;
  final String balancer;

  /// When [access] and [sso] were received, in seconds.
  final int accessAt;
  final int ssoAt;

  bool get signedIn => access.isNotEmpty && sso.isNotEmpty && subscriber.isNotEmpty;

  JioAccount withAccess(String token, String newRefresh, int now) => JioAccount(
    device: device,
    access: token,
    refresh: newRefresh.isEmpty ? refresh : newRefresh,
    sso: sso,
    unique: unique,
    subscriber: subscriber,
    user: user,
    balancer: balancer,
    accessAt: now,
    ssoAt: ssoAt,
  );

  JioAccount withSso(String token, int now) => JioAccount(
    device: device,
    access: access,
    refresh: refresh,
    sso: token,
    unique: unique,
    subscriber: subscriber,
    user: user,
    balancer: balancer,
    accessAt: accessAt,
    ssoAt: now,
  );

  String encode() => jsonEncode({
    'device': device,
    'access': access,
    'refresh': refresh,
    'sso': sso,
    'unique': unique,
    'subscriber': subscriber,
    'user': user,
    'balancer': balancer,
    'accessAt': accessAt,
    'ssoAt': ssoAt,
  });

  static JioAccount decode(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    return JioAccount(
      device: j['device'] as String,
      access: j['access'] as String,
      refresh: j['refresh'] as String,
      sso: j['sso'] as String,
      unique: j['unique'] as String,
      subscriber: j['subscriber'] as String,
      user: j['user'] as String,
      balancer: j['balancer'] as String,
      accessAt: j['accessAt'] as int,
      ssoAt: j['ssoAt'] as int,
    );
  }

  /// Never the tokens, in case this ends up in a log.
  @override
  String toString() => 'JioAccount(signedIn: $signedIn)';
}

/// Where the account is kept: encrypted, with a key held by Android's Keystore, or by the Mac's
/// keychain or Windows.
class JioVault {
  const JioVault();
  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false), // the other one needs a paid Apple account
  );
  static const _key = 'jio-account';

  Future<String?> read() => _storage.read(key: _key);
  Future<void> write(String value) => _storage.write(key: _key, value: value);
}
