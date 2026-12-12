#!/usr/bin/env python3
"""공군 기수 데이터(classes.json) 생성기.

docs/SPEC.md §4(전역일 계산)와 §6(무결성 검증)을 구현한다.
현재 수록 범위는 명세 §8에서 병무청 공식 자료로 검증된 887~898기다.
수집 파이프라인(GitHub Actions)이 추가되면 이 스크립트는 시드 생성/검증 용도로
그대로 재사용한다.
"""

from __future__ import annotations

import calendar
import datetime as dt
import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data" / "classes.json"

# (기수, 회차, 입영일, 수료일, confirmed, source, sourcePostId)
# docs/SPEC.md §8 표(2026-11-29 병무청 공식 자료 확인)와 동일하다.
VERIFIED = [
    (875, "25-10", "2026-01-19", None, False, "mma_annual_pdf", "1520539"),
    (876, "25-11", "2026-02-23", None, False, "mma_annual_pdf", "1520539"),
    (877, "25-12", "2026-03-23", None, False, "mma_annual_pdf", "1520539"),
    (878, "26-1", "2026-04-20", None, False, "mma_annual_pdf", "1520539"),
    (879, "26-2", "2026-05-18", None, False, "mma_annual_pdf", "1520539"),
    (880, "26-3", "2026-06-22", None, False, "mma_annual_pdf", "1520539"),
    (881, "26-4", "2026-07-27", None, False, "mma_annual_pdf", "1520539"),
    (882, "26-5", "2026-08-31", None, False, "mma_annual_pdf", "1520539"),
    (883, "26-6", "2026-09-28", None, False, "mma_annual_pdf", "1520539"),
    (884, "26-7", "2026-10-26", None, False, "mma_annual_pdf", "1520539"),
    (885, "26-8", "2026-11-23", None, False, "mma_annual_pdf", "1520539"),
    (886, "26-9", "2026-12-21", None, False, "mma_annual_pdf", "1520539"),
    (887, "26-10", "2027-01-18", "2027-02-19", True, "mma_monthly_html", "1523119"),
    (888, "26-11", "2027-02-15", "2027-03-19", True, "mma_monthly_html", "1523119"),
    (889, "26-12", "2027-03-15", "2027-04-16", True, "mma_monthly_html", "1523542"),
    (890, "27-1", "2027-04-12", "2027-05-14", False, "mma_annual_pdf", "1523129"),
    (891, "27-2", "2027-05-10", "2027-06-11", False, "mma_annual_pdf", "1523129"),
    (892, "27-3", "2027-06-07", "2027-07-09", False, "mma_annual_pdf", "1523129"),
    (893, "27-4", "2027-08-02", "2027-09-03", False, "mma_annual_pdf", "1523129"),
    (894, "27-5", "2027-08-30", "2027-10-01", False, "mma_annual_pdf", "1523129"),
    (895, "27-6", "2027-09-27", "2027-10-29", False, "mma_annual_pdf", "1523129"),
    (896, "27-7", "2027-10-25", "2027-11-26", False, "mma_annual_pdf", "1523129"),
    (897, "27-8", "2027-11-22", "2027-12-24", False, "mma_annual_pdf", "1523129"),
    (898, "27-9", "2027-12-20", "2028-01-21", False, "mma_annual_pdf", "1523129"),
]

# docs/SPEC.md §8의 전역일 검증값
EXPECTED_DISCHARGE = {
    887: "2028-10-17",
    888: "2028-11-14",
    889: "2028-12-14",
    890: "2029-01-11",
    891: "2029-02-09",
    892: "2029-03-06",
    893: "2029-05-01",
    894: "2029-05-29",
    895: "2029-06-26",
    896: "2029-07-24",
    897: "2029-08-21",
    898: "2029-09-19",
}


def add_months(d: dt.date, months: int) -> dt.date:
    """달력 월 가산. 목표 월에 일(day)이 없으면 말일로 클램프한다."""
    y = d.year + (d.month - 1 + months) // 12
    m = (d.month - 1 + months) % 12 + 1
    day = min(d.day, calendar.monthrange(y, m)[1])
    return dt.date(y, m, day)


def discharge_date(enlist: dt.date) -> dt.date:
    """법정 복무기간 21개월 기준 전역일 = add_months(입대일, 21) - 1일 (§4.1)."""
    return add_months(enlist, 21) - dt.timedelta(days=1)


def build() -> dict:
    generations: dict[str, dict] = {}
    for gen, rnd, enlist_s, grad_s, confirmed, source, post in VERIFIED:
        enlist = dt.date.fromisoformat(enlist_s)
        grad = dt.date.fromisoformat(grad_s) if grad_s else None
        discharge = discharge_date(enlist)
        generations[str(gen)] = {
            "generation": gen,
            "round": rnd,
            "enlistDate": enlist.isoformat(),
            "graduationDate": grad.isoformat() if grad else None,
            "dischargeDate": discharge.isoformat(),
            "confirmed": confirmed,
            "source": source,
            "sourcePostId": post,
        }

    payload = {
        "schemaVersion": 1,
        "updatedAt": dt.datetime.now(dt.timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z"),
        "latestGeneration": max(generations and (int(k) for k in generations)),
        "generations": dict(sorted(generations.items(), key=lambda kv: int(kv[0]))),
    }
    validate(payload)
    return payload


def validate(payload: dict) -> None:
    """§6 무결성 검증."""
    gens = payload["generations"]
    prev_enlist: dt.date | None = None
    for key in sorted(gens, key=int):
        rec = gens[key]
        enlist = dt.date.fromisoformat(rec["enlistDate"])
        discharge = dt.date.fromisoformat(rec["dischargeDate"])
        assert enlist < discharge, f"{key}: 입영일 < 전역일 위반"
        assert discharge == discharge_date(enlist), f"{key}: 21개월 전역일 공식 불일치"
        assert rec["generation"] == int(key), f"{key}: generation 불일치"
        expected = EXPECTED_DISCHARGE.get(rec["generation"])
        if expected is not None:
            assert rec["dischargeDate"] == expected, f"{key}: 명세 검증값 불일치"
        grad_s = rec.get("graduationDate")
        if grad_s:
            grad = dt.date.fromisoformat(grad_s)
            assert enlist < grad, f"{key}: 입영일 < 수료일 위반"
            assert 20 <= (grad - enlist).days <= 50, f"{key}: 수료 기간 이상치"
        if prev_enlist is not None:
            assert prev_enlist < enlist, f"{key}: 입영일 단조 증가 위반"
            gap = (enlist - prev_enlist).days
            assert 14 <= gap <= 75, f"{key}: 입영 간격 이상치({gap}일)"
        prev_enlist = enlist

    # 기수 연속성
    nums = sorted(int(k) for k in gens)
    assert nums == list(range(nums[0], nums[-1] + 1)), "기수 번호 누락"


def main() -> int:
    payload = build()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(payload, ensure_ascii=False, indent=2) + "\n"
    OUT.write_text(text, encoding="utf-8")
    print(f"{OUT.relative_to(ROOT)}: {len(payload['generations'])} records, "
          f"sha256={hashlib.sha256(text.encode()).hexdigest()[:16]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
