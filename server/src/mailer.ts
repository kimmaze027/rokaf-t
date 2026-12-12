/** SMTP 메일 발송기. 환경변수(SMTP_*)가 없으면 null을 돌려주고 호출측이 개발용 로그 모드로 동작한다. */
import nodemailer from "nodemailer";

export interface Mailer {
  /** 이메일 소유 확인용 인증 코드를 발송한다. 실패 시 예외를 던진다. */
  sendVerificationCode(email: string, code: string): Promise<void>;
}

export interface MailerEnv {
  SMTP_HOST?: string;
  SMTP_PORT?: string;
  SMTP_SECURE?: string;
  SMTP_USER?: string;
  SMTP_PASS?: string;
  MAIL_FROM?: string;
  MAIL_FROM_NAME?: string;
}

const DEFAULT_FROM_NAME = "공군 기수";

function escapeHtml(value: string): string {
  return value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

/**
 * SMTP 설정을 읽어 발송기를 만든다. SMTP_HOST가 없으면 null.
 * 포트 465는 implicit TLS, 그 외에는 STARTTLS를 사용한다.
 */
export function createMailerFromEnv(env: MailerEnv = process.env as MailerEnv): Mailer | null {
  const host = env.SMTP_HOST?.trim();
  if (!host) {
    return null;
  }
  const port = Number(env.SMTP_PORT?.trim() || 587);
  if (!Number.isInteger(port) || port <= 0 || port > 65535) {
    throw new Error(`SMTP_PORT 값이 올바르지 않습니다: ${env.SMTP_PORT}`);
  }
  const secure = (env.SMTP_SECURE?.trim() || (port === 465 ? "true" : "false")) === "true";
  const user = env.SMTP_USER?.trim() || undefined;
  const pass = env.SMTP_PASS || undefined;
  const fromAddress = env.MAIL_FROM?.trim() || user;
  if (!fromAddress) {
    throw new Error("MAIL_FROM 또는 SMTP_USER 중 하나는 반드시 설정해야 합니다.");
  }
  const fromName = env.MAIL_FROM_NAME?.trim() || DEFAULT_FROM_NAME;

  const transport = nodemailer.createTransport({
    host,
    port,
    secure,
    auth: user ? { user, pass } : undefined,
  });

  return {
    async sendVerificationCode(email: string, code: string): Promise<void> {
      const text = [
        "공군 기수 이메일 인증 코드",
        "",
        `인증 코드: ${code}`,
        "",
        "10분 안에 앱에 입력해 주세요. 본인이 요청하지 않았다면 이 메일을 무시하세요.",
      ].join("\n");
      const html = [
        '<div style="font-family:-apple-system,Segoe UI,Roboto,sans-serif;color:#1b1b1f">',
        `<p style="margin:0 0 12px">${escapeHtml(email)} 주소 확인을 위한 인증 코드입니다.</p>`,
        `<p style="margin:0 0 12px;font-size:32px;font-weight:700;letter-spacing:6px">${code}</p>`,
        '<p style="margin:0;color:#5b5b66">10분 안에 앱에 입력해 주세요. 본인이 요청하지 않았다면 이 메일을 무시하세요.</p>',
        "</div>",
      ].join("");
      const info = await transport.sendMail({
        from: `"${fromName}" <${fromAddress}>`,
        to: email,
        subject: "[공군 기수] 이메일 인증 코드",
        text,
        html,
      });
      if (info.rejected && info.rejected.length > 0) {
        throw new Error(`SMTP 수신 거부: ${info.rejected.join(", ")}`);
      }
    },
  };
}
