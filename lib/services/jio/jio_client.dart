import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/models.dart';
import '../net.dart';
import '../sources/fields.dart';
import 'jio_account.dart';
import 'jio_relay.dart';

/// A JioTV failure; [message] is a sentence fit to show.
class JioError implements Exception {
  const JioError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Where one viewing of a channel comes from.
class JioStream {
  const JioStream({required this.url, this.licence, this.token = ''});
  final Uri url;

  /// Widevine licence address, for protected channels.
  final Uri? licence;

  /// The pass JioTV's video servers ask for with every request.
  final String token;
}

/// JioTV's phone service, used with the owner's own account. It has no public documentation, so
/// anything here can stop working when Jio changes it.
class JioClient {
  JioClient({http.Client? client, JioVault vault = const JioVault(), DateTime Function() clock = DateTime.now})
    : _http = client ?? http.Client(),
      _vault = vault,
      _clock = clock;

  static const _login = 'https://jiotvapi.media.jio.com/userservice/apis/v1/loginotp';
  static const _tokens = 'https://auth.media.jio.com/tokenservice/apis';
  static const _app = 'RJIL_JioTV';
  static const _appKey = 'NzNiMDhlYzQyNjJm';
  static const _version = '424';
  static const _group = 'tvYR7NSNn7rymo3F';
  static const _agent = 'okhttp/4.12.0';

  /// What JioTV's own player calls itself; the video servers expect it.
  static const playerAgent = 'plaYtv/7.1.8 (Linux;Android 8.1.0) ExoPlayerLib/2.11.7';

  static const idPrefix = 'jio:';

  final http.Client _http;
  final JioVault _vault;
  final DateTime Function() _clock;
  late final _relay = JioRelay(this, _http);

  /// Called with the reason when JioTV ends the session by itself.
  ValueChanged<String>? onSessionEnded;

  // ---------------------------------------------------------------------------------- account

  JioAccount? _account;
  Future<JioAccount>? _loading;
  Future<void>? _renewing;

  /// Set while JioTV waits for the other devices to be signed out.
  Map<dynamic, dynamic>? _limited;

  int get _seconds => _clock().millisecondsSinceEpoch ~/ 1000;

  Future<JioAccount> account() async => _account ??= await (_loading ??= _load());

  Future<JioAccount> _load() async {
    try {
      if (await _vault.read() case final saved?) return JioAccount.decode(saved);
    } catch (e) {
      debugPrint('The saved JioTV sign-in is not readable: ${e.runtimeType}');
    }
    final random = Random.secure();
    return JioAccount(device: [for (var i = 0; i < 16; i++) random.nextInt(16).toRadixString(16)].join());
  }

  Future<void> _keep(JioAccount account) async {
    _account = account;
    try {
      await _vault.write(account.encode());
    } catch (_) {
      throw const JioError("The JioTV sign-in couldn't be saved on this device.");
    }
  }

  Future<bool> signedIn() async => (await account()).signedIn;

  /// Has JioTV text a code to the 10-digit [phone].
  Future<void> sendCode(String phone) async {
    final reply = await _post('$_login/send', await _loginHeaders(), {'number': _number(phone)});
    if (!reply.ok) throw _refused("JioTV didn't send a code", reply);
  }

  /// True when signed in; false when the account is on too many devices (see [signOutOthers]).
  Future<bool> verifyCode(String phone, String code) async {
    final device = (await account()).device;
    final reply = await _post('$_login/verify', await _loginHeaders(), {
      'number': _number(phone),
      'otp': code.trim(),
      'deviceInfo': {
        'consumptionDeviceName': 'SM-G930F',
        'info': {
          'type': 'android',
          'platform': {'name': 'SM-G930F'},
          'androidId': device,
        },
      },
    });
    if (!reply.ok) throw _refused("JioTV didn't accept this code", reply);
    if (reply.data.text('tempToken').isNotEmpty) {
      _limited = reply.data;
      return false;
    }
    await _finishSignIn(reply.data, reply.data);
    return true;
  }

  /// Signs the account out everywhere else and finishes signing in here.
  Future<void> signOutOthers() async {
    final waiting = _limited;
    if (waiting == null) throw const JioError('Ask for a new code and try again.');
    final reply = await _post(
      '$_tokens/v2/expireallusers',
      {'user-agent': _agent, 'x-platform': 'androidmobile', 'temptoken': waiting.text('tempToken')},
      {'appName': _app, 'deviceId': (await account()).device},
    );
    if (!reply.ok) throw _refused("JioTV couldn't sign out the other devices", reply);
    _limited = null;
    await _finishSignIn(reply.data, waiting);
  }

