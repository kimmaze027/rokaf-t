/// 서버 응답 모델과 날짜 계산 유틸.
library;

DateTime parseIsoDate(String value) => DateTime.parse('${value}T00:00:00Z');

String formatIsoDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

const List<String> _koreanWeekdays = ['월', '화', '수', '목', '금', '토', '일'];

/// 예: `2027년 3월 15일 (월)`
String formatKoreanDate(DateTime date) =>
    '${date.year}년 ${date.month}월 ${date.day}일 (${_koreanWeekdays[date.weekday - 1]})';

/// 달력 월 가산. 목표 월에 같은 일이 없으면 말일로 클램프한다 (명세 §4.1).
DateTime addMonthsClamped(DateTime date, int months) {
  final totalMonths = date.year * 12 + (date.month - 1) + months;
  final year = totalMonths ~/ 12;
  final month = totalMonths % 12 + 1;
  final lastDay = DateTime.utc(year, month + 1, 0).day;
  final day = date.day > lastDay ? lastDay : date.day;
  return DateTime.utc(year, month, day);
}

/// 입영일 기준 법정 21개월 전역일 제안값 (add_months(enlist, 21) - 1일).
DateTime suggestedDischargeDate(DateTime enlistDate) =>
    addMonthsClamped(enlistDate, 21).subtract(const Duration(days: 1));

/// 복무 진행률. 입영일 0시부터 전역일 0시까지를 100%로 보고, 현재 시각까지의 경과 비율을 계산한다.
class ServiceProgress {
  const ServiceProgress({required this.elapsed, required this.total});

  /// [now] 시점의 진행률. 입영 전이면 0, 전역 후면 100%로 클램프한다.
  factory ServiceProgress.at({
    required DateTime enlistDate,
    required DateTime dischargeDate,
    required DateTime now,
  }) {
    final start = DateTime(enlistDate.year, enlistDate.month, enlistDate.day);
    final end = DateTime(dischargeDate.year, dischargeDate.month, dischargeDate.day);
    final total = end.difference(start);
    if (total <= Duration.zero) {
      return const ServiceProgress(elapsed: Duration.zero, total: Duration.zero);
    }
    var elapsed = now.difference(start);
    if (elapsed < Duration.zero) {
      elapsed = Duration.zero;
    } else if (elapsed > total) {
      elapsed = total;
    }
    return ServiceProgress(elapsed: elapsed, total: total);
  }

  final Duration elapsed;
  final Duration total;

  double get ratio {
    if (total <= Duration.zero) {
      return 1;
    }
    return elapsed.inMilliseconds / total.inMilliseconds;
  }

  /// 소수점 8자리 퍼센트 표기. 예: `11.82345678`
  String get percentLabel => (ratio * 100).toStringAsFixed(8);
}

class GenerationInfo {
  const GenerationInfo({
    required this.generation,
    required this.round,
    required this.enlistDate,
    required this.graduationDate,
    required this.dischargeDate,
    required this.confirmed,
    required this.source,
    required this.sourcePostId,
  });

  final int generation;
  final String? round;
  final DateTime enlistDate;
  final DateTime? graduationDate;
  final DateTime dischargeDate;
  final bool confirmed;
  final String source;
  final String? sourcePostId;

  factory GenerationInfo.fromJson(Map<String, dynamic> json) {
    final graduation = json['graduationDate'];
    return GenerationInfo(
      generation: json['generation'] as int,
      round: json['round'] as String?,
      enlistDate: parseIsoDate(json['enlistDate'] as String),
      graduationDate: graduation == null ? null : parseIsoDate(graduation as String),
      dischargeDate: parseIsoDate(json['dischargeDate'] as String),
      confirmed: json['confirmed'] as bool,
      source: json['source'] as String,
      sourcePostId: json['sourcePostId'] as String?,
    );
  }
}

class ClassesData {
  const ClassesData({
    required this.schemaVersion,
    required this.updatedAt,
    required this.latestGeneration,
    required this.generations,
  });

  final int schemaVersion;
  final DateTime updatedAt;
  final int latestGeneration;
  final Map<int, GenerationInfo> generations;

  GenerationInfo? lookup(int generation) => generations[generation];

  /// 데이터에 포함된 가장 오래된 기수. 비어 있으면 null.
  int? get earliestGeneration {
    int? min;
    for (final key in generations.keys) {
      if (min == null || key < min) {
        min = key;
      }
    }
    return min;
  }

