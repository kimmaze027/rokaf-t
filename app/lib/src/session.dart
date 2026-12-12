/// 로그인 세션과 classes.json 동기화 상태를 관리한다.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';

enum SessionStatus { loading, signedOut, onboarding, ready }

class SessionController extends ChangeNotifier {
  SessionController(this.api);

  final ApiClient api;

  SessionStatus status = SessionStatus.loading;
  Profile? profile;
  ClassesData? classes;
  ProviderAvailability providers = ProviderAvailability.fallback;
  bool busy = false;
  String? lastError;

  Future<void> bootstrap() async {
    await api.loadTokens();
    classes = await api.loadLocalClasses();
    unawaited(_loadProviders());
    if (api.accessToken == null && api.refreshToken == null) {
      status = SessionStatus.signedOut;
      notifyListeners();
      return;
    }
    try {
      profile = await api.meWithRefresh();
      status = profile!.onboardingCompleted ? SessionStatus.ready : SessionStatus.onboarding;
      notifyListeners();
      unawaited(_syncSilently());
    } on ApiException {
      await api.clearTokens();
      status = SessionStatus.signedOut;
      notifyListeners();
    }
  }

  Future<void> _loadProviders() async {
    try {
      providers = await api.fetchProviders();
      notifyListeners();
    } on ApiException {
      // 오프라인이거나 구버전 서버면 기본값을 유지한다.
    }
  }

  Future<void> _syncSilently() async {
    try {
      final updated = await api.syncClasses();
      if (updated != null) {
        classes = updated;
        notifyListeners();
      }
    } on ApiException {
      // 오프라인 상태에서는 번들/캐시 데이터로 계속 동작한다.
    }
  }

  GenerationInfo? lookupGeneration(int generation) => classes?.lookup(generation);

  void _setProfile(Profile value) {
    profile = value;
    status = value.onboardingCompleted ? SessionStatus.ready : SessionStatus.onboarding;
    notifyListeners();
  }

  Future<void> _run(Future<void> Function() action) async {
    busy = true;
    lastError = null;
    notifyListeners();
    try {
      await action();
    } on ApiException catch (error) {
      lastError = error.message;
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<RegisterOutcome> register(String email, String password) async {
    RegisterOutcome outcome = const RegisterOutcome.verificationRequired('');
    await _run(() async {
      outcome = await api.register(email.trim(), password);
      final signedIn = outcome.profile;
      if (signedIn != null) {
        _setProfile(signedIn);
      }
    });
    return outcome;
  }

  Future<void> verifyEmail(String email, String code) => _run(() async {
        _setProfile(await api.verifyEmail(email, code));
      });

  Future<void> login(String email, String password) => _run(() async {
        _setProfile(await api.login(email.trim(), password));
      });

  /// Google/Kakao SDK가 발급한 토큰을 서버에 검증해 로그인한다.
  Future<void> loginWithProvider(String provider, String token) => _run(() async {
        _setProfile(await api.loginWithProvider(provider, token));
      });

  Future<void> completeOnboarding({
    required int generation,
    required DateTime enlistDate,
    DateTime? graduationDate,
    required DateTime dischargeDate,
    required bool isCustomDate,
  }) =>
      _run(() async {
        final updated = await api.updateProfile({
          'generation': generation,
          'enlistDate': formatIsoDate(enlistDate),
          'graduationDate': graduationDate == null ? null : formatIsoDate(graduationDate),
          'dischargeDate': formatIsoDate(dischargeDate),
          'isCustomDate': isCustomDate,
          'onboardingCompleted': true,
        });
        _setProfile(updated);
      });

  /// 사용자가 수동 수정하지 않은 경우에만 확정 일정 변경을 반영한다.
  Future<void> applyScheduleChange(GenerationInfo info) => _run(() async {
        final updated = await api.updateProfile({
          'generation': info.generation,
          'enlistDate': formatIsoDate(info.enlistDate),
          'graduationDate':
              info.graduationDate == null ? null : formatIsoDate(info.graduationDate!),
          'dischargeDate': formatIsoDate(info.dischargeDate),
          'isCustomDate': false,
        });
        _setProfile(updated);
      });

  Future<ClassesData?> refreshClasses() async {
    try {
      final updated = await api.syncClasses();
      if (updated != null) {
        classes = updated;
        notifyListeners();
      }
      return updated;
    } on ApiException catch (error) {
      lastError = error.message;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> logout() async {
    await api.logout();
    profile = null;
    status = SessionStatus.signedOut;
    notifyListeners();
  }

  Future<void> deleteAccount() async {
    await api.deleteAccount();
    profile = null;
    status = SessionStatus.signedOut;
    notifyListeners();
  }
}
