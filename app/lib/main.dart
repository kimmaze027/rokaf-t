import 'package:flutter/material.dart';
import 'package:kakao_flutter_sdk_user/kakao_flutter_sdk_user.dart';

import 'src/api.dart';
import 'src/screens/auth_screen.dart';
import 'src/screens/home_screen.dart';
import 'src/screens/onboarding_screen.dart';
import 'src/session.dart';

/// Tailscale IP로 배포된 백엔드. 빌드 시 `--dart-define=API_BASE=...`로 교체할 수 있다.
const String kApiBase = String.fromEnvironment(
  'API_BASE',
  defaultValue: 'http://100.67.145.75:8788',
);

/// 카카오 네이티브 앱 키. 빌드 시 `--dart-define=KAKAO_NATIVE_APP_KEY=...`로 주입한다.
const String kKakaoNativeAppKey = String.fromEnvironment('KAKAO_NATIVE_APP_KEY');

/// Google 웹 OAuth 클라이언트 ID. ID 토큰의 aud가 이 값이 되며 서버가 검증한다.
const String kGoogleServerClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kKakaoNativeAppKey.isNotEmpty) {
    await KakaoSdk.init(
      nativeAppKey: kKakaoNativeAppKey,
      customScheme: 'kakao$kKakaoNativeAppKey',
    );
  }
  runApp(const RokafApp());
}

class RokafApp extends StatefulWidget {
  const RokafApp({super.key});

  @override
  State<RokafApp> createState() => _RokafAppState();
}

class _RokafAppState extends State<RokafApp> {
  late final SessionController _session;

  @override
  void initState() {
    super.initState();
    _session = SessionController(ApiClient(baseUrl: kApiBase));
    _session.bootstrap();
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '공군 기수',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2F4A6D),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF6F7F9),
        appBarTheme: const AppBarTheme(centerTitle: false, elevation: 0),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      home: _SessionGate(session: _session),
    );
  }
}

class _SessionGate extends StatelessWidget {
  const _SessionGate({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        switch (session.status) {
          case SessionStatus.loading:
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          case SessionStatus.signedOut:
            return AuthScreen(session: session);
          case SessionStatus.onboarding:
            return OnboardingScreen(session: session, editMode: false);
          case SessionStatus.ready:
            return HomeScreen(session: session);
        }
      },
    );
  }
}
