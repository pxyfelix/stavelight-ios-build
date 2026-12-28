import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/app_state.dart';
import '../../data/settings_repository.dart';
import '../calibration/calibration_screen.dart';
import '../calibration/input_test_screen.dart';
import '../onboarding/onboarding_screen.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.settings;
    void set(void Function(AppSettings) f) => app.updateSettings(f);
    final mic = app.calibrations['mic'];
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
          const SectionTitle('输入'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.tune),
            title: const Text('输入与八度校准'),
            subtitle: Text([
              app.midi.connected != null ? 'MIDI：${app.midi.connected!.name}' : '未连接 MIDI 键盘',
              mic?.confirmed == true
                  ? '麦克风已校准${mic!.calibratedAt != null ? ' ${formatDate(mic.calibratedAt!)}' : ''}'
                  : '麦克风未校准',
            ].join('\n')),
            isThreeLine: true,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CalibrationScreen())),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.monitor_heart_outlined),
            title: const Text('输入诊断'),
            subtitle: const Text('查看输入的音符，但不计分'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const InputTestScreen(diagnostics: true))),
          ),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'midi', label: Text('优先 MIDI')),
              ButtonSegment(value: 'mic', label: Text('麦克风')),
              ButtonSegment(value: 'none', label: Text('每次询问 / 不使用')),
            ],
            selected: {s.preferredInput},
            onSelectionChanged: (v) => set((x) => x.preferredInput = v.first),
          ),
          const SectionTitle('外观'),
          SegmentedButton<ThemePref>(
            segments: const [
              ButtonSegment(value: ThemePref.system, label: Text('跟随系统')),
              ButtonSegment(value: ThemePref.light, label: Text('浅色')),
              ButtonSegment(value: ThemePref.dark, label: Text('深色')),
            ],
            selected: {s.theme},
            onSelectionChanged: (v) => set((x) => x.theme = v.first),
          ),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('高对比度'), value: s.highContrast, onChanged: (v) => set((x) => x.highContrast = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('视觉效果'), subtitle: const Text('弹对音符时发光'), value: s.visualEffects, onChanged: (v) => set((x) => x.visualEffects = v)),
          const SectionTitle('练习辅助'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('音符内音名（CDEFG）'),
            subtitle: const Text('在五线谱音符头内显示字母；关闭后隐藏'),
            value: s.noteNames,
            onChanged: (v) => set((x) => x.noteNames = v),
          ),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('八度编号'), value: s.octaveLabels, onChanged: (v) => set((x) => x.octaveLabels = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('指法数字（来自乐谱）'), value: s.fingerNumbers, onChanged: (v) => set((x) => x.fingerNumbers = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('踏板轨'), secondary: const HelpButton('pedal'), value: s.pedalLane, onChanged: (v) => set((x) => x.pedalLane = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('弹错时震动反馈'), value: s.haptics, onChanged: (v) => set((x) => x.haptics = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('弹错时声音提示'), value: s.audioCues, onChanged: (v) => set((x) => x.audioCues = v)),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('默认预备拍'),
            trailing: DropdownButton<int>(
              value: s.countInBeats,
              items: [for (final b in [0, 2, 3, 4, 6, 8]) DropdownMenuItem(value: b, child: Text(b == 0 ? '关闭' : '$b 拍'))],
              onChanged: (v) => set((x) => x.countInBeats = v ?? 4),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('等待模式：超过多久后显示“跳过”'),
            trailing: DropdownButton<double>(
              value: s.waitTimeout,
              items: [for (final t in [3.0, 5.0, 8.0, 12.0, 20.0]) DropdownMenuItem(value: t, child: Text('${t.round()} 秒'))],
              onChanged: (v) => set((x) => x.waitTimeout = v ?? 8),
            ),
          ),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('强调第一拍'), value: s.accentDownbeat, onChanged: (v) => set((x) => x.accentDownbeat = v)),
          _slider(context, '播放音量', s.playbackVolume, (v) => set((x) => x.playbackVolume = v)),
          _slider(context, '节拍器音量', s.metronomeVolume, (v) => set((x) => x.metronomeVolume = v)),
          const SectionTitle('目标'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('每日练习目标'),
            subtitle: const Text('可选。会显示在曲库中。'),
            trailing: DropdownButton<int>(
              value: s.dailyGoalMinutes,
              items: [for (final m in [0, 5, 10, 15, 20, 30, 45, 60]) DropdownMenuItem(value: m, child: Text(m == 0 ? '不设置' : '$m 分钟'))],
              onChanged: (v) => set((x) => x.dailyGoalMinutes = v ?? 0),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('显示连续练习天数'),
            subtitle: const Text('统计连续多少天进行过练习。默认关闭。'),
            value: s.streaksOptIn,
            onChanged: (v) => set((x) => x.streaksOptIn = v),
          ),
          const SectionTitle('你的数据'),
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('导入的文件、乐谱和练习记录只保存在本机。'
                'Stavelight 绝不会录制或上传麦克风音频，扫描件的识别也在本机完成。'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.ios_share),
            title: const Text('导出备份'),
            subtitle: const Text('包含文件、乐谱、练习记录和设置的 .zip 压缩包'),
            onTap: () => _export(context),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.delete_forever_outlined, color: Theme.of(context).colorScheme.error),
            title: Text('删除所有数据', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            subtitle: const Text('移除所有已导入的曲目、练习记录、校准数据和设置'),
            onTap: () => _deleteAll(context),
          ),
          const SectionTitle('关于'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.school_outlined),
            title: const Text('重新显示新手引导'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const OnboardingScreen(replay: true))),
          ),
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.help_outline), title: const Text('关于扫描乐谱的识别'), onTap: () => showHelp(context, 'confidence')),
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.mic_none), title: const Text('关于麦克风听音'), onTap: () => showHelp(context, 'mic')),
          const SizedBox(height: 32),
        ]),
      ),
    );
  }

  Widget _slider(BuildContext context, String label, double v, ValueChanged<double> onChanged) => Row(children: [
        Expanded(child: Text(label)),
        SizedBox(width: 200, child: Slider(value: v, onChanged: onChanged, label: '${(v * 100).round()}%')),
      ]);

  Future<void> _export(BuildContext context) async {
    final app = context.read<AppState>();
    try {
      final bytes = await app.library.exportBackup();
      final dir = await getTemporaryDirectory();
      final stamp = DateTime.now().toIso8601String().substring(0, 10);
      final f = File('${dir.path}/stavelight-backup-$stamp.zip');
      await f.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/zip')], subject: 'Stavelight 备份'));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出失败：$e')));
      }
    }
  }

  Future<void> _deleteAll(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded, color: SlColors.bad),
        title: const Text('删除所有数据？'),
        content: const Text('所有已导入的曲目、原始文件、编辑过的乐谱、练习记录、校准数据和设置都将从此设备永久删除。建议先导出备份。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('删除全部'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await context.read<AppState>().deleteAllData();
      if (context.mounted) {
        Navigator.of(context).popUntil((r) => r.isFirst);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('所有数据已删除。')));
      }
    }
  }
}
