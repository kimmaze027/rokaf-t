/** 서버 API 테스트 (bun test). 임시 SQLite 파일과 실제 classes.json을 사용한다. */
import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createApp, type AppApi } from "../src/app";
import { Store, type Profile } from "../src/store";
import { buildPaySchedule, promotionDates } from "../src/pay";

const round = (value: number) => Math.round(value);

const CLASSES = new URL("../../data/classes.json", import.meta.url).pathname;

interface ErrorBody {
  error: { code: string; message: string };
}
interface AuthBody {
  accessToken: string;
  refreshToken: string;
  expiresIn: number;
  profile: Profile;
  verificationRequired?: boolean;
  devCode?: string;
}
interface ProfileBody {
  profile: Profile;
}
interface ClassesBody {
  latestGeneration: number;
  generations: Record<string, { enlistDate: string }>;
}

let dir: string;
let store: Store;
let app: AppApi;

beforeAll(() => {
  dir = mkdtempSync(join(tmpdir(), "rokaf-t-server-"));
  store = new Store(join(dir, "test.db"));
  app = createApp({
    store,
    classesPath: CLASSES,
    requireEmailVerification: true,
    exposeCodeInResponse: true,
    log: () => {},
  });
});

afterAll(() => {
  store.close();
  rmSync(dir, { recursive: true, force: true });
});

