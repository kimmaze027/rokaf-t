/** SQLite 저장소 (bun:sqlite). 스키마와 사용자/토큰 조회를 담당한다. */
import { Database } from "bun:sqlite";
import { nowIso, sha256 } from "./util";

export type AuthProvider = "google" | "naver" | "kakao" | "apple" | "email";

export type EventKind = "leave" | "schedule" | "duty" | "etc";

export const EVENT_KINDS: EventKind[] = ["leave", "schedule", "duty", "etc"];

export interface EventRow {
  id: string;
  user_id: string;
  kind: EventKind;
  title: string;
  start_date: string;
  end_date: string | null;
  memo: string | null;
  created_at: string;
  updated_at: string;
}

export interface CalendarEvent {
  id: string;
  kind: EventKind;
  title: string;
  startDate: string;
  endDate: string | null;
  memo: string | null;
  createdAt: string;
  updatedAt: string;
}

export function toEvent(row: EventRow): CalendarEvent {
  return {
    id: row.id,
    kind: row.kind,
    title: row.title,
    startDate: row.start_date,
    endDate: row.end_date,
    memo: row.memo,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

export interface UserRow {
  id: string;
  auth_provider: AuthProvider;
  provider_user_id: string;
  email: string | null;
  password_hash: string | null;
  email_verified: number;
  generation: number | null;
  enlist_date: string | null;
  graduation_date: string | null;
  discharge_date: string | null;
  is_custom_date: number;
  onboarding_completed: number;
  created_at: string;
  updated_at: string;
}

export interface Profile {
  userId: string;
  authProvider: AuthProvider;
  providerUserId: string;
  email: string | null;
  generation: number | null;
  enlistDate: string | null;
  graduationDate: string | null;
  dischargeDate: string | null;
  isCustomDate: boolean;
  onboardingCompleted: boolean;
  createdAt: string;
  updatedAt: string;
}

export function toProfile(row: UserRow): Profile {
  return {
    userId: row.id,
    authProvider: row.auth_provider,
    providerUserId: row.provider_user_id,
    email: row.email,
    generation: row.generation,
    enlistDate: row.enlist_date,
    graduationDate: row.graduation_date,
    dischargeDate: row.discharge_date,
    isCustomDate: row.is_custom_date === 1,
    onboardingCompleted: row.onboarding_completed === 1,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

const SCHEMA = `
CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  auth_provider TEXT NOT NULL,
  provider_user_id TEXT NOT NULL,
  email TEXT,
  password_hash TEXT,
  email_verified INTEGER NOT NULL DEFAULT 0,
  generation INTEGER,
  enlist_date TEXT,
  graduation_date TEXT,
  discharge_date TEXT,
  is_custom_date INTEGER NOT NULL DEFAULT 0,
  onboarding_completed INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (auth_provider, provider_user_id)
);
CREATE UNIQUE INDEX IF NOT EXISTS uniq_users_email
  ON users (email) WHERE email IS NOT NULL;
CREATE TABLE IF NOT EXISTS tokens (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('access', 'refresh')),
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_tokens_user ON tokens (user_id);
CREATE TABLE IF NOT EXISTS email_codes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose TEXT NOT NULL,
  code_hash TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  consumed INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_email_codes_user ON email_codes (user_id, purpose);
CREATE TABLE IF NOT EXISTS events (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('leave', 'schedule', 'duty', 'etc')),
  title TEXT NOT NULL,
  start_date TEXT NOT NULL,
  end_date TEXT,
  memo TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_events_user_start ON events (user_id, start_date);
`;

export class Store {
  readonly db: Database;

  constructor(path: string) {
    this.db = new Database(path, { create: true, strict: true });
    this.db.exec("PRAGMA journal_mode = WAL;");
    this.db.exec("PRAGMA foreign_keys = ON;");
    this.db.exec(SCHEMA);
  }

  close(): void {
    this.db.close();
  }

  userById(id: string): UserRow | null {
    return this.db
      .query<UserRow, [string]>("SELECT * FROM users WHERE id = ?")
      .get(id);
  }

  userByEmail(email: string): UserRow | null {
    return this.db
      .query<UserRow, [string]>("SELECT * FROM users WHERE email = ?")
      .get(email);
  }

  userByProvider(provider: string, providerUserId: string): UserRow | null {
    return this.db
      .query<UserRow, [string, string]>(
        "SELECT * FROM users WHERE auth_provider = ? AND provider_user_id = ?",
      )
      .get(provider, providerUserId);
  }

  createEmailUser(
    id: string,
    email: string,
    passwordHash: string,
    emailVerified: boolean,
  ): UserRow {
    const ts = nowIso();
    this.db
      .query(
        `INSERT INTO users (id, auth_provider, provider_user_id, email, password_hash,
           email_verified, created_at, updated_at)
         VALUES (?, 'email', ?, ?, ?, ?, ?, ?)`,
      )
      .run(id, id, email, passwordHash, emailVerified ? 1 : 0, ts, ts);
    return this.userById(id)!;
  }

  createOAuthUser(input: {
    id: string;
    provider: AuthProvider;
    providerUserId: string;
    email: string | null;
    emailVerified: boolean;
  }): UserRow {
    const ts = nowIso();
    this.db
      .query(
        `INSERT INTO users (id, auth_provider, provider_user_id, email,
           email_verified, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(
        input.id,
        input.provider,
        input.providerUserId,
        input.email,
        input.emailVerified ? 1 : 0,
        ts,
        ts,
      );
    return this.userById(input.id)!;
  }

  markEmailVerified(userId: string): void {
    this.db
      .query("UPDATE users SET email_verified = 1, updated_at = ? WHERE id = ?")
      .run(nowIso(), userId);
  }

  updateProfile(
    userId: string,
    fields: Partial<{
      generation: number | null;
      enlist_date: string | null;
      graduation_date: string | null;
      discharge_date: string | null;
      is_custom_date: number;
      onboarding_completed: number;
    }>,
  ): UserRow {
    const columns = Object.keys(fields);
    if (columns.length === 0) {
      return this.userById(userId)!;
    }
    const assignments = columns.map((c) => `${c} = ?`).join(", ");
    const values = columns.map((c) => (fields as Record<string, unknown>)[c]);
    this.db
      .query(`UPDATE users SET ${assignments}, updated_at = ? WHERE id = ?`)
      .run(...(values as never[]), nowIso(), userId);
    return this.userById(userId)!;
  }

  deleteUser(userId: string): void {
    this.db.query("DELETE FROM users WHERE id = ?").run(userId);
  }

  saveToken(
    token: string,
    userId: string,
    kind: "access" | "refresh",
    expiresAt: string,
  ): void {
    this.db
      .query(
        `INSERT INTO tokens (token_hash, user_id, kind, expires_at, created_at)
         VALUES (?, ?, ?, ?, ?)`,
      )
      .run(sha256(token), userId, kind, expiresAt, nowIso());
  }

  tokenOwner(
    token: string,
    kind: "access" | "refresh",
  ): UserRow | null {
    const row = this.db
      .query<{ user_id: string; expires_at: string }, [string, string]>(
        "SELECT user_id, expires_at FROM tokens WHERE token_hash = ? AND kind = ?",
      )
      .get(sha256(token), kind);
    if (!row) {
      return null;
    }
    if (row.expires_at <= nowIso()) {
      this.deleteTokenHash(sha256(token));
      return null;
    }
    return this.userById(row.user_id);
  }

  deleteToken(token: string): void {
    this.deleteTokenHash(sha256(token));
  }

  private deleteTokenHash(hash: string): void {
    this.db.query("DELETE FROM tokens WHERE token_hash = ?").run(hash);
  }

  deleteUserTokens(userId: string): void {
    this.db.query("DELETE FROM tokens WHERE user_id = ?").run(userId);
  }

  createEmailCode(
    userId: string,
    purpose: string,
    code: string,
    ttlSeconds: number,
  ): void {
    this.db
      .query(
        `INSERT INTO email_codes (user_id, purpose, code_hash, expires_at, created_at)
         VALUES (?, ?, ?, ?, ?)`,
      )
      .run(
        userId,
        purpose,
        sha256(code),
        new Date(Date.now() + ttlSeconds * 1000)
          .toISOString()
          .replace(/\.\d{3}Z$/, "Z"),
        nowIso(),
      );
  }

  latestEmailCode(userId: string, purpose: string) {
    return this.db
      .query<
        {
          id: number;
          code_hash: string;
          expires_at: string;
          attempts: number;
          consumed: number;
        },
        [string, string]
      >(
        `SELECT id, code_hash, expires_at, attempts, consumed
         FROM email_codes
         WHERE user_id = ? AND purpose = ? AND consumed = 0
         ORDER BY id DESC LIMIT 1`,
      )
      .get(userId, purpose);
  }

  incrementCodeAttempts(id: number): void {
    this.db
      .query("UPDATE email_codes SET attempts = attempts + 1 WHERE id = ?")
      .run(id);
  }

  consumeCode(id: number): void {
    this.db.query("UPDATE email_codes SET consumed = 1 WHERE id = ?").run(id);
  }

  listEvents(userId: string, from?: string, to?: string): EventRow[] {
    const clauses = ["user_id = ?"];
    const params: string[] = [userId];
    if (to) {
      clauses.push("start_date <= ?");
      params.push(to);
    }
    if (from) {
      clauses.push("COALESCE(end_date, start_date) >= ?");
      params.push(from);
    }
    return this.db
      .query<EventRow, string[]>(
        `SELECT * FROM events WHERE ${clauses.join(" AND ")} ORDER BY start_date, id`,
      )
      .all(...(params as never[]));
  }

  eventById(userId: string, id: string): EventRow | null {
    return this.db
      .query<EventRow, [string, string]>("SELECT * FROM events WHERE id = ? AND user_id = ?")
      .get(id, userId);
  }

  createEvent(input: {
    id: string;
    userId: string;
    kind: EventKind;
    title: string;
    startDate: string;
    endDate: string | null;
    memo: string | null;
  }): EventRow {
    const ts = nowIso();
    this.db
      .query(
        `INSERT INTO events (id, user_id, kind, title, start_date, end_date, memo, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(
        input.id,
        input.userId,
        input.kind,
        input.title,
        input.startDate,
        input.endDate,
        input.memo,
        ts,
        ts,
      );
    return this.eventById(input.userId, input.id)!;
  }

  updateEvent(
    userId: string,
    id: string,
    fields: Partial<{
      kind: EventKind;
      title: string;
      start_date: string;
      end_date: string | null;
      memo: string | null;
    }>,
  ): EventRow | null {
    const columns = Object.keys(fields);
    if (columns.length > 0) {
      const assignments = columns.map((c) => `${c} = ?`).join(", ");
      const values = columns.map((c) => (fields as Record<string, unknown>)[c]);
      this.db
        .query(`UPDATE events SET ${assignments}, updated_at = ? WHERE id = ? AND user_id = ?`)
        .run(...(values as never[]), nowIso(), id, userId);
    }
    return this.eventById(userId, id);
  }

  deleteEvent(userId: string, id: string): boolean {
    const result = this.db
      .query("DELETE FROM events WHERE id = ? AND user_id = ?")
      .run(id, userId);
    return result.changes > 0;
  }
}
