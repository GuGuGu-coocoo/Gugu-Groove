# Gugu Groove

[中文](#中文) · [English](#english) · [项目介绍](#项目介绍) · [在本地运行](#在本地运行)

## 中文

Gugu Groove 是一款支持真实吉他输入的练琴游戏。通过音频接口连接吉他后，游戏会实时识别演奏，并根据曲谱显示音符命中、节奏偏差和延音完成情况。

### 演奏与练习

- **普通演奏**　谱面和伴奏按设定速度播放，演奏过程中显示判定结果和连击数。
- **等待模式**　如果还没弹对当前音符或和弦，谱面和伴奏会暂停，弹对后继续。练习结束后可查看演奏流畅度。
- **变速与循环**　可调整演奏速度（BPM），指定起止小节反复练习。循环可与等待模式同时使用。
- **分轨伴奏**　可选择练习声部，单独试听、静音或调整各音轨的音量。
- **练习记录**　按曲目保存演奏成绩，可查看命中率、延音完成率和最长连击等数据。

游戏内置空弦和爬格子练习，提供调音器、节拍器和输入延迟校准。

### 读谱与制谱

支持五线谱、六线谱（TAB）和双谱显示。双谱可调整上下顺序，演奏时可显示指板，对照音符所在的弦和品位。

曲库支持导入和预览 Guitar Pro、MusicXML 和 MIDI 曲谱。谱面编辑器可新建或修改曲谱，编辑音符、时值和和弦标记，试听编辑结果，并导出 PDF。

### 音频实验室

- **输入监听**　监听吉他原声，查看实时音高和可能匹配的和弦。
- **和弦指法表**　按和弦名称搜索，或选择根音和和弦类型，查看不同把位的指法图。
- **效果器链**　可组合噪声门、压缩、过载、失真、合唱、延迟和混响等效果器，调整顺序、参数和开关状态，实时试听效果。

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

4. 构建识别引擎 1.2.11 使用的复音识别伴随程序。构建脚本会下载固定版本的 SoundShed 源码并在本机编译。

   ```sh
   # macOS
   python3 tools/polyphonic_witness/build.py
   ```

   ```powershell
   # Windows PowerShell
   python tools/polyphonic_witness/build.py --compiler (Get-Command zig).Source
   ```

   Windows 如需流式播放 WAV 伴奏，可运行 `python tools/build_pcm_stream.py --godot "C:\path\to\Godot.exe" --cxx (Get-Command zig).Source`，将示例路径换成实际的 Godot 路径。

5. 在 Godot 中打开 `project.godot`，等待资源导入完成，再按 **F5** 或点击 **Run**。首次练习前，点击首页左上角的 **+** 创建玩家，在设置中选择吉他输入设备和通道，再从曲库打开一首内置练习。

---

## English

Gugu Groove is a guitar practice game that listens to a real guitar. Choose a score, set your pace, and play along with the notes on screen to receive feedback on your performance.

### Features

- **Score editing:** View and edit supported MIDI, Guitar Pro, and MusicXML scores from the library, and export sheet music as PDF.
- **Standard notation and guitar tablature:** Play with standard notation, TAB, or both, and choose their vertical order. You can also preview the score before playing.
- **Score import:** Supports MIDI (`.mid`, `.midi`), Guitar Pro (`.gp3`, `.gp4`, `.gp5`, `.gpx`, `.gp`), and MusicXML (`.xml`, `.musicxml`, `.mxl`). Add your own scores to the library or import them from the game. Results for complex scores depend on the file.
- **Practice at your own pace:** Change the BPM, loop selected measures, or use note-by-note waiting mode. Choose a practice track and control the volume and enabled state of backing tracks.
- **Audio Lab:** Inspect detected pitch, chord candidates, and recognition information while monitoring your guitar. Look up chord fingerings and build an effects chain with adjustable order, parameters, and enabled states. Effects include a noise gate, compressor, overdrive, distortion, chorus, delay, and reverb.
- **Practice tools:** Use the tuner, metronome, and latency calibration, and review your results and practice history. The interface supports Simplified Chinese, Traditional Chinese, English, French, Japanese, Spanish, and Finnish.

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

4. Build the polyphonic companion used by recognition engine 1.2.11. The build script downloads a pinned revision of the SoundShed source code and compiles it locally.

   ```sh
   # macOS
   python3 tools/polyphonic_witness/build.py
   ```

   ```powershell
   # Windows PowerShell
   python tools/polyphonic_witness/build.py --compiler (Get-Command zig).Source
   ```

   On Windows, optionally build streaming WAV playback with `python tools/build_pcm_stream.py --godot "C:\path\to\Godot.exe" --cxx (Get-Command zig).Source`. Use the actual path to your Godot executable.

5. Open `project.godot` in Godot, wait for the resources to import, and press **F5** or click **Run**. Before your first practice, click **+** in the top-left corner of the home screen to create a player. Choose your guitar input device and channel in Settings, then open a built-in exercise from the library.
