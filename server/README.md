# rokaf-t-server

공군 기수 데이터 배포와 사용자 인증·온보딩 프로필을 담당하는 Bun + SQLite 백엔드입니다.

## 실행

```bash
cd server
bun run src/index.ts
```

기본 바인딩은 `127.0.0.1:8788`(루프백)입니다. 공개 주소는 Cloudflare Tunnel(`kimmiro`)을 통해
`https://rokaf-api.kimmiro.com` → `http://localhost:8788`로 연결됩니다(터널 설정: `~/.cloudflared/config.yml`).

| 환경 변수 | 기본값 | 설명 |
| --- | --- | --- |
| `PORT` | `8788` | 수신 포트 |
| `HOST` | `127.0.0.1` | 바인딩 주소 |
| `DB_PATH` | `server/data/rokaf.db` | SQLite 파일 |
| `CLASSES_PATH` | `data/classes.json` | 배포할 기수 데이터 |
| `REQUIRE_EMAIL_VERIFICATION` | `true` | 이메일 소유 확인 요구 |
| `DEV_EXPOSE_EMAIL_CODE` | `0` | `1`이면 가입/재전송 응답에 인증 코드 포함(개발용) |
| `SMTP_HOST` | (없음) | 설정하면 인증 코드를 실제 메일로 발송합니다. 없으면 콘솔 로그 모드 |
| `SMTP_PORT` | `587` | SMTP 포트. 465는 implicit TLS |
| `SMTP_SECURE` | `465`면 `true` | TLS 사용 여부(587은 STARTTLS) |
| `SMTP_USER` / `SMTP_PASS` | (없음) | SMTP 인증 정보 |
| `MAIL_FROM` / `MAIL_FROM_NAME` | `SMTP_USER` / `공군 기수` | 발신 주소·이름 |
| `GOOGLE_CLIENT_IDS` | (없음) | Google idToken `aud` 허용 목록(쉼표 구분). 비우면 aud 미검사 |
| `KAKAO_APP_ID` | (없음) | 카카오 앱 ID. 설정 시 토큰이 이 앱 소속인지 검증 |

`server/.env`(예시: `server/.env.example`)에 값을 넣으면 Bun이 자동으로 읽는다. `SMTP_HOST`가 없으면 인증 코드가 서버 콘솔에 `[email] <주소> 인증 코드: NNNNNN`으로 출력됩니다. `SMTP_HOST`가 있는데 발송에 실패하면 가입/재전송은 `502 MAIL_SEND_FAILED`로 응답하고 코드 레코드를 남기지 않습니다.

## API

| 메서드 | 경로 | 설명 |
| --- | --- | --- |
| `GET` | `/health` | 헬스 체크 |
| `GET` | `/data/classes.json` (`/v1/data/classes.json`) | 기수 데이터, `ETag` 조건부 요청 지원 |
| `POST` | `/v1/auth/email/register` | 이메일 회원가입 → 인증 코드 발급 |
| `POST` | `/v1/auth/email/verify` | 인증 코드 확인 → 토큰 발급 |
| `POST` | `/v1/auth/email/resend` | 인증 코드 재전송 |
| `POST` | `/v1/auth/login` | 이메일 로그인 |
| `POST` | `/v1/auth/refresh` | 리프레시 토큰 회전 |
| `POST` | `/v1/auth/logout` | 로그아웃 |
| `GET` | `/v1/auth/oauth/providers` | 사용 가능한 로그인 수단과 메일 발송 방식 |
| `POST` | `/v1/auth/oauth/:provider` | `google`(idToken)/`kakao`·`naver`(access token) 로그인 |
| `GET` | `/v1/me` | 내 프로필 |
| `PATCH` | `/v1/me` | 기수·일정·온보딩 상태 수정 |
| `DELETE` | `/v1/me` | 계정 삭제 |
| `GET` | `/v1/events?from=&to=` | 기간과 겹치는 일정 목록 (`YYYY-MM-DD`, 선택) |
| `POST` | `/v1/events` | 일정 생성 (`kind`: `leave`/`schedule`/`duty`/`etc`) |
| `PATCH` | `/v1/events/:id` | 일정 수정 (부분 필드, `endDate: null`로 종료일 해제) |
| `DELETE` | `/v1/events/:id` | 일정 삭제 |
| `GET` | `/v1/pay` | 입영일·전역일 기준 지급일 목록: 매월 10일 선급, 입영월·전역월 일할, 20일 이후 입대자는 다음 달 25일 첫 급여(입영월+다음 달), 진급은 매월 1일자 |

인증은 `Authorization: Bearer <accessToken>` 헤더를 사용합니다. Access 토큰 24시간, 리프레시 토큰 30일이며 리프레시 시 기존 토큰은 폐기됩니다.

## 테스트

```bash
cd server && bun test
```
