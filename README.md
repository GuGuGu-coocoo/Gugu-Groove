# Gugu Groove

[中文](#中文) · [English](#english)

[代码许可 / Code license](LICENSE) · [素材与第三方许可 / Assets and third-party licenses](ASSETS.md)

## 中文

Gugu Groove 是一款连接真实吉他进行练习的游戏。选择曲谱、调整速度，跟着屏幕上的音符演奏，游戏会根据输入给出演奏反馈。

### 功能

- **谱面编辑**：在曲库中查看和编辑支持的 MIDI、Guitar Pro 和 MusicXML 曲谱，并可导出乐谱 PDF。
- **五线谱与六线谱**：演奏时可选择五线谱、六线谱（TAB）或两者同时显示，并调整双谱的上下顺序；选曲时也可以预览乐谱。
- **曲谱导入**：支持 MIDI（`.mid`、`.midi`）、Guitar Pro（`.gp3`、`.gp4`、`.gp5`、`.gpx`、`.gp`）和 MusicXML（`.xml`、`.musicxml`、`.mxl`）。可将自己的曲谱放入曲库或从游戏中导入。复杂曲谱的导入效果取决于文件内容。
- **按自己的节奏练习**：调整 BPM，循环练习指定小节，或开启逐音符等待模式；支持选择练习轨，并调整伴奏音轨的开关和音量。
- **音频实验室**：查看吉他输入的音高、和弦候选和识别信息，监听自己的琴声；查询和弦指法；组合和调整效果器链。效果包括噪声门、压缩、过载、失真、合唱、延迟和混响等，可以调整顺序、参数与启用状态。
- **练习辅助**：使用调音器、节拍器和延迟校准，查看演奏结果与个人练习记录。界面支持简体中文、繁體中文、English、Français、日本語、Español 和 Suomi。

### Steam 与 GitHub

Gugu Groove 正在为未来的 Steam 上线做准备。计划在 GitHub 免费提供源代码和 Release，并推出 Steam 版本；相同版本的游戏功能保持一致。GitHub 开发版本可能更新更早，也可能不够稳定。Steam 版尚未上线，发布时间尚未确定。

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
