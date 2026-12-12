/** 서버 엔트리포인트. Cloudflare Tunnel이 같은 호스트의 루프백으로 연결하므로 기본은 127.0.0.1에만 바인딩한다. */
import { mkdirSync } from "node:fs";
import { dirname } from "node:path";
import { createApp } from "./app";
import { createMailerFromEnv } from "./mailer";
import { Store } from "./store";

const port = Number(process.env.PORT ?? 8788);
const hostname = process.env.HOST ?? "127.0.0.1";
const dbPath = process.env.DB_PATH ?? new URL("../data/rokaf.db", import.meta.url).pathname;
const classesPath =
  process.env.CLASSES_PATH ?? new URL("../../data/classes.json", import.meta.url).pathname;

const mailer = createMailerFromEnv();
const googleClientIds = (process.env.GOOGLE_CLIENT_IDS ?? "")
  .split(",")
  .map((value) => value.trim())
  .filter(Boolean);
const kakaoAppId = process.env.KAKAO_APP_ID?.trim() || undefined;

mkdirSync(dirname(dbPath), { recursive: true });
const store = new Store(dbPath);
const app = createApp({
  store,
  classesPath,
  requireEmailVerification: process.env.REQUIRE_EMAIL_VERIFICATION !== "false",
  exposeCodeInResponse: process.env.DEV_EXPOSE_EMAIL_CODE === "1",
  mailer,
  googleClientIds,
  kakaoAppId,
});

const server = Bun.serve({
  port,
  hostname,
  fetch: app.fetch,
  error(error) {
    console.error(error);
    return new Response(JSON.stringify({ error: { code: "INTERNAL" } }), {
      status: 500,
      headers: { "Content-Type": "application/json; charset=utf-8" },
    });
  },
});

console.log(`rokaf-t-server listening on http://${hostname}:${server.port}`);
console.log(`  classes: ${classesPath}`);
console.log(`  db:      ${dbPath}`);
console.log(`  mail:    ${mailer ? "smtp" : "log(dev)"}`);
console.log(
  `  oauth:   googleAud=${googleClientIds.length > 0 ? "on" : "off"} kakaoAppId=${
    kakaoAppId ? "on" : "off"
  }`,
);

const shutdown = () => {
  server.stop(true);
  store.close();
  process.exit(0);
};
process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);
