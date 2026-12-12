import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:kakao_flutter_sdk_user/kakao_flutter_sdk_user.dart';

import '../api.dart';
import '../../main.dart' show kGoogleServerClientId, kKakaoNativeAppKey;
import '../models.dart';
import '../session.dart';
import 'verify_email_screen.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _register = false;
  bool _obscure = true;
  String? _error;
  String? _socialBusy;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    // 서버의 providers 정보가 늦게 도착하면 버튼 활성 상태가 바뀐다.
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionChanged);
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.length < 8) {
      setState(() => _error = '이메일과 8자 이상 비밀번호를 입력해 주세요.');
      return;
    }
    setState(() => _error = null);
    try {
      if (_register) {
        final outcome = await widget.session.register(email, password);
        if (!mounted) return;
        if (outcome.verificationRequired) {
          _openVerification(outcome.email ?? email);
        }
      } else {
        await widget.session.login(email, password);
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.code == 'EMAIL_NOT_VERIFIED') {
        _openVerification(email);
        return;
      }
      setState(() => _error = error.message);
    }
  }

  ProviderAvailability get _providers => widget.session.providers;

  bool _enabled(String provider) {
    if (widget.session.busy || _socialBusy != null) return false;
    switch (provider) {
      case 'google':
        return _providers.google &&
            kGoogleServerClientId.isNotEmpty &&
            GoogleSignIn.instance.supportsAuthenticate();
      case 'kakao':
        return _providers.kakao && kKakaoNativeAppKey.isNotEmpty;
      default:
        return false;
    }
  }

  Future<void> _loginWithGoogle() async {
    setState(() {
      _error = null;
      _socialBusy = 'google';
    });
    try {
      await GoogleSignIn.instance.initialize(serverClientId: kGoogleServerClientId);
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) {
        throw ApiException('Google에서 ID 토큰을 받지 못했습니다. 잠시 후 다시 시도해 주세요.');
      }
      await widget.session.loginWithProvider('google', idToken);
    } on GoogleSignInException catch (error) {
      if (error.code != GoogleSignInExceptionCode.canceled) {
        setState(() => _error = 'Google 로그인에 실패했습니다: ${error.description ?? error.code.name}');
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _socialBusy = null);
    }
  }

  Future<void> _loginWithKakao() async {
    setState(() {
      _error = null;
      _socialBusy = 'kakao';
    });
    try {
      final token = await UserApi.instance.loginWithKakaoAccount();
      await widget.session.loginWithProvider('kakao', token.accessToken);
    } on KakaoClientException catch (error) {
      if (error.reason != ClientErrorCause.cancelled) {
        setState(() => _error = '카카오 로그인에 실패했습니다: ${error.msg}');
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _socialBusy = null);
    }
  }

  void _openVerification(String email) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => VerifyEmailScreen(session: widget.session, email: email),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
              shrinkWrap: true,
              children: [
                const SizedBox(height: 24),
                Icon(Icons.shield_moon_outlined, size: 56, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                Text('공군 기수', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(
                  '기수만 입력하면 입영일·수료일·전역일을 바로 확인합니다.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 32),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('로그인')),
                    ButtonSegment(value: true, label: Text('회원가입')),
                  ],
                  showSelectedIcon: false,
                  selected: {_register},
                  onSelectionChanged: (value) => setState(() {
                    _register = value.first;
                    _error = null;
                  }),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: const InputDecoration(labelText: '이메일'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    labelText: '비밀번호 (8자 이상)',
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    ),
                  ),
                  onSubmitted: (_) => _submit(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: widget.session.busy ? null : _submit,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  child: widget.session.busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(_register ? '인증 코드 받기' : '로그인'),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    const Expanded(child: Divider()),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        '또는',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const Expanded(child: Divider()),
                  ],
                ),
                const SizedBox(height: 16),
                if (_socialBusy != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _socialBusy == 'google' ? 'Google 로그인 중…' : '카카오 로그인 중…',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: OutlinedButton.icon(
                          onPressed: _enabled('google') ? _loginWithGoogle : null,
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          icon: const Icon(Icons.g_mobiledata),
                          label: const Text('Google'),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: OutlinedButton.icon(
                          onPressed: _enabled('kakao') ? _loginWithKakao : null,
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          icon: const Icon(Icons.chat_bubble_outline),
                          label: const Text('카카오'),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
