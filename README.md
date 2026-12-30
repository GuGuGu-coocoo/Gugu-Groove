# Gugu Groove

[中文](#中文) · [English](#english) · [项目介绍](#项目介绍) · [在本地运行](#在本地运行)

## 中文

Gugu Groove 是一款支持真实吉他输入的练琴游戏。通过音频接口连接吉他后，游戏会实时识别演奏，并根据曲谱显示音符命中、节奏偏差和延音完成情况。

| 首页 · 爵士酒吧 / 黑胶弧幕 | 首页 · 排练棚 / 排练谱夹 |
| :---: | :---: |
| [![爵士酒吧背景下的黑胶唱片式主菜单](.github/screenshots/zh-CN/home-vinyl.jpg)](.github/screenshots/zh-CN/home-vinyl.jpg) | [![排练棚背景下的主菜单，六个按钮左侧分别标有①到⑥](.github/screenshots/zh-CN/home-clipboard.jpg)](.github/screenshots/zh-CN/home-clipboard.jpg) |

### 用吉他控制菜单

菜单按钮旁的**带圈数字 ① 到 ⑥ 表示从细到粗的六根琴弦**。① 是最细的一弦，⑥ 是最粗的六弦。使用标准调弦时，左手不按品，拨响对应的空弦即可执行按钮操作。

| 首页按钮 | ① 开始游戏 | ② 工具 | ③ 延迟校准 | ④ 调音器 | ⑤ 设置 | ⑥ 退出游戏 |
| --- | --- | --- | --- | --- | --- | --- |
| 空弦音 | E4 | B3 | G3 | D3 | A2 | E2 |

同一根弦在不同页面对应不同操作。例如，在首页拨响一弦进入曲库，进入曲库后再拨一弦会选中下一项。二弦选上一项，三弦确认。也可以用鼠标或键盘操作。

| 曲库中的空弦操作 | 设置 → 游戏 → 空弦控制 |
| :---: | :---: |
| [![曲库右下角的①下一个、②上一个、③确定，左上角的④返回上一页、⑥返回主菜单](.github/screenshots/zh-CN/folk-bright.jpg)](.github/screenshots/zh-CN/folk-bright.jpg) | [![可按页面分别开启或关闭空弦控制](.github/screenshots/zh-CN/controls-bright.jpg)](.github/screenshots/zh-CN/controls-bright.jpg) |

### 演奏与练习

- **普通演奏**　谱面和伴奏按设定速度播放，演奏过程中显示判定结果和连击数。
- **等待模式**　在「练习方式」中选择「逐音符」。遇到尚未弹对的音符或和弦，谱面和伴奏会暂停，弹对后继续。结束后可查看演奏流畅度。
- **变速与循环**　可调整速度（BPM），指定起止小节反复练习。小节循环可与逐音符模式同时使用。
- **分轨伴奏**　可选择演奏声部，单独试听、静音或调整各音轨的音量。

[![《茉莉花》演奏界面，左侧是指板，右侧同时显示五线谱和六线谱](.github/screenshots/zh-CN/jasmine-play.jpg)](.github/screenshots/zh-CN/jasmine-play.jpg)

| 逐音符练习 · 循环第 1 至 4 小节 | 音轨混音 · 旋律吉他与伴奏吉他 |
| :---: | :---: |
| [![爬格子练习以 60 BPM 循环前四小节，启用轮间四拍预备](.github/screenshots/zh-CN/prep.jpg)](.github/screenshots/zh-CN/prep.jpg) | [![《茉莉花》双吉他声部的试听开关和独立音量滑条](.github/screenshots/zh-CN/duet.jpg)](.github/screenshots/zh-CN/duet.jpg) |

### 曲集与选曲

曲库支持导入 Guitar Pro、MusicXML 和 MIDI 曲谱。选择曲集时，右侧列出所含曲目。进入曲集后，选择一首曲子即可查看速度、时长、调弦和简介。确认后进入曲目准备页，预览乐谱、选择音轨和练习方式。

| 选择曲集 | 进入曲集后选择曲目 |
| :---: | :---: |
| [![基本功曲集，包含空弦、按品和节奏练习](.github/screenshots/zh-CN/basic-set.jpg)](.github/screenshots/zh-CN/basic-set.jpg) | [![基本功曲集中的《一拍、两拍与四拍》及练习说明](.github/screenshots/zh-CN/basic.jpg)](.github/screenshots/zh-CN/basic.jpg) |
| [![经典名曲曲集，包含小步舞曲、前奏曲等](.github/screenshots/zh-CN/collections-bright.jpg)](.github/screenshots/zh-CN/collections-bright.jpg) | [![经典名曲曲集中的《G 大调小步舞曲》及曲目信息](.github/screenshots/zh-CN/classics.jpg)](.github/screenshots/zh-CN/classics.jpg) |
| [![民谣曲集的曲目列表](.github/screenshots/zh-CN/collections.jpg)](.github/screenshots/zh-CN/collections.jpg) | [![民谣曲集中的《茉莉花》1804 年谱本及曲目信息](.github/screenshots/zh-CN/folk.jpg)](.github/screenshots/zh-CN/folk.jpg) |

仓库随附空弦练习和两组爬格子练习。截图中的其他曲集和曲目用于演示导入后的界面，需自行准备曲谱。

### 读谱与制谱

演奏时可显示五线谱、六线谱（TAB）或双谱。可以调整谱面的横向间距、纵向高度和双谱的上下顺序，也可以隐藏左侧指板。六线谱上的数字表示品位，0 表示空弦。

谱面编辑器支持新建和修改曲谱、编辑音符与时值、添加和弦标记、试听和导出 PDF。

| 谱面显示设置 | 谱面编辑器 |
| :---: | :---: |
| [![调整双谱顺序、滚动方式、音名和指板显示](.github/screenshots/zh-CN/settings.jpg)](.github/screenshots/zh-CN/settings.jpg) | [![在编辑器中查看《茉莉花》的五线谱和六线谱](.github/screenshots/zh-CN/duet-editor.jpg)](.github/screenshots/zh-CN/duet-editor.jpg) |

### 工具 · 和弦指法表与效果器链

从首页选择 **② 工具**，可以监听吉他原声、查看输入音高和和弦候选。

- **和弦指法表**　输入和弦名称，或选择根音和和弦类型，查看不同把位的指法图。
- **效果器链**　可组合噪声门、压缩、过载、失真、合唱、延迟和混响等效果器，调整顺序、参数和开关状态，实时试听效果。

| Cmaj7 的不同按法 | 效果器链与参数 |
| :---: | :---: |
| [![和弦指法表显示 Cmaj7 在不同把位的按法](.github/screenshots/zh-CN/chart.jpg)](.github/screenshots/zh-CN/chart.jpg) | [![压缩、过载、合唱、延迟和混响串联，右侧为压缩参数](.github/screenshots/zh-CN/pedals.jpg)](.github/screenshots/zh-CN/pedals.jpg) |

### 调音与延迟校准

调音器显示音名、频率和音分偏差。延迟校准使用一弦空弦，按节拍拨弦后可将校准结果应用到演奏中。

| ④ 调音器 · 一弦 E4（模拟输入） | ③ 延迟校准 · 节拍练习 |
| :---: | :---: |
| [![调音器显示一弦 E4 的音准示例](.github/screenshots/zh-CN/tuner-jazz.jpg)](.github/screenshots/zh-CN/tuner-jazz.jpg) | [![延迟校准的速度、练习方式和谱面预览](.github/screenshots/zh-CN/calibration.jpg)](.github/screenshots/zh-CN/calibration.jpg) |

### 演奏结算

演奏结束后，可以在结算页调整速度、练习方式和循环范围，选择「再来一次」重新演奏。

- **普通演奏**　显示演奏评分、得分、最高连击、命中率和延音完成率。Perfect 判定有额外得分，因此演奏评分可以超过 100%。
- **逐音符练习**　显示流畅度、额外等待时间、错音和跳过次数，便于对比同一首曲子前后两次练习的停顿情况。

| 普通演奏结算 | 逐音符练习结算 |
| :---: | :---: |
| [![空弦练习的普通演奏结算，显示演奏评分、得分和连击](.github/screenshots/zh-CN/results.jpg)](.github/screenshots/zh-CN/results.jpg) | [![同一首空弦练习的逐音符结算，显示流畅度、等待时间和错音](.github/screenshots/zh-CN/wait-results.jpg)](.github/screenshots/zh-CN/wait-results.jpg) |

### 玩家存档与练习记录

新手引导中可以选择「创建档案」或「跳过」。跳过后仍可演奏并查看本局结算，这次成绩不会写入练习记录。需要保存成绩时，点击首页左上角的 **+** 创建玩家。

每位玩家的头像、成绩和演奏记录保存在各自的本地存档中。之后点击头像进入「玩家生涯」，可切换玩家，查看演奏过的曲目、演奏次数、最长连击和最高评分。

在「我的歌曲」里选择一首曲子，可按时间回看每次练习的模式、速度、音轨和成绩。下图是同一位示例玩家用模拟输入完成两次空弦练习后的记录。

| 玩家生涯 | 单曲成绩记录 |
| :---: | :---: |
| [![示例玩家的生涯统计和曲目列表](.github/screenshots/zh-CN/career.jpg)](.github/screenshots/zh-CN/career.jpg) | [![空弦练习的普通演奏和等待模式记录](.github/screenshots/zh-CN/history.jpg)](.github/screenshots/zh-CN/history.jpg) |

在「管理玩家」菜单中可更换头像、导出存档，或在另一台电脑上导入已有的 `.ggsave` 文件。界面语言、主题和显示模式可在「设置 → 通用」中调整。

| 管理玩家与存档 | 主题与界面风格 |
| :---: | :---: |
| [![管理玩家菜单中的新增玩家、更换头像、导入存档和导出存档](.github/screenshots/zh-CN/save-menu.jpg)](.github/screenshots/zh-CN/save-menu.jpg) | [![设置中的语言、显示模式、主题和界面风格](.github/screenshots/zh-CN/themes.jpg)](.github/screenshots/zh-CN/themes.jpg) |

## 项目介绍

Gugu Groove 使用 Godot 开发，支持 macOS 和 Windows。界面支持简体中文、繁體中文、English、Français、日本語、Español 和 Suomi。

| 可导入的曲谱 | 文件格式 |
| --- | --- |
| Guitar Pro | `.gp3`、`.gp4`、`.gp5`、`.gpx`、`.gp` |
| MusicXML | `.xml`、`.musicxml`、`.mxl` |
| MIDI | `.mid`、`.midi` |

可以在游戏中导入曲谱，也可以把文件放进曲库目录。复杂曲谱的导入效果取决于文件内容。

[代码许可 / Code license](LICENSE) · [素材与第三方许可 / Assets and third-party licenses](ASSETS.md)

### Steam 与 GitHub

我们计划在 GitHub 免费提供源代码和 Release，也在准备 Steam 版。同一版本在两个平台上的游戏功能一致。GitHub 开发版可能更早收到更新，稳定性也可能有所不同。Steam 版上线时间尚未确定。

### 在本地运行

需要 [Godot 4.7.2](https://github.com/godotengine/godot/releases/tag/4.7.2-stable)。当前原生吉他输入支持 macOS 13 或更新版本以及 Windows x64。练习时请通过音频接口连接吉他。

1. 安装依赖。macOS 使用 [Homebrew](https://brew.sh/)：

   ```sh
   xcode-select --install
   brew install git-lfs node python ffmpeg
   git lfs install
   ```

   Windows 在 PowerShell 中使用 WinGet：

   ```powershell
   winget install -e --id Git.Git
   winget install -e --id GitHub.GitLFS
   winget install -e --id OpenJS.NodeJS.LTS
   winget install -e --id Python.Python.3.12
   winget install -e --id Gyan.FFmpeg
   winget install -e --id zig.zig --version 0.15.2
   ```

   安装完成后重新打开终端。Windows 再运行 `git lfs install`。

2. 克隆仓库并安装曲谱导入依赖：

   ```sh
   git clone https://github.com/GuGuGu-coocoo/Gugu-Groove.git
   cd Gugu-Groove
   git lfs pull
   ```

   在项目目录安装曲谱导入组件。Windows PowerShell 中用 `npm.cmd` 代替 `npm`。

   ```sh
   npm ci --prefix tools/guitar_pro --ignore-scripts --no-audit --no-fund
   node tools/guitar_pro/prepare_alphatab.cjs
   ```

3. 在项目目录构建音频引擎。

   ```sh
   # macOS
   ./scripts/build_native.sh
   ```

   ```powershell
   # Windows PowerShell
   powershell -ExecutionPolicy Bypass -File scripts/build_native_windows.ps1 -ZigPath (Get-Command zig).Source
   ```

4. 按平台选择识别引擎。macOS 使用 **1.2.11**。Windows x64 支持两版，先完成上一步，再按需构建下列组件。

   **Windows 1.2.12** 需要支持 AVX2 和 FMA 的处理器。复音识别和模型已集成到音频引擎中，使用这一版可以跳过下方的伴随程序。

   ```powershell
   python tools/build_integrated.py --zig (Get-Command zig).Source
   ```

   **macOS 和 Windows 1.2.11** 使用独立的复音识别伴随程序。以下命令下载固定版本的 SoundShed 源码并在本机编译。

   ```sh
   # macOS
   python3 tools/polyphonic_witness/build.py
   ```

   ```powershell
   # Windows PowerShell
   python tools/polyphonic_witness/build.py --compiler (Get-Command zig).Source
   ```

   Windows 上两版都构建后，首次启动默认使用 1.2.12。切换前请关闭游戏，双击 `scripts/Use-1.2.11.cmd` 或 `scripts/Use-1.2.12.cmd`，再启动游戏。可在「设置 → 关于」查看当前版本。

   Windows 如需流式播放 WAV 伴奏，可运行 `python tools/build_pcm_stream.py --godot "C:\path\to\Godot.exe" --cxx (Get-Command zig).Source`，将示例路径换成实际的 Godot 路径。

5. 在 Godot 中打开 `project.godot`，等待资源导入完成，再按 **F5** 或点击 **Run**。在设置中选择吉他输入设备和通道。可以跟随新手引导，也可以直接从「开始游戏」进入曲库，选择「空弦练习」试弹。

---

## English

Gugu Groove is a guitar practice game that listens to a real guitar. Choose a score, set your pace, and play along with the notes on screen to receive feedback on your performance.

### Features

- **Menu controls:** Circled numbers ① through ⑥ correspond to the strings from thinnest to thickest. Play the indicated open string in standard tuning to activate a button, or use the mouse or keyboard.
- **Score editing:** View and edit supported MIDI, Guitar Pro, and MusicXML scores from the library, and export sheet music as PDF.
- **Standard notation and guitar tablature:** Play with standard notation, TAB, or both, and adjust note spacing, staff height, and the order of the two staves. You can also preview the score before playing.
- **Score import:** Supports MIDI (`.mid`, `.midi`), Guitar Pro (`.gp3`, `.gp4`, `.gp5`, `.gpx`, `.gp`), and MusicXML (`.xml`, `.musicxml`, `.mxl`). Add your own scores to the library or import them from the game. Results for complex scores depend on the file.
- **Practice at your own pace:** Change the BPM, loop selected measures, or use note-by-note waiting mode. Choose a practice track and control the volume and enabled state of backing tracks.
- **Audio Lab:** Inspect detected pitch, chord candidates, and recognition information while monitoring your guitar. Look up chord fingerings and build an effects chain with adjustable order, parameters, and enabled states. Effects include a noise gate, compressor, overdrive, distortion, chorus, delay, and reverb.
- **Practice tools:** Use the tuner, metronome, and latency calibration, and review your results and practice history. The interface supports Simplified Chinese, Traditional Chinese, English, French, Japanese, Spanish, and Finnish.
- **Results and player profiles:** Review scores and combos after a regular performance, or check fluency and extra waiting time in note-by-note mode. You can skip profile creation and see results for the current session. To save practice history, create a local player with **+** on the home screen before playing. Each profile keeps its own song history and supports `.ggsave` import and export.

[Code license](LICENSE) · [Assets and third-party licenses](ASSETS.md)

### Steam and GitHub

Gugu Groove is being prepared for a future Steam release. The plan is to provide the source code and releases free on GitHub alongside a Steam version, with the same game features in matching versions. GitHub development versions may arrive earlier and may be less stable. The Steam version is not yet available, and no release date has been announced.

### Running locally

You will need [Godot 4.7.2](https://github.com/godotengine/godot/releases/tag/4.7.2-stable). Native guitar input supports macOS 13 or later and Windows x64. Connect your guitar through an audio interface to practice.

1. Install the dependencies. On macOS, use [Homebrew](https://brew.sh/):

   ```sh
   xcode-select --install
   brew install git-lfs node python ffmpeg
   git lfs install
   ```

   On Windows, use WinGet in PowerShell:

   ```powershell
   winget install -e --id Git.Git
   winget install -e --id GitHub.GitLFS
   winget install -e --id OpenJS.NodeJS.LTS
   winget install -e --id Python.Python.3.12
   winget install -e --id Gyan.FFmpeg
   winget install -e --id zig.zig --version 0.15.2
   ```

   Reopen your terminal after installation. On Windows, also run `git lfs install`.

2. Clone the repository and install the score import dependency:

   ```sh
   git clone https://github.com/GuGuGu-coocoo/Gugu-Groove.git
   cd Gugu-Groove
   git lfs pull
   ```

   Install the score importer from the project directory. Use `npm.cmd` in place of `npm` in Windows PowerShell.

   ```sh
   npm ci --prefix tools/guitar_pro --ignore-scripts --no-audit --no-fund
   node tools/guitar_pro/prepare_alphatab.cjs
   ```

3. Build the audio engine from the project directory.

   ```sh
   # macOS
   ./scripts/build_native.sh
   ```

   ```powershell
   # Windows PowerShell
   powershell -ExecutionPolicy Bypass -File scripts/build_native_windows.ps1 -ZigPath (Get-Command zig).Source
   ```

4. Choose a recognition engine after completing step 3. macOS uses **1.2.11**. On Windows x64 you can build either version or both.

   **Windows 1.2.12** requires AVX2 and FMA. The engine includes polyphonic recognition and its model. You can skip the companion below if you only use this version.

   ```powershell
   python tools/build_integrated.py --zig (Get-Command zig).Source
   ```

   **macOS and Windows 1.2.11** use a separate polyphonic companion. These commands download a pinned revision of SoundShed and compile it locally.

   ```sh
   # macOS
   python3 tools/polyphonic_witness/build.py
   ```

   ```powershell
   # Windows PowerShell
   python tools/polyphonic_witness/build.py --compiler (Get-Command zig).Source
   ```

   If both versions are installed, Windows uses 1.2.12 on first launch. To switch, close the game, run `scripts/Use-1.2.11.cmd` or `scripts/Use-1.2.12.cmd`, then restart. Check the active version in Settings → About.

   On Windows, optionally build streaming WAV playback with `python tools/build_pcm_stream.py --godot "C:\path\to\Godot.exe" --cxx (Get-Command zig).Source`. Use the actual path to your Godot executable.

5. Open `project.godot` in Godot, wait for the resources to import, and press **F5** or click **Run**. Choose your guitar input device and channel in Settings. Follow the tutorial or go straight to the library and try the open-string exercise.