  factory ClassesData.fromJson(Map<String, dynamic> json) {
    final raw = json['generations'] as Map<String, dynamic>;
    return ClassesData(
      schemaVersion: json['schemaVersion'] as int,
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      latestGeneration: json['latestGeneration'] as int,
      generations: {
        for (final entry in raw.entries)
          int.parse(entry.key):
              GenerationInfo.fromJson(entry.value as Map<String, dynamic>),
      },
    );
  }
}

class Profile {
  const Profile({
    required this.userId,
    required this.authProvider,
    required this.email,
    required this.generation,
    required this.enlistDate,
    required this.graduationDate,
    required this.dischargeDate,
    required this.isCustomDate,
    required this.onboardingCompleted,
  });

  final String userId;
  final String authProvider;
  final String? email;
  final int? generation;
  final DateTime? enlistDate;
  final DateTime? graduationDate;
  final DateTime? dischargeDate;
  final bool isCustomDate;
  final bool onboardingCompleted;

  static DateTime? _date(Object? value) =>
      value == null ? null : parseIsoDate(value as String);

  factory Profile.fromJson(Map<String, dynamic> json) => Profile(
        userId: json['userId'] as String,
        authProvider: json['authProvider'] as String,
        email: json['email'] as String?,
        generation: json['generation'] as int?,
        enlistDate: _date(json['enlistDate']),
        graduationDate: _date(json['graduationDate']),
        dischargeDate: _date(json['dischargeDate']),
        isCustomDate: json['isCustomDate'] as bool,
        onboardingCompleted: json['onboardingCompleted'] as bool,
      );
}

/// 서버가 제공하는 로그인 수단과 이메일 인증 코드 전달 방식.
class ProviderAvailability {
  const ProviderAvailability({
    required this.google,
    required this.kakao,
    required this.naver,
    required this.apple,
    required this.emailDelivery,
  });

  final bool google;
  final bool kakao;
  final bool naver;
  final bool apple;
  final String emailDelivery;

  bool get emailSendsMail => emailDelivery == 'smtp';

  factory ProviderAvailability.fromJson(Map<String, dynamic> json) {
    final providers = json['providers'] as Map<String, dynamic>? ?? const {};
    final verification = json['emailVerification'] as Map<String, dynamic>? ?? const {};
    bool flag(String key) => providers[key] == true;
    return ProviderAvailability(
      google: flag('google'),
      kakao: flag('kakao'),
      naver: flag('naver'),
      apple: flag('apple'),
      emailDelivery: verification['delivery'] as String? ?? 'log',
    );
  }

  static const fallback = ProviderAvailability(
    google: true,
    kakao: true,
    naver: true,
    apple: false,
    emailDelivery: 'log',
  );
}

/// 병 계급과 2026년 병 봉급표(기본봉급).
enum MilitaryRank {
  private_('이병', 750000),
  privateFirstClass_('일병', 900000),
  corporal_('상병', 1200000),
  sergeant_('병장', 1500000);

  const MilitaryRank(this.label, this.monthlyPay);

  final String label;
  final int monthlyPay;

  static MilitaryRank byLabel(String label) =>
      MilitaryRank.values.firstWhere((rank) => rank.label == label);
}

/// 병 봉급 지급 구분.
enum PaydayKind {
  /// 첫 급여: 입대한 달(일할) + 다음 달(전액)을 한 번에 지급.
  first('first', '첫 급여', '첫급여'),

  /// 매월 10일 정규 지급(해당 월분 선급).
  regular('regular', '월급', '월급');

  const PaydayKind(this.value, this.label, this.shortLabel);

  final String value;
  final String label;
  final String shortLabel;

  static PaydayKind byValue(String value) =>
      PaydayKind.values.firstWhere((kind) => kind.value == value, orElse: () => PaydayKind.regular);
}

/// 월급일 한 건. 서버가 입영일·전역일·진급일로 일할 계산해 내려준다.
class Payday {
  const Payday({
    required this.date,
    required this.kind,
    required this.serviceMonth,
    required this.rank,
    required this.amount,
    required this.prorated,
    required this.periodStart,
    required this.periodEnd,
  });

  final DateTime date;
  final PaydayKind kind;
  final int serviceMonth;
  final MilitaryRank rank;
  final int amount;
  final bool prorated;

