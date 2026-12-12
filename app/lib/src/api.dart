/// 백엔드 HTTP 클라이언트. 토큰과 classes.json 캐시를 기기에 보관한다.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.status, this.code});

  final String message;
  final int? status;
  final String? code;

  bool get isNetwork => status == null;

  @override
  String toString() => message;
}

class RegisterOutcome {
  const RegisterOutcome.signedIn(this.profile) : verificationRequired = false, email = null;
  const RegisterOutcome.verificationRequired(this.email)
      : verificationRequired = true,
        profile = null;

  final bool verificationRequired;
  final String? email;
  final Profile? profile;
}

class ApiClient {
  ApiClient({required this.baseUrl});

  final String baseUrl;

  String? accessToken;
  String? refreshToken;

  SharedPreferences? _prefs;

  static const _kAccess = 'auth.accessToken';
  static const _kRefresh = 'auth.refreshToken';
  static const _kClasses = 'data.classes';
  static const _kClassesEtag = 'data.classes.etag';

  Future<SharedPreferences> get _preferences async =>
      _prefs ??= await SharedPreferences.getInstance();

  Future<void> loadTokens() async {
    final prefs = await _preferences;
    accessToken = prefs.getString(_kAccess);
    refreshToken = prefs.getString(_kRefresh);
  }

  Future<void> _persistTokens() async {
    final prefs = await _preferences;
    if (accessToken == null) {
      await prefs.remove(_kAccess);
    } else {
      await prefs.setString(_kAccess, accessToken!);
    }
    if (refreshToken == null) {
      await prefs.remove(_kRefresh);
    } else {
      await prefs.setString(_kRefresh, refreshToken!);
    }
  }

  Future<void> clearTokens() async {
    accessToken = null;
    refreshToken = null;
    await _persistTokens();
  }

