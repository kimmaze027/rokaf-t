import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rokaf_t/src/models.dart';

void main() {
  payTests();
  group('전역일 공식 (§4.1)', () {
    test('add_months(입영일, 21) - 1일', () {
      final cases = <String, String>{
        '2025-09-01': '2027-05-31',
        '2027-01-18': '2028-10-17',
        '2027-03-15': '2028-12-14',
        '2027-08-02': '2029-05-01',
        '2027-08-30': '2029-05-29',
      };
      for (final entry in cases.entries) {
        final enlist = DateTime.parse('${entry.key}T00:00:00Z');
        expect(formatIsoDate(suggestedDischargeDate(enlist)), entry.value);
      }
    });

    test('존재하지 않는 31일은 말일로 클램프한다', () {
      final enlist = DateTime.utc(2027, 1, 31);
      expect(formatIsoDate(addMonthsClamped(enlist, 1)), '2027-02-28');
      expect(formatIsoDate(addMonthsClamped(DateTime.utc(2027, 3, 31), 1)), '2027-04-30');
    });
  });

  test('classes.json 번들 파싱', () {
    const raw = '''
    {
      "schemaVersion": 1,
      "updatedAt": "2026-11-30T00:00:00Z",
      "latestGeneration": 889,
      "generations": {
        "889": {
          "generation": 889,
          "round": "26-12",
          "enlistDate": "2027-03-15",
          "graduationDate": "2027-04-16",
          "dischargeDate": "2028-12-14",
          "confirmed": true,
          "source": "mma_monthly_html",
          "sourcePostId": "1523542"
        }
      }
    }
    ''';
    final data = ClassesData.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    expect(data.latestGeneration, 889);
    expect(data.lookup(889)?.confirmed, true);
    expect(data.lookup(889)?.dischargeDate, DateTime.utc(2028, 12, 14));
    expect(data.lookup(890), isNull);
  });

group('복무 진행률', () {
  final enlist = DateTime(2026, 9, 28);
  final discharge = DateTime(2028, 6, 27);

  test('입영 0시부터 전역 0시까지를 100%로 본다', () {
    final progress = ServiceProgress.at(
      enlistDate: enlist,
      dischargeDate: discharge,
      now: enlist,
    );
    expect(progress.ratio, 0);
    expect(progress.percentLabel, '0.00000000');
  });

  test('절반 시점은 정확히 50%다', () {
    final progress = ServiceProgress.at(
      enlistDate: DateTime(2026, 9, 28),
      dischargeDate: DateTime(2026, 9, 29),
      now: DateTime(2026, 9, 28, 12),
    );
    expect(progress.elapsed, const Duration(hours: 12));
    expect(progress.percentLabel, '50.00000000');
  });

  test('1초 경과가 소수점 8자리에 드러난다', () {
    final progress = ServiceProgress.at(
      enlistDate: enlist,
      dischargeDate: discharge,
      now: enlist.add(const Duration(seconds: 1)),
    );
    expect(progress.total, discharge.difference(enlist));
    expect(progress.percentLabel, '0.00000181');
  });

  test('입영 전은 0%, 전역 후는 100%로 클램프한다', () {
    expect(
      ServiceProgress.at(
        enlistDate: enlist,
        dischargeDate: discharge,
        now: DateTime(2026, 9, 1),
      ).percentLabel,
      '0.00000000',
    );
    expect(
      ServiceProgress.at(
        enlistDate: enlist,
        dischargeDate: discharge,
        now: DateTime(2028, 8, 1),
      ).percentLabel,
      '100.00000000',
    );
  });
});
}

void payTests() {
  test('월급일 파싱(첫 급여·기간)', () {
    final payday = Payday.fromJson(const {
      'date': '2026-10-25',
      'kind': 'first',
      'serviceMonth': 2,
      'rank': '이병',
      'amount': 825000,
      'prorated': true,
      'periodStart': '2026-09-28',
      'periodEnd': '2026-10-31',
    });
    expect(payday.kind, PaydayKind.first);
    expect(payday.kind.label, '첫 급여');
    expect(payday.kind.shortLabel, '첫급여');
    expect(payday.title, '10월 25일 첫 급여');
    expect(payday.periodLabel, '9월 28일~10월 31일');
    expect(payday.prorated, isTrue);
    expect(payday.amount, 825000);
  });

  test('전역까지 총 급여 합계', () {
    Payday payday(String date, String kind, String rank, int amount, String start, String end) =>
        Payday.fromJson({
          'date': date,
          'kind': kind,
          'serviceMonth': 1,
          'rank': rank,
          'amount': amount,
          'prorated': true,
          'periodStart': start,
          'periodEnd': end,
        });
    final summary = PaySummary.from([
      payday('2026-10-25', 'first', '이병', 825000, '2026-09-28', '2026-10-31'),
      payday('2026-11-10', 'regular', '이병', 750000, '2026-11-01', '2026-11-30'),
      payday('2026-12-10', 'regular', '일병', 900000, '2026-12-01', '2026-12-31'),
    ]);
    expect(summary.total, 2475000);
    expect(summary.count, 3);
    expect(summary.amountFor(MilitaryRank.private_), 1575000);
    expect(summary.amountFor(MilitaryRank.privateFirstClass_), 900000);
    expect(summary.amountFor(MilitaryRank.corporal_), 0);
  });

  test('계급별 기본봉급', () {
    expect(MilitaryRank.private_.monthlyPay, 750000);
    expect(MilitaryRank.privateFirstClass_.monthlyPay, 900000);
    expect(MilitaryRank.corporal_.monthlyPay, 1200000);
    expect(MilitaryRank.sergeant_.monthlyPay, 1500000);
  });

  test('금액 표기', () {
    expect(formatWon(750000), '750,000원');
    expect(formatWon(1500000), '1,500,000원');
    expect(formatWon(0), '0원');
  });

  test('일정 기간 포함 여부', () {
    final event = CalendarEvent(
      id: 'e1',
      kind: EventKind.leave,
      title: '포상휴가',
      startDate: DateTime.utc(2027, 4, 1),
      endDate: DateTime.utc(2027, 4, 5),
      memo: null,
    );
    expect(event.covers(DateTime.utc(2027, 4, 1)), isTrue);
    expect(event.covers(DateTime.utc(2027, 4, 4)), isTrue);
    expect(event.covers(DateTime.utc(2027, 4, 5)), isTrue);
    expect(event.covers(DateTime.utc(2027, 4, 6)), isFalse);
    expect(event.covers(DateTime.utc(2027, 3, 31)), isFalse);
    expect(event.periodLabel, '2027년 4월 1일 (목) ~ 2027년 4월 5일 (월)');
    expect(event.shortPeriodLabel, '4.1(목)~4.5(월) · 5일');
  });

  test('짧은 기간 표기: 하루 일정과 해를 넘기는 기간', () {
    CalendarEvent event(DateTime start, DateTime? end) => CalendarEvent(
          id: 'e',
          kind: EventKind.leave,
          title: '휴가',
          startDate: start,
          endDate: end,
          memo: null,
        );
    expect(event(DateTime.utc(2027, 4, 1), null).shortPeriodLabel, '4.1(목)');
    expect(
      event(DateTime.utc(2027, 4, 1), DateTime.utc(2027, 4, 1)).shortPeriodLabel,
      '4.1(목)',
    );
    expect(
      event(DateTime.utc(2027, 12, 30), DateTime.utc(2028, 1, 2)).shortPeriodLabel,
      '12.30(목)~2028.1.2(일) · 4일',
    );
  });
}
