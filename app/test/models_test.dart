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
}

void payTests() {
  test('월급일 파싱(정산·일할)', () {
    final payday = Payday.fromJson(const {
      'date': '2026-10-25',
      'kind': 'settlement',
      'serviceMonth': 1,
      'rank': '이병',
      'amount': 75000,
      'prorated': true,
    });
    expect(payday.kind, PaydayKind.settlement);
    expect(payday.kind.label, '정산');
    expect(payday.title, '10월 25일 정산');
    expect(payday.prorated, isTrue);
    expect(payday.amount, 75000);
  });

  test('계급 진급 시기 (§32 최저복무기간)', () {
    expect(MilitaryRank.forServiceMonth(1).label, '이병');
    expect(MilitaryRank.forServiceMonth(2).label, '이병');
    expect(MilitaryRank.forServiceMonth(3).label, '일병');
    expect(MilitaryRank.forServiceMonth(8).label, '일병');
    expect(MilitaryRank.forServiceMonth(9).label, '상병');
    expect(MilitaryRank.forServiceMonth(14).label, '상병');
    expect(MilitaryRank.forServiceMonth(15).label, '병장');
    expect(MilitaryRank.forServiceMonth(21).label, '병장');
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
  });
}
