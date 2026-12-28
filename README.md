# Stavelight（中文分支）

Stavelight 是一款面向 Android / iOS 的开源钢琴练习应用。它不自带商业曲库，而是让你导入自己的乐谱：PDF、扫描件或照片、MusicXML（`.musicxml` / `.xml` / `.mxl`）以及 MIDI（`.mid` / `.midi`）。导入后可以先核对和修改音符，再通过 MIDI 键盘或麦克风练习，支持下落音符、五线谱和简谱视图。

- 不需要账号，乐谱、进度、练习记录和校准信息都保存在本机。
- 扫描识别在设备本地运行；麦克风音频只在内存中分析，不录制、不上传。
- 原版项目：[gauransh18/stavelight](https://github.com/gauransh18/stavelight)
- 中文分支 fork：[pxyfelix/stavelight](https://github.com/pxyfelix/stavelight)

> 本分支基于原版 `0.1.0` 继续开发，当前版本为 **0.1.7+8**。原版架构说明见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 在原版基础上我们做了哪些更新

原版已经具备 MIDI / MusicXML / PDF / 图片导入、识别后核对、MIDI 与麦克风输入、跟随模式、等待模式、分段循环、移调、进度统计等核心能力。本分支保留这些能力，并做了以下面向中文用户和使用体验的更新：

| 方向 | 本分支的更新 |
| --- | --- |
| 语言与本地化 | 全量简体中文化：界面、提示、错误信息、校准、导入、练习、帮助与 iOS 权限说明均改为中文；应用 locale 固定为 `zh_CN`。 |
| 批量导入 | 支持一次选择多个文件导入；支持 ZIP 曲包，自动识别包内的 MIDI、MusicXML、PDF、图片并拆分为多首曲目。超过单个文件 16 MB 或包含超过 200 个曲谱文件的压缩包会给出明确提示。RAR / 7z 暂不支持直接解压，会提示先转换为 ZIP。 |
| 外部文件关联 | Android 注册了 `ACTION_VIEW`、`ACTION_SEND`、`ACTION_SEND_MULTIPLE`。从微信、文件管理器或其他应用选择“用其他应用打开 / 分享”时，可以选择 Stavelight，并自动进入导入流程；冷启动和后台唤起都支持。支持 `.mid`、`.midi`、`.mxl`、`.musicxml`、`.xml`、`.zip`、`.pdf`、`.jpg`、`.jpeg`、`.png`，同时兼容聊天应用常发送的 `application/octet-stream`。 |
| MIDI 连接 | 修复 BLE MIDI 设备完成传输配置后输入事件没有进入解析器的问题；修复 iPad / iOS 连接非配对 BLE MIDI 电钢琴时等待 CoreMIDI 端点导致的 `platformHandoff` 超时；启动时会尝试自动重连上一次使用的 MIDI 设备，并记住设备 ID、名称和类型，减少每次重新连接。 |
| 练习设置记忆 | 每首曲目独立保存上一次的练习设置：跟随 / 等待模式、左右手、请另一只手代弹、速度、节拍器、预备拍、分段循环、移调、下落 / 五线谱 / 简谱、输入方式等。退出后再次打开会恢复上次设置。 |
| 五线谱音名 | 五线谱音符内的 `C D E F G` 音名显示增加开关，可在练习设置中显示或隐藏，并持久化保存。 |
| 简谱模式 | 新增 `12345` 简谱显示：支持首调唱名（`1 = C/G/...`）、升降号、八度点、音符时值下划线、附点和延长线，以及左右手双声部分区。 |
| 同一首歌多版本 | 可把同一首歌的“原版 / 简单版 / 新手版”等不同文件合并到一张曲库卡片中，为每个版本设置名称。曲库卡片和练习设置页都提供“切换版本”按钮；每个版本的谱面、练习进度、练习设置和练习记录彼此独立。 |
| 发布版本管理 | 中文版按 `0.1.x` 递增版本号，便于 Android 覆盖安装；当前源码 `pubspec.yaml` 版本为 `0.1.7+8`，对应 APK `versionCode=8`、`versionName=0.1.7`。 |

### 没有改变的原版设计

- 仍然不内置任何受版权保护的商业曲库，用户导入什么就练什么。
- 仍然优先使用本地存储，不需要登录或云端账号。
- 原版的 OMR 扫描识别、核对编辑、麦克风单音识别、MIDI 精确识别、练习统计、导出备份等能力保持不变。
- 原版的已知限制仍然适用，具体见下方“已知限制”。

## 版本更新记录

### 0.1.7+8（当前版本）

- 修复 iPad / iOS 通过蓝牙连接电钢琴时 `MidiConnectionStage.platformHandoff` 超时的问题：升级 `flutter_midi_command` 到 `1.0.5`（上游 [#157](https://github.com/InvisibleWrench/FlutterMidiCommand/issues/157)），非配对 BLE MIDI 设备不再强制等待 CoreMIDI 端点，直接使用可用的 BLE 数据通路；配对设备的 CoreMIDI 切换改为后台升级。
- Android 继续使用 `flutter_midi_command_android` `1.0.3`（与 `1.0.4` 功能一致，差异仅为 SDK 门槛和构建配置），保持兼容 Flutter 3.41 / Dart 3.11，Android 现有连接行为不变。
- 新增 iOS BLE 无 CoreMIDI 端点回归测试；自动化测试 156 项全部通过，`flutter analyze` 无问题，`flutter build apk --release` 成功构建 `0.1.7+8`。
- 新增 GitHub Actions 未签名 IPA 工作流（`.github/workflows/ios-unsigned.yml`，Flutter 3.41.9、`macos-15-intel` runner）：成功构建 `stavelight-0.1.7+8-unsigned.ipa`，并经 Sideloadly 重签后覆盖安装到 iPad（`0.1.7` / build `8`），原有数据保留。

### 0.1.6+7

- Android 文件关联和自动导入：支持微信 / 文件管理器通过“用其他应用打开”或“分享”把 MIDI、MusicXML、MXL、XML、ZIP、PDF、图片交给 Stavelight。
- 新增同一首歌多版本：曲库内合并版本、编辑版本名称、管理 / 拆分版本，并在曲库卡片与练习设置页“切换版本”。
- 每个版本独立保存谱面、进度、设置与练习记录。
- 修复文件关联入口的 Android 生命周期处理，冷启动和运行中收到文件都能进入导入。
- 自动化测试：155 项全部通过；`flutter analyze` 无问题。

### 0.1.5+6

- 每首曲目独立记忆练习设置。
- 五线谱音符内 `CDEFG` 音名增加显示 / 隐藏开关。
- 新增简谱 `12345` 显示模式，支持首调唱名、八度点、时值标记和左右手分区。
- 最低支持 Android 7.0（API 24）。

### 0.1.3+4

- MIDI 启动自动重连上次使用的设备。
- 修复 BLE MIDI 输入事件没有到达解析器的问题。
- 保留最近 MIDI 设备 ID / 名称 / 类型，便于下次恢复连接。

### 0.1.2+3

- 批量导入：一次选择多个曲谱文件。
- 支持 ZIP 曲包拆分导入，自动过滤不支持的文件和 macOS 元数据。
- 修正 APK 版本号，后续版本可以正常覆盖安装。
- 说明：内部预览包 `0.1.1-zh-batch-import` 的 APK 元数据仍为 `0.1.0`，`0.1.2+3` 是第一个正式修正版本号的批量导入构建。

### 0.1.1+2

- 中文版版本号递增，便于覆盖安装和版本识别；功能与 `0.1.0` 中文版保持一致。

### 0.1.0+1

- 首个中文 Android 构建，对应原版 `0.1.0` 功能基线。
- 原版英文 Android 构建 `0.1.0` 可用于对照。

> `0.1.4` 没有单独发布 APK，相关改动已归入 `0.1.5+6`。

## 当前功能概览

### 1. 导入与曲库

- 支持单文件、多文件、ZIP 曲包导入。
- 支持 MIDI（格式 0 / 1 / 2，含 RMID）、MusicXML（含 `.mxl`）、PDF、JPG / PNG 等图片。
- 文件类型按内容魔数识别，再结合扩展名判断；文件选择器不识别扩展名时也能导入。
- ZIP 曲包会自动展开其中的曲谱文件；RAR / 7z 会提示转换为 ZIP。
- 从其他应用打开文件时，Stavelight 会自动识别格式并进入导入流程：
  - 单个文件导入完成后直接进入核对页面；
  - MIDI 或单谱表 MusicXML 若无法自动确定左右手，会先进入“声部与左右手”页面；
  - 多文件 / ZIP 导入完成后显示导入数量；
  - 每次从外部接收最多 20 个文件，单个文件最大 64 MB。

### 2. 核对与编辑

- MIDI / MusicXML 导入后可以选择声部并分配左右手。
- PDF / 图片会进入页面编辑和本地 OMR 识别，再进入核对编辑。
- 可以修改音高、升降号、八度、时值、声部、左右手、小节线、拍号、调号和踏板。
- 支持撤销 / 重做和自动保存；未核对项目会显示提示标记。

### 3. 练习

- 练习模式：跟随模式、等待模式。
- 练习范围：双手 / 右手 / 左手，可让 Stavelight 播放另一只手。
- 速度：25%–150%，支持节拍器、预备拍、分段循环和移调。
- 显示：下落音符、五线谱、简谱。
- 输入：MIDI 键盘（USB / BLE）、麦克风、只听不评。
- 五线谱音名 `CDEFG` 可开关。
- 每首曲目独立保存上次练习设置。
- 同一首歌多个版本可一键切换，各版本独立记录进度。

### 4. 进度与本地数据

- 记录练习时长、正确率、节奏、薄弱小节和练习历史。
- 支持收藏、搜索、排序、重命名、复制、替换曲谱、删除。
- 支持导出 ZIP 备份；所有数据默认保存在本机。

## 构建与测试

环境要求：

- Flutter 3.41+（Dart 3.11）
- Android SDK 36，并接受 Android 协议
- iOS 需要 macOS + Xcode；Android 构建不需要 macOS

```bash
flutter pub get
flutter test
flutter analyze
flutter build apk --release
```

当前 `pubspec.yaml` 版本为 `0.1.7+8`。如果需要指定构建版本：

```bash
flutter build apk --release --build-name=0.1.7 --build-number=8
```

构建产物位于 `build/app/outputs/flutter-apk/app-release.apk`。本机未配置正式发布 keystore 时会使用调试签名；正式发布请配置 `android/key.properties` 或 GitHub Actions secrets（见 `.github/workflows/release.yml`）。

> `flutter_midi_command` `1.0.5` 的 Android 子包默认要求 Dart 3.12 / Flutter 3.44。本分支通过 `dependency_overrides` 固定 `flutter_midi_command_android: 1.0.3`，继续兼容 Flutter 3.41 / Dart 3.11；升级到 Flutter 3.44+ 后可移除该覆盖并使用更高版本依赖。

### 构建 iOS 未签名 IPA

- 在 GitHub Actions 手动运行 `iOS Unsigned IPA` 工作流，或向构建镜像仓库的 `main` push 触发（产物名 `stavelight-<version>-unsigned.ipa`）。
- 工作流使用 `macos-15-intel` 并执行 `flutter build ios --release --no-codesign`，读取 `pubspec.yaml` 版本时会去除 CR，兼容 Windows 检出的 CRLF 文件。
- 实测 fork 仓库难以分配到 GitHub 托管 macOS runner，因此本分支在独立构建镜像仓库 [`pxyfelix/stavelight-ios-build`](https://github.com/pxyfelix/stavelight-ios-build) 中构建；也可以在本地 macOS 执行 `flutter pub get && flutter build ios --release --no-codesign --build-name=0.1.7 --build-number=8`，再把 `build/ios/iphoneos/Runner.app` 放入 `Payload/` 压缩为 IPA。
- 未签名 IPA 不能直接安装，需用 Sideloadly、Xcode 或 Apple Developer 账号重新签名；免费 Apple ID 签名有效期为 7 天，到期后重新签名即可，应用数据不会丢失。

本次交付已验证：

- `flutter analyze`：`No issues found!`
- `flutter test`：156 项全部通过
- `flutter build apk --release`：成功构建 `0.1.7+8`（`versionCode=8`、`versionName=0.1.7`）
- APK manifest 已确认包含 `ACTION_VIEW` / `ACTION_SEND` / `ACTION_SEND_MULTIPLE` 及 MIDI / MusicXML / XML / ZIP / PDF / 图片类型和扩展名后缀规则
- GitHub Actions `iOS Unsigned IPA`：`flutter build ios --release --no-codesign` 成功；IPA 的 `Info.plist` 已核验为 `0.1.7` / build `8`、`MinimumOSVersion 15.0`、含 `flutter_midi_command_darwin.framework`、未签名
- 已通过 Sideloadly 重签并覆盖安装到 iPad（`app.stavelight.stavelight.P3TF47Q824`，`0.1.7` / build `8`）

## 使用说明

1. **导入乐谱**：点击“导入乐谱”，选择文件、拍照或选照片；也可以从微信 / 文件管理器“用其他应用打开”直接交给 Stavelight。
2. **核对谱面**：导入后检查音符、节拍、调号和踏板；不确定的音符会标记为待核对。
3. **连接输入**：进入“输入与校准”连接 MIDI 键盘或校准麦克风。已使用过的 MIDI 设备会在下次启动时尝试自动重连。
4. **设置练习**：选择模式、左右手、速度、循环段落、显示方式等；设置会按曲目记忆。
5. **合并版本**：曲库卡片右上角“更多操作” → “合并为同一首歌的版本”，勾选其他曲目，填写歌曲名和版本名称（例如“原版”“简单版”），保存。
6. **切换版本**：在曲库卡片点击“切换版本”，或在练习设置页顶部点击“切换版本”。每个版本会使用自己的谱面、进度和练习设置。
7. **拆出版本**：在版本卡片菜单选择“移出同一首歌的版本”，或在“管理版本”中取消勾选其他版本后保存。

## 平台说明

### Android

- `minSdk 24`（Android 7.0 及以上）。
- 权限：麦克风、蓝牙扫描 / 连接按需申请；拍照通过系统相机应用，不申请 CAMERA 权限。
- MIDI 键盘可以通过 USB（需要 OTG 转接头）或蓝牙 MIDI 连接。
- 文件关联覆盖 `content://` 和 `file://`，并兼容 `application/octet-stream` 加文件名后缀的情况。

### iOS

- deployment target 15.0，权限说明已中文化。
- `0.1.6+7` 的 iPad 安装包可以启动并扫描到 MIDI 键盘，但连接非配对 BLE MIDI 设备会在约 15 秒后报 `platformHandoff` 超时；该问题已在 `0.1.7+8` 修复，并已构建未签名 IPA 重签安装到 iPad。
- Windows 无法直接构建 iOS IPA。本分支提供 `.github/workflows/ios-unsigned.yml`（`flutter build ios --release --no-codesign` + 打包 `Payload/Runner.app`）；实测 fork 仓库很难分配到 GitHub 托管 macOS runner，本次在独立构建镜像仓库 [`pxyfelix/stavelight-ios-build`](https://github.com/pxyfelix/stavelight-ios-build) 完成构建，产物为 `stavelight-0.1.7+8-unsigned.ipa`，再通过 Sideloadly 重签安装。

## 已知限制

- **扫描识别是启发式初稿**：适合常见单声部钢琴谱；连音线、延音线、多声部、装饰音、中途换谱号 / 调号等需要人工核对。踏板标记只会作为低置信度候选。
- **麦克风是单音识别**：只能判断一个主要音高；和弦中的其他音会标为“不评估”。踏板和精确松键无法从麦克风判断，节奏检测存在约 50–90 ms 分析延迟。
- **MIDI 踏板和松键评估**需要键盘发送 CC64 和 note-off。
- **MusicXML 反复记号**目前按直通播放处理，不会自动展开。
- **RAR / 7z**不能直接解压导入；请先转换为普通 ZIP。
- **未实现或未验证**：系统级练习提醒、备份 ZIP 恢复、AI 教师；真实微信文件入口和真机 MIDI 键盘仍需在目标手机上做一次端到端确认。
- **iOS**：`0.1.7+8` 未签名 IPA 已通过 GitHub Actions 构建并重签安装到 iPad，但修复后的蓝牙 MIDI 连接尚待在 iPad 上连接电钢琴做真机复测；Sideloadly 免费签名 7 天到期后需要重新签名安装。

## 测试覆盖

自动化测试位于 `test/`：

- 导入：`archive_import_test.dart`、`midi_parser_test.dart`、`musicxml_parser_test.dart`、`omr_test.dart` 等。
- 外部文件关联：`test/services/open_file_service_test.dart`、`test/ui/incoming_file_host_test.dart`。
- 版本管理：`test/data/library_repository_test.dart`、`test/ui/version_grouping_test.dart`、`test/ui/practice_version_switch_test.dart`。
- 设置记忆、简谱、音名开关：`test/ui/practice_prefs_test.dart`、`test/ui/jianpu_view_test.dart`、`test/ui/note_names_toggle_test.dart`。
- MIDI 连接：`test/services/midi_service_test.dart`，包含 iOS 无 CoreMIDI 端点时的 BLE 连接回归测试。
- 练习引擎、音频识别、校准、核对编辑器等原有测试均保留并通过。

## 许可与致谢

本项目沿用原版的 MIT License，详见 [LICENSE](LICENSE)。

感谢 [gauransh18/stavelight](https://github.com/gauransh18/stavelight) 提供的开源基础，以及所有为本分支测试、反馈和提供乐谱素材的人。
