# Gugu Groove

[中文](#中文) · [English](#english)

## 中文

Gugu Groove 是一款连接真实吉他进行练习的游戏。选择曲谱、调整速度，跟着屏幕上的音符演奏，游戏会根据输入给出演奏反馈。

### 功能

- **五线谱与六线谱**：演奏时可选择五线谱、六线谱（TAB）或两者同时显示，并调整双谱的上下顺序；选曲时也可以预览乐谱。
- **曲谱导入**：支持 MIDI（`.mid`、`.midi`）、Guitar Pro（`.gp3`、`.gp4`、`.gp5`、`.gpx`、`.gp`）和 MusicXML（`.xml`、`.musicxml`、`.mxl`）。可将自己的曲谱放入曲库或从游戏中导入。复杂曲谱的导入效果取决于文件内容。
- **按自己的节奏练习**：调整 BPM，循环练习指定小节，或开启逐音符等待模式；支持选择练习轨，并调整伴奏音轨的开关和音量。
- **音频实验室**：查看吉他输入的音高、和弦候选和识别信息，监听自己的琴声；查询和弦指法；组合和调整效果器链。效果包括噪声门、压缩、过载、失真、合唱、延迟和混响等，可以调整顺序、参数与启用状态。
- **练习辅助**：使用调音器、节拍器和延迟校准，查看演奏结果与个人练习记录。界面支持中文和英文。

### Steam 与 GitHub

Gugu Groove 正在为未来的 Steam 上线做准备。计划在 GitHub 免费提供源代码，并推出 Steam 版本；相同版本的游戏功能保持一致。GitHub 开发版本可能更新更早，也可能不够稳定。Steam 版尚未上线，发布时间尚未确定。

### 在本地运行

> **当前状态：** 以下安装与运行流程尚未经过本次独立克隆验证。

需要 Godot **4.7.2**。当前原生吉他输入支持 macOS 和 Windows；连接吉他需要可用的音频输入设备。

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

   安装完成后重新打开终端；Windows 再运行 `git lfs install`。Godot 请安装 4.7.2 版本。

2. 克隆仓库并安装曲谱导入依赖：

   ```sh
   git clone https://github.com/GuGuGu-coocoo/Gugu-Groove.git
   cd Gugu-Groove
   git lfs pull
   npm ci --prefix tools/guitar_pro --ignore-scripts --no-audit --no-fund
   node tools/guitar_pro/prepare_alphatab.cjs
   ```

3. 在项目目录构建音频引擎：

   ```sh
   # macOS
   ./scripts/build_native.sh
   ```

   ```powershell
   # Windows PowerShell
   powershell -ExecutionPolicy Bypass -File scripts/build_native_windows.ps1 -ZigPath (Get-Command zig).Source
   ```

4. 在 Godot 中打开项目的 `project.godot`，等待资源导入完成，点击 **Run** 或按 **F5**。在设置中选择吉他输入设备，然后从曲库选择曲谱开始练习。

---

## English

Gugu Groove is a guitar practice game that listens to a real guitar. Choose a score, set your pace, and play along with the notes on screen to receive feedback on your performance.

### Features

- **Standard notation and guitar tablature:** Play with standard notation, TAB, or both, and choose their vertical order. You can also preview the score before playing.
- **Score import:** Supports MIDI (`.mid`, `.midi`), Guitar Pro (`.gp3`, `.gp4`, `.gp5`, `.gpx`, `.gp`), and MusicXML (`.xml`, `.musicxml`, `.mxl`). Add your own scores to the library or import them from the game. Results for complex scores depend on the file.
- **Practice at your own pace:** Change the BPM, loop selected measures, or use note-by-note waiting mode. Choose a practice track and control the volume and enabled state of backing tracks.
- **Audio Lab:** Inspect detected pitch, chord candidates, and recognition information while monitoring your guitar. Look up chord fingerings and build an effects chain with adjustable order, parameters, and enabled states. Effects include a noise gate, compressor, overdrive, distortion, chorus, delay, and reverb.
- **Practice tools:** Use the tuner, metronome, and latency calibration, and review your results and practice history. The interface is available in Chinese and English.

### Steam and GitHub

Gugu Groove is being prepared for a future Steam release. The plan is to provide the source code free on GitHub alongside a Steam version, with the same game features in matching versions. GitHub development versions may arrive earlier and may be less stable. The Steam version is not yet available, and no release date has been announced.

### Running locally

> **Current status:** The installation and run steps below have not yet been verified against an independent clone.

You will need Godot **4.7.2**. Native guitar input currently supports macOS and Windows; playing with a guitar requires an audio input device.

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

   Reopen your terminal after installation; on Windows, also run `git lfs install`. Install Godot version 4.7.2.

2. Clone the repository and install the score import dependency:

   ```sh
   git clone https://github.com/GuGuGu-coocoo/Gugu-Groove.git
   cd Gugu-Groove
   git lfs pull
   npm ci --prefix tools/guitar_pro --ignore-scripts --no-audit --no-fund
   node tools/guitar_pro/prepare_alphatab.cjs
   ```

3. Build the audio engine from the project directory:

   ```sh
   # macOS
   ./scripts/build_native.sh
   ```

   ```powershell
   # Windows PowerShell
   powershell -ExecutionPolicy Bypass -File scripts/build_native_windows.ps1 -ZigPath (Get-Command zig).Source
   ```

4. Open `project.godot` in Godot, wait for the resources to import, and click **Run** or press **F5**. Choose your guitar input device in Settings, then select a score from the library.
