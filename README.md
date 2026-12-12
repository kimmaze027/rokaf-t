# rokaf-t

공군 기수별 입대일·수료일·전역일을 AI 없이 결정론적으로 파싱하고, 기수 기반 온보딩과 다중 로그인을 지원하는 서비스의 기획 및 기능 명세 저장소입니다.

## Quick start

- 기능 명세서: [`docs/SPEC.md`](./docs/SPEC.md)
- Android 앱(Flutter): [`app/`](./app) — 로그인·이메일 인증, 기수 온보딩(확인/수동 수정), D-Day 대시보드
- 앱 기능: 로그인·이메일 인증, 기수 온보딩, D-Day 대시보드, 캘린더(휴가·일정), 매월 10일 월급일·계급별 봉급 표시
- 백엔드(Bun + SQLite): [`server/`](./server) — 인증/프로필/일정/월급 API, 이메일 인증 코드, `classes.json` ETag 배포
- 기수 데이터: `data/classes.json` (현재 병무청 공식 자료로 검증된 887~898기)

```bash
# 백엔드 (127.0.0.1:8788 바인딩, https://rokaf-api.kimmiro.com 으로 공개)
cd server && bun run src/index.ts

# 서버 테스트
cd server && bun test

# 앱 의존성/테스트
cd app && flutter pub get && flutter test

# 데이터 재생성 + 앱 번들 사본 동기화
python3 scripts/generate_classes.py
python3 scripts/sync_app_assets.py
```

앱은 기본적으로 `https://rokaf-api.kimmiro.com`(Cloudflare Tunnel)과 통신한다. 다른 주소는
`--dart-define=API_BASE=https://...`로 교체한다.

## Configuration

핵심 파싱 소스(병무청 공군 공지사항 PDF 및 공군 모집계획 HTML)는 별도 인증키나 로그인이 필요 없습니다.
보조 지표(실시간 지원율 등)를 공공데이터포털 Open API로 확장할 경우에만 환경 변수를 사용하며, 템플릿은 [`.env.example`](./.env.example)에 정의되어 있습니다.

## Architecture

전체 파이프라인은 **앱 내 직접 스크래핑 금지** 및 **AI(LLM/OCR) 미사용**을 원칙으로 합니다.

```text
[정적 과거 시드 (1기 ~ 2025년)]
              │
              ▼ (병합)
[GitHub Actions 일간 배치 (Python 순수 코드 / AI 미사용)]
  ├─ 1) 병무청 공군 공지사항(gesipan_id=71) 연간 모집일정 PDF 표 추출
  ├─ 2) 병무청 공군 모집계획(gesipan_id=95) 월별 확정 HTML 정규식 추출
  ├─ 3) 법정 복무기간 공식으로 전역일 자동 산출
  └─ 4) 무결성 검증(Sanity Check) 통과 시에만 배포
              │
              ▼
[단일 정적 JSON (data/classes.json, ~30KB)] ──▶ [앱 번들 + 백그라운드 동기화]
```

세부 데이터 소스, 파싱 규칙, 전역일 계산 공식, JSON 스키마 및 장애 대응 정책은 [`docs/SPEC.md`](./docs/SPEC.md)를 참고하세요.

## Development

- `scripts/generate_classes.py` — 명세 §4 전역일 공식과 §6 무결성 검증을 구현한 데이터 생성기 (현재는 검증된 887~898기 시드)
- `server/` — 인증(이메일 소셜 토큰 검증 포함), 온보딩 프로필, `classes.json` ETag 배포 API와 bun 테스트
- `app/` — Flutter Android 클라이언트. 오프라인 번들 + ETag 동기화, 일정 변경 감지
- 수집 파이프라인(병무청 PDF/HTML 파서, GitHub Actions)은 아직 미구현입니다.

- 기본 브랜치 전략: GitHub Flow (`main` 기준 PR 머지)
- 저장소 내 문서 및 코드 주석 언어: 한국어 (저장소 소유자 명시 설정)

## Deployment

- 데이터 산출물(`data/classes.json`)은 GitHub Actions 스케줄러를 통해 자동 갱신하며, 정적 CDN(GitHub Raw / Cloudflare Pages / R2 등)으로 배포하는 구조를 전제로 합니다.

## License

MIT License — Owner: `kimmaze027`
