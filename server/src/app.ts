/** HTTP API: 인증(이메일/소셜), 프로필 온보딩, classes.json 배포. */
import { readFileSync } from "node:fs";
import type { Mailer } from "./mailer";
import { RANK_PAY, buildPaySchedule } from "./pay";
import {
  EVENT_KINDS,
  Store,
  toEvent,
  toProfile,
  type AuthProvider,
  type EventKind,
  type Profile,
} from "./store";
import {
  ApiError,
  errorResponse,
  isEmail,
  isIsoDate,
  jsonResponse,
  nowIso,
  plusSeconds,
  randomToken,
  sha256,
} from "./util";

export interface AppOptions {
  store: Store;
  classesPath: string;
  /** 이메일 소유 확인을 요구할지 여부 (기본 true). */
  requireEmailVerification?: boolean;
  /** 개발/테스트용: 인증 코드를 응답에 포함한다. */
  exposeCodeInResponse?: boolean;
  /** 인증 코드를 실제로 발송하는 SMTP 발송기. 없으면 서버 로그로만 남긴다. */
  mailer?: Mailer | null;
  /** Google idToken의 aud 허용 목록. 비어 있으면 검사하지 않는다. */
  googleClientIds?: string[];
  /** 카카오 앱 ID. 설정 시 카카오 토큰이 이 앱 소속인지 검증한다. */
  kakaoAppId?: string;
  log?: (message: string) => void;
}

const ACCESS_TTL_SECONDS = 60 * 60 * 24;
const REFRESH_TTL_SECONDS = 60 * 60 * 24 * 30;
const CODE_TTL_SECONDS = 10 * 60;
const MAX_CODE_ATTEMPTS = 5;

interface ClassesCache {
  mtimeMs: number;
  body: string;
  etag: string;
}

const PROVIDERS: AuthProvider[] = ["google", "naver", "kakao", "apple", "email"];

export interface AppApi {
  store: Store;
  fetch(req: Request): Promise<Response>;
}

