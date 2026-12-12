# 구현 노트 (앱 + 백엔드)

명세 [`SPEC.md`](./SPEC.md)의 §7.2(앱 연동), §9(인증·온보딩)를 구현한 결과와
현재 제약을 기록한다.

## 구성

| 경로 | 내용 |
| --- | --- |
| `app/` | Flutter Android 클라이언트 |
| `server/` | Bun + SQLite API 서버 (인증·프로필·일정·월급일) |
| `data/classes.json` | 검증된 887~898기 데이터 (명세 §8) |
| `scripts/generate_classes.py` | §4 전역일 공식 + §6 무결성 검증을 구현한 생성기 |
| `scripts/sync_app_assets.py` | `data/classes.json` → 앱 번들 에셋 복사 |

## 통신

- 기본 백엔드: `http://100.67.145.75:8788` (Tailscale IP, HTTP)
- Android는 `network_security_config.xml`로 Tailscale IP·에뮬레이터 루프백(10.0.2.2)만 cleartext 예외
- 인증: 이메일 가입/인증/로그인, Access 24h + Refresh 30d 토큰 회전
- 데이터: 앱 번들 → 기기 캐시 → `ETag` 조건부 동기화(304 시 무전송 갱신 없음)

## 구현된 사용자 흐름

1. 이메일 회원가입 → 서버 콘솔의 6자리 코드 인증 → 토큰 발급
2. 온보딩 1단계: 기수 입력(문자/공백 정규화, 1~9999 검증)
3. 온보딩 2단계: 조회 결과(입영일·수료일·전역일·회차·확정 여부) 확인
4. 온보딩 3단계: 수동 수정 — 입영일 변경 시 21개월-1일 전역일 자동 제안, 전역일 단독 수정 허용
5. 메인: D-Day(전역까지/전역 후), 복무율, 일정 상태, 기수 데이터 기준일
6. 일정 변경 감지: 수동 수정 사용자가 아니면 확정 일정 변경 시 적용 여부를 묻는다
7. 하단 내비게이션(복무·캘린더·설정)으로 메인 화면을 전환한다. 탭 상태는 유지된다.
8. 캘린더: 월 그리드에서 휴가·일정·당직·기타 일정을 기간으로 등록/수정/삭제
   (기간 일정은 걸치는 모든 날짜에 점 표시). 서버 저장이므로 재설치·재로그인 후에도 유지된다.
9. 월급 표시: 지급 규정(공무원보수규정 제20조·제22조, 병 인사관리 훈령)대로 지급일과 금액을 계산한다.
   - 정규 지급일은 매월 10일이고 그 달분을 미리 주는 선급이다. 10일이 토·일·공휴일이면 그 전날 지급한다.
   - 입대한 달·전역하는 달은 복무일수로 일할한다: `월봉급액 × 복무일수 ÷ 그 달의 일수`.
   - 급여자료 마감일이 매월 20일이라, 20일 이후 입대자는 그 달 10일 급여에 반영되지 않는다.
     이 경우 **다음 달 25일에 첫 급여**를 받고, 그 금액에는 **입대한 달(일할)과 다음 달(전액)**이 함께 들어간다.
     20일 이전 입대자는 다음 달 10일에 같은 방식으로 첫 급여를 받는다.
   - 진급은 최저복무기간(이병 2개월·일병 6개월·상병 6개월)을 채운 뒤 **다음 달 1일자 발령**이다.
     입대일이 1일이면 그 달 1일자다. 따라서 한 달 안에서 계급이 바뀌지 않고, 진급월도 일할이 아니다.
   - 봉급액은 2026년 병 봉급표(이병 75만·일병 90만·상병 120만·병장 150만)이며 수당·공제는 반영하지 않는다.
   - 예: 2026-09-28 입영(883기) → **10/25 첫 급여 825,000원**(9월 3일분 75,000원 + 10월분 750,000원),
     11/10 750,000원(이병), 12/10 900,000원(12/1 일병), 2028-06-10 1,350,000원(6/27 전역 일할).
   - 복무 화면에 **전역까지 받는 총 급여**를 지급일 목록 합계로 표시하고, 계급별 합계를 막대로 나눠 보여준다.
     예: 883기 총 24,525,000원(21회 지급) = 이병 1,575,000 + 일병 5,400,000 + 상병 7,200,000 + 병장 10,350,000.

