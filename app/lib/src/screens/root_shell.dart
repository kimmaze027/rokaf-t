import 'package:flutter/material.dart';

import '../session.dart';
import 'calendar_screen.dart';
import 'home_screen.dart';
import 'settings_screen.dart';

/// 로그인 후 메인 셸: 하단 내비게이션으로 복무·캘린더·설정을 오간다.
class RootShell extends StatefulWidget {
  const RootShell({super.key, required this.session});

  final SessionController session;

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          _tab(0, HomeScreen(session: widget.session)),
          _tab(1, CalendarScreen(session: widget.session)),
          _tab(2, SettingsScreen(session: widget.session)),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.shield_outlined),
            selectedIcon: Icon(Icons.shield),
            label: '복무',
          ),
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month),
            label: '캘린더',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: '설정',
          ),
        ],
      ),
    );
  }

  /// 보이는 탭에서만 애니메이션과 실시간 시계가 돈다.
  Widget _tab(int index, Widget child) =>
      TickerMode(enabled: _index == index, child: child);
}
