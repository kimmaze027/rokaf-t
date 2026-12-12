/** 병 봉급 지급일·금액 산출.
 *
 * - 봉급액: 2026년 병 봉급표(공무원보수규정 별표 13 「군인의 봉급표」, 2025년과 동일).
 *   이병 75만 / 일병 90만 / 상병 120만 / 병장 150만 원.
 * - 진급: 군인사법 시행규칙 제32조 최저복무기간(이병 2개월·일병 6개월·상병 6개월)을
 *   채운 뒤 다음 달 1일자 진급 발령(병 인사관리 훈령). 입대일이 1일이면 그 달 1일자다.
 *   진급 발령이 매월 1일이므로 한 달 안에서 계급이 바뀌지 않는다.
 * - 지급일: 매월 10일에 그 달분을 미리 주는 선급이다(공무원보수규정 제20조).
 *   다만 급여자료 마감일(매월 20일) 이후에 입대하면 그 달 10일 급여에 반영되지 않아
 *   다음 달 25일에 첫 급여를 받는다. 첫 급여에는 입대한 달(복무일수 일할)과
 *   다음 달(전액)이 함께 들어온다.
 * - 입대한 달·전역하는 달은 복무일수로 일할한다:
 *   `월봉급액 × 복무일수 ÷ 그 달의 일수`(공무원보수규정 제22조).
 *
 * 실제 입금액은 수당(급식비·피복비 등)과 공제에 따라 달라지므로 기본봉급 기준이다.
 */
export type Rank = "이병" | "일병" | "상병" | "병장";

export const RANK_PAY: Record<Rank, number> = {
  이병: 750_000,
  일병: 900_000,
  상병: 1_200_000,
  병장: 1_500_000,
};

const RANKS: Rank[] = ["이병", "일병", "상병", "병장"];

/** 이병→일병→상병→병장 최저복무기간(개월). */
const PROMOTION_MONTHS = [2, 8, 14];

/** 급여자료 마감일. 이 날 이후 입대자는 다음 달 10일 급여에 반영되지 않는다. */
const PAYROLL_CUTOFF_DAY = 20;

const DAY_MS = 86_400_000;

export interface Payday {
  /** 지급일 YYYY-MM-DD */
  date: string;
  /** first: 첫 급여(입대한 달+다음 달), regular: 정규 월급 */
  kind: "first" | "regular";
  /** 대상 월의 마지막 복무 개월 차 */
  serviceMonth: number;
  /** 대상 월의 계급 */
  rank: Rank;
  /** 지급액(원) */
  amount: number;
  /** 입대한 달·전역하는 달 일할 계산 포함 여부 */
  prorated: boolean;
  /** 대상 기간 시작 YYYY-MM-DD */
  periodStart: string;
  /** 대상 기간 종료 YYYY-MM-DD */
  periodEnd: string;
}

export interface Promotion {
  rank: Rank;
  /** 진급 발령일 YYYY-MM-01 */
  date: string;
}

function parseDate(value: string): Date | null {
  const date = new Date(`${value}T00:00:00Z`);
  return Number.isNaN(date.getTime()) ? null : date;
}

function iso(date: Date): string {
  return date.toISOString().slice(0, 10);
}

function daysInMonth(year: number, month: number): number {
  return new Date(Date.UTC(year, month + 1, 0)).getUTCDate();
}

function addMonthsClamped(date: Date, months: number): Date {
  const year = date.getUTCFullYear();
  const month = date.getUTCMonth() + months;
  const day = date.getUTCDate();
  const last = daysInMonth(new Date(Date.UTC(year, month, 1)).getUTCFullYear(), ((month % 12) + 12) % 12);
  return new Date(Date.UTC(year, month, Math.min(day, last)));
}

