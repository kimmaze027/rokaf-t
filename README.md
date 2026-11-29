# rokaf-t

공군 기수별 입대일·수료일·전역일을 AI 없이 결정론적으로 파싱하고, 기수 기반 온보딩과 다중 로그인을 지원하는 서비스의 기획 및 기능 명세 저장소입니다.

## Quick start

현재 단계는 핵심 기능 명세 작성 단계입니다.

- 기능 명세서: [`docs/SPEC.md`](./docs/SPEC.md)
  - 공군 기수별 입대일·수료일·전역일 결정론적 파싱 및 정적 JSON 배포 명세
  - 다중 로그인/회원가입(Google·Naver·Kakao·Apple·이메일) 및 최초 가입 온보딩(기수 입력 → 입영·전역일 확인 → 수동 수정) 명세
- 수집 파이프라인 및 앱 구현 코드는 명세 확정 후 순차 추가 예정입니다.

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

구현 단계 진입 시 Python(수집·검증 스크립트) 및 관련 테스트 스위트를 추가할 예정입니다.

- 기본 브랜치 전략: GitHub Flow (`main` 기준 PR 머지)
- 저장소 내 문서 및 코드 주석 언어: 한국어 (저장소 소유자 명시 설정)

## Deployment

- 데이터 산출물(`data/classes.json`)은 GitHub Actions 스케줄러를 통해 자동 갱신하며, 정적 CDN(GitHub Raw / Cloudflare Pages / R2 등)으로 배포하는 구조를 전제로 합니다.

## License

MIT License — Owner: `kimmaze027`
