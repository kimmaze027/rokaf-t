/** 병 봉급 지급일·금액 산출.
 *
 * - 봉급액: 2026년 병 봉급표(2025년과 동일, 인사혁신처 「공무원보수규정」 별표 13).
 *   이병 75만 / 일병 90만 / 상병 120만 / 병장 150만 원.
 * - 진급: 군인사법 시행규칙 제32조 최저복무기간(이병 2개월·일병 6개월·상병 6개월)에 따라
 *   입영일 기준 2·8·14개월 되는 날 진급한다.
 * - 봉급은 해당 월분을 매월 10일에 선급하되, 복무일수에 비례해 일할 계산한다
 *   (입영월·전역월·진급월). 공식: 월봉급액 × 복무일수 ÷ 그 달의 일수.
 * - 입영일이 그 달 10일 이후여서 10일 지급을 받지 못한 입영월분은
 *   다음 달 25일에 정산 지급한다(국방부 병 복지 안내의 신규 입대자 정산 지급일).
 *   전역일이 그 달 10일 이전이면 그 달분을 25일에 정산한다.
 *
 * 수당(급식비·피복비 등)과 공제는 반영하지 않은 기본봉급 기준이다.
 */
export type Rank = "이병" | "일병" | "상병" | "병장";

export const RANK_PAY: Record<Rank, number> = {
  이병: 750_000,
  일병: 900_000,
  상병: 1_200_000,
  병장: 1_500_000,
};

const RANK_ORDER: Rank[] = ["이병", "일병", "상병", "병장"];

/** 진급까지 걸리는 복무 개월(입영일 기준). */
const PROMOTION_MONTHS = [2, 8, 14];

export type PaydayKind = "regular" | "settlement";

export interface Payday {
  /** 지급일 YYYY-MM-DD */
  date: string;
  /** regular: 매월 10일 정규 지급, settlement: 25일 정산 지급 */
  kind: PaydayKind;
  /** 지급 대상 월의 복무 개월 차(1부터) */
  serviceMonth: number;
  /** 지급 대상 월 말 기준 계급 */
  rank: Rank;
  amount: number;
  /** 입영·전역·진급으로 일할 계산된 금액인지 */
  prorated: boolean;
}

function addMonthsClamped(date: Date, months: number): Date {
  const total = date.getUTCFullYear() * 12 + date.getUTCMonth() + months;
  const year = Math.floor(total / 12);
  const month = total % 12;
  const lastDay = new Date(Date.UTC(year, month + 1, 0)).getUTCDate();
  const day = Math.min(date.getUTCDate(), lastDay);
  return new Date(Date.UTC(year, month, day));
}

function isoDate(date: Date): string {
  return date.toISOString().slice(0, 10);
}

/** 해당 날짜의 계급. 입영일 기준 2·8·14개월에 진급한다. */
export function rankOn(day: Date, enlist: Date): Rank {
  let rank: Rank = "이병";
  for (let i = 0; i < PROMOTION_MONTHS.length; i++) {
    if (day >= addMonthsClamped(enlist, PROMOTION_MONTHS[i])) {
      rank = RANK_ORDER[i + 1];
    }
  }
  return rank;
}

/** 한 달분 봉급을 복무일수·계급별로 일할 계산한다. */
function monthPay(
  year: number,
  month: number,
  enlist: Date,
  discharge: Date,
): { amount: number; rank: Rank; prorated: boolean } | null {
  const daysInMonth = new Date(Date.UTC(year, month + 1, 0)).getUTCDate();
  const first = new Date(Date.UTC(year, month, 1));
  const last = new Date(Date.UTC(year, month, daysInMonth));
  const start = first < enlist ? enlist : first;
  const end = last > discharge ? discharge : last;
  if (start > end) {
    return null;
  }
  let amount = 0;
  let served = 0;
  let rank: Rank = "이병";
  let firstRank: Rank | null = null;
  for (let day = start.getUTCDate(); day <= end.getUTCDate(); day++) {
    const current = new Date(Date.UTC(year, month, day));
    rank = rankOn(current, enlist);
    firstRank ??= rank;
    amount += RANK_PAY[rank] / daysInMonth;
    served += 1;
  }
  return {
    amount: Math.round(amount),
    rank,
    // 복무일수가 모자라거나(입영·전역월) 진급이 월 중간에 끼면 일할 계산이다.
    prorated: served < daysInMonth || firstRank !== rank,
  };
}

/** 입영일~전역일 구간의 지급일 목록(정규 10일 + 25일 정산). */
export function buildPaySchedule(enlistDate: string, dischargeDate: string): Payday[] {
  const enlist = new Date(`${enlistDate}T00:00:00Z`);
  const discharge = new Date(`${dischargeDate}T00:00:00Z`);
  if (Number.isNaN(enlist.getTime()) || Number.isNaN(discharge.getTime()) || discharge <= enlist) {
    return [];
  }

  const paydays: Payday[] = [];
  const cursor = new Date(Date.UTC(enlist.getUTCFullYear(), enlist.getUTCMonth(), 1));
  while (cursor <= discharge) {
    const year = cursor.getUTCFullYear();
    const month = cursor.getUTCMonth();
    const pay = monthPay(year, month, enlist, discharge);
    if (pay) {
      const serviceMonth =
        (year - enlist.getUTCFullYear()) * 12 + (month - enlist.getUTCMonth()) + 1;
      const tenth = new Date(Date.UTC(year, month, 10));
      if (tenth >= enlist && tenth <= discharge) {
        paydays.push({
          date: isoDate(tenth),
          kind: "regular",
          serviceMonth,
          rank: pay.rank,
          amount: pay.amount,
          prorated: pay.prorated,
        });
      } else if (tenth < enlist) {
        // 입영일이 10일 이후: 입영월분을 다음 달 25일에 정산한다.
        paydays.push({
          date: isoDate(new Date(Date.UTC(year, month + 1, 25))),
          kind: "settlement",
          serviceMonth,
          rank: pay.rank,
          amount: pay.amount,
          prorated: true,
        });
      } else {
        // 전역일이 10일 이전: 전역월분을 그 달 25일에 정산한다.
        paydays.push({
          date: isoDate(new Date(Date.UTC(year, month, 25))),
          kind: "settlement",
          serviceMonth,
          rank: pay.rank,
          amount: pay.amount,
          prorated: true,
        });
      }
    }
    cursor.setUTCMonth(cursor.getUTCMonth() + 1);
  }
  return paydays.sort((a, b) => a.date.localeCompare(b.date));
}