/** 입대일 기준 진급 발령일 목록(매월 1일자). */
export function promotionDates(enlistDate: string): Promotion[] {
  const enlist = parseDate(enlistDate);
  if (!enlist) {
    return [];
  }
  const enlistDay = enlist.getUTCDate();
  return PROMOTION_MONTHS.map((months, index) => {
    const completed = addMonthsClamped(enlist, months);
    const year = completed.getUTCFullYear();
    const month = completed.getUTCMonth();
    const effective =
      enlistDay === 1
        ? new Date(Date.UTC(year, month, 1))
        : new Date(Date.UTC(year, month + 1, 1));
    return { rank: RANKS[index + 1], date: iso(effective) };
  });
}

function rankOn(date: Date, promotions: Promotion[]): Rank {
  let rank: Rank = "이병";
  for (const promotion of promotions) {
    if (date >= parseDate(promotion.date)!) {
      rank = promotion.rank;
    }
  }
  return rank;
}

interface ServiceMonth {
  start: Date;
  end: Date;
  serviceMonth: number;
  rank: Rank;
  amount: number;
  prorated: boolean;
}

/** 입영일~전역일 구간의 지급일 목록. */
export function buildPaySchedule(enlistDate: string, dischargeDate: string): Payday[] {
  const enlist = parseDate(enlistDate);
  const discharge = parseDate(dischargeDate);
  if (!enlist || !discharge || discharge < enlist) {
    return [];
  }
  const promotions = promotionDates(enlistDate);

  const months: ServiceMonth[] = [];
  let cursor = new Date(Date.UTC(enlist.getUTCFullYear(), enlist.getUTCMonth(), 1));
  while (cursor <= discharge) {
    const year = cursor.getUTCFullYear();
    const month = cursor.getUTCMonth();
    const dim = daysInMonth(year, month);
    const monthStart = new Date(Date.UTC(year, month, 1));
    const monthEnd = new Date(Date.UTC(year, month, dim));
    const start = monthStart < enlist ? enlist : monthStart;
    const end = monthEnd > discharge ? discharge : monthEnd;
    const rank = rankOn(end, promotions);
    const served = Math.round((end.getTime() - start.getTime()) / DAY_MS) + 1;
    const serviceMonth =
      (year - enlist.getUTCFullYear()) * 12 + (month - enlist.getUTCMonth()) + 1;
    months.push({
      start,
      end,
      serviceMonth,
      rank,
      amount: Math.round((RANK_PAY[rank] * served) / dim),
      prorated: served < dim,
    });
    cursor = new Date(Date.UTC(year, month + 1, 1));
  }
  if (months.length === 0) {
    return [];
  }

  // 첫 급여: 입대한 달(일할) + 다음 달(전액)을 한 번에 지급한다.
  // 급여자료 마감일 이후 입대자는 다음 달 10일 급여가 아니라 25일에 받는다.
  const firstMonths = months.slice(0, 2);
  const first = firstMonths[firstMonths.length - 1];
  const payDay = enlist.getUTCDate() > PAYROLL_CUTOFF_DAY ? 25 : 10;
  const firstDate = new Date(Date.UTC(enlist.getUTCFullYear(), enlist.getUTCMonth() + 1, payDay));
  const paydays: Payday[] = [
    {
      date: iso(firstDate),
      kind: "first",
      serviceMonth: first.serviceMonth,
      rank: first.rank,
      amount: firstMonths.reduce((sum, month) => sum + month.amount, 0),
      prorated: firstMonths.some((month) => month.prorated),
      periodStart: iso(firstMonths[0].start),
      periodEnd: iso(first.end),
    },
  ];

  for (const month of months.slice(firstMonths.length)) {
    paydays.push({
      date: iso(new Date(Date.UTC(month.start.getUTCFullYear(), month.start.getUTCMonth(), 10))),
      kind: "regular",
      serviceMonth: month.serviceMonth,
      rank: month.rank,
      amount: month.amount,
      prorated: month.prorated,
      periodStart: iso(month.start),
      periodEnd: iso(month.end),
    });
  }

  return paydays.sort((a, b) => a.date.localeCompare(b.date));
}
