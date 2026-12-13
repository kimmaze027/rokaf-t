# 공군 기수 앱 (Flutter)

`docs/SPEC.md` §7.2, §9 구현. `https://rokaf-api.kimmiro.com`(Cloudflare Tunnel) 백엔드와 통신한다.

## 실행/빌드

```bash
cd app
flutter pub get
# 백엔드 주소 변경 시: --dart-define=API_BASE=https://<host>
flutter build apk --release
```

이 개발 머신의 Flutter 3.22 캐시는 x86_64 호스트 AOT 도구만 포함해 Rosetta 없이는
`flutter build apk --release`가 실패한다. Gradle 직접 호출도 동일하다.
현재는 `assembleDebug`로 APK를 만들며, SDK를 최신 안정판으로 올리면 release AOT가 가능하다.

## 구성

- `lib/src/api.dart` — HTTP 클라이언트, 토큰/classes.json 캐시(ETag)
- `lib/src/session.dart` — 세션·온보딩 상태 머신
- `lib/src/screens/auth_screen.dart` — 이메일 로그인/회원가입, 이메일 인증
- `lib/src/screens/onboarding_screen.dart` — 기수 입력 → 일정 확인 → 수동 수정 (3단계)
- `lib/src/screens/home_screen.dart` — D-Day, 실시간 복무율(소수점 8자리), 일정 변경 감지
- `lib/src/screens/settings_screen.dart` — 일정 재수정, 로그아웃, 계정 삭제

## 오프라인

앱 번들에 `assets/classes.json`이 포함되며, 서버 응답이 바뀔 때만 ETag 조건부 요청으로 갱신한다.
`data/classes.json` 수정 후 `python3 scripts/sync_app_assets.py`로 번들 사본을 갱신한다.

## 소셜 로그인

서버는 Google·Kakao·Naver 토큰 검증 엔드포인트를 제공하지만, 클라이언트 SDK 키
(각 공급자 콘솔의 앱 키/클라이언트 ID)가 없으면 앱에서 비활성 상태로 표시된다.
