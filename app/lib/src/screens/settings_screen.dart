import 'package:flutter/material.dart';

import '../session.dart';
import 'onboarding_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.session});

  final SessionController session;

  Future<void> _logout(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('로그아웃'),
        content: const Text('이 기기에서 로그아웃할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('로그아웃'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await session.logout();
    }
  }

  Future<void> _deleteAccount(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('계정 삭제'),
        content: const Text('계정과 저장된 일정이 모두 삭제됩니다. 되돌릴 수 없습니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await session.deleteAccount();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final theme = Theme.of(context);
        final profile = session.profile;
        final info = profile?.generation == null
            ? null
            : session.lookupGeneration(profile!.generation!);
        return Scaffold(
          appBar: AppBar(title: const Text('설정')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              _sectionLabel(theme, '계정'),
              if (profile != null)
                Card(
                  child: Column(
                    children: [
                      _tile(
                        theme,
                        icon: Icons.person_outline,
                        title: profile.email ?? '이메일 없음',
                        subtitle: _providerLabel(profile.authProvider),
                      ),
                      const Divider(),
                      _tile(
                        theme,
                        icon: Icons.badge_outlined,
                        title: '기수·일정 수정',
                        subtitle: profile.generation == null
                            ? '기수 미등록'
                            : '${profile.generation}기 · '
                                '${profile.isCustomDate ? '수동 수정' : (info?.confirmed == true ? '확정' : '예정')}',
                        trailing: const Icon(Icons.chevron_right, size: 20),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => OnboardingScreen(session: session, editMode: true),
                        )),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 20),
              _sectionLabel(theme, '앱 정보'),
              Card(
                child: Column(
                  children: [
                    _tile(
                      theme,
                      icon: Icons.dns_outlined,
                      title: '서버',
                      subtitle: session.api.baseUrl,
                    ),
                    const Divider(),
                    _tile(
                      theme,
                      icon: Icons.logout,
                      title: '로그아웃',
                      onTap: () => _logout(context),
                    ),
                    const Divider(),
                    _tile(
                      theme,
                      icon: Icons.delete_outline,
                      title: '계정 삭제',
                      color: theme.colorScheme.error,
                      onTap: () => _deleteAccount(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionLabel(ThemeData theme, String label) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        label,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _tile(
    ThemeData theme, {
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    Color? color,
    VoidCallback? onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Icon(icon, size: 20, color: color ?? theme.colorScheme.onSurfaceVariant),
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(color: color, fontWeight: FontWeight.w500),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      trailing: trailing,
      onTap: onTap,
    );
  }

  String _providerLabel(String provider) {
    switch (provider) {
      case 'email':
        return '이메일 로그인';
      case 'google':
        return 'Google 로그인';
      case 'naver':
        return 'Naver 로그인';
      case 'kakao':
        return 'Kakao 로그인';
      case 'apple':
        return 'Apple 로그인';
      default:
        return provider;
    }
  }
}