export function createApp(options: AppOptions): AppApi {
  const { store, classesPath } = options;
  const requireEmailVerification = options.requireEmailVerification ?? true;
  const exposeCode = options.exposeCodeInResponse ?? false;
  const mailer = options.mailer ?? null;
  const googleClientIds = options.googleClientIds ?? [];
  const kakaoAppId = options.kakaoAppId?.trim() || null;
  const log = options.log ?? ((m: string) => console.log(m));

  let classesCache: ClassesCache | null = null;

  function loadClasses(): ClassesCache {
    const file = Bun.file(classesPath);
    if (!file.size) {
      throw new ApiError(503, "DATA_UNAVAILABLE", "기수 데이터 파일을 찾을 수 없습니다.");
    }
    const mtimeMs = file.lastModified;
    if (classesCache && classesCache.mtimeMs === mtimeMs) {
      return classesCache;
    }
    const body = readFileSync(classesPath, "utf8");
    classesCache = {
      mtimeMs,
      body,
      etag: `"${sha256(body).slice(0, 32)}"`,
    };
    return classesCache;
  }

  function issueTokens(userId: string) {
    const accessToken = randomToken();
    const refreshToken = randomToken();
    store.saveToken(accessToken, userId, "access", plusSeconds(ACCESS_TTL_SECONDS));
    store.saveToken(refreshToken, userId, "refresh", plusSeconds(REFRESH_TTL_SECONDS));
    return {
      accessToken,
      refreshToken,
      expiresIn: ACCESS_TTL_SECONDS,
    };
  }

  function authPayload(userId: string) {
    const row = store.userById(userId)!;
    return { ...issueTokens(userId), profile: toProfile(row) };
  }

  function requireUser(req: Request) {
    const header = req.headers.get("authorization");
    const token = header?.startsWith("Bearer ") ? header.slice(7).trim() : "";
    if (!token) {
      throw new ApiError(401, "UNAUTHORIZED", "로그인이 필요합니다.");
    }
    const user = store.tokenOwner(token, "access");
    if (!user) {
      throw new ApiError(401, "UNAUTHORIZED", "세션이 만료되었습니다. 다시 로그인해 주세요.");
    }
    return user;
  }

  async function readJson(req: Request): Promise<Record<string, unknown>> {
    try {
      const body = await req.json();
      if (typeof body !== "object" || body === null || Array.isArray(body)) {
        throw new Error("not an object");
      }
      return body as Record<string, unknown>;
    } catch {
      throw new ApiError(400, "INVALID_JSON", "요청 본문이 올바른 JSON 객체가 아닙니다.");
    }
  }

  function newId(): string {
    return `usr_${randomToken(12)}`;
  }

  function newEmailCode(): string {
    const value = crypto.getRandomValues(new Uint32Array(1))[0] % 1_000_000;
    return value.toString().padStart(6, "0");
  }

  async function sendVerificationCode(userId: string, email: string): Promise<string> {
    const code = newEmailCode();
    if (mailer) {
      try {
        await mailer.sendVerificationCode(email, code);
      } catch (error) {
        log(`[email] ${email} 인증 메일 발송 실패: ${(error as Error).message}`);
        throw new ApiError(
          502,
          "MAIL_SEND_FAILED",
          "인증 메일을 보내지 못했습니다. 잠시 후 다시 시도해 주세요.",
        );
      }
    } else {
      // SMTP 미설정(개발 모드): 서버 로그로 코드를 확인한다.
      log(`[email] ${email} 인증 코드: ${code}`);
    }
    store.createEmailCode(userId, "verify", code, CODE_TTL_SECONDS);
    return code;
  }

  // ---------- 라우트 ----------

  async function handle(req: Request, url: URL): Promise<Response> {
    const method = req.method.toUpperCase();
    const path = url.pathname;

    if (method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders() });
    }

    if (method === "GET" && path === "/health") {
      return jsonResponse({ ok: true, service: "rokaf-t-server", time: nowIso() });
    }

    if (
      method === "GET" &&
      (path === "/data/classes.json" || path === "/v1/data/classes.json")
    ) {
      const cache = loadClasses();
      const ifNoneMatch = req.headers.get("if-none-match");
      if (ifNoneMatch && ifNoneMatch === cache.etag) {
        return new Response(null, {
          status: 304,
          headers: { ETag: cache.etag, ...corsHeaders() },
        });
      }
      return new Response(cache.body, {
        status: 200,
        headers: {
          "Content-Type": "application/json; charset=utf-8",
          "Cache-Control": "public, max-age=300",
          ETag: cache.etag,
          ...corsHeaders(),
        },
      });
    }

    if (method === "GET" && path === "/v1/auth/oauth/providers") {
      return jsonResponse({
        providers: { google: true, kakao: true, naver: true, apple: false, email: true },
        emailVerification: { delivery: mailer ? "smtp" : "log" },
        audienceCheck: { google: googleClientIds.length > 0, kakao: kakaoAppId !== null },
      });
    }

    if (path.startsWith("/v1/auth/")) {
      return handleAuth(req, path, method);
    }

    if (path === "/v1/events" || path.startsWith("/v1/events/")) {
      return handleEvents(req, path, method, url);
    }

    if (method === "GET" && path === "/v1/pay") {
      const user = requireUser(req);
      if (!user.enlist_date || !user.discharge_date) {
        throw new ApiError(
          409,
          "PROFILE_INCOMPLETE",
          "온보딩에서 입영일·전역일을 먼저 설정해 주세요.",
        );
      }
      return jsonResponse({
        paydays: buildPaySchedule(user.enlist_date, user.discharge_date),
        rankPay: RANK_PAY,
        note: "기본봉급 기준입니다. 수당·공제에 따라 실수령액은 달라집니다.",
      });
    }

    if (path === "/v1/me") {
      if (method === "GET") {
        const user = requireUser(req);
        return jsonResponse({ profile: toProfile(user) });
      }
      if (method === "PATCH") {
        return handleProfilePatch(req);
      }
      if (method === "DELETE") {
        const user = requireUser(req);
        store.deleteUser(user.id);
        return new Response(null, { status: 204, headers: corsHeaders() });
      }
    }

    throw new ApiError(404, "NOT_FOUND", "요청한 경로를 찾을 수 없습니다.");
  }

  async function handleEvents(
    req: Request,
    path: string,
    method: string,
    url: URL,
  ): Promise<Response> {
    const user = requireUser(req);

    if (path === "/v1/events") {
      if (method === "GET") {
        const from = url.searchParams.get("from") ?? undefined;
        const to = url.searchParams.get("to") ?? undefined;
        if ((from && !isIsoDate(from)) || (to && !isIsoDate(to))) {
          throw new ApiError(422, "INVALID_DATE_RANGE", "from/to는 YYYY-MM-DD 형식이어야 합니다.");
        }
        return jsonResponse({ events: store.listEvents(user.id, from, to).map(toEvent) });
      }
      if (method === "POST") {
        const body = await readJson(req);
        const startDate = readEventDate(body.startDate, "startDate");
        const endDate =
          body.endDate === null || body.endDate === undefined
            ? null
            : readEventDate(body.endDate, "endDate");
        if (endDate !== null && endDate < startDate) {
          throw new ApiError(422, "INVALID_DATE_RANGE", "종료일은 시작일보다 빠를 수 없습니다.");
        }
        const row = store.createEvent({
          id: newId(),
          userId: user.id,
          kind: readEventKind(body.kind),
          title: readEventTitle(body.title),
          startDate,
          endDate,
          memo: readEventMemo(body.memo),
        });
        return jsonResponse({ event: toEvent(row) }, 201);
      }
      throw new ApiError(405, "METHOD_NOT_ALLOWED", "지원하지 않는 메서드입니다.");
    }

    const id = path.slice("/v1/events/".length);
    if (!id || id.includes("/")) {
      throw new ApiError(404, "NOT_FOUND", "요청한 경로를 찾을 수 없습니다.");
    }
    const existing = store.eventById(user.id, id);
    if (!existing) {
      throw new ApiError(404, "EVENT_NOT_FOUND", "일정을 찾을 수 없습니다.");
    }

    if (method === "PATCH") {
      const body = await readJson(req);
      const fields: Parameters<typeof store.updateEvent>[2] = {};
      if ("kind" in body) fields.kind = readEventKind(body.kind);
      if ("title" in body) fields.title = readEventTitle(body.title);
      if ("startDate" in body) fields.start_date = readEventDate(body.startDate, "startDate");
      if ("endDate" in body)
        fields.end_date = body.endDate === null ? null : readEventDate(body.endDate, "endDate");
      if ("memo" in body) fields.memo = readEventMemo(body.memo);

      const start = fields.start_date ?? existing.start_date;
      const end = "end_date" in fields ? fields.end_date : existing.end_date;
      if (end !== null && end < start) {
        throw new ApiError(422, "INVALID_DATE_RANGE", "종료일은 시작일보다 빠를 수 없습니다.");
      }
      const updated = store.updateEvent(user.id, id, fields);
      return jsonResponse({ event: toEvent(updated!) });
    }

    if (method === "DELETE") {
      store.deleteEvent(user.id, id);
      return new Response(null, { status: 204 });
    }

    throw new ApiError(405, "METHOD_NOT_ALLOWED", "지원하지 않는 메서드입니다.");
  }

  function readEventKind(value: unknown): EventKind {
    if (typeof value === "string" && (EVENT_KINDS as string[]).includes(value)) {
      return value as EventKind;
    }
    throw new ApiError(422, "INVALID_KIND", "종류는 leave, schedule, duty, etc 중 하나여야 합니다.");
  }

  function readEventTitle(value: unknown): string {
    if (typeof value === "string") {
      const title = value.trim();
      if (title.length >= 1 && title.length <= 80) {
        return title;
      }
    }
    throw new ApiError(422, "INVALID_TITLE", "제목은 1~80자여야 합니다.");
  }

  function readEventDate(value: unknown, field: string): string {
    if (isIsoDate(value)) {
      return value;
    }
    throw new ApiError(422, "INVALID_DATE", `${field}는 YYYY-MM-DD 형식이어야 합니다.`);
  }

  function readEventMemo(value: unknown): string | null {
    if (value === null || value === undefined) {
      return null;
    }
    if (typeof value === "string" && value.length <= 500) {
      return value.trim() || null;
    }
    throw new ApiError(422, "INVALID_MEMO", "메모는 500자 이하여야 합니다.");
  }

  async function handleAuth(
    req: Request,
    path: string,
    method: string,
  ): Promise<Response> {
    if (method !== "POST") {
      throw new ApiError(405, "METHOD_NOT_ALLOWED", "지원하지 않는 메서드입니다.");
    }

    switch (path) {
      case "/v1/auth/email/register": {
        const body = await readJson(req);
        const email = normalizeEmail(body.email);
        const password = validPassword(body.password);
        if (store.userByEmail(email)) {
          throw new ApiError(
            409,
            "EMAIL_EXISTS",
            "이미 가입된 이메일입니다. 기존 로그인 수단으로 로그인해 주세요.",
          );
        }
        const passwordHash = await Bun.password.hash(password);
        const user = store.createEmailUser(
          newId(),
          email,
          passwordHash,
          !requireEmailVerification,
        );
        if (requireEmailVerification) {
          const code = await sendVerificationCode(user.id, email);
          return jsonResponse(
            {
              verificationRequired: true,
              email,
              ...(exposeCode ? { devCode: code } : {}),
            },
            201,
          );
        }
        return jsonResponse(authPayload(user.id), 201);
      }

      case "/v1/auth/email/verify": {
        const body = await readJson(req);
        const email = normalizeEmail(body.email);
        const code = typeof body.code === "string" ? body.code.trim() : "";
        if (!/^\d{6}$/.test(code)) {
          throw new ApiError(400, "INVALID_CODE", "인증 코드는 6자리 숫자입니다.");
        }
        const user = store.userByEmail(email);
        if (!user) {
          throw new ApiError(404, "USER_NOT_FOUND", "가입된 이메일이 없습니다.");
        }
        if (user.email_verified === 1) {
          return jsonResponse(authPayload(user.id));
        }
        const record = store.latestEmailCode(user.id, "verify");
        if (!record || record.expires_at <= nowIso()) {
          throw new ApiError(
            410,
            "CODE_EXPIRED",
            "인증 코드가 만료되었습니다. 코드를 다시 요청해 주세요.",
          );
        }
        if (record.attempts >= MAX_CODE_ATTEMPTS) {
          throw new ApiError(
            429,
            "TOO_MANY_ATTEMPTS",
            "인증 시도 횟수를 초과했습니다. 코드를 다시 요청해 주세요.",
          );
        }
        if (record.code_hash !== sha256(code)) {
          store.incrementCodeAttempts(record.id);
          throw new ApiError(400, "INVALID_CODE", "인증 코드가 일치하지 않습니다.");
        }
        store.consumeCode(record.id);
        store.markEmailVerified(user.id);
        return jsonResponse(authPayload(user.id));
      }

      case "/v1/auth/email/resend": {
        const body = await readJson(req);
        const email = normalizeEmail(body.email);
        const user = store.userByEmail(email);
        let devCode: string | undefined;
        if (user && user.email_verified === 0) {
          devCode = await sendVerificationCode(user.id, email);
        }
        return jsonResponse(
          { sent: true, ...(exposeCode && devCode ? { devCode } : {}) },
          202,
        );
      }

      case "/v1/auth/login": {
        const body = await readJson(req);
        const email = normalizeEmail(body.email);
        const password = typeof body.password === "string" ? body.password : "";
        const user = store.userByEmail(email);
        if (!user?.password_hash || !(await Bun.password.verify(password, user.password_hash))) {
          throw new ApiError(
            401,
            "INVALID_CREDENTIALS",
            "이메일 또는 비밀번호가 올바르지 않습니다.",
          );
        }
        if (user.email_verified === 0) {
          throw new ApiError(
            403,
            "EMAIL_NOT_VERIFIED",
            "이메일 인증이 필요합니다. 인증 코드를 확인해 주세요.",
          );
        }
        return jsonResponse(authPayload(user.id));
      }

      case "/v1/auth/refresh": {
        const body = await readJson(req);
        const token = typeof body.refreshToken === "string" ? body.refreshToken : "";
        const user = token ? store.tokenOwner(token, "refresh") : null;
        if (!user) {
          throw new ApiError(
            401,
            "INVALID_REFRESH_TOKEN",
            "리프레시 토큰이 유효하지 않습니다. 다시 로그인해 주세요.",
          );
        }
        store.deleteToken(token);
        return jsonResponse(authPayload(user.id));
      }

      case "/v1/auth/logout": {
        const body = await readJson(req).catch(() => ({}) as Record<string, unknown>);
        const refreshToken =
          typeof body.refreshToken === "string" ? body.refreshToken : "";
        if (refreshToken) {
          store.deleteToken(refreshToken);
        }
        const header = req.headers.get("authorization");
        if (header?.startsWith("Bearer ")) {
          store.deleteToken(header.slice(7).trim());
        }
        return new Response(null, { status: 204, headers: corsHeaders() });
      }
    }

    const oauthMatch = path.match(/^\/v1\/auth\/oauth\/([a-z]+)$/);
    if (oauthMatch) {
      return handleOAuth(req, oauthMatch[1]);
    }

    throw new ApiError(404, "NOT_FOUND", "요청한 경로를 찾을 수 없습니다.");
  }

  async function handleOAuth(req: Request, provider: string): Promise<Response> {
    if (!PROVIDERS.includes(provider as AuthProvider) || provider === "email") {
      throw new ApiError(404, "NOT_FOUND", "지원하지 않는 인증 공급자입니다.");
    }
    if (provider === "apple") {
      throw new ApiError(
        501,
        "PROVIDER_NOT_CONFIGURED",
        "Apple 로그인은 클라이언트 키/팀 설정 후 사용할 수 있습니다.",
      );
    }
    const body = await readJson(req);
    const token = typeof body.token === "string" ? body.token : "";
    if (!token) {
      throw new ApiError(400, "MISSING_TOKEN", "공급자 토큰이 필요합니다.");
    }
    const identity = await verifyProviderToken(provider as AuthProvider, token);

    const existing = store.userByProvider(provider, identity.providerUserId);
    if (existing) {
      return jsonResponse(authPayload(existing.id));
    }
    if (identity.email) {
      const emailOwner = store.userByEmail(identity.email);
      if (emailOwner) {
        throw new ApiError(
          409,
          "EMAIL_IN_USE",
          `이미 ${emailOwner.auth_provider} 로그인으로 가입된 이메일입니다. 해당 수단으로 로그인해 주세요.`,
        );
      }
    }
    const user = store.createOAuthUser({
      id: newId(),
      provider: provider as AuthProvider,
      providerUserId: identity.providerUserId,
      email: identity.email,
      emailVerified: identity.emailVerified,
    });
    return jsonResponse(authPayload(user.id), 201);
  }

  async function handleProfilePatch(req: Request): Promise<Response> {
    const user = requireUser(req);
    const body = await readJson(req);

    const patch: Partial<{
      generation: number | null;
      enlist_date: string | null;
      graduation_date: string | null;
      discharge_date: string | null;
      is_custom_date: number;
      onboarding_completed: number;
    }> = {};

    if ("generation" in body) {
      const value = body.generation;
      if (value === null) {
        patch.generation = null;
      } else if (
        typeof value === "number" &&
        Number.isInteger(value) &&
        value >= 1 &&
        value <= 9999
      ) {
        patch.generation = value;
      } else {
        throw new ApiError(
          422,
          "INVALID_GENERATION",
          "기수는 1~9999 사이의 정수여야 합니다.",
        );
      }
    }

    for (const [key, column] of [
      ["enlistDate", "enlist_date"],
      ["graduationDate", "graduation_date"],
      ["dischargeDate", "discharge_date"],
    ] as const) {
      if (key in body) {
        const value = body[key];
        if (value === null) {
          patch[column] = null;
        } else if (isIsoDate(value)) {
          patch[column] = value;
        } else {
          throw new ApiError(
            422,
            "INVALID_DATE",
            `${key}는 YYYY-MM-DD 형식의 유효한 날짜여야 합니다.`,
          );
        }
      }
    }

    for (const [key, column] of [
      ["isCustomDate", "is_custom_date"],
      ["onboardingCompleted", "onboarding_completed"],
    ] as const) {
      if (key in body) {
        if (typeof body[key] !== "boolean") {
          throw new ApiError(422, "INVALID_BOOLEAN", `${key}는 boolean이어야 합니다.`);
        }
        patch[column] = body[key] ? 1 : 0;
      }
    }

    const merged = {
      generation: patch.generation !== undefined ? patch.generation : user.generation,
      enlist: patch.enlist_date !== undefined ? patch.enlist_date : user.enlist_date,
      graduation:
        patch.graduation_date !== undefined ? patch.graduation_date : user.graduation_date,
      discharge:
        patch.discharge_date !== undefined ? patch.discharge_date : user.discharge_date,
      onboardingCompleted:
        patch.onboarding_completed !== undefined
          ? patch.onboarding_completed === 1
          : user.onboarding_completed === 1,
    };

    if (merged.enlist && merged.discharge && merged.enlist >= merged.discharge) {
      throw new ApiError(422, "INVALID_DATE_RANGE", "입영일은 전역일보다 빨라야 합니다.");
    }
    if (merged.graduation && merged.enlist && merged.graduation <= merged.enlist) {
      throw new ApiError(422, "INVALID_DATE_RANGE", "수료일은 입영일보다 늦어야 합니다.");
    }
    if (
      merged.onboardingCompleted &&
      (!merged.generation || !merged.enlist || !merged.discharge)
    ) {
      throw new ApiError(
        422,
        "ONBOARDING_INCOMPLETE",
        "온보딩 완료에는 기수, 입영일, 전역일이 모두 필요합니다.",
      );
    }

    if (Object.keys(patch).length === 0) {
      throw new ApiError(400, "EMPTY_PATCH", "수정할 필드가 없습니다.");
    }

    const updated = store.updateProfile(user.id, patch);
    return jsonResponse({ profile: toProfile(updated) });
  }

  async function fetchWithTimeout(url: string, init: RequestInit = {}): Promise<Response> {
    return fetch(url, { ...init, signal: AbortSignal.timeout(8000) });
  }

  async function verifyProviderToken(
    provider: AuthProvider,
    token: string,
  ): Promise<{ providerUserId: string; email: string | null; emailVerified: boolean }> {
    try {
      if (provider === "google") {
        const res = await fetchWithTimeout(
          `https://oauth2.googleapis.com/tokeninfo?id_token=${encodeURIComponent(token)}`,
        );
        if (!res.ok) {
          throw new ApiError(401, "INVALID_PROVIDER_TOKEN", "Google 토큰이 유효하지 않습니다.");
        }
        const data = (await res.json()) as {
          sub?: string;
          aud?: string;
          email?: string;
          email_verified?: string | boolean;
        };
        if (!data.sub) {
          throw new ApiError(401, "INVALID_PROVIDER_TOKEN", "Google 토큰에 사용자 식별자가 없습니다.");
        }
        if (googleClientIds.length > 0 && (!data.aud || !googleClientIds.includes(data.aud))) {
          throw new ApiError(
            401,
            "INVALID_PROVIDER_TOKEN",
            "허용되지 않은 Google 클라이언트에서 발급된 토큰입니다.",
          );
        }
        return {
          providerUserId: data.sub,
          email: data.email ?? null,
          emailVerified: data.email_verified === true || data.email_verified === "true",
        };
      }
      if (provider === "kakao") {
        if (kakaoAppId) {
          const infoRes = await fetchWithTimeout("https://kapi.kakao.com/v1/user/access_token_info", {
            headers: { Authorization: `Bearer ${token}` },
          });
          if (!infoRes.ok) {
            throw new ApiError(401, "INVALID_PROVIDER_TOKEN", "카카오 토큰이 유효하지 않습니다.");
          }
          const info = (await infoRes.json()) as { app_id?: number | string };
          if (info.app_id === undefined || String(info.app_id) !== kakaoAppId) {
            throw new ApiError(
              401,
              "INVALID_PROVIDER_TOKEN",
              "다른 카카오 앱에서 발급된 토큰입니다.",
            );
          }
        }
        const res = await fetchWithTimeout("https://kapi.kakao.com/v2/user/me", {
          headers: { Authorization: `Bearer ${token}` },
        });
        if (!res.ok) {
          throw new ApiError(401, "INVALID_PROVIDER_TOKEN", "카카오 토큰이 유효하지 않습니다.");
        }
        const data = (await res.json()) as {
          id?: number | string;
          kakao_account?: { email?: string; is_email_verified?: boolean };
        };
        if (data.id === undefined) {
          throw new ApiError(401, "INVALID_PROVIDER_TOKEN", "카카오 응답에 사용자 식별자가 없습니다.");
        }
        return {
          providerUserId: String(data.id),
          email: data.kakao_account?.email ?? null,
          emailVerified: data.kakao_account?.is_email_verified === true,
        };
      }
      if (provider === "naver") {
        const res = await fetchWithTimeout("https://openapi.naver.com/v1/nid/me", {
          headers: { Authorization: `Bearer ${token}` },
        });
        if (!res.ok) {
          throw new ApiError(401, "INVALID_PROVIDER_TOKEN", "네이버 토큰이 유효하지 않습니다.");
        }
        const data = (await res.json()) as {
          resultcode?: string;
          response?: { id?: string; email?: string };
        };
        const id = data.response?.id;
        if (!id) {
          throw new ApiError(401, "INVALID_PROVIDER_TOKEN", "네이버 응답에 사용자 식별자가 없습니다.");
        }
        return {
          providerUserId: id,
          email: data.response?.email ?? null,
          // 네이버는 이메일 소유 확인 여부를 토큰 응답으로 제공하지 않는다.
          emailVerified: false,
        };
      }
    } catch (error) {
      if (error instanceof ApiError) {
        throw error;
      }
      throw new ApiError(502, "PROVIDER_UNAVAILABLE", "인증 공급자 서버에 연결할 수 없습니다.");
    }
    throw new ApiError(400, "UNSUPPORTED_PROVIDER", "지원하지 않는 인증 공급자입니다.");
  }

  function normalizeEmail(value: unknown): string {
    if (!isEmail(value)) {
      throw new ApiError(422, "INVALID_EMAIL", "올바른 이메일 주소를 입력해 주세요.");
    }
    return value.trim().toLowerCase();
  }

  function validPassword(value: unknown): string {
    if (typeof value !== "string" || value.length < 8 || value.length > 128) {
      throw new ApiError(422, "INVALID_PASSWORD", "비밀번호는 8자 이상 128자 이하여야 합니다.");
    }
    return value;
  }

  return {
    store,
    async fetch(req: Request): Promise<Response> {
      const url = new URL(req.url);
      try {
        const response = await handle(req, url);
        for (const [key, value] of Object.entries(corsHeaders())) {
          response.headers.set(key, value);
        }
        return response;
      } catch (error) {
        return errorResponseWithCors(error);
      }
    },
  };

  function errorResponseWithCors(error: unknown): Response {
    const response = errorResponse(error);
    for (const [key, value] of Object.entries(corsHeaders())) {
      response.headers.set(key, value);
    }
    return response;
  }
}

function corsHeaders(): Record<string, string> {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET,POST,PATCH,DELETE,OPTIONS",
    "Access-Control-Allow-Headers": "Authorization,Content-Type,If-None-Match",
    "Access-Control-Expose-Headers": "ETag",
  };
}

export type { Profile };
