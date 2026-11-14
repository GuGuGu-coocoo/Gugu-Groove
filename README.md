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

> **当前状态：** 这个仓库仍在准备中，尚未包含完整游戏文件，因此现在克隆后还不能运行。以下是现有开发版使用的准备方式，候选仓库补齐文件后仍需在独立克隆中验证。

需要 Godot **4.7.2**、Git 和 Git LFS。当前原生吉他输入支持 macOS 和 Windows；Linux 原生输入尚未实现。连接吉他还需要可用的音频输入设备。

1. 克隆仓库并取得 Git LFS 文件：

   ```sh
   git clone https://github.com/GuGuGu-coocoo/Gugu-Groove.git
   cd Gugu-Groove
   git lfs pull
   ```

2. 准备原生音频引擎：

   - **macOS：** 安装 Xcode Command Line Tools，在项目目录运行 `./scripts/build_native.sh`。
   - **Windows：** 安装 Zig，在项目目录的 PowerShell 中运行 `powershell -ExecutionPolicy Bypass -File scripts/build_native_windows.ps1 -ZigPath <zig.exe的路径>`。

3. 曲谱导入和伴奏准备需要 Node.js、Python 3 与 C 编译工具；外部音频伴奏还需要 FFmpeg。安装锁定的 Guitar Pro / MusicXML 导入依赖：

   ```sh
   npm ci --prefix tools/guitar_pro --ignore-scripts --no-audit --no-fund
   node tools/guitar_pro/prepare_alphatab.cjs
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

> **Current status:** This repository is still being prepared and does not yet contain the complete game, so a fresh clone cannot run it today. The following describes the current development setup; it still needs to be verified against an independent clone once the candidate is complete.

You will need Godot **4.7.2**, Git, and Git LFS. Native guitar input currently supports macOS and Windows; native Linux input has not yet been implemented. Playing with a guitar also requires an available audio input device.

1. Clone the repository and fetch the Git LFS files:

   ```sh
   git clone https://github.com/GuGuGu-coocoo/Gugu-Groove.git
   cd Gugu-Groove
   git lfs pull
   ```

2. Prepare the native audio engine:

   - **macOS:** Install Xcode Command Line Tools and run `./scripts/build_native.sh` from the project directory.
   - **Windows:** Install Zig and run `powershell -ExecutionPolicy Bypass -File scripts/build_native_windows.ps1 -ZigPath <path-to-zig.exe>` in PowerShell from the project directory.

3. Score import and backing preparation require Node.js, Python 3, and C build tools; external audio backing also requires FFmpeg. Install the locked Guitar Pro / MusicXML import dependency:

   ```sh
   npm ci --prefix tools/guitar_pro --ignore-scripts --no-audit --no-fund
   node tools/guitar_pro/prepare_alphatab.cjs
   ```

4. Open `project.godot` in Godot, wait for the resources to import, and click **Run** or press **F5**. Choose your guitar input device in Settings, then select a score from the library to start practicing.