  /// 지급 대상 기간(입대한 달·전역하는 달은 일부).
  final DateTime periodStart;
  final DateTime periodEnd;

  factory Payday.fromJson(Map<String, dynamic> json) => Payday(
        date: parseIsoDate(json['date'] as String),
        kind: PaydayKind.byValue(json['kind'] as String? ?? 'regular'),
        serviceMonth: json['serviceMonth'] as int,
        rank: MilitaryRank.byLabel(json['rank'] as String),
        amount: json['amount'] as int,
        prorated: json['prorated'] as bool? ?? false,
        periodStart: parseIsoDate(json['periodStart'] as String),
        periodEnd: parseIsoDate(json['periodEnd'] as String),
      );

  /// 예: `10월 25일 첫 급여`, `11월 10일 월급`
  String get title => '${date.month}월 ${date.day}일 ${kind.label}';

  /// 예: `9월 28일~10월 31일`
  String get periodLabel {
    final start = '${periodStart.month}월 ${periodStart.day}일';
    final end = '${periodEnd.month}월 ${periodEnd.day}일';
    return start == end ? start : '$start~$end';
  }
}

/// 전역까지 받는 봉급 합계. 서버가 내려준 지급일 목록을 그대로 더한다.
class PaySummary {
  const PaySummary({
    required this.total,
    required this.count,
    required this.byRank,
  });

  final int total;
  final int count;
  final Map<MilitaryRank, int> byRank;

  factory PaySummary.from(Iterable<Payday> paydays) {
    var total = 0;
    var count = 0;
    final byRank = <MilitaryRank, int>{};
    for (final payday in paydays) {
      total += payday.amount;
      count += 1;
      byRank[payday.rank] = (byRank[payday.rank] ?? 0) + payday.amount;
    }
    return PaySummary(total: total, count: count, byRank: byRank);
  }

  int amountFor(MilitaryRank rank) => byRank[rank] ?? 0;
}

/// 캘린더 일정 종류.
enum EventKind {
  leave('leave', '휴가'),
  schedule('schedule', '일정'),
  duty('duty', '당직·근무'),
  etc('etc', '기타');

  const EventKind(this.value, this.label);

  final String value;
  final String label;

  static EventKind fromValue(String value) =>
      EventKind.values.firstWhere((kind) => kind.value == value, orElse: () => EventKind.etc);
}

class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.kind,
    required this.title,
    required this.startDate,
    required this.endDate,
    required this.memo,
  });

  final String id;
  final EventKind kind;
  final String title;
  final DateTime startDate;
  final DateTime? endDate;
  final String? memo;

  factory CalendarEvent.fromJson(Map<String, dynamic> json) => CalendarEvent(
        id: json['id'] as String,
        kind: EventKind.fromValue(json['kind'] as String),
        title: json['title'] as String,
        startDate: parseIsoDate(json['startDate'] as String),
        endDate: json['endDate'] == null ? null : parseIsoDate(json['endDate'] as String),
        memo: json['memo'] as String?,
      );

  /// [day]이 이 일정에 포함되는지.
  bool covers(DateTime day) {
    final end = endDate ?? startDate;
    return !day.isBefore(startDate) && !day.isAfter(end);
  }

  String get periodLabel {
    if (endDate == null || endDate == startDate) {
      return formatKoreanDate(startDate);
    }
    return '${formatKoreanDate(startDate)} ~ ${formatKoreanDate(endDate!)}';
  }

  /// 캘린더 목록용 짧은 기간 표기. 예: `4.1(목)~4.5(월) · 5일`.
  /// 해가 바뀌는 기간만 끝 날짜에 연도를 붙인다.
  String get shortPeriodLabel {
    String short(DateTime date) =>
        '${date.month}.${date.day}(${_koreanWeekdays[date.weekday - 1]})';
    final end = endDate;
    if (end == null || end == startDate) {
      return short(startDate);
    }
    final days = end.difference(startDate).inDays + 1;
    final endYear = end.year == startDate.year ? '' : '${end.year}.';
    return '${short(startDate)}~$endYear${short(end)} · $days일';
  }
}

/// 원 단위 금액을 `1,500,000원` 형태로.
String formatWon(int amount) {
  final digits = amount.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[i]);
  }
  return '${amount < 0 ? '-' : ''}$buffer원';
}
