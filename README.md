<p align="center">
  <img src="assets/icon.svg" width="108" alt="Gugu Groove">
</p>

<h1 align="center">Gugu Groove</h1>

<p align="center">
  <strong>接上你的吉他。这一次，让乐队等你。</strong>
</p>

<p align="center">
  <a href="#中文">中文</a> · <a href="#english">English</a> · <a href="#项目介绍">项目介绍</a> · <a href="#在本地运行">在本地运行</a>
</p>

<a name="中文"></a>

## 从卡住的那两小节，到一口气弹完整首歌

左手还在找下一个把位，伴奏已经进了副歌？在 **Gugu Groove** 里，打开**等待模式**，谱面和伴奏就会停在你没弹出来的地方。看清弦和品，慢慢换好手型。弹对了，乐队就接着往下走。

用音频接口接上真吉他，选一首想练的曲子。游戏会实时听你弹，告诉你哪些音弹中了、节拍跟得怎么样、长音有没有保持住。

### 试试这样练一段独奏

1. **先把音找准。** 选出最难的两小节，打开循环和等待模式。第一遍慢慢找品，第二遍试着提前把手移过去。弹完看看流畅度，这次比上次少停了几拍？
2. **再把节奏弹稳。** 切回普通演奏，把速度降到 60 BPM，跟着节拍器弹。等换把也能踩准拍子，每次加 5 BPM，慢慢练回原速。
3. **最后，主音交给你。** 打开多轨曲谱的混音面板，静音主音吉他，留下鼓、贝斯和节奏吉他。数完四拍，自己把那段独奏弹出来。

弹完看看命中率、延音完成率和最长连击。下次拿起琴，翻翻个人练习记录，挑战上一次的成绩。

### 五线谱看节奏，六线谱找位置

五线谱和六线谱（TAB）可以单独看，也可以上下对照，哪一行放在上面由你选。试着在五线谱上读出一小节旋律，再对照 TAB 和屏幕上的指板，看看这些音落在哪根弦、哪一品。

刚拿起吉他？先用调音器调好弦，做一次延迟校准。打开内置的**空弦练习**，每次换弦前先哼出下一个音，再拨弦听听猜得准不准。熟悉六根弦后，试试**爬格子**，让左手四根手指也动起来。

### 把喜欢的歌带进来，也给自己的乐句写张谱

导入 **Guitar Pro、MusicXML 或 MIDI**，在曲库里预览乐谱，挑出想弹的声部。多轨曲谱可以分轨试听，单独调整每一轨的音量。

随手弹出一句喜欢的旋律，趁还记得，打开**谱面编辑器**把它写下来。填入音符、调整时值、标上和弦，边写边试听。保存后就能拿它做循环练习，也可以导出 PDF，放到谱架上慢慢弹。

### 音频实验室 · 查和弦，搭效果器链

在**和弦指法表**里搜一下 `Cmaj7`，看看同一个和弦在不同把位怎么按。试试离上一个和弦最近的那种，听听换过去的声音。弹奏时还能看到输入音高和识别出的和弦候选。

打开「吉他声音」，先听听原声。按 **过载 → 延迟 → 混响** 的顺序拖入效果器，弹一个长音，听它一层层散开。再把延迟拖到过载前面，听听回声有什么变化。噪声门、压缩、失真、合唱等效果器也可以自由排序、调参和单独开关。

---

## 项目介绍

Gugu Groove 是一款用 Godot 开发的真吉他练习游戏，支持 macOS 和 Windows。界面可切换简体中文、繁體中文、English、Français、日本語、Español 和 Suomi。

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
