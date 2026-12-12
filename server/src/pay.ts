/** 병 봉급표와 계급 진급 시기, 월급일 산출.
 *
 * - 봉급액: 2026년 병 봉급표(2025년과 동일, 인사혁신처 「공무원보수규정」 별표 13).
 *   이병 75만 / 일병 90만 / 상병 120만 / 병장 150만 원.
 * - 진급: 군인사법 시행규칙 제32조(병의 진급 등) 최저복무기간
 *   이병 2개월, 일병 6개월, 상병 6개월 → 입대 15개월째 병장.
 * - 월급일: 매월 10일. 입영·전역이 10일을 걸치지 않는 달은 제외한다.
 *
 * 실제 지급액은 수당(급식비·피복비 등)과 공제에 따라 달라지므로 기본봉급 기준이다.
 */
export type Rank = "이병" | "일병" | "상병" | "병장";

export const RANK_PAY: Record<Rank, number> = {
  이병: 750_000,
  일병: 900_000,
  상병: 1_200_000,
  병장: 1_500_000,
};

/** 복무 n개월 차(1부터)의 계급. */
export function rankForServiceMonth(month: number): Rank {
  if (month <= 2) {
    return "이병";
  }
  if (month <= 8) {
    return "일병";
  }
  if (month <= 14) {
    return "상병";
  }
  return "병장";
}

export interface Payday {
  /** 지급일 YYYY-MM-10 */
  date: string;
  /** 해당 월 복무 개월 차 */
  serviceMonth: number;
  rank: Rank;
  amount: number;
}

/** 입영일~전역일 구간의 월급일 목록. */
export function buildPaySchedule(enlistDate: string, dischargeDate: string): Payday[] {
  const enlist = new Date(`${enlistDate}T00:00:00Z`);
  const discharge = new Date(`${dischargeDate}T00:00:00Z`);
  if (Number.isNaN(enlist.getTime()) || Number.isNaN(discharge.getTime()) || discharge <= enlist) {
    return [];
  }

  const paydays: Payday[] = [];
  const cursor = new Date(Date.UTC(enlist.getUTCFullYear(), enlist.getUTCMonth(), 10));
  while (cursor <= discharge) {
    if (cursor >= enlist) {
      const serviceMonth =
        (cursor.getUTCFullYear() - enlist.getUTCFullYear()) * 12 +
        (cursor.getUTCMonth() - enlist.getUTCMonth()) +
        1;
      const rank = rankForServiceMonth(serviceMonth);
      paydays.push({
        date: cursor.toISOString().slice(0, 10),
        serviceMonth,
        rank,
        amount: RANK_PAY[rank],
      });
    }
    cursor.setUTCMonth(cursor.getUTCMonth() + 1);
  }
  return paydays;
}