  Uri _uri(String path) {
    final normalized = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return Uri.parse('$normalized$path');
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Object? body,
    bool auth = true,
    Map<String, String> headers = const {},
  }) async {
    final requestHeaders = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      ...headers,
    };
    if (auth && accessToken != null) {
      requestHeaders['Authorization'] = 'Bearer $accessToken';
    }
    final encoded = body == null ? null : jsonEncode(body);
    final uri = _uri(path);
    const timeout = Duration(seconds: 15);
    try {
      switch (method) {
        case 'GET':
          return await http.get(uri, headers: requestHeaders).timeout(timeout);
        case 'POST':
          return await http.post(uri, headers: requestHeaders, body: encoded).timeout(timeout);
        case 'PATCH':
          return await http.patch(uri, headers: requestHeaders, body: encoded).timeout(timeout);
        case 'DELETE':
          return await http.delete(uri, headers: requestHeaders).timeout(timeout);
      }
    } on TimeoutException {
      throw ApiException('서버 응답이 없습니다. 네트워크를 확인해 주세요.');
    } on http.ClientException {
      throw ApiException('서버에 연결할 수 없습니다. 네트워크를 확인해 주세요.');
    }
    throw ApiException('지원하지 않는 HTTP 메서드입니다: $method');
  }

  /// HTTP 응답을 Map으로 디코드하고 4xx/5xx를 [ApiException]으로 변환한다.
  Map<String, dynamic> _decode(http.Response response) {
    late final Map<String, dynamic> body;
    if (response.body.isEmpty) {
      body = <String, dynamic>{};
    } else {
      try {
        // 서버는 항상 JSON 객체를 반환한다.
        body = jsonDecode(response.body) as Map<String, dynamic>;
      } on FormatException {
        throw ApiException('서버 응답을 해석할 수 없습니다.', status: response.statusCode);
      }
    }
    if (response.statusCode >= 400) {
      final error = body['error'];
      if (error is Map<String, dynamic>) {
        throw ApiException(
          error['message'] as String? ?? '요청을 처리하지 못했습니다.',
          status: response.statusCode,
          code: error['code'] as String?,
        );
      }
      throw ApiException('요청을 처리하지 못했습니다.', status: response.statusCode);
    }
    return body;
  }

  Future<Profile> _applyAuth(Map<String, dynamic> body) async {
    accessToken = body['accessToken'] as String?;
    refreshToken = body['refreshToken'] as String?;
    await _persistTokens();
    return Profile.fromJson(body['profile'] as Map<String, dynamic>);
  }

  Future<RegisterOutcome> register(String email, String password) async {
    final body = _decode(await _send('POST', '/v1/auth/email/register', body: {
      'email': email,
      'password': password,
    }, auth: false));
    if (body['verificationRequired'] == true) {
      return RegisterOutcome.verificationRequired(body['email'] as String? ?? email);
    }
    return RegisterOutcome.signedIn(await _applyAuth(body));
  }

  Future<Profile> verifyEmail(String email, String code) async {
    final body = _decode(await _send('POST', '/v1/auth/email/verify', body: {
      'email': email,
      'code': code,
    }, auth: false));
    return _applyAuth(body);
  }

  Future<void> resendCode(String email) async {
    await _send('POST', '/v1/auth/email/resend', body: {'email': email}, auth: false);
  }

  Future<Profile> login(String email, String password) async {
    final body = _decode(await _send('POST', '/v1/auth/login', body: {
      'email': email,
      'password': password,
    }, auth: false));
    return _applyAuth(body);
  }

  /// Google idToken 또는 카카오 access token을 서버에서 검증하고 로그인한다.
  Future<Profile> loginWithProvider(String provider, String token) async {
    final body = _decode(await _send(
      'POST',
      '/v1/auth/oauth/$provider',
      body: {'token': token},
      auth: false,
    ));
    return _applyAuth(body);
  }

  /// 서버가 지원하는 로그인 수단과 메일 발송 방식을 조회한다.
  Future<ProviderAvailability> fetchProviders() async {
    final body = _decode(await _send('GET', '/v1/auth/oauth/providers', auth: false));
    return ProviderAvailability.fromJson(body);
  }

  Future<Profile> me() async =>
      Profile.fromJson(_decode(await _send('GET', '/v1/me'))['profile'] as Map<String, dynamic>);

  /// Access 토큰이 만료되면 리프레시 토큰으로 한 번 갱신한 뒤 재시도한다.
  Future<Profile> meWithRefresh() async {
    try {
      return await me();
    } on ApiException catch (error) {
      if (error.status != 401 || refreshToken == null) {
        rethrow;
      }
      await refreshTokens();
      return me();
    }
  }

  Future<void> refreshTokens() async {
    if (refreshToken == null) {
      throw ApiException('로그인이 만료되었습니다. 다시 로그인해 주세요.', status: 401);
    }
    final body = _decode(await _send(
      'POST',
      '/v1/auth/refresh',
      body: {'refreshToken': refreshToken},
      auth: false,
    ));
    await _applyAuth(body);
  }

  Future<Profile> updateProfile(Map<String, Object?> patch) async {
    final body = _decode(await _send('PATCH', '/v1/me', body: patch));
    return Profile.fromJson(body['profile'] as Map<String, dynamic>);
  }

  Future<void> deleteAccount() async {
    final response = await _send('DELETE', '/v1/me');
    if (response.statusCode >= 400) {
      _decode(response);
    }
    await clearTokens();
  }

  Future<void> logout() async {
    final token = refreshToken;
    await clearTokens();
    try {
      await _send('POST', '/v1/auth/logout', body: {'refreshToken': token}, auth: false);
    } on ApiException {
      // 네트워크 오류여도 로컬 세션은 이미 정리했다.
    }
  }

  Future<List<CalendarEvent>> listEvents({DateTime? from, DateTime? to}) async {
    final query = <String, String>{
      if (from != null) 'from': formatIsoDate(from),
      if (to != null) 'to': formatIsoDate(to),
    };
    final suffix = query.isEmpty
        ? ''
        : '?${query.entries.map((e) => '${e.key}=${e.value}').join('&')}';
    final body = _decode(await _send('GET', '/v1/events$suffix'));
    return [
      for (final item in body['events'] as List<dynamic>)
        CalendarEvent.fromJson(item as Map<String, dynamic>),
    ];
  }

  Future<CalendarEvent> createEvent({
    required EventKind kind,
    required String title,
    required DateTime startDate,
    DateTime? endDate,
    String? memo,
  }) async {
    final body = _decode(await _send('POST', '/v1/events', body: {
      'kind': kind.value,
      'title': title,
      'startDate': formatIsoDate(startDate),
      'endDate': endDate == null ? null : formatIsoDate(endDate),
      'memo': memo,
    }));
    return CalendarEvent.fromJson(body['event'] as Map<String, dynamic>);
  }

  Future<CalendarEvent> updateEvent(
    String id, {
    EventKind? kind,
    String? title,
    DateTime? startDate,
    DateTime? endDate,
    bool clearEndDate = false,
    String? memo,
    bool clearMemo = false,
  }) async {
    final body = _decode(await _send('PATCH', '/v1/events/$id', body: {
      if (kind != null) 'kind': kind.value,
      if (title != null) 'title': title,
      if (startDate != null) 'startDate': formatIsoDate(startDate),
      if (clearEndDate) 'endDate': null,
      if (endDate != null) 'endDate': formatIsoDate(endDate),
      if (clearMemo) 'memo': null,
      if (memo != null) 'memo': memo,
    }));
    return CalendarEvent.fromJson(body['event'] as Map<String, dynamic>);
  }

  Future<void> deleteEvent(String id) async {
    final response = await _send('DELETE', '/v1/events/$id');
    if (response.statusCode >= 400) {
      _decode(response);
    }
  }

  /// 서버가 계산한 월급일 목록. 프로필에 입영일·전역일이 필요하다.
  Future<List<Payday>> fetchPaydays() async {
    final body = _decode(await _send('GET', '/v1/pay'));
    return [
      for (final item in body['paydays'] as List<dynamic>)
        Payday.fromJson(item as Map<String, dynamic>),
    ];
  }

  /// 기기에 캐시된 classes.json. 없으면 앱 번들 에셋을 사용한다.
  Future<ClassesData> loadLocalClasses() async {
    final prefs = await _preferences;
    final cached = prefs.getString(_kClasses);
    if (cached != null) {
      return ClassesData.fromJson(jsonDecode(cached) as Map<String, dynamic>);
    }
    return loadBundledClasses();
  }

  Future<ClassesData> loadBundledClasses() async {
    final asset = await rootBundle.loadString('assets/classes.json');
    return ClassesData.fromJson(jsonDecode(asset) as Map<String, dynamic>);
  }

  /// ETag 조건부 요청. 서버 데이터가 그대로면 null.
  Future<ClassesData?> syncClasses() async {
    final prefs = await _preferences;
    final etag = prefs.getString(_kClassesEtag);
    final response = await _send(
      'GET',
      '/v1/data/classes.json',
      auth: false,
      headers: etag == null ? const {} : {'If-None-Match': etag},
    );
    if (response.statusCode == 304) {
      return null;
    }
    final body = _decode(response);
    final newEtag = response.headers['etag'];
    await prefs.setString(_kClasses, jsonEncode(body));
    if (newEtag != null) {
      await prefs.setString(_kClassesEtag, newEtag);
    }
    return ClassesData.fromJson(body);
  }
}
