import 'package:flutter/material.dart';

import '../models.dart';
import '../session.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.session});

  final SessionController session;

  Future<void> _refresh(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await session.refreshClasses();
    } catch (_) {
      return;
    }
    final profile = session.profile;
    if (profile?.generation == null) {
      return;
    }
    final info = session.lookupGeneration(profile!.generation!);
    if (info == null || profile.isCustomDate) {
      messenger.showSnackBar(const SnackBar(content: Text('최신 데이터를 확인했습니다.')));
      return;
    }
    final changed = info.enlistDate != profile.enlistDate ||
        info.dischargeDate != profile.dischargeDate;
    if (!changed) {
      messenger.showSnackBar(const SnackBar(content: Text('최신 데이터를 확인했습니다.')));
      return;
    }
    if (!context.mounted) {
      return;
    }
    final apply = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('일정이 변경되었습니다'),
        content: Text(
          '공군 ${info.generation}기 확정 일정이 갱신되었습니다.\n\n'
          '입영일: ${formatKoreanDate(info.enlistDate)}\n'
          '전역일: ${formatKoreanDate(info.dischargeDate)}\n\n'
          '내 일정에 반영할까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('현재 값 유지'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('적용'),
          ),
        ],
      ),
    );
    if (apply == true) {
      await session.applyScheduleChange(info);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final profile = session.profile;
        if (profile == null || profile.enlistDate == null || profile.dischargeDate == null) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        final theme = Theme.of(context);
        final info = profile.generation == null
            ? null
            : session.lookupGeneration(profile.generation!);
        return Scaffold(
          appBar: AppBar(
            title: Text(profile.generation == null ? '공군' : '공군 ${profile.generation}기'),
            actions: [
              IconButton(
                tooltip: '최신 일정 확인',
                onPressed: () => _refresh(context),
                icon: const Icon(Icons.sync),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              _ddayCard(theme, profile),
              const SizedBox(height: 12),
              _detailCard(theme, profile, info),
              if (info != null && !info.confirmed && !profile.isCustomDate) ...[
                const SizedBox(height: 12),
                _notice(
                  theme,
                  Icons.info_outline,
                  '병무청 연간 예정 일정 기준입니다. 월별 확정 공고가 나오면 앱이 자동으로 안내합니다.',
                ),
              ],
              if (profile.isCustomDate) ...[
                const SizedBox(height: 12),
                _notice(
                  theme,
                  Icons.edit_note,
                  '직접 수정한 일정입니다. 공식 일정이 갱신되어도 자동으로 덮어쓰지 않습니다.',
                ),
              ],
              const SizedBox(height: 16),
              Text(
                session.classes == null
                    ? '기수 데이터를 불러오는 중입니다.'
                    : '기수 데이터 기준일 ${_compactDate(session.classes!.updatedAt.toLocal())}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _ddayCard(ThemeData theme, Profile profile) {
    final today = DateUtils.dateOnly(DateTime.now());
    final discharge = DateUtils.dateOnly(profile.dischargeDate!);
    final enlist = DateUtils.dateOnly(profile.enlistDate!);
    final remain = discharge.difference(today).inDays;
    final total = discharge.difference(enlist).inDays;
    final elapsed = today.difference(enlist).inDays;
    final progress = total <= 0 ? 1.0 : (elapsed / total).clamp(0.0, 1.0);
    final label = remain > 0 ? 'D-$remain' : remain == 0 ? 'D-DAY' : 'D+${-remain}';
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.primary,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  remain > 0 ? '전역까지' : '전역 후',
                  style: theme.textTheme.labelLarge?.copyWith(color: Colors.white70),
                ),
              ),
              Text(
                '${(progress * 100).clamp(0, 100).toStringAsFixed(1)}% 복무',
                style: theme.textTheme.labelMedium?.copyWith(color: Colors.white70),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: theme.textTheme.displaySmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 18),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress.toDouble(),
              minHeight: 6,
              backgroundColor: Colors.white24,
              valueColor: const AlwaysStoppedAnimation(Colors.white),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${_compactDate(enlist)} 입대',
                style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
              ),
              Text(
                '${_compactDate(discharge)} 전역',
                style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _detailCard(ThemeData theme, Profile profile, GenerationInfo? info) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            _row(theme, '입영일', formatKoreanDate(profile.enlistDate!)),
            if (profile.graduationDate != null)
              _row(theme, '수료일', formatKoreanDate(profile.graduationDate!)),
            _row(theme, '전역일', formatKoreanDate(profile.dischargeDate!)),
            if (info?.round != null) _row(theme, '모집회차', info!.round!),
            _row(
              theme,
              '일정 상태',
              profile.isCustomDate
                  ? '수동 수정'
                  : (info?.confirmed ?? false)
                      ? '확정 일정'
                      : '연간 예정 일정',
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _notice(ThemeData theme, IconData icon, String message) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }

  String _compactDate(DateTime date) =>
      '${date.year}.${date.month.toString().padLeft(2, '0')}.${date.day.toString().padLeft(2, '0')}';
}
