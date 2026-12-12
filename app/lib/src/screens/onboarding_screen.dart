import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../models.dart';
import '../session.dart';

/// 명세 §9.2 최초 가입 온보딩: 기수 입력 → 확인 → (필요 시) 수동 수정.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.session,
    required this.editMode,
  });

  final SessionController session;
  final bool editMode;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _generationController = TextEditingController();
  int _step = 1;
  int? _generation;
  GenerationInfo? _found;
  DateTime? _enlistDate;
  DateTime? _graduationDate;
  DateTime? _dischargeDate;
  DateTime? _suggestedDischarge;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final profile = widget.session.profile;
    if (widget.editMode && profile?.generation != null) {
      _generationController.text = '${profile!.generation}';
    }
  }

  @override
  void dispose() {
    _generationController.dispose();
    super.dispose();
  }

  int? _parseGeneration(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) {
      return null;
    }
    final value = int.tryParse(digits);
    if (value == null || value < 1 || value > 9999) {
      return null;
    }
    return value;
  }

  void _search() {
    final generation = _parseGeneration(_generationController.text);
    if (generation == null) {
      setState(() {
        _error = '기수는 1~9999 사이 숫자로 입력해 주세요.';
      });
      return;
    }
    final info = widget.session.lookupGeneration(generation);
    final data = widget.session.classes;
    final range = data == null || data.earliestGeneration == null
        ? null
        : '${data.earliestGeneration}~${data.latestGeneration}기';
    setState(() {
      _generation = generation;
      _found = info;
      if (info != null) {
        _error = null;
        _enlistDate = info.enlistDate;
        _graduationDate = info.graduationDate;
        _dischargeDate = info.dischargeDate;
        _suggestedDischarge = info.dischargeDate;
      } else {
        _error = range == null
            ? '기수 데이터를 아직 불러오지 못했습니다. 잠시 후 다시 시도해 주세요.'
            : '$generation기 데이터가 없습니다. 현재 $range까지 제공하니, 아래에 입영일·전역일을 직접 입력해 주세요.';
        _enlistDate = null;
        _graduationDate = null;
        _dischargeDate = null;
        _suggestedDischarge = null;
      }
      _step = info == null ? 3 : 2;
    });
  }

  void _editDates() {
    setState(() => _step = 3);
  }

  Future<void> _pickDate({required bool enlist}) async {
    final initial = enlist ? (_enlistDate ?? DateTime.now()) : (_dischargeDate ?? DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1950),
      lastDate: DateTime(2100),
      helpText: enlist ? '입영일 선택' : '전역일 선택',
    );
    if (picked == null) {
      return;
    }
    final date = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() {
      if (enlist) {
        final previous = _enlistDate;
        _enlistDate = date;
        // 입영일을 바꾸면 전역일 제안값을 갱신하되, 사용자가 직접 고친 값은 유지한다.
        if (_dischargeDate == null || _dischargeDate == _suggestedDischarge || _dischargeDate == (previous == null ? null : suggestedDischargeDate(previous))) {
          _suggestedDischarge = suggestedDischargeDate(date);
          _dischargeDate = _suggestedDischarge;
        }
      } else {
        _dischargeDate = date;
      }
    });
  }

  Future<void> _save({required bool isCustomDate}) async {
    final generation = _generation;
    final enlist = _enlistDate;
    final discharge = _dischargeDate;
    if (generation == null || enlist == null || discharge == null) {
      setState(() => _error = '기수와 입영일·전역일을 모두 입력해 주세요.');
      return;
    }
    if (!enlist.isBefore(discharge)) {
      setState(() => _error = '입영일은 전역일보다 빨라야 합니다.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.session.completeOnboarding(
        generation: generation,
        enlistDate: enlist,
        graduationDate: _graduationDate,
        dischargeDate: discharge,
        isCustomDate: isCustomDate,
      );
      if (!mounted) return;
      if (widget.editMode) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('내 일정을 저장했습니다.')),
        );
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.editMode ? '기수·일정 수정' : '온보딩'),
        automaticallyImplyLeading: widget.editMode,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                LinearProgressIndicator(
                  value: _step / 3,
                  borderRadius: BorderRadius.circular(8),
                  minHeight: 6,
                ),
                const SizedBox(height: 8),
                Text('$_step / 3 단계', style: theme.textTheme.labelMedium),
                const SizedBox(height: 20),
                ..._buildStep(theme),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildStep(ThemeData theme) {
    switch (_step) {
      case 1:
        return _stepGeneration(theme);
      case 2:
        return _stepConfirm(theme);
      default:
        return _stepManual(theme);
    }
  }

  List<Widget> _stepGeneration(ThemeData theme) {
    return [
      Text('본인 기수를 입력해 주세요', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Text(
        '“889기”, “ 889 ”처럼 입력해도 숫자만 인식합니다.',
        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 20),
      TextField(
        controller: _generationController,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(labelText: '공군 기수', hintText: '예: 889'),
        onSubmitted: (_) => _search(),
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _search,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        child: const Text('기수 조회'),
      ),
      if (widget.session.classes?.earliestGeneration != null) ...[
        const SizedBox(height: 12),
        Text(
          '현재 ${widget.session.classes!.earliestGeneration}~${widget.session.classes!.latestGeneration}기 데이터를 제공합니다.',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    ];
  }

  List<Widget> _stepConfirm(ThemeData theme) {
    final info = _found!;
    return [
      Text('공군 ${info.generation}기', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _infoRow('입영일', formatKoreanDate(info.enlistDate)),
              if (info.graduationDate != null) _infoRow('수료일', formatKoreanDate(info.graduationDate!)),
              _infoRow('전역일', formatKoreanDate(info.dischargeDate)),
              if (info.round != null) _infoRow('모집회차', info.round!),
              const SizedBox(height: 8),
              _statusBadge(theme, info.confirmed),
            ],
          ),
        ),
      ),
      if (!info.confirmed) ...[
        const SizedBox(height: 12),
        Text(
          '병무청 연간 예정 일정 기준이며 추후 변동될 수 있습니다.',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _saving ? null : () => _save(isCustomDate: false),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        child: const Text('네, 맞아요'),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        onPressed: _saving ? null : _editDates,
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        child: const Text('아니요, 날짜가 달라요 (수동 수정)'),
      ),
      TextButton(
        onPressed: _saving
            ? null
            : () => setState(() {
                  _step = 1;
                  _found = null;
                }),
        child: const Text('기수 다시 입력'),
      ),
    ];
  }

  List<Widget> _stepManual(ThemeData theme) {
    return [
      Text('입영일·전역일 확인', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Text(
        '입영일을 바꾸면 21개월 기준 전역일을 자동으로 제안합니다. 전역일만 따로 수정할 수도 있습니다.',
        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 20),
      _dateTile(
        theme,
        label: '입영일',
        value: _enlistDate,
        onTap: _saving ? null : () => _pickDate(enlist: true),
      ),
      const SizedBox(height: 12),
      _dateTile(
        theme,
        label: '전역일',
        value: _dischargeDate,
        onTap: _saving ? null : () => _pickDate(enlist: false),
      ),
      if (_enlistDate != null && _dischargeDate != null) ...[
        const SizedBox(height: 16),
        Text(
          '복무 기간 약 ${_dischargeDate!.difference(_enlistDate!).inDays}일',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
      const SizedBox(height: 24),
      FilledButton(
        onPressed: _saving ? null : () => _save(isCustomDate: true),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        child: _saving
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Text('저장하고 시작하기'),
      ),
      if (!widget.editMode)
        TextButton(
          onPressed: _saving
              ? null
              : () => setState(() {
                    _step = 1;
                  }),
          child: const Text('기수 다시 입력'),
        ),
    ];
  }

  Widget _dateTile(
    ThemeData theme, {
    required String label,
    required DateTime? value,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.textTheme.labelMedium),
                  const SizedBox(height: 4),
                  Text(
                    value == null ? '날짜 선택' : formatKoreanDate(value),
                    style: theme.textTheme.titleMedium,
                  ),
                ],
              ),
            ),
            const Icon(Icons.calendar_month_outlined),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(width: 72, child: Text(label, style: const TextStyle(color: Colors.black54))),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  Widget _statusBadge(ThemeData theme, bool confirmed) {
    final color = confirmed ? Colors.green.shade700 : Colors.orange.shade800;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        confirmed ? '확정 일정' : '연간 예정 일정',
        style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}
