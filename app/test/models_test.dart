import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rokaf_t/src/models.dart';

void main() {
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
