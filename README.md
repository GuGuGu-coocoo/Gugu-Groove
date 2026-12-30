<h1 align="center">Gugu Groove</h1>

<p align="center">
  <a href="#中文">中文</a> · <a href="#english">English</a>
</p>

## 中文

Gugu Groove 是一款支持真实吉他输入的练琴游戏。通过音频接口连接吉他后，游戏会实时识别演奏，并根据曲谱显示音符命中、节奏偏差和延音完成情况。

[操作](#用吉他来操作) · [练习](#演奏与练习) · [曲集与选曲](#曲集与选曲) · [读谱与制谱](#读谱与制谱) · [工具](#工具--和弦指法表与效果器链) · [调音](#调音与延迟校准) · [演奏结算](#演奏结算) · [玩家存档](#玩家存档与练习记录) · [项目介绍](#项目介绍) · [在本地运行](#在本地运行)

**首页 · 爵士酒吧 / 黑胶弧幕**

[![爵士酒吧背景下的黑胶唱片式主菜单](.github/screenshots/zh-CN/home-vinyl.jpg)](.github/screenshots/zh-CN/home-vinyl.jpg)

**首页 · 排练棚 / 排练谱夹**

[![排练棚背景下的主菜单，六个按钮左侧分别标有①到⑥](.github/screenshots/zh-CN/home-clipboard.jpg)](.github/screenshots/zh-CN/home-clipboard.jpg)

### 用吉他来操作

菜单按钮旁的**带圈数字 ① 到 ⑥ 表示从细到粗的六根琴弦**。① 是最细的一弦，⑥ 是最粗的六弦。使用标准调弦时，左手不按品，拨响对应的空弦即可执行按钮操作。

| 首页按钮 | ① 开始游戏 | ② 工具 | ③ 延迟校准 | ④ 调音器 | ⑤ 设置 | ⑥ 退出游戏 |
| --- | --- | --- | --- | --- | --- | --- |
| 空弦音 | E4 | B3 | G3 | D3 | A2 | E2 |

同一根弦在不同页面对应不同操作。例如，在首页拨响一弦进入曲库，进入曲库后再拨一弦会选中下一项。二弦选上一项，三弦确认。也可以用鼠标或键盘操作。

**曲库中的空弦操作**

[![曲库右下角的①下一个、②上一个、③确定，左上角的④返回上一页、⑥返回主菜单](.github/screenshots/zh-CN/folk-bright.jpg)](.github/screenshots/zh-CN/folk-bright.jpg)

**设置 → 游戏 → 空弦控制**

[![可按页面分别开启或关闭空弦控制](.github/screenshots/zh-CN/controls-bright.jpg)](.github/screenshots/zh-CN/controls-bright.jpg)

### 演奏与练习

- **普通演奏**　谱面和伴奏按设定速度播放，演奏过程中显示判定结果和连击数。
- **等待模式**　在「练习方式」中选择「逐音符」。遇到尚未弹对的音符或和弦，谱面和伴奏会暂停，弹对后继续。结束后可查看演奏流畅度。
- **变速与循环**　可调整速度（BPM），指定起止小节反复练习。小节循环可与逐音符模式同时使用。
- **分轨伴奏**　可选择演奏声部，单独试听、静音或调整各音轨的音量。

**《茉莉花》演奏界面 · 五线谱与六线谱**

[![《茉莉花》演奏界面，左侧是指板，右侧同时显示五线谱和六线谱](.github/screenshots/zh-CN/jasmine-play.jpg)](.github/screenshots/zh-CN/jasmine-play.jpg)

**逐音符练习 · 循环第 1 至 4 小节**

[![爬格子练习以 60 BPM 循环前四小节，启用轮间四拍预备](.github/screenshots/zh-CN/prep.jpg)](.github/screenshots/zh-CN/prep.jpg)

**音轨混音 · 旋律吉他与伴奏吉他**

[![《茉莉花》双吉他声部的试听开关和独立音量滑条](.github/screenshots/zh-CN/duet.jpg)](.github/screenshots/zh-CN/duet.jpg)

### 曲集与选曲

曲库支持导入 Guitar Pro、MusicXML 和 MIDI 曲谱。选择曲集时，右侧列出所含曲目。进入曲集后，选择一首曲子即可查看速度、时长、调弦和简介。确认后进入曲目准备页，预览乐谱、选择音轨和练习方式。

**选择曲集 · 基本功**

[![基本功曲集，包含空弦、按品和节奏练习](.github/screenshots/zh-CN/basic-set.jpg)](.github/screenshots/zh-CN/basic-set.jpg)

**基本功 · 一拍、两拍与四拍**

[![基本功曲集中的《一拍、两拍与四拍》及练习说明](.github/screenshots/zh-CN/basic.jpg)](.github/screenshots/zh-CN/basic.jpg)

**选择曲集 · 经典名曲**

[![经典名曲曲集，包含小步舞曲、前奏曲等](.github/screenshots/zh-CN/collections-bright.jpg)](.github/screenshots/zh-CN/collections-bright.jpg)

**经典名曲 · G 大调小步舞曲**

[![经典名曲曲集中的《G 大调小步舞曲》及曲目信息](.github/screenshots/zh-CN/classics.jpg)](.github/screenshots/zh-CN/classics.jpg)

**选择曲集 · 民谣**

[![民谣曲集的曲目列表](.github/screenshots/zh-CN/collections.jpg)](.github/screenshots/zh-CN/collections.jpg)

**民谣 · 茉莉花**

[![民谣曲集中的《茉莉花》1804 年谱本及曲目信息](.github/screenshots/zh-CN/folk.jpg)](.github/screenshots/zh-CN/folk.jpg)

仓库随附空弦练习和两组爬格子练习。截图中的其他曲集和曲目用于演示导入后的界面，需自行准备曲谱。

### 读谱与制谱

演奏时可显示五线谱、六线谱（TAB）或双谱。可以调整谱面的横向间距、纵向高度和双谱的上下顺序，也可以隐藏左侧指板。六线谱上的数字表示品位，0 表示空弦。

谱面编辑器支持新建和修改曲谱、编辑音符与时值、添加和弦标记、试听和导出 PDF。

**谱面显示设置**

[![调整双谱顺序、滚动方式、音名和指板显示](.github/screenshots/zh-CN/settings.jpg)](.github/screenshots/zh-CN/settings.jpg)

**谱面编辑器**

[![在编辑器中查看《茉莉花》的五线谱和六线谱](.github/screenshots/zh-CN/duet-editor.jpg)](.github/screenshots/zh-CN/duet-editor.jpg)

### 工具 · 和弦指法表与效果器链

从首页选择 **② 工具**，可以监听吉他原声、查看输入音高和和弦候选。

- **和弦指法表**　输入和弦名称，或选择根音和和弦类型，查看不同把位的指法图。
- **效果器链**　可组合噪声门、压缩、过载、失真、合唱、延迟和混响等效果器，调整顺序、参数和开关状态，实时试听效果。

**Cmaj7 的不同按法**

[![和弦指法表显示 Cmaj7 在不同把位的按法](.github/screenshots/zh-CN/chart.jpg)](.github/screenshots/zh-CN/chart.jpg)

**效果器链与参数**

[![压缩、过载、合唱、延迟和混响串联，右侧为压缩参数](.github/screenshots/zh-CN/pedals.jpg)](.github/screenshots/zh-CN/pedals.jpg)

### 调音与延迟校准

调音器显示音名、频率和音分偏差。延迟校准使用一弦空弦，按节拍拨弦后可将校准结果应用到演奏中。

**④ 调音器 · 一弦 E4**

[![调音器显示一弦 E4 的音准示例](.github/screenshots/zh-CN/tuner-jazz.jpg)](.github/screenshots/zh-CN/tuner-jazz.jpg)

**③ 延迟校准 · 节拍练习**

[![延迟校准的速度、练习方式和谱面预览](.github/screenshots/zh-CN/calibration.jpg)](.github/screenshots/zh-CN/calibration.jpg)

### 演奏结算

演奏结束后，可以在结算页调整速度、练习方式和循环范围，选择「再来一次」重新演奏。

- **普通演奏**　显示演奏评分、得分、最高连击、命中率和延音完成率。Perfect 判定有额外得分，因此演奏评分可以超过 100%。
- **逐音符练习**　显示流畅度、额外等待时间、错音和跳过次数，便于对比同一首曲子前后两次练习的停顿情况。

**普通演奏结算**

[![空弦练习的普通演奏结算，显示演奏评分、得分和连击](.github/screenshots/zh-CN/results.jpg)](.github/screenshots/zh-CN/results.jpg)

**逐音符练习结算**

[![同一首空弦练习的逐音符结算，显示流畅度、等待时间和错音](.github/screenshots/zh-CN/wait-results.jpg)](.github/screenshots/zh-CN/wait-results.jpg)

### 玩家存档与练习记录

新手引导中可以选择「创建档案」或「跳过」。跳过后仍可演奏并查看本局结算，这次成绩不会写入练习记录。需要保存成绩时，点击首页左上角的 **+** 创建玩家。

每位玩家的头像、成绩和演奏记录保存在各自的本地存档中。之后点击头像进入「玩家生涯」，可切换玩家，查看演奏过的曲目、演奏次数、最长连击和最高评分。

在「我的歌曲」里选择一首曲子，可按时间回看每次练习的模式、速度、音轨和成绩。下图是同一位示例玩家用模拟输入完成两次空弦练习后的记录。

**玩家生涯**

[![示例玩家的生涯统计和曲目列表](.github/screenshots/zh-CN/career.jpg)](.github/screenshots/zh-CN/career.jpg)

**单曲成绩记录**

[![空弦练习的普通演奏和等待模式记录](.github/screenshots/zh-CN/history.jpg)](.github/screenshots/zh-CN/history.jpg)

在「管理玩家」菜单中可更换头像、导出存档，或在另一台电脑上导入已有的 `.ggsave` 文件。界面语言、主题和显示模式可在「设置 → 通用」中调整。

**管理玩家与存档**

[![管理玩家菜单中的新增玩家、更换头像、导入存档和导出存档](.github/screenshots/zh-CN/save-menu.jpg)](.github/screenshots/zh-CN/save-menu.jpg)

**主题与界面风格**

[![设置中的语言、显示模式、主题和界面风格](.github/screenshots/zh-CN/themes.jpg)](.github/screenshots/zh-CN/themes.jpg)

## 项目介绍

Gugu Groove 使用 Godot 开发，支持 macOS 和 Windows。界面支持简体中文、繁體中文、English、Français、日本語、Español 和 Suomi。

| 可导入的曲谱 | 文件格式 |
| --- | --- |
| Guitar Pro | `.gp3`、`.gp4`、`.gp5`、`.gpx`、`.gp` |
| MusicXML | `.xml`、`.musicxml`、`.mxl` |
| MIDI | `.mid`、`.midi` |

可以在游戏中导入曲谱，也可以把文件放进曲库目录。复杂曲谱的导入效果取决于文件内容。

[代码许可](LICENSE) · [原创素材许可](ASSET_LICENSE.md) · [第三方许可与署名](ASSETS.md)

### GitHub 与 Steam

我们计划在 GitHub 上免费提供源代码和可直接运行的 Release。想提前体验新功能，可以按下方步骤从源码运行开发版，但开发版可能不如发行版稳定。

Steam 版正在筹备，发售日期未定。按目前的计划，同一版本在 GitHub 和 Steam 上的游戏功能一致。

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

3. 在项目目录运行对应平台的构建命令。支持 Apple Silicon 和具备 AVX2、FMA 的 x86-64 处理器。音频接口的采样率请选择 44.1 或 48 kHz。

   ```sh
   # macOS
   ./scripts/build_native.sh
   ```

   ```powershell
   # Windows PowerShell
   powershell -ExecutionPolicy Bypass -File scripts/build_native_windows.ps1 -ZigPath (Get-Command zig).Source
   ```

   Windows 如需流式播放 WAV 伴奏，可运行 `python tools/build_pcm_stream.py --godot "C:\path\to\Godot.exe" --cxx (Get-Command zig).Source`，将示例路径换成实际的 Godot 路径。

4. 在 Godot 中打开 `project.godot`，等待资源导入完成，再按 **F5** 或点击 **Run**。在设置中选择吉他输入设备和通道。可以跟随新手引导，也可以直接从「开始游戏」进入曲库，选择「空弦练习」试弹。

---

## English

Gugu Groove is a guitar practice game for macOS and Windows. Plug your guitar into an audio interface and play along with a score. The game shows which notes you hit, how early or late you played them, and how long you held them.

[Controls](#using-your-guitar-as-a-controller) · [Practice](#playing-and-practice) · [Library](#song-library) · [Scores](#reading-and-editing-scores) · [Tools](#chord-shapes-and-effects) · [Tuner](#tuning-and-latency-calibration) · [Results](#results) · [Profiles](#player-profiles-and-practice-history) · [About](#about-the-project) · [Run locally](#running-locally)

**Main menu · Jazz Bar**

[![The six main menu buttons arranged along a vinyl record in the Jazz Bar theme](.github/screenshots/en/home-vinyl.jpg)](.github/screenshots/en/home-vinyl.jpg)

**Main menu · Rehearsal Studio**

[![The same six buttons on a clipboard in the Rehearsal Studio theme](.github/screenshots/en/home-clipboard.jpg)](.github/screenshots/en/home-clipboard.jpg)

### Using your guitar as a controller

The **circled numbers ① to ⑥** on the buttons refer to the strings, from the thinnest to the thickest. In standard tuning, pluck the indicated open string without pressing a fret to activate the button.

| Main menu | ① Play | ② Tools | ③ Calibration | ④ Tuner | ⑤ Settings | ⑥ Exit |
| --- | --- | --- | --- | --- | --- | --- |
| Open string | E4 | B3 | G3 | D3 | A2 | E2 |

The controls change with the screen. On the main menu, pluck ① to open the song library. In the library, pluck ① to move to the next item, ② to go back one item, and ③ to confirm. You can also use a mouse or keyboard.

**Open-string controls in the library**

[![The song list with Next, Previous and Confirm at the bottom and Back and Main menu at the top](.github/screenshots/en/folk-bright.jpg)](.github/screenshots/en/folk-bright.jpg)

**Settings → Gameplay → Open-string controls**

[![Checkboxes for enabling guitar controls on individual screens](.github/screenshots/en/controls-bright.jpg)](.github/screenshots/en/controls-bright.jpg)

### Playing and practice

- **Normal Play** keeps the score and backing tracks moving at the tempo you set. You can see the timing of each note and your current combo as you play.
- **Wait Mode** pauses the score and backing tracks until you play the right note or chord. Select **Note by note** under **Practice mode** to enable it.
- **Tempo and loops** let you slow down a passage and repeat a range of bars. You can combine a loop with Wait Mode and add a four-beat count-in between repeats.
- **Backing tracks** let you practice one part of a duet while the other plays along. Choose your part under **Track to play**, then use **Track Mixer** to preview, mute or adjust each track.

**Playing a guitar duet · Moo-Lee-Wha**

[![A live fretboard alongside standard notation and guitar tablature](.github/screenshots/en/jasmine-play.jpg)](.github/screenshots/en/jasmine-play.jpg)

**Note by note · Looping bars 1–4**

[![A finger exercise set to 60 BPM with a four-beat count-in between loops](.github/screenshots/en/prep.jpg)](.github/screenshots/en/prep.jpg)

**Track Mixer · Two guitars**

[![Separate playback controls and volume sliders for the melody and accompaniment](.github/screenshots/en/duet.jpg)](.github/screenshots/en/duet.jpg)

### Song library

Import a Guitar Pro, MusicXML or MIDI file, or browse your existing collections. Highlight a collection to see its songs. Open it and select a song to see the tempo, duration, tuning and description. Confirm your selection to preview the score and choose your part and practice mode.

The repository includes an open-string exercise and two finger exercises. The other collections below show how the library looks after you import additional scores.

**Fundamentals**

[![Seven exercises covering open strings, fretting, rests and rhythm](.github/screenshots/en/basic-set.jpg)](.github/screenshots/en/basic-set.jpg)

**Fundamentals · Hold for one, two or four beats**

[![The exercise description explains how to practice note lengths on the second string](.github/screenshots/en/basic.jpg)](.github/screenshots/en/basic.jpg)

**Classics**

[![A collection of classical pieces including a minuet and a prelude](.github/screenshots/en/collections-bright.jpg)](.github/screenshots/en/collections-bright.jpg)

**Classics · Minuet in G major**

[![Song information and tuning for the selected minuet](.github/screenshots/en/classics.jpg)](.github/screenshots/en/classics.jpg)

**Folk**

[![A collection of traditional tunes in the Jazz Bar theme](.github/screenshots/en/collections.jpg)](.github/screenshots/en/collections.jpg)

**Folk · Moo-Lee-Wha**

[![Details for a guitar duet based on the 1804 printing of the traditional melody](.github/screenshots/en/folk.jpg)](.github/screenshots/en/folk.jpg)

### Reading and editing scores

Display standard notation, tablature (TAB), or both. In TAB, numbers indicate frets and **0** means an open string. Adjust the note spacing and staff height, choose which staff appears on top, or hide the fretboard.

In the score editor, you can create a score or edit an existing one, change notes and durations, add chord symbols, listen back and export a PDF.

**Notation display**

[![Settings for staff order, scrolling, spacing, note names and fretboard visibility](.github/screenshots/en/settings.jpg)](.github/screenshots/en/settings.jpg)

**Score editor**

[![The melody guitar part of Moo-Lee-Wha in standard notation and TAB](.github/screenshots/en/duet-editor.jpg)](.github/screenshots/en/duet-editor.jpg)

### Chord shapes and effects

Open **② Tools** to hear your guitar input and see detected pitches and possible chord names.

- The **Chord chart** shows different ways to play a chord. Type a chord name or choose a root and chord type to compare fingerings across the fretboard.
- In **Effects**, build a pedal chain. Add a noise gate, compressor, overdrive, distortion, chorus, delay or reverb. Reorder pedals, adjust the knobs or bypass an effect while playing.

**Cmaj7 chord shapes**

[![Nine Cmaj7 fingerings at different positions on the neck](.github/screenshots/en/chart.jpg)](.github/screenshots/en/chart.jpg)

**Effects chain**

[![A compressor, overdrive, chorus, delay and reverb with the compressor controls open](.github/screenshots/en/pedals.jpg)](.github/screenshots/en/pedals.jpg)

### Tuning and latency calibration

The tuner shows the nearest note, its frequency and how sharp or flat you are in cents. To calibrate latency, play the open first string in time with the beat and apply the measured offset.

**④ Tuner · First string, E4**

[![The tuner shows the high E string in tune](.github/screenshots/en/tuner-jazz.jpg)](.github/screenshots/en/tuner-jazz.jpg)

**③ Calibration · Playing to the beat**

[![Tempo and score preview for the latency exercise](.github/screenshots/en/calibration.jpg)](.github/screenshots/en/calibration.jpg)

### Results

After a run, you can change the tempo, practice mode or loop range and select **Play again**.

- **Normal Play** shows your performance rating, score, best combo, hit rate and sustain. Perfect hits earn bonus points, so your rating can exceed 100%.
- **Note by note** shows fluency, extra waiting time, mistakes and skipped notes. Compare the extra waiting time across runs to see whether you’re playing more smoothly.

**Normal Play results**

[![Rating, score and combo for the open-string exercise](.github/screenshots/en/results.jpg)](.github/screenshots/en/results.jpg)

**Note-by-note results**

[![Fluency, waiting time and mistakes for the same exercise](.github/screenshots/en/wait-results.jpg)](.github/screenshots/en/wait-results.jpg)

### Player profiles and practice history

Choose **Create profile** during the tutorial, or select **Skip** to play without saving your results. You can create a profile later with **+** in the top-left corner of the main menu.

Each local profile has its own avatar, scores and practice history. Select your avatar to open **Player career**, switch players or review the songs you have played, your play count, longest combo and highest rating.

Select a song under **My songs** to compare attempts by date, mode, tempo, track and score. The example below shows two runs of the open-string exercise with simulated input.

**Player career**

[![An example profile with lifetime stats and the list of songs played](.github/screenshots/en/career.jpg)](.github/screenshots/en/career.jpg)

**Practice history for one song**

[![Normal Play and Wait Mode results for the open-string exercise](.github/screenshots/en/history.jpg)](.github/screenshots/en/history.jpg)

Use **Manage player** to change your avatar, export a save or import a `.ggsave` file on another computer. Go to **Settings → General** to change the language, display mode, theme or interface style.

**Manage player**

[![Options to add a player, change an avatar, or import and export saves](.github/screenshots/en/save-menu.jpg)](.github/screenshots/en/save-menu.jpg)

**Themes and interface styles**

[![English language settings with the Rehearsal Studio theme and Score clipboard style](.github/screenshots/en/themes.jpg)](.github/screenshots/en/themes.jpg)

## About the project

Gugu Groove is built with Godot for macOS and Windows. The interface is available in Simplified Chinese, Traditional Chinese, English, French, Japanese, Spanish and Finnish.

| Score format | File extensions |
| --- | --- |
| Guitar Pro | `.gp3`, `.gp4`, `.gp5`, `.gpx`, `.gp` |
| MusicXML | `.xml`, `.musicxml`, `.mxl` |
| MIDI | `.mid`, `.midi` |

Import scores in the game or place them in the song library folder. Support for complex notation varies by file.

[Code license](LICENSE) · [Original asset license](ASSET_LICENSE.md) · [Third-party licenses and credits](ASSETS.md)

### GitHub and Steam

We plan to offer the source code and ready-to-play builds for free on GitHub. To try new features early, follow the steps below to run the development version from source. It may be less stable than the builds on GitHub Releases.

We're preparing a Steam version, but we haven't set a release date. We plan to offer the same game features on both platforms for each version.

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

3. From the project directory, run the build command for your platform. Use Apple Silicon or an x86-64 processor with AVX2 and FMA. Set your audio interface to 44.1 or 48 kHz.

   ```sh
   # macOS
   ./scripts/build_native.sh
   ```

   ```powershell
   # Windows PowerShell
   powershell -ExecutionPolicy Bypass -File scripts/build_native_windows.ps1 -ZigPath (Get-Command zig).Source
   ```

   On Windows, optionally build streaming WAV playback with `python tools/build_pcm_stream.py --godot "C:\path\to\Godot.exe" --cxx (Get-Command zig).Source`. Use the actual path to your Godot executable.

4. Open `project.godot` in Godot, wait for the resources to import, and press **F5** or click **Run**. Choose your guitar input device and channel in Settings. Follow the tutorial or go straight to the library and try the open-string exercise.