// 테스트 호출자는 응답 형태를 타입 인자로 공급한다.
async function call<T = unknown>(
  method: string,
  path: string,
  body?: unknown,
  token?: string,
  headers: Record<string, string> = {},
) {
  const response = await app.fetch(
    new Request(`http://localhost${path}`, {
      method,
      headers: {
        ...(body === undefined ? {} : { "Content-Type": "application/json" }),
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
        ...headers,
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    }),
  );
  const text = await response.text();
  return {
    status: response.status,
    headers: response.headers,
    json: text ? (JSON.parse(text) as T) : null,
  };
}

const email = "tester@example.com";
const password = "password1234";
let verificationCode = "";
let accessToken = "";
let refreshToken = "";

describe("데이터 배포", () => {
  test("health", async () => {
    const res = await call<{ ok: boolean }>("GET", "/health");
    expect(res.status).toBe(200);
    expect(res.json?.ok).toBe(true);
  });

  test("classes.json + ETag 캐시", async () => {
    const first = await call<ClassesBody>("GET", "/data/classes.json");
    expect(first.status).toBe(200);
    expect(first.json?.latestGeneration).toBe(898);
    expect(first.json?.generations["889"]?.enlistDate).toBe("2027-03-15");
    const etag = first.headers.get("etag");
    expect(etag).toBeTruthy();

    const cached = await call("GET", "/v1/data/classes.json", undefined, undefined, {
      "If-None-Match": etag!,
    });
    expect(cached.status).toBe(304);
  });
});

describe("이메일 가입/인증/로그인", () => {
  test("가입 시 인증 코드 발급", async () => {
    const res = await call<AuthBody>("POST", "/v1/auth/email/register", {
      email,
      password,
    });
    expect(res.status).toBe(201);
    expect(res.json?.verificationRequired).toBe(true);
    verificationCode = res.json?.devCode ?? "";
    expect(verificationCode).toMatch(/^\d{6}$/);
  });

  test("중복 이메일 가입 거부", async () => {
    const res = await call<ErrorBody>("POST", "/v1/auth/email/register", {
      email,
      password,
    });
    expect(res.status).toBe(409);
    expect(res.json?.error.code).toBe("EMAIL_EXISTS");
  });

  test("인증 전 로그인 차단", async () => {
    const res = await call<ErrorBody>("POST", "/v1/auth/login", { email, password });
    expect(res.status).toBe(403);
    expect(res.json?.error.code).toBe("EMAIL_NOT_VERIFIED");
  });

  test("잘못된 코드 거부", async () => {
    const res = await call<ErrorBody>("POST", "/v1/auth/email/verify", {
      email,
      code: "000000",
    });
    expect(res.status).toBe(400);
    expect(res.json?.error.code).toBe("INVALID_CODE");
  });

  test("인증 성공 후 토큰 발급", async () => {
    const res = await call<AuthBody>("POST", "/v1/auth/email/verify", {
      email,
      code: verificationCode,
    });
    expect(res.status).toBe(200);
    accessToken = res.json?.accessToken ?? "";
    refreshToken = res.json?.refreshToken ?? "";
    expect(res.json?.profile.onboardingCompleted).toBe(false);
    expect(res.json?.profile.authProvider).toBe("email");
  });

  test("로그인 성공", async () => {
    const res = await call<AuthBody>("POST", "/v1/auth/login", { email, password });
    expect(res.status).toBe(200);
    expect(res.json?.refreshToken).toBeTruthy();
  });

  test("잘못된 비밀번호 거부", async () => {
    const res = await call("POST", "/v1/auth/login", {
      email,
      password: "wrong-password",
    });
    expect(res.status).toBe(401);
  });
});

describe("온보딩 프로필", () => {
  test("인증 없이 접근 불가", async () => {
    const res = await call("GET", "/v1/me");
    expect(res.status).toBe(401);
  });

  test("온보딩 완료 저장", async () => {
    const res = await call<ProfileBody>(
      "PATCH",
      "/v1/me",
      {
        generation: 889,
        enlistDate: "2027-03-15",
        graduationDate: "2027-04-16",
        dischargeDate: "2028-12-14",
        isCustomDate: false,
        onboardingCompleted: true,
      },
      accessToken,
    );
    expect(res.status).toBe(200);
    expect(res.json?.profile.generation).toBe(889);
    expect(res.json?.profile.onboardingCompleted).toBe(true);
  });

  test("입영일 >= 전역일 거부", async () => {
    const res = await call<ErrorBody>(
      "PATCH",
      "/v1/me",
      { enlistDate: "2028-12-14", dischargeDate: "2027-03-15" },
      accessToken,
    );
    expect(res.status).toBe(422);
    expect(res.json?.error.code).toBe("INVALID_DATE_RANGE");
  });

  test("기수 범위 검증", async () => {
    const res = await call<ErrorBody>(
      "PATCH",
      "/v1/me",
      { generation: 0 },
      accessToken,
    );
    expect(res.status).toBe(422);
    expect(res.json?.error.code).toBe("INVALID_GENERATION");
  });

  test("온보딩 미완료로 되돌릴 때는 필수값 검사 없음", async () => {
    const res = await call<ProfileBody>(
      "PATCH",
      "/v1/me",
      { onboardingCompleted: false },
      accessToken,
    );
    expect(res.status).toBe(200);
    expect(res.json?.profile.onboardingCompleted).toBe(false);
  });

  test("리프레시 토큰 회전 및 재사용 차단", async () => {
    const refreshed = await call<AuthBody>("POST", "/v1/auth/refresh", {
      refreshToken,
    });
    expect(refreshed.status).toBe(200);
    const reused = await call("POST", "/v1/auth/refresh", { refreshToken });
    expect(reused.status).toBe(401);
    refreshToken = refreshed.json?.refreshToken ?? "";
  });

  test("로그아웃 후 토큰 무효화", async () => {
    const res = await call("POST", "/v1/auth/logout", { refreshToken }, accessToken);
    expect(res.status).toBe(204);
    const me = await call("GET", "/v1/me", undefined, accessToken);
    expect(me.status).toBe(401);
  });

  test("계정 삭제", async () => {
    const login = await call<AuthBody>("POST", "/v1/auth/login", { email, password });
    const del = await call(
      "DELETE",
      "/v1/me",
      undefined,
      login.json?.accessToken,
    );
    expect(del.status).toBe(204);
    const again = await call("POST", "/v1/auth/login", { email, password });
    expect(again.status).toBe(401);
  });
});

describe("로그인 수단 안내", () => {
  test("providers: 소셜 3종 가능, Apple 불가, 메일은 로그 모드", async () => {
    const res = await call<{
      providers: Record<string, boolean>;
      emailVerification: { delivery: string };
      audienceCheck: { google: boolean; kakao: boolean };
    }>("GET", "/v1/auth/oauth/providers");
    expect(res.status).toBe(200);
    expect(res.json?.providers.google).toBe(true);
    expect(res.json?.providers.kakao).toBe(true);
    expect(res.json?.providers.naver).toBe(true);
    expect(res.json?.providers.apple).toBe(false);
    expect(res.json?.emailVerification.delivery).toBe("log");
    expect(res.json?.audienceCheck.google).toBe(false);
    expect(res.json?.audienceCheck.kakao).toBe(false);
  });
});

describe("SMTP 발송 실패 처리", () => {
  test("메일 발송 실패 시 502, 코드 미생성", async () => {
    const failing = createApp({
      store,
      classesPath: CLASSES,
      requireEmailVerification: true,
      exposeCodeInResponse: true,
      mailer: {
        sendVerificationCode: async () => {
          throw new Error("smtp down");
        },
      },
      log: () => {},
    });
    const target = "smtp-fail@example.com";
    const response = await failing.fetch(
      new Request("http://localhost/v1/auth/email/register", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: target, password: "password1234" }),
      }),
    );
    expect(response.status).toBe(502);
    const body = (await response.json()) as { error: { code: string } };
    expect(body.error.code).toBe("MAIL_SEND_FAILED");

    const verify = await failing.fetch(
      new Request("http://localhost/v1/auth/email/verify", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: target, code: "000000" }),
      }),
    );
    expect(verify.status).toBe(410);
    const verifyBody = (await verify.json()) as { error: { code: string } };
    expect(verifyBody.error.code).toBe("CODE_EXPIRED");
  });
});