10. 설정: 일정 재수정, 로그아웃, 계정 삭제

## 소셜 로그인·메일 발송 구성

### Google
1. Google Cloud Console 프로젝트 `exicute-506009`에 OAuth 동의 화면(External, Testing, 테스트 사용자 `kimmaze027@gmail.com`)이 구성돼 있다.
2. **Android** OAuth 클라이언트 `rokaf-t-android` 생성 완료: 패키지 `kr.kimmaze.rokaf_t`,
   SHA-1 `b92ceebd0db29daa090905c1a81fad02c1974717` (`uSzuvQ2ynaoJCQXBqB+tAsGXRxc=` base64).
3. **Web** OAuth 클라이언트 `rokaf-t-web` 생성 완료:
   `77149247483-pgbdgk0qlil1kbf8jmfo8djpeh8ip3rc.apps.googleusercontent.com`.
4. 서버: `GOOGLE_CLIENT_IDS=<web client id>` — ID 토큰 `aud` 검증에 사용.
5. 앱: `--dart-define=GOOGLE_SERVER_CLIENT_ID=<web client id>`로 빌드.
6. 테스트 사용자(최대 100명)에 로그인할 Google 계정을 추가한다.

### Kakao
1. [Kakao Developers](https://developers.kakao.com)에서 앱 생성 → **네이티브 앱 키**, **앱 ID** 확보.
2. 플랫폼 > Android 등록: 패키지 `kr.kimmaze.rokaf_t`, 키 해시
   `uSzuvQ2ynaoJCQXBqB+tAsGXRxc=`(base64 SHA-1), 마켓 미등록.
3. 카카오 로그인 활성화, 동의항목에서 이메일(선택) 설정.
4. 서버: `KAKAO_APP_ID=<앱 ID>` — 토큰이 이 앱 소속인지 검증.
5. 앱: `--dart-define=KAKAO_NATIVE_APP_KEY=<네이티브 앱 키>`로 빌드.

### 이메일 (SMTP)
- `server/.env`(예시: `server/.env.example`)에 `SMTP_HOST`/`SMTP_PORT`/`SMTP_USER`/`SMTP_PASS`/`MAIL_FROM`을 설정하면
  인증 코드가 실제 메일로 발송된다. 미설정 시 기존처럼 서버 로그로만 출력된다.
- 발송 실패 시 가입/재전송은 `502 MAIL_SEND_FAILED`로 응답하고 코드 레코드를 만들지 않는다.

### 빌드 예시

```bash
cd app
flutter build apk --release \
  --dart-define=GOOGLE_SERVER_CLIENT_ID=<web client id> \
  --dart-define=KAKAO_NATIVE_APP_KEY=<native app key>
```

## 현재 제약

- 소셜 로그인 버튼은 위 키가 빌드에 주입된 경우에만 활성화된다. 키가 없으면 비활성으로 표시한다.
- Naver·Apple 로그인은 서버 검증 코드만 있고 앱 UI는 제공하지 않는다(이번 요청 범위 밖).
- 수집 파이프라인(병무청 PDF/HTML 파서, GitHub Actions 배치)은 미구현이며,
  `data/classes.json`은 명세 §8의 검증된 범위(887~898기)만 포함한다.
- 이 개발 머신의 Flutter 3.22 캐시는 x86_64 AOT 도구만 있어 release 빌드가
  불가능했다. Flutter 3.50.1로 SDK를 올려 release APK를 생성한다.
