import 'package:flutter/material.dart';

import '../../core/model/score.dart';
import '../theme.dart';

/// Short contextual explanations for notation and practice controls.
const helpTopics = <String, (String, String)>{
  'wait': ('等待模式', '每个音符或和弦出现时，乐谱会停下来等你弹奏。如果卡住了，几秒后会出现“跳过”按钮，方便你继续往下练。'),
  'follow': ('跟随模式', '乐谱会按你选择的速度向前推进，Stavelight 会告诉你每个音符是准时、偏早、偏晚还是弹错了音高。'),
  'tempo': ('速度', '建议先慢练。100% 是乐谱上标注的原速。节奏反馈会按比例换算，所以用 60% 的速度弹奏，评判同样公平。'),
  'hands': ('分手练习', '练习一只手时，Stavelight 会轻声播放另一只手（可关闭）。不练的那只手的音符会显示为空心轮廓。'),
  'loop': ('分段练习', '选择要反复练习的小节范围。如果开启了预备拍，每次重复前都会先响一小段预备拍。'),
  'transpose': ('移调', '把要弹的音符和播放音高整体升高或降低若干个半音。乐谱本身不会改变，当前移调量会始终显示。'),
  'pedal': ('延音踏板', '踏板轨显示延音踏板应在何时踩下（Ped.）、何时抬起（✱）。它与手指按键的时长是分开的：只要踏板踩下，抬起手指后琴音仍会延续。虚线标记表示尚未核对。'),
  'duration': ('音符时值', '音符在谱面上的时值（包括附点和延音线）表示需要按住琴键多久。下落视图中较长的条块表示按键时长；条块后方的淡色尾巴表示踏板带来的延音——这一段不需要继续按住琴键。'),
  'confidence': ('已识别与已核对', '从扫描件或照片读取的音符属于“已识别”：是应用推断出来的。置信度低的音符会带问号标记。你核对或修改过的音符会变为“已核对”。练习反馈的准确度取决于乐谱本身。'),
  'mic': ('麦克风的限制', '麦克风一次只能听出一个主要音高。和弦、大量使用踏板、环境噪音和很低的音都会增加识别难度。拿不准时，Stavelight 会直接说明，而不会判错。使用 MIDI 键盘可以获得精确反馈。'),
  'midi': ('MIDI 键盘', '通过 USB（安卓设备可能需要 OTG 转接头）或蓝牙 MIDI 连接电钢琴。MIDI 能精确报告你按下了哪个键、何时松开，以及延音踏板的动作。'),
  'octave': ('八度检查', '音高检测有时会把音符听高或听低一个八度。通过校准可以纠正这一点，避免把弹对的音判成弹错八度。'),
  'keysig': ('调号', '每行开头的升号或降号适用于所有对应的音符，除非该处有临时变音记号另行标记。'),
  'timesig': ('拍号', '上面的数字表示每小节有几拍；下面的数字表示以哪种音符为一拍（4 = 四分音符，8 = 八分音符）。'),
  'jianpu': ('简谱', '数字 1–7 表示音级，1 是当前调的主音（例如 1=C 时，1 就是 C）。数字上下的点表示更高或更低的八度；数字下方的横线表示更短的时值（一条为八分音符，两条为十六分音符），数字后的横线表示延长。'),
};

class HelpButton extends StatelessWidget {
  final String topic;
  final double size;
  const HelpButton(this.topic, {super.key, this.size = 20});

  @override
  Widget build(BuildContext context) {
    final t = helpTopics[topic];
    if (t == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: '关于${t.$1}',
      iconSize: size,
      icon: const Icon(Icons.info_outline),
      onPressed: () => showHelp(context, topic),
    );
  }
}

void showHelp(BuildContext context, String topic) {
  final t = helpTopics[topic];
  if (t == null) return;
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.$1, style: Theme.of(c).textTheme.titleLarge),
          const SizedBox(height: 12),
          Text(t.$2, style: Theme.of(c).textTheme.bodyLarge),
        ]),
      ),
    ),
  );
}

/// Badge for a hand: color + letter so it never relies on color alone.
class HandBadge extends StatelessWidget {
  final Hand hand;
  final double size;
  const HandBadge(this.hand, {super.key, this.size = 22});

  @override
  Widget build(BuildContext context) {
    final c = SlColors.hand(hand, Theme.of(context).brightness);
    final label = switch (hand) { Hand.right => '右', Hand.left => '左', Hand.unassigned => '?' };
    return Semantics(
      label: switch (hand) { Hand.right => '右手', Hand.left => '左手', Hand.unassigned => '未分配左右手' },
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c,
          shape: hand == Hand.left ? BoxShape.rectangle : BoxShape.circle,
          borderRadius: hand == Hand.left ? BorderRadius.circular(5) : null,
        ),
        child: Text(label, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: size * 0.55)),
      ),
    );
  }
}

/// "Recognized 63%" / "Verified" label with icon.
class ConfidenceChip extends StatelessWidget {
  final double confidence;
  final bool verified;
  const ConfidenceChip({super.key, required this.confidence, required this.verified});

  @override
  Widget build(BuildContext context) {
    final (icon, color, text) = verified
        ? (Icons.verified, SlColors.good, '已核对')
        : confidence >= 0.75
            ? (Icons.check_circle_outline, SlColors.seed, '已识别 ${(confidence * 100).round()}%')
            : (Icons.help_outline, SlColors.warn, '存疑 ${(confidence * 100).round()}%');
    return Chip(
      avatar: Icon(icon, size: 18, color: color),
      label: Text(text),
      visualDensity: VisualDensity.compact,
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
          ?trailing,
        ]),
      );
}

/// Informational banner (warning/info/error) used for import issues and limitations.
class InfoBanner extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color? color;
  final Widget? action;
  const InfoBanner(this.text, {super.key, this.icon = Icons.info_outline, this.color, this.action});

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(14), border: Border.all(color: c.withValues(alpha: 0.35))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: c),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
        if (action != null) ...[const SizedBox(width: 8), action!],
      ]),
    );
  }
}

String formatDuration(int seconds) {
  if (seconds < 60) return '$seconds 秒';
  final m = seconds ~/ 60;
  if (m < 60) return '$m 分钟';
  return '${m ~/ 60} 小时 ${m % 60} 分钟';
}

String formatDate(DateTime d) {
  return '${d.year}年${d.month}月${d.day}日';
}
