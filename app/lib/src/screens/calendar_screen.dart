import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../session.dart';

/// 월 단위 캘린더: 휴가·일정 기록과 매월 10일 월급일 표시.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _month;
  late DateTime _selected;
  List<CalendarEvent> _events = const [];
  List<Payday> _paydays = const [];
  /// 첫 로드에서만 그리드 자리를 스피너로 대체한다.
  bool _initialLoading = true;
  /// 그리드를 유지한 채 새 달 일정을 가져오는 중.
  bool _fetching = false;
  /// 월 이동 애니메이션 방향(-1 이전 달, 1 다음 달).
  double _slide = 1;
  /// 응답 순서가 뒤바뀌어도 마지막 요청만 반영한다.
  int _requestId = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _month = DateTime.utc(today.year, today.month);
    _selected = DateTime.utc(today.year, today.month, today.day);
    _load(includePay: true);
  }

  DateTime get _monthStart => DateTime.utc(_month.year, _month.month);
  DateTime get _monthEnd => DateTime.utc(_month.year, _month.month + 1, 0);

  /// 보고 있는 달의 일정을 가져온다.
  ///
  /// [includePay]가 false면 이미 받아 둔 월급일 목록을 그대로 쓴다. 월급일은
  /// 입영일·전역일이 바뀔 때만 달라지므로 달을 넘길 때마다 다시 받을 이유가 없다.
  Future<void> _load({bool includePay = false}) async {
    final id = ++_requestId;
    setState(() {
      _error = null;
      if (!_initialLoading) {
        _fetching = true;
      }
    });
    try {
      final api = widget.session.api;
      final results = await Future.wait<Object>([
        api.listEvents(
          from: _monthStart.subtract(const Duration(days: 7)),
          to: _monthEnd.add(const Duration(days: 7)),
        ),
        if (includePay || _paydays.isEmpty)
          api.fetchPaydays()
        else
          Future<List<Payday>>.value(_paydays),
      ]);
      if (!mounted || id != _requestId) {
        return;
      }
      setState(() {
        _events = results[0] as List<CalendarEvent>;
        _paydays = results[1] as List<Payday>;
        _initialLoading = false;
        _fetching = false;
      });
    } on ApiException catch (error) {
      if (!mounted || id != _requestId) {
        return;
      }
      setState(() {
        _error = error.message;
        _initialLoading = false;
        _fetching = false;
      });
    }
  }

  void _changeMonth(int delta) {
    final target = DateTime.utc(_month.year, _month.month + delta);
    final lastDay = DateTime.utc(target.year, target.month + 1, 0).day;
    final day = _selected.day <= lastDay ? _selected.day : lastDay;
    setState(() {
      _month = target;
      _selected = DateTime.utc(target.year, target.month, day);
      _slide = delta.toDouble();
    });
    // 달을 넘길 때 그리드는 그대로 두고 일정만 교체한다(스피너 없음).
    _load();
  }

  Payday? _paydayOn(DateTime day) {
    final target = DateTime.utc(day.year, day.month, day.day);
    for (final payday in _paydays) {
      if (DateTime.utc(payday.date.year, payday.date.month, payday.date.day) == target) {
        return payday;
      }
    }
    return null;
  }

  List<Payday> _paydaysInMonth() => [
        for (final payday in _paydays)
          if (payday.date.year == _month.year && payday.date.month == _month.month) payday,
      ];

  List<CalendarEvent> _eventsOn(DateTime day) =>
      _events.where((event) => event.covers(DateTime.utc(day.year, day.month, day.day))).toList();

  Future<void> _openEditor({CalendarEvent? existing, DateTime? day}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          // 키보드가 올라와 높이가 줄면 다이얼로그 안에서만 스크롤된다.
          child: SingleChildScrollView(
            child: _EventEditor(
              api: widget.session.api,
              event: existing,
              initialDate: day ?? _selected,
            ),
          ),
        ),
      ),
    );
    if (saved == true) {
      await _load();
    }
  }

  Future<void> _delete(CalendarEvent event) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('일정 삭제'),
        content: Text('“${event.title}” 일정을 삭제할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      await widget.session.api.deleteEvent(event.id);
      await _load();
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 월급 카드는 선택일과 무관하게 보고 있는 달의 지급일 기준으로 항상 노출한다.
    final monthPaydays = _paydaysInMonth();
    final selectedEvents = _eventsOn(_selected);
    return Scaffold(
      appBar: AppBar(
        title: const Text('캘린더'),
        actions: [
          IconButton(
            tooltip: '새로고침',
            onPressed: () => _load(includePay: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          // 페이지 스크롤 없이 한 화면에 들어오게 한다: 그리드가 남는 높이를 채우고,
          // 선택일 일정만 하단 패널 안에서 스크롤된다.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _monthHeader(theme),
              // 높이를 고정해 두어 진행 표시가 나타났다 사라져도 그리드가 흔들리지 않는다.
              SizedBox(
                height: 2,
                child: _fetching ? const LinearProgressIndicator(minHeight: 2) : null,
              ),
              const SizedBox(height: 4),
              if (_error != null) ...[
                _errorBanner(theme),
                const SizedBox(height: 8),
              ],
              if (_initialLoading)
                const Expanded(child: Center(child: CircularProgressIndicator()))
              else ...[
                Expanded(
                  flex: 5,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeOutCubic,
                    layoutBuilder: (current, previous) => Stack(
                      fit: StackFit.expand,
                      children: [...previous, if (current != null) current],
                    ),
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: Offset(0.06 * _slide, 0),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: KeyedSubtree(
                      key: ValueKey<String>('${_month.year}-${_month.month}'),
                      child: _monthGrid(theme),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // 월급일은 달마다 한 번이다(정규 10일 또는 첫 급여 25일).
                for (final payday in monthPaydays) ...[
                  _payCard(theme, payday),
                  const SizedBox(height: 8),
                ],
                _selectedHeader(theme, selectedEvents.length),
                Expanded(
                  flex: 3,
                  child: RefreshIndicator(
                    onRefresh: () => _load(includePay: true),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.zero,
                      children: [
                        if (selectedEvents.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              '등록된 일정이 없습니다.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        for (final event in selectedEvents) _eventTile(theme, event),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectedHeader(ThemeData theme, int count) {
    return Row(
      children: [
        Expanded(
          child: Text(
            count == 0
                ? '${_selected.month}월 ${_selected.day}일 일정'
                : '${_selected.month}월 ${_selected.day}일 일정 $count',
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        TextButton.icon(
          onPressed: () => _openEditor(day: _selected),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('추가'),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ],
    );
  }

  Widget _errorBanner(ThemeData theme) {
    final colors = theme.colorScheme;
    return Material(
      color: colors.errorContainer,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 18, color: colors.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _error ?? '일정을 불러오지 못했습니다.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.onErrorContainer),
              ),
            ),
            TextButton(
              onPressed: () => _load(includePay: _paydays.isEmpty),
              child: const Text('다시 시도'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _monthHeader(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 0, top: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${_month.year}년 ${_month.month}월',
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: '오늘',
            onPressed: () {
              final today = DateTime.now();
              setState(() {
                final target = DateTime.utc(today.year, today.month);
                _slide = target.isAfter(_month) ? 1 : -1;
                _month = target;
                _selected = DateTime.utc(today.year, today.month, today.day);
              });
              _load();
            },
            icon: const Icon(Icons.today_outlined, size: 20),
          ),
          IconButton(
            tooltip: '이전 달',
            onPressed: () => _changeMonth(-1),
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton(
            tooltip: '다음 달',
            onPressed: () => _changeMonth(1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }


  Widget _monthGrid(ThemeData theme) {
    final leading = _monthStart.weekday - 1; // 월요일 시작
    final daysInMonth = _monthEnd.day;
    final weeks = ((leading + daysInMonth) / 7).ceil();

    return Column(
      children: [
        Row(
          children: [
            for (final label in const ['월', '화', '수', '목', '금', '토', '일'])
              Expanded(
                child: Center(
                  child: Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: label == '일'
                          ? theme.colorScheme.error
                          : label == '토'
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        // 고정 비율 대신 남는 높이를 주 수로 나눠, 화면 크기와 무관하게 한 화면에 들어온다.
        for (var week = 0; week < weeks; week++)
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var weekday = 0; weekday < 7; weekday++)
                  Expanded(child: _cellAt(theme, week * 7 + weekday - leading + 1, daysInMonth)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _cellAt(ThemeData theme, int day, int daysInMonth) {
    if (day < 1 || day > daysInMonth) {
      return const SizedBox.shrink();
    }
    return _dayCell(theme, DateTime.utc(_month.year, _month.month, day));
  }

  Widget _dayCell(ThemeData theme, DateTime day) {
    final selectedDay = DateTime.utc(_selected.year, _selected.month, _selected.day);
    final today = DateTime.now();
    final isSelected = day == selectedDay;
    final isToday = day == DateTime.utc(today.year, today.month, today.day);
    final payday = _paydayOn(day);
    final events = _eventsOn(day);
    final colors = theme.colorScheme;
    final isSunday = day.weekday == 7;
    final isSaturday = day.weekday == 6;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        setState(() => _selected = day);
        _openEditor(day: day);
      },
      // 행 높이가 내용보다 낮아지는 작은 화면에서는 셀 전체를 비율 유지로 줄인다.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isSelected ? colors.primary : null,
                border: isToday && !isSelected
                    ? Border.all(color: colors.primary, width: 1.2)
                    : null,
              ),
              child: Text(
                '${day.day}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: isSelected || isToday ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? colors.onPrimary
                      : isSunday
                          ? colors.error
                          : isSaturday
                              ? colors.primary
                              : colors.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 2),
            SizedBox(
              height: 12,
              child: payday == null
                  ? null
                  : Text(
                      payday.kind.shortLabel,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 9,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: colors.primary,
                      ),
                    ),
            ),
            const SizedBox(height: 2),
            SizedBox(
              height: 6,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final event in events.take(3))
                    Container(
                      width: 4,
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _kindColor(theme, event.kind),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _payCard(ThemeData theme, Payday payday) {
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.payments_outlined, size: 18, color: colors.onPrimaryContainer),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    payday.prorated ? '${payday.title} · 일할' : payday.title,
                    style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                  Text(
                    formatWon(payday.amount),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${payday.rank.label} · ${payday.serviceMonth}개월 차',
                  style: theme.textTheme.labelMedium,
                ),
                Text(
                  payday.periodLabel,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _eventTile(ThemeData theme, CalendarEvent event) {
    return Card(
      margin: const EdgeInsets.only(top: 6),
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        leading: Icon(_kindIcon(event.kind), color: _kindColor(theme, event.kind)),
        title: Text(event.title),
        subtitle: Text(
          [
            event.kind.label,
            event.shortPeriodLabel,
            if (event.memo != null && event.memo!.isNotEmpty) event.memo!,
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'edit') {
              _openEditor(existing: event);
            } else if (value == 'delete') {
              _delete(event);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('수정')),
            PopupMenuItem(value: 'delete', child: Text('삭제')),
          ],
        ),
        onTap: () => _openEditor(existing: event),
      ),
    );
  }

  static IconData _kindIcon(EventKind kind) => switch (kind) {
        EventKind.leave => Icons.beach_access_outlined,
        EventKind.schedule => Icons.event_available_outlined,
        EventKind.duty => Icons.shield_outlined,
        EventKind.etc => Icons.bookmark_outline,
      };

  static Color _kindColor(ThemeData theme, EventKind kind) => switch (kind) {
        EventKind.leave => theme.colorScheme.primary,
        EventKind.schedule => theme.colorScheme.tertiary,
        EventKind.duty => theme.colorScheme.secondary,
        EventKind.etc => theme.colorScheme.outline,
      };
}

/// 일정 추가/수정 시트.
class _EventEditor extends StatefulWidget {
  const _EventEditor({required this.api, this.event, required this.initialDate});

  final ApiClient api;
  final CalendarEvent? event;
  final DateTime initialDate;

  @override
  State<_EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<_EventEditor> {
  late final TextEditingController _title;
  late final TextEditingController _memo;
  late EventKind _kind;
  late DateTime _start;
  DateTime? _end;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final event = widget.event;
    _title = TextEditingController(text: event?.title ?? '');
    _memo = TextEditingController(text: event?.memo ?? '');
    _kind = event?.kind ?? EventKind.leave;
    _start = event?.startDate ?? widget.initialDate;
    _end = event?.endDate;
  }

  @override
  void dispose() {
    _title.dispose();
    _memo.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool isStart}) async {
    final initial = isStart ? _start : (_end ?? _start);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: isStart ? '시작일' : '종료일',
    );
    if (picked == null) {
      return;
    }
    final date = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() {
      if (isStart) {
        _start = date;
        if (_end != null && _end!.isBefore(date)) {
          _end = date;
        }
      } else {
        _end = date;
      }
    });
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = '제목을 입력해 주세요.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final event = widget.event;
      if (event == null) {
        await widget.api.createEvent(
          kind: _kind,
          title: title,
          startDate: _start,
          endDate: _end,
          memo: _memo.text.trim().isEmpty ? null : _memo.text.trim(),
        );
      } else {
        await widget.api.updateEvent(
          event.id,
          kind: _kind,
          title: title,
          startDate: _start,
          clearEndDate: _end == null,
          endDate: _end,
          clearMemo: _memo.text.trim().isEmpty,
          memo: _memo.text.trim().isEmpty ? null : _memo.text.trim(),
        );
      }
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.message;
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isNew = widget.event == null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 10, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(isNew ? '일정 추가' : '일정 수정', style: theme.textTheme.titleLarge),
                    Text(
                      formatKoreanDate(_start),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '닫기',
                onPressed: _saving ? null : () => Navigator.of(context).pop(false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedButton<EventKind>(
            showSelectedIcon: false,
            segments: [
              for (final kind in EventKind.values)
                ButtonSegment(value: kind, label: Text(kind.label)),
            ],
            selected: {_kind},
            onSelectionChanged: (selection) => setState(() => _kind = selection.first),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            autofocus: isNew,
            decoration: const InputDecoration(labelText: '제목', hintText: '예: 포상휴가'),
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickDate(isStart: true),
                  icon: const Icon(Icons.event),
                  label: Text('시작 ${formatIsoDate(_start)}'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickDate(isStart: false),
                  icon: const Icon(Icons.event_busy),
                  label: Text(_end == null ? '종료 없음' : '종료 ${formatIsoDate(_end!)}'),
                ),
              ),
            ],
          ),
          if (_end != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _end = null),
                child: const Text('종료일 지우기'),
              ),
            ),
          const SizedBox(height: 4),
          TextField(
            controller: _memo,
            decoration: const InputDecoration(labelText: '메모 (선택)'),
            maxLines: 2,
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: _saving
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(isNew ? '추가' : '저장'),
          ),
        ],
      ),
    );
  }
}
