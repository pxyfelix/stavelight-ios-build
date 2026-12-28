import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../core/model/session.dart';
import '../calibration/calibration_screen.dart';
import '../theme.dart';

/// Short, skippable introduction. Everything here can be changed later in Settings.
class OnboardingScreen extends StatefulWidget {
  final bool replay;
  const OnboardingScreen({super.key, this.replay = false});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pc = PageController();
  int _page = 0;

  Future<void> _done({InputKind? calibrate}) async {
    final app = context.read<AppState>();
    if (calibrate != null) {
      await app.updateSettings((s) => s.preferredInput = calibrate == InputKind.mic ? 'mic' : 'midi');
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CalibrationScreen(initialInput: calibrate)));
    }
    await app.updateSettings((s) => s.onboardingDone = true);
    if (widget.replay && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final pages = [
      _Page(
        icon: Icons.library_music_outlined,
        title: '练习你已经拥有的乐谱',
        body: '导入你自己的乐谱——PDF、照片、MusicXML 或 MIDI。Stavelight 会把它转换成可核对的音符，'
            '然后在你弹奏时聆听，并展示哪些地方弹得好。',
      ),
      _Page(
        icon: Icons.fact_check_outlined,
        title: '乐谱由你掌控',
        body: '从扫描件读取的音符只是草稿。任何不确定的地方都会被标记出来，方便你在练习前修正。'
            '所有内容都不会上传：文件、识别结果和练习记录都保存在本机。',
      ),
      _Page(
        icon: Icons.piano,
        title: '你打算怎样弹奏？',
        body: 'MIDI 键盘（USB 或蓝牙）能提供最精确的反馈。麦克风适用于原声钢琴，一次识别一个音符。'
            '快速校准可以确保识别到正确的八度。',
        extra: Column(children: [
          FilledButton.icon(onPressed: () => _done(calibrate: InputKind.midi), icon: const Icon(Icons.cable), label: const Text('设置 MIDI 键盘')),
          const SizedBox(height: 10),
          OutlinedButton.icon(onPressed: () => _done(calibrate: InputKind.mic), icon: const Icon(Icons.mic_none), label: const Text('使用麦克风')),
          const SizedBox(height: 10),
          TextButton(onPressed: () => _done(), child: const Text('稍后再决定')),
        ]),
      ),
    ];
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: () => _done(), child: const Text('跳过')),
          ),
          Expanded(
            child: PageView(
              controller: _pc,
              onPageChanged: (i) => setState(() => _page = i),
              children: pages,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Row(children: [
              for (var i = 0; i < pages.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.only(right: 6),
                  width: i == _page ? 22 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: i == _page ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              const Spacer(),
              if (_page < pages.length - 1)
                FilledButton(
                  onPressed: () => _pc.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeOut),
                  child: Text('下一步', style: t.labelLarge?.copyWith(color: Theme.of(context).colorScheme.onPrimary)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final Widget? extra;
  const _Page({required this.icon, required this.title, required this.body, this.extra});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
        child: ConstrainedBox(
          // Center short pages vertically; long text (large fonts) still scrolls.
          constraints: BoxConstraints(minHeight: c.maxHeight - 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(color: SlColors.brass.withValues(alpha: 0.15), shape: BoxShape.circle),
                  child: Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
                ),
                const SizedBox(height: 28),
                Text(title, style: t.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: 14),
                Text(body, style: t.bodyLarge?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant), textAlign: TextAlign.center),
                if (extra != null) ...[const SizedBox(height: 28), extra!],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