  /// [tokens] and [profile] are the same reply, except after signing out other devices.
  Future<void> _finishSignIn(Map<dynamic, dynamic> tokens, Map<dynamic, dynamic> profile) async {
    final user = profile.object('sessionAttributes').object('user');
    final account = JioAccount(
      device: (await this.account()).device,
      access: tokens.text('authToken'),
      refresh: tokens.text('refreshToken'),
      sso: tokens.text('ssoToken'),
      unique: user.text('unique'),
      subscriber: user.text('subscriberId'),
      user: user.text('uid'),
      balancer: profile.text('lbCookie').isEmpty ? '1' : profile.text('lbCookie'),
      accessAt: _seconds,
      ssoAt: _seconds,
    );
    if (!account.signedIn) throw const JioError("JioTV's answer was incomplete. Ask for a new code and try again.");
    await _keep(account);
    try {
      await _get('https://tv.media.jio.com/apis/v3.0/beginsession/begin?langId=6', identity(account));
    } on JioError {
      // Only tells JioTV that the app was opened.
    }
  }

  Future<void> signOut() async {
    final account = await this.account();
    if (account.signedIn) {
      try {
        await _post('$_tokens/v1/logout?langId=6', {
          ..._deviceHeaders,
          'accesstoken': account.access,
          'uniqueid': account.unique,
        }, _refreshBody(account));
      } on JioError {
        // Signing out here must work without a connection.
      }
    }
    await _keep(JioAccount(device: account.device));
  }

  /// Renews whatever is about to run out. A failure shows in the request that follows.
  Future<JioAccount> freshAccount() async {
    final account = await this.account();
    if (!account.signedIn) return account;
    try {
      if (_isOld(account.access, account.accessAt, const Duration(minutes: 100))) await renewAccess();
      if (_isOld(account.sso, account.ssoAt, const Duration(hours: 20))) await _renewSso();
    } on JioError catch (e) {
      debugPrint('JioTV renewal: $e');
    }
    return this.account();
  }