describe("일정(캘린더)", () => {
  const email = "calendar@example.com";
  const password = "password1234";
  let token = "";
  let eventId = "";
  let otherToken = "";

  test("가입·인증·온보딩 준비", async () => {
    const reg = await call<AuthBody>("POST", "/v1/auth/email/register", {
      email,
      password,
    });
    const verify = await call<AuthBody>("POST", "/v1/auth/email/verify", {
      email,
      code: reg.json?.devCode ?? "",
    });
    token = verify.json?.accessToken ?? "";
    const onboard = await call<ProfileBody>(
      "PATCH",
      "/v1/me",
      {
        generation: 884,
        enlistDate: "2026-10-26",
        dischargeDate: "2028-07-25",
        onboardingCompleted: true,
      },
      token,
    );
    expect(onboard.status).toBe(200);

    const other = await call<AuthBody>("POST", "/v1/auth/email/register", {
      email: "calendar2@example.com",
      password,
    });
    const otherVerify = await call<AuthBody>("POST", "/v1/auth/email/verify", {
      email: "calendar2@example.com",
      code: other.json?.devCode ?? "",
    });
    otherToken = otherVerify.json?.accessToken ?? "";
  });

  test("인증 없이 접근 불가", async () => {
    const res = await call("GET", "/v1/events");
    expect(res.status).toBe(401);
  });

  test("휴가 일정 생성", async () => {
    const res = await call<{ event: { id: string; kind: string; title: string } }>(
      "POST",
      "/v1/events",
      {
        kind: "leave",
        title: "포상휴가",
        startDate: "2027-04-01",
        endDate: "2027-04-05",
        memo: "부모님 방문",
      },
      token,
    );
    expect(res.status).toBe(201);
    expect(res.json?.event.kind).toBe("leave");
    expect(res.json?.event.title).toBe("포상휴가");
    eventId = res.json?.event.id ?? "";
    expect(eventId).not.toBe("");
  });

  test("기간 조회는 겹치는 일정을 포함한다", async () => {
    const inside = await call<{ events: unknown[] }>(
      "GET",
      "/v1/events?from=2027-04-03&to=2027-04-10",
      undefined,
      token,
    );
    expect(inside.json?.events.length).toBe(1);
    const outside = await call<{ events: unknown[] }>(
      "GET",
      "/v1/events?from=2027-05-01&to=2027-05-31",
      undefined,
      token,
    );
    expect(outside.json?.events.length).toBe(0);
  });

  test("잘못된 입력 거부", async () => {
    const badKind = await call<ErrorBody>(
      "POST",
      "/v1/events",
      { kind: "vacation", title: "x", startDate: "2027-04-01" },
      token,
    );
    expect(badKind.status).toBe(422);
    expect(badKind.json?.error.code).toBe("INVALID_KIND");

    const badRange = await call<ErrorBody>(
      "POST",
      "/v1/events",
      { kind: "leave", title: "x", startDate: "2027-04-05", endDate: "2027-04-01" },
      token,
    );
    expect(badRange.status).toBe(422);
    expect(badRange.json?.error.code).toBe("INVALID_DATE_RANGE");

    const emptyTitle = await call<ErrorBody>(
      "POST",
      "/v1/events",
      { kind: "leave", title: "   ", startDate: "2027-04-01" },
      token,
    );
    expect(emptyTitle.status).toBe(422);
  });

  test("일정 수정", async () => {
    const res = await call<{ event: { title: string; endDate: string | null } }>(
      "PATCH",
      `/v1/events/${eventId}`,
      { title: "포상휴가(변경)", endDate: null },
      token,
    );
    expect(res.status).toBe(200);
    expect(res.json?.event.title).toBe("포상휴가(변경)");
    expect(res.json?.event.endDate).toBeNull();
  });

  test("다른 사용자의 일정은 보이지 않고 수정 불가", async () => {
    const list = await call<{ events: unknown[] }>("GET", "/v1/events", undefined, otherToken);
    expect(list.json?.events.length).toBe(0);
    const patch = await call<ErrorBody>(
      "PATCH",
      `/v1/events/${eventId}`,
      { title: "탈취" },
      otherToken,
    );
    expect(patch.status).toBe(404);
    expect(patch.json?.error.code).toBe("EVENT_NOT_FOUND");
  });

  test("일정 삭제", async () => {
    const del = await call("DELETE", `/v1/events/${eventId}`, undefined, token);
    expect(del.status).toBe(204);
    const again = await call("DELETE", `/v1/events/${eventId}`, undefined, token);
    expect(again.status).toBe(404);
    const list = await call<{ events: unknown[] }>("GET", "/v1/events", undefined, token);
    expect(list.json?.events.length).toBe(0);
  });

  test("월급일 산출", async () => {
    const res = await call<{
      paydays: {
        date: string;
        kind: string;
        rank: string;
        amount: number;
        serviceMonth: number;
        prorated: boolean;
        periodStart: string;
        periodEnd: string;
      }[];
      note: string;
    }>("GET", "/v1/pay", undefined, token);
    expect(res.status).toBe(200);
    const paydays = res.json?.paydays ?? [];
    // 2026-10-26 입영(급여자료 마감 20일 이후): 첫 급여는 11월 25일,
    // 10월 26일~31일(6일) + 11월 전액이 한 번에 들어온다.
    expect(paydays[0]).toMatchObject({
      date: "2026-11-25",
      kind: "first",
      rank: "이병",
      amount: 895_161,
      prorated: true,
      periodStart: "2026-10-26",
      periodEnd: "2026-11-30",
    });
    // 10월 26일 입영 → 2개월 완료 12월 26일 → 일병 진급은 2027년 1월 1일자.
    expect(paydays[1]).toMatchObject({
      date: "2026-12-10",
      kind: "regular",
      rank: "이병",
      amount: 750_000,
      prorated: false,
    });
    expect(paydays[2]).toMatchObject({
      date: "2027-01-10",
      kind: "regular",
      rank: "일병",
      amount: 900_000,
    });
    const last = paydays[paydays.length - 1];
    // 전역월(2028-07-25)은 25일분 일할 계산.
    expect(last).toMatchObject({
      date: "2028-07-10",
      kind: "regular",
      rank: "병장",
      amount: 1_209_677,
      periodStart: "2028-07-01",
      periodEnd: "2028-07-25",
    });
    // 첫 급여(2개월분) + 이후 20개월 = 21회
    expect(paydays.length).toBe(21);
    expect(res.json?.note).toContain("기본봉급");
  });

  test("9월 28일 입영: 첫 급여는 10월 25일(9월분+10월분)", () => {
    const paydays = buildPaySchedule("2026-09-28", "2028-06-27");
    // 9월은 3일 일할(75,000원), 10월은 전액(750,000원)
    expect(paydays[0]).toMatchObject({
      date: "2026-10-25",
      kind: "first",
      rank: "이병",
      amount: 825_000,
      prorated: true,
      periodStart: "2026-09-28",
      periodEnd: "2026-10-31",
    });
    // 진급은 매월 1일자: 12/1 일병, 6/1 상병, 12/1 병장
    expect(promotionDates("2026-09-28")).toEqual([
      { rank: "일병", date: "2026-12-01" },
      { rank: "상병", date: "2027-06-01" },
      { rank: "병장", date: "2027-12-01" },
    ]);
    expect(paydays[1]).toMatchObject({ date: "2026-11-10", rank: "이병", amount: 750_000 });
    expect(paydays[2]).toMatchObject({ date: "2026-12-10", rank: "일병", amount: 900_000 });
    // 전역일 6/27: 6월분은 27일 일할.
    expect(paydays[paydays.length - 1]).toMatchObject({
      date: "2028-06-10",
      rank: "병장",
      amount: 1_350_000,
      prorated: true,
    });
    expect(paydays.length).toBe(21);
  });

  test("입영일이 20일 이전이면 다음 달 10일에 첫 급여", () => {
    // 2026-12-07 입영: 12월 7~31일(25일) + 2027년 1월 전액
    const paydays = buildPaySchedule("2026-12-07", "2028-09-06");
    expect(paydays[0]).toMatchObject({
      date: "2027-01-10",
      kind: "first",
      serviceMonth: 2,
      rank: "이병",
      amount: round(750_000 * 25 / 31) + 750_000,
      prorated: true,
    });
    expect(paydays[1]).toMatchObject({ date: "2027-02-10", rank: "이병", amount: 750_000 });
  });

  test("온보딩 미완료면 월급일 조회 거부", async () => {
    const res = await call<ErrorBody>("GET", "/v1/pay", undefined, otherToken);
    expect(res.status).toBe(409);
    expect(res.json?.error.code).toBe("PROFILE_INCOMPLETE");
  });
});

describe("일정 생성 시 endDate 생략/null 허용", () => {
  test("endDate null로 생성 성공", async () => {
    const reg = await call<AuthBody>("POST", "/v1/auth/email/register", {
      email: "single@example.com",
      password: "password1234",
    });
    const verify = await call<AuthBody>("POST", "/v1/auth/email/verify", {
      email: "single@example.com",
      code: reg.json?.devCode ?? "",
    });
    const token = verify.json?.accessToken ?? "";
    const res = await call<{ event: { endDate: string | null } }>(
      "POST",
      "/v1/events",
      { kind: "schedule", title: "외박", startDate: "2026-12-20", endDate: null },
      token,
    );
    expect(res.status).toBe(201);
    expect(res.json?.event.endDate).toBeNull();
  });
});
