# Gugu Groove · 素材与第三方许可

[中文](#中文) · [English](#english)

## 中文

除另有许可声明的部分外，项目有权授权的原创软件代码和配套软件文档采用 [MIT](LICENSE)。素材、模型参数及第三方组件的许可范围见下文。

### 吉他识别引擎

| 版本 | 运行方式与许可 |
| --- | --- |
| 1.2.12 · Windows | [构建脚本](tools/build_integrated.py)把复音识别和模型编入同一个音频程序。程序直接编译了 [AGPL 标记的实现](native/integrated/companion/expert.cpp)及同目录的相关头文件。分发这一组合程序时适用 [AGPL-3.0-only](tools/polyphonic_witness/LICENSE)，须按许可提供对应源码。运行此版本无需外部复音伴随程序、SoundShed 或 JIT-MPE 模型。 |
| 1.2.11 · macOS、Windows | 使用下列 JIT-MPE 参数和[独立复音伴随程序](tools/polyphonic_witness/build.py)。伴随程序采用 [AGPL-3.0-only](tools/polyphonic_witness/LICENSE)。构建时下载固定版本的 SoundShed Guitar，在 Windows 上对临时 FFT 头文件的内存分配判断作兼容调整。[上游许可](https://github.com/webprofusion/soundshed-guitar/blob/7b39014decb59c57dcfa0a0cfa724b87c6fddebb/LICENSE) · [上游第三方声明](https://github.com/webprofusion/soundshed-guitar/blob/7b39014decb59c57dcfa0a0cfa724b87c6fddebb/THIRD_PARTY_NOTICES.md) |

两版的项目自训模型都用到了 GuitarSet。SoundShed 的复音模型使用 GuitarSet 和 Guitar-TECHS。数据集署名和链接见下方。仓库不包含这些训练录音。

### 原创素材和运行数据

以下内容中由 Gugu Groove 项目创作且有权授权的部分采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.zh-hans)。分享或修改时，请署名 **Gugu Groove / GuGuGu-coocoo**，链接到作品与许可证，并注明你所做的修改。

- `assets/effects/` 中的效果器图层，以及 `assets/ui/` 中的界面图像、主题纹理和装饰图形。效果器及部分主题使用生成图像，部分图层经过裁切、配色调整或矢量重绘。官方标识除外，见下方品牌条款。
- `songs/` 随项目提供的三份自编练习 MusicXML 及其配套资料：空弦练习、全指板爬格子和 1234 组合爬格子。
- `assets/jazz_stage/video/` 和 `assets/skylight_studio/video/` 中的舞台成片，仅授权项目有权授权的布景、渲染及剪辑等原创部分。成片中的第三方元素适用各自的权利和许可。
- `native/portable/` 中项目自行训练的权重数据，包括 `harmonic_attack_weights.h`、`joint_dyad_weights.h`、`score_target_v2_weights.h`、`string_vibration_weights.h` 和 `technique_forest_model.h` 中本项目有权授权的参数。训练来源见下方。
- 项目有权授权的自训参数还包括 1.2.12 的 `native/integrated/frozen.gg52`，以及 1.2.11 的 `tools/polyphonic_witness/models/` 和 `tools/polyphonic_witness/*.inc.gz` 中的参数。随附推理代码适用各自的软件许可。

### 品牌

保留 **Gugu Groove** 游戏名及官方 Logo（包括 `assets/icon.svg`、`assets/icon.icns`、`assets/icon.ico` 和带有官方标识的主题字标）的权利。MIT 和 CC BY 4.0 均不授予使用这些标识为其他版本或产品冠名、或暗示官方背书的权利。关于页的权利保留声明适用于品牌及本仓库中未明确授权的内容，源码及素材的明确授权范围见上文。

### 第三方素材及来源

- **Meta Steel Guitar**（Meta Platforms, Inc.，CC0 1.0）。`assets/audio/menu_strings/` 用六根弦各约 800 毫秒的空弦录音做提示音。[原始采样](https://github.com/facebookincubator/Meta-open-sound/blob/251c0be57d5d1b3242b91f53e0cde62ab1cb42d9/systems/instruments/meta-steel-guitar/README.md) · [CC0 文本](assets/audio/menu_strings/LICENSE-CC0.txt)
- **SONiVOX GM SoundFont**（Sonic Network Inc.，Apache-2.0）。伴奏音色库原样取自 alphaTab 1.8.4。[原版权声明](assets/audio/soundfonts/SONiVOX-LICENSE.txt) · [Apache-2.0 文本](assets/audio/soundfonts/APACHE-2.0.txt)
- **Bravura**（Steinberg Media Technologies GmbH，SIL OFL 1.1）。用于绘制乐谱符号。[字体来源](https://github.com/steinbergmedia/bravura) · [OFL 文本](assets/notation/Bravura-OFL.txt)
- **MuseJazz Text** (Torsten Hämmerle, Abraham Lee, SIL OFL 1.1). [OFL](assets/notation/MuseJazz-OFL.txt)
- **Lucide** 的[操作图标](assets/ui/actions/LICENSE.txt)和[曲库图标](assets/ui/library-icons-LICENSE.txt)按各文件中的 ISC、MIT 声明使用。[Software Mansion 搜索图标](assets/ui/search-magnifier-LICENSE.txt)采用 MIT。各链接包含来源和修改说明。
- **爵士酒吧成片**采用 Frank Heuver 的 *Guitar, Gibson ES-335 Studio*（CC BY 4.0）。项目调整了红色清漆和摆位。成片亦使用 Poly Haven 的幕布、木材、砖墙和椅子素材。其他已记录的布景来源包括 Innerscene 的钢琴、鼓组和桌灯，以及 Grab3D 的立式贝斯。[ES-335 原模型](https://sketchfab.com/3d-models/guitar-gibson-es-335-studio-5d5e8d3259bd46a6ae1a63c8d9497727) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [Poly Haven CC0](https://polyhaven.com/license)
- **天窗排练棚成片**使用 Poly Haven 的 *White Oak Veneer*（Jenelle van Heerden）、*Dirty Carpet*（Rohit Seervi）和 *Kloofendal Overcast (Pure Sky)*（Greg Zaal）。项目调整了板材木纹方向，给地毯铺加绒圈几何，并另加暖色日光。[木纹](https://polyhaven.com/a/white_oak_veneer) · [地毯](https://polyhaven.com/a/dirty_carpet) · [天光](https://polyhaven.com/a/kloofendal_overcast_puresky) · [Poly Haven CC0](https://polyhaven.com/license)
- **JIT-MPE**（Yoshiyuki Kobayashi / Frieve-A，MIT）。`causal_pitch_weights.h` 和 `causal_onset_weights.h` 使用上游 S-s3 模型中转换成 C 数组的参数。[上游模型](https://github.com/Frieve-A/jit-mpe) · [MIT 声明](native/third_party/jit_mpe/LICENSE)
- **训练数据**。谐波和双音权重使用 GuitarSet（Qingyang Xi、Rachel M. Bittner、Johan Pauwels、Xuzhou Ye、Juan P. Bello）。掌根闷音权重使用 Guitar-TECHS、AG-PT-set 和 EG-IPT 的数据，四套数据均为 CC BY 4.0。[GuitarSet](https://zenodo.org/records/3371780) · [Guitar-TECHS](https://zenodo.org/records/14963133) · [AG-PT-set](https://zenodo.org/records/10159492) · [EG-IPT 数据](https://zenodo.org/records/15205644)
- **识别模型**使用的片段经过截取、重采样和增益调整。滑音落点参数使用上列 EG-IPT。其他 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 来源包括 [Guitar-TECHS](https://zenodo.org/records/14963133) (Hegel Pedroza et al.), [EGFxSet v1](https://zenodo.org/records/7044411) (Hegel Pedroza, Gerardo Meza, Iran R. Roman), [Isolated Guitar Chords](https://huggingface.co/datasets/severyn-k/isolated-guitar-chords) (severyn-k), [CGEffex](https://freesound.org/people/CGEffex/sounds/123034/), [digifishmusic](https://freesound.org/people/digifishmusic/sounds/41990/).

### 曲谱与音频组件

- **alphaTab 1.8.4** 由 npm 安装，使用 [MPL-2.0](tools/guitar_pro/ALPHATAB-LICENSE.txt)。[安装脚本](tools/guitar_pro/prepare_alphatab.cjs)对曲谱解析和反复播放作本地修正。[内含组件声明](tools/guitar_pro/ALPHATAB-LICENSE.header.txt)
- **libspecbleach** 以可替换的动态库加载，使用 [LGPL-2.1-or-later](native/third_party/libspecbleach/LICENSE)。[修改及重建说明](native/third_party/libspecbleach/GUGU-GROOVE-NOTICE.md) · [PFFFT 许可](native/third_party/libspecbleach/thirdparty/pffft/LICENSE.txt)
- **其他随附组件**包括 [cJSON](native/third_party/cjson/LICENSE)、[Airwindows Cabs](native/third_party/airwindows_cabs/LICENSE)、[Freeverb 调音参数](native/third_party/freeverb/LICENSE.txt)、[TinySoundFont](tools/vendor/tiny_soundfont/LICENSE) 和 [TinyMidiLoader](tools/vendor/tiny_soundfont/LICENSE-ZLIB.txt)。

## English

Unless otherwise marked, original software and accompanying documentation that the project has the right to license are available under [MIT](LICENSE). The following terms cover assets, model parameters and third-party components.

### Guitar recognition engines

| Version | Runtime and licensing |
| --- | --- |
| 1.2.12 · Windows | The [build script](tools/build_integrated.py) compiles the polyphonic detector and embeds the model in the audio executable. It directly compiles the [AGPL-marked implementation](native/integrated/companion/expert.cpp) and related headers. Distribution of this combined program is subject to [AGPL-3.0-only](tools/polyphonic_witness/LICENSE), including its corresponding source requirements. This version runs without the external companion, SoundShed or JIT-MPE models. |
| 1.2.11 · macOS and Windows | Uses the JIT-MPE parameters listed below and a [separate polyphonic companion](tools/polyphonic_witness/build.py) under [AGPL-3.0-only](tools/polyphonic_witness/LICENSE). The build fetches a pinned revision of SoundShed Guitar. On Windows it adjusts allocator selection in a temporary FFT header. [Upstream license](https://github.com/webprofusion/soundshed-guitar/blob/7b39014decb59c57dcfa0a0cfa724b87c6fddebb/LICENSE) · [Third-party notices](https://github.com/webprofusion/soundshed-guitar/blob/7b39014decb59c57dcfa0a0cfa724b87c6fddebb/THIRD_PARTY_NOTICES.md) |

Both versions use project models trained in part on GuitarSet. The SoundShed polyphonic model uses GuitarSet and Guitar-TECHS. See credits and links below. The training recordings are not included.

### Original assets and runtime data

The portions of the following works created by the Gugu Groove project that it has the rights to license are available under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). When sharing or adapting them, credit **Gugu Groove / GuGuGu-coocoo**, link to the work and the license, and identify any changes you made.

- Effects artwork layers under `assets/effects/` and interface images, theme textures, and decorative graphics under `assets/ui/`. The effects and some themes use generated images, with selected layers cropped, recolored, or redrawn as vectors. See the branding terms below for official marks.
- The three original practice MusicXML files and their accompanying metadata in `songs/`: the open-string exercise and the two chromatic exercises.
- Original staging, rendering, and editing in the finished videos under `assets/jazz_stage/video/` and `assets/skylight_studio/video/`, to the extent the project holds the rights to license them. Third-party elements in the videos retain their own rights and terms.
- Original trained parameter data in `native/portable/harmonic_attack_weights.h`, `joint_dyad_weights.h`, `score_target_v2_weights.h`, `string_vibration_weights.h`, and `technique_forest_model.h`, to the extent the project holds the rights to license the data. See below for the training sources.
- Project-trained parameters that the project has the right to license in `native/integrated/frozen.gg52` (1.2.12), `tools/polyphonic_witness/models/` and `tools/polyphonic_witness/*.inc.gz` (1.2.11). Inference code retains its software license.

### Branding

Rights in the **Gugu Groove** game name and official logo (including `assets/icon.svg`, `assets/icon.icns`, `assets/icon.ico`, and theme wordmarks carrying official marks) are reserved. The MIT and CC BY 4.0 licenses do not grant the right to brand another version or product with those marks or to imply official endorsement. The About page's reservation applies to the brand and content without an express license in this repository. The code and asset licenses apply as described above.

### Third-party assets and sources

- **Meta Steel Guitar** (Meta Platforms, Inc., CC0 1.0). The six menu sounds under `assets/audio/menu_strings/` use approximately 800 ms of each recorded open string. [Original samples](https://github.com/facebookincubator/Meta-open-sound/blob/251c0be57d5d1b3242b91f53e0cde62ab1cb42d9/systems/instruments/meta-steel-guitar/README.md) · [CC0 text](assets/audio/menu_strings/LICENSE-CC0.txt)
- **SONiVOX GM SoundFont** (Sonic Network Inc., Apache-2.0). The accompaniment SoundFont comes from alphaTab 1.8.4, unchanged. [Original notice](assets/audio/soundfonts/SONiVOX-LICENSE.txt) · [Apache-2.0 text](assets/audio/soundfonts/APACHE-2.0.txt)
- **Bravura** (Steinberg Media Technologies GmbH, SIL OFL 1.1). Used for music notation. [Font source](https://github.com/steinbergmedia/bravura) · [OFL text](assets/notation/Bravura-OFL.txt)
- **MuseJazz Text** (Torsten Hämmerle, Abraham Lee, SIL OFL 1.1). [OFL](assets/notation/MuseJazz-OFL.txt)
- **Lucide** [action icons](assets/ui/actions/LICENSE.txt) and [library icons](assets/ui/library-icons-LICENSE.txt) retain their respective ISC and MIT notices. The [Software Mansion search icon](assets/ui/search-magnifier-LICENSE.txt) uses MIT. Each notice includes sources and modifications.
- **Jazz bar videos** use *Guitar, Gibson ES-335 Studio* by Frank Heuver (CC BY 4.0). The project adjusted its red lacquer finish and placement. The videos also use Poly Haven curtain, wood, brick, and chair assets. Other recorded set sources include the Innerscene piano, drum kit, and table lamp, and the Grab3D double bass. [Original ES-335 model](https://sketchfab.com/3d-models/guitar-gibson-es-335-studio-5d5e8d3259bd46a6ae1a63c8d9497727) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [Poly Haven CC0](https://polyhaven.com/license)
- **Skylight rehearsal studio videos** use *White Oak Veneer* (Jenelle van Heerden), *Dirty Carpet* (Rohit Seervi), and *Kloofendal Overcast (Pure Sky)* (Greg Zaal) from Poly Haven. The project oriented the wood grain per panel, added modeled carpet loops, and added warm sunlight. [Oak veneer](https://polyhaven.com/a/white_oak_veneer) · [Carpet](https://polyhaven.com/a/dirty_carpet) · [Sky](https://polyhaven.com/a/kloofendal_overcast_puresky) · [Poly Haven CC0](https://polyhaven.com/license)
- **JIT-MPE** (Yoshiyuki Kobayashi / Frieve-A, MIT). `causal_pitch_weights.h` and `causal_onset_weights.h` use parameters from the upstream S-s3 model converted to C arrays. [Upstream model](https://github.com/Frieve-A/jit-mpe) · [MIT notice](native/third_party/jit_mpe/LICENSE)
- **Training data**. The harmonic and dyad weights use GuitarSet (Qingyang Xi, Rachel M. Bittner, Johan Pauwels, Xuzhou Ye, and Juan P. Bello). The palm-mute weights use Guitar-TECHS, AG-PT-set, and EG-IPT data. All four datasets are CC BY 4.0. [GuitarSet](https://zenodo.org/records/3371780) · [Guitar-TECHS](https://zenodo.org/records/14963133) · [AG-PT-set](https://zenodo.org/records/10159492) · [EG-IPT data](https://zenodo.org/records/15205644)
- **Recognition models** use trimmed, resampled and gain-adjusted clips. The slide landing model uses EG-IPT listed above. Additional [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) sources include [Guitar-TECHS](https://zenodo.org/records/14963133) (Hegel Pedroza et al.), [EGFxSet v1](https://zenodo.org/records/7044411) (Hegel Pedroza, Gerardo Meza, Iran R. Roman), [Isolated Guitar Chords](https://huggingface.co/datasets/severyn-k/isolated-guitar-chords) (severyn-k), [CGEffex](https://freesound.org/people/CGEffex/sounds/123034/), [digifishmusic](https://freesound.org/people/digifishmusic/sounds/41990/).

### Score and audio components

- **alphaTab 1.8.4** is installed via npm under [MPL-2.0](tools/guitar_pro/ALPHATAB-LICENSE.txt). The [setup script](tools/guitar_pro/prepare_alphatab.cjs) applies local fixes to score parsing and repeat playback. [Integrated library notices](tools/guitar_pro/ALPHATAB-LICENSE.header.txt)
- **libspecbleach** is a replaceable shared library under [LGPL-2.1-or-later](native/third_party/libspecbleach/LICENSE). [Changes and rebuild notes](native/third_party/libspecbleach/GUGU-GROOVE-NOTICE.md) · [PFFFT license](native/third_party/libspecbleach/thirdparty/pffft/LICENSE.txt)
- **Other bundled components** include [cJSON](native/third_party/cjson/LICENSE), [Airwindows Cabs](native/third_party/airwindows_cabs/LICENSE), [Freeverb tuning values](native/third_party/freeverb/LICENSE.txt), [TinySoundFont](tools/vendor/tiny_soundfont/LICENSE), and [TinyMidiLoader](tools/vendor/tiny_soundfont/LICENSE-ZLIB.txt).