  /// Whether [token] ends within two minutes, by its own expiry or else by its age.
  bool _isOld(String token, int receivedAt, Duration life) {
    try {
      final claims = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))));
      if (claims case {'exp': final int end}) return end - _seconds < 120;
    } catch (_) {
      // Not a token that says when it ends.
    }
    return _seconds - receivedAt >= life.inSeconds;
  }

  /// One renewal at a time: using a refresh token twice can end the session.
  Future<void> renewAccess() => _renewing ??= _renewAccess().whenComplete(() => _renewing = null);

  Future<void> _renewAccess() async {
    final account = await this.account();
    final reply = await _post('$_tokens/v1/refreshtoken?langId=6', {
      ..._deviceHeaders,
      'accesstoken': account.access,
    }, _refreshBody(account));
    if (!reply.ok) await _endIfRejected(account, reply);
    final token = reply.data.text('authToken');
    if (!reply.ok || token.isEmpty) throw _refused("JioTV didn't renew the sign-in", reply);
    await _keep((await this.account()).withAccess(token, reply.data.text('refreshToken'), _seconds));
  }

  Future<void> _renewSso() async {
    final account = await this.account();
    final reply = await _get('https://tv.media.jio.com/apis/v2.0/loginotp/refresh?langId=6', {
      ..._deviceHeaders,
      'ssotoken': account.sso,
      'uniqueid': account.unique,
      'deviceid': account.device,
    });
    if (!reply.ok) await _endIfRejected(account, reply);
    final token = reply.data.text('ssoToken');
    if (!reply.ok || token.isEmpty) throw _refused("JioTV didn't renew the sign-in", reply);
    await _keep((await this.account()).withSso(token, _seconds));
  }

  /// Forgets the tokens when JioTV says they are no longer good. Being offline, or a fault on
  /// Jio's side, never signs anyone out.
  Future<void> _endIfRejected(JioAccount used, _Reply reply) async {
    final aboutToken = RegExp('token|session|expired', caseSensitive: false).hasMatch(reply.body);
    if (!const {401, 403, 419, 440}.contains(reply.status) && !(reply.status == 400 && aboutToken)) return;
    if (!identical(_account, used)) return; // replaced meanwhile
    await _keep(JioAccount(device: used.device));
    const why = 'JioTV signed you out, probably because the account was used on another device. Sign in again in Settings.';
    onSessionEnded?.call(why);
    throw const JioError(why);
  }

  // --------------------------------------------------------------------------------- channels

  /// The account's channels, completed with the public list.
  Future<List<Channel>> channels() async {
    final account = await freshAccount();
    const query = 'os=android&devicetype=phone';
    final lists = await Future.wait([
      _channelList(
        'https://jiotv.data.cdn.jio.com/apis/v3.1/getMobileChannelList/get/?$query&usertype=$_group',
        identity(account),
      ),
      _channelList(
        'https://jiotvapi.cdn.jio.com/apis/v3.1/getMobileChannelList/get/?langId=6&$query&usertype=JIO&version=404',
        _publicHeaders,
      ),
    ]);
    final byId = <String, Channel>{};
    for (final (rows, _) in lists) {
      for (final row in rows) {
        if (parseChannel(row) case final c?) byId.putIfAbsent(c.id, () => c);
      }
    }
    if (byId.isEmpty) throw lists.map((l) => l.$2).nonNulls.firstOrNull ?? const JioError('JioTV sent no channels.');
    return byId.values.toList()..sort(byNumberThenName);
  }

  Future<(Iterable<Map<dynamic, dynamic>>, JioError?)> _channelList(String url, Map<String, String> headers) async {
    try {
      final reply = await _get(url, headers);
      return reply.ok ? (reply.json.objects('result'), null) : (const <Map<dynamic, dynamic>>[], _refused("JioTV didn't send its channels", reply));
    } on JioError catch (e) {
      return (const <Map<dynamic, dynamic>>[], e);
    }
  }

  @visibleForTesting
  static Channel? parseChannel(Map<dynamic, dynamic> row) {
    final id = row.text('channel_id');
    if (id.isEmpty || id == '0' || row.flag('isHidden')) return null;
    final logo = row.text('logoUrl');
    final number = row.number('channel_order') ?? 0;
    return Channel(
      id: '$idPrefix$id',
      source: Source.jio,
      name: row.text('channel_name').isEmpty ? 'Channel $id' : row.text('channel_name'),
      url: '$idPrefix$id', // the real address is asked for when it is opened
      description: row.text('channel_desc').isEmpty ? row.text('description') : row.text('channel_desc'),
      logo: logo.isEmpty || logo.startsWith('http')
          ? logo
          : 'https://jiotv.catchup.cdn.jio.com/dare_images/images/$logo',
      group: _categories[row.number('channelCategoryId')] ?? 'Other',
      region: _languages[row.number('channelLanguageId')] ?? 'Other',
      number: number > 0 ? number : null,
      isHd: row.flag('isHD'),
    );
  }

  static const _categories = {
    5: 'Entertainment', 6: 'Movies', 7: 'Kids', 8: 'Sports', 9: 'Lifestyle', 10: 'Infotainment', 12: 'News', //
    13: 'Music', 15: 'Devotional', 16: 'Business', 17: 'Educational', 18: 'Shopping', 19: 'JioDarshan',
  };

  static const _languages = {
    1: 'Hindi', 2: 'Marathi', 3: 'Punjabi', 4: 'Urdu', 5: 'Bengali', 6: 'English', 7: 'Malayalam', 8: 'Tamil', //
    9: 'Gujarati', 10: 'Odia', 11: 'Telugu', 12: 'Bhojpuri', 13: 'Kannada', 14: 'Assamese', 15: 'Nepali', 16: 'French',
  };

  /// Schedules by channel id; channels without one are left out.
  Future<Map<String, List<Programme>>> guide(Iterable<Channel> channels) async {
    final waiting = channels.map((c) => c.id).toList();
    final found = <String, List<Programme>>{};
    Future<void> worker() async {
      while (waiting.isNotEmpty) {
        final id = waiting.removeAt(0);
        final schedule = await _schedule(id.substring(idPrefix.length));
        if (schedule.isNotEmpty) found[id] = schedule;
      }
    }

    await Future.wait([for (var i = 0; i < 6; i++) worker()]);
    return found;
  }

  Future<List<Programme>> _schedule(String id) async {
    final shows = await _day(id, 0);
    // JioTV's day ends some hours after midnight in India, so late at night the next one is needed.
    final soon = _clock().add(const Duration(hours: 1)).millisecondsSinceEpoch;
    if (shows.isEmpty || shows.last.endMs < soon) shows.addAll(await _day(id, 1));
    final now = _clock().millisecondsSinceEpoch;
    return [
      for (final show in shows)
        if (show.endMs > now) show,
    ];
  }

  static String _art(String path) =>
      path.isEmpty || path.startsWith('http') ? path : 'https://jiotv.catchup.cdn.jio.com/dare_images/shows/$path';

  static String _upright(Map<dynamic, dynamic> show) => switch (show['assets']) {
    {'3:4': {'episode': final String path}} when path.isNotEmpty => path,
    {'3:4': {'program': final String path}} => path,
    _ => '',
  };

  Future<List<Programme>> _day(String id, int offset) async {
    try {
      final reply = await _get(
        'https://jiotvapi.cdn.jio.com/apis/v1.3/getepg/get?offset=$offset&channel_id=$id&langId=6',
        _publicHeaders,
      );
      if (!reply.ok) return [];
      return [
        for (final show in reply.json.objects('epg'))
          if ((show.number('startEpoch'), show.number('endEpoch')) case (final int start, final int end) when end > start)
            Programme(
              show.text('showname'),
              start,
              end,
              photo: _art(show.text('episodePoster')),
              poster: _art(_upright(show)),
            ),
      ]..sort((a, b) => a.startMs.compareTo(b.startMs));
    } on JioError {
      return [];
    }
  }

  // ---------------------------------------------------------------------------------- viewing

  /// [channel] with an address on this device: [JioRelay] adds what JioTV's servers ask for.
  Future<Channel> open(Channel channel) async {
    final id = channel.id.substring(idPrefix.length);
    final (url, licence) = await _relay.serve(id, await stream(id));
    return channel.copyWith(url: '$url', licenseUrl: licence?.toString());
  }

  /// Asks JioTV where channel [id] can be watched right now.
  Future<JioStream> stream(String id) async {
    final now = _clock().toUtc().toIso8601String().replaceAll(RegExp('[-:]'), '').substring(0, 15);
    Future<_Reply> ask(JioAccount account) => _send(
      http.Request('POST', Uri.parse('https://jiotvapi.media.jio.com/playback/apis/v1.1/geturl?langId=6'))
        ..headers.addAll({
          ...identity(account, channel: id, serial: now.substring(0, 8)),
          'x-platform': 'android_mobile',
          'sid': _uuid(),
          'content-type': 'application/x-www-form-urlencoded',
        })
        ..bodyBytes = utf8.encode('channel_id=$id&stream_type=Seek&begin=$now&srno=${now.substring(0, 8)}'),
    );

    final account = await freshAccount();
    if (!account.signedIn) throw const JioError('Sign in to JioTV in Settings to watch this channel.');
    var reply = await ask(account);
    if (reply.status == 401 || reply.status == 419) {
      await renewAccess();
      reply = await ask(await this.account());
    }
    if (reply.ok) return parseStream(reply.json);
    final message = reply.json.text('message');
    throw switch (reply.status) {
      _ when reply.json.number('code') == 3012 || message.toLowerCase().contains('eligible plan') =>
        const JioError("This channel isn't part of your Jio plan."),
      _ when message.isNotEmpty => JioError("JioTV can't play this channel: $message"),
      404 => const JioError("This channel isn't on JioTV right now."),
      429 => const JioError('JioTV is busy. Wait a moment and try again.'),
      _ => _refused("JioTV didn't open this channel", reply),
    };
  }

  /// JioTV may offer a plain stream, a protected one, or both. The plain one is taken when it is
  /// the real channel and not a stand-in for devices that can't play the protected one.
  @visibleForTesting
  static JioStream parseStream(Map<dynamic, dynamic> json) {
    final mpd = json.object('mpd');
    String first(Iterable<String> options, String type) =>
        options.firstWhere((o) => Uri.tryParse(o)?.path.toLowerCase().endsWith(type) ?? false, orElse: () => '');
    Iterable<String> qualities(Map<dynamic, dynamic> m) => ['auto', 'high', 'medium', 'low'].map(m.text);

    final everything = [
      ...qualities(json.object('bitrates')),
      json.text('result'),
      ...qualities(mpd.object('bitrates')),
      ...qualities(mpd),
      mpd.text('result'),
    ];
    final plain = first(everything, '.m3u8');
    final protected = first(everything, '.mpd');
    final licence = [json.text('keyUrl'), mpd.text('key')].firstWhere((k) => k.isNotEmpty, orElse: () => '');
    final standIn = licence.isNotEmpty && (plain.contains('/Fallback/') || !plain.contains('/bpk-tv/'));
    final useProtected = protected.isNotEmpty && (plain.isEmpty || json['isDRM'] == true || standIn);

    final url = useProtected ? protected : plain;
    if (url.isEmpty) throw const JioError('JioTV sent no stream for this channel.');
    final token = everything.map(tokenIn).firstWhere((t) => t.isNotEmpty, orElse: () => '');
    return JioStream(
      url: Uri.parse(url),
      licence: !useProtected || licence.isEmpty
          ? null
          : Uri.parse(token.isEmpty ? licence : '$licence${licence.contains('?') ? '&' : '?'}hdnea=$token'),
      token: token,
    );
  }

  /// The pass in an address or a cookie, or ''.
  static String tokenIn(String text) {
    final raw = RegExp(r'(?:__hdnea__|\bhdnea)=([^&;,\s]+)').firstMatch(text)?[1] ?? '';
    try {
      return Uri.decodeComponent(raw);
    } catch (_) {
      return raw;
    }
  }

  // --------------------------------------------------------------------------------- requests

  static const _deviceHeaders = {
    'user-agent': _agent,
    'os': 'android',
    'devicetype': 'phone',
    'versioncode': _version,
  };

  static const _publicHeaders = {..._deviceHeaders, 'appkey': _appKey, 'lbcookie': '1', 'usertype': 'JIO'};

  Future<Map<String, String>> _loginHeaders() async => {
    ..._deviceHeaders,
    'appname': _app,
    'appkey': _appKey,
    'x-platform': 'androidmobile',
    'osversion': '13',
    'deviceid': (await account()).device,
  };

  /// The headers that say who is asking, and for which channel.
  Map<String, String> identity(JioAccount a, {String channel = '', String serial = ''}) => {
    ..._deviceHeaders,
    'accept': 'application/json',
    'osversion': '13',
    'appkey': _appKey,
    'appname': _app,
    'usertype': 'JIO',
    'usergroup': _group,
    'languageid': '6',
    'isott': 'false',
    'x-platform': 'android',
    'lbcookie': a.balancer,
    'deviceid': a.device,
    if (a.signedIn) ...{
      'accesstoken': a.access,
      'ssotoken': a.sso,
      'crmid': a.subscriber,
      'subscriberid': a.subscriber,
      'userid': a.user.isEmpty ? a.subscriber : a.user,
      if (a.unique.isNotEmpty) 'uniqueid': a.unique,
    },
    if (channel.isNotEmpty) ...{'channel_id': channel, 'channelid': channel},
    if (serial.isNotEmpty) 'srno': serial,
  };

  static Map<String, String> _refreshBody(JioAccount a) => {
    'appName': _app,
    'deviceId': a.device,
    'refreshToken': a.refresh,
  };

  static String _number(String phone) => base64.encode(utf8.encode('+91$phone'));

  static String _uuid() {
    final r = Random.secure();
    final b = [for (var i = 0; i < 16; i++) r.nextInt(256)];
    b[6] = b[6] & 0x0f | 0x40;
    b[8] = b[8] & 0x3f | 0x80;
    final hex = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
    return [hex.substring(0, 8), hex.substring(8, 12), hex.substring(12, 16), hex.substring(16, 20), hex.substring(20)].join('-');
  }

  Future<_Reply> _get(String url, Map<String, String> headers) =>
      _send(http.Request('GET', Uri.parse(url))..headers.addAll(headers));

  Future<_Reply> _post(String url, Map<String, String> headers, Map<String, Object?> json) => _send(
    http.Request('POST', Uri.parse(url))
      ..headers.addAll({...headers, 'content-type': 'application/json; charset=utf-8'})
      ..bodyBytes = utf8.encode(jsonEncode(json)),
  );

  Future<_Reply> _send(http.Request request) async {
    try {
      final reply = await http.Response.fromStream(await _http.send(request)).timeout(const Duration(seconds: 30));
      return _Reply(reply.statusCode, utf8.decode(reply.bodyBytes, allowMalformed: true));
    } catch (e) {
      throw JioError('JioTV: ${Net.describe(e)}.');
    }
  }

  static JioError _refused(String what, _Reply reply) {
    final message = [reply.data.text('message'), reply.json.text('message')].firstWhere((m) => m.isNotEmpty, orElse: () => '');
    return JioError(message.isEmpty ? '$what (error ${reply.status}).' : '$what: $message');
  }
}

class _Reply {
  _Reply(this.status, this.body);
  final int status;
  final String body;
  bool get ok => status >= 200 && status < 300;

  late final Map<dynamic, dynamic> json = () {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) return decoded;
    } on FormatException {
      // An error page.
    }
    return const {};
  }();

  /// Some answers are wrapped in `data`, some are not.
  Map<dynamic, dynamic> get data => json['data'] is Map ? json.object('data') : json;
}
