/** 서버 API 테스트 (bun test). 임시 SQLite 파일과 실제 classes.json을 사용한다. */
import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createApp, type AppApi } from "../src/app";
import { Store, type Profile } from "../src/store";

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
