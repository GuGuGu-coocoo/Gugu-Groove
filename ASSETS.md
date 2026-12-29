# Gugu Groove · 素材与第三方许可

[中文](#中文) · [English](#english)

## 中文

复音识别伴随程序及其 AGPL 标注的源码采用 [AGPL-3.0-only](tools/polyphonic_witness/LICENSE)，相关模型使用 [GuitarSet（CC BY 4.0）](https://zenodo.org/records/3371780) 的训练数据。构建下载固定版本的 [SoundShed Guitar](https://github.com/webprofusion/soundshed-guitar/tree/7b39014decb59c57dcfa0a0cfa724b87c6fddebb)，相关源码和模型沿用上游许可与声明。曲库图标的上游许可与修改见 [Lucide](assets/ui/library-icons-LICENSE.txt) 和 [Software Mansion 搜索图标](assets/ui/search-magnifier-LICENSE.txt)。

本项目拥有授权权利的原创软件代码和配套软件文档采用 [MIT](LICENSE)。本页列出素材、运行数据和第三方内容的适用条款。

### 原创素材和运行数据

以下内容中由 Gugu Groove 项目创作且有权授权的部分采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.zh-hans)。分享或修改时，请署名 **Gugu Groove / GuGuGu-coocoo**，链接到作品与许可证，并注明你所做的修改。

- `assets/effects/` 中的效果器图层，以及 `assets/ui/` 和 `assets/vault/` 中的界面图像、主题纹理和装饰图形。效果器及部分主题使用生成图像，部分图层经过裁切、配色调整或矢量重绘。官方标识除外，见下方品牌条款。
- `songs/` 随项目提供的三份自编练习 MusicXML 及其配套资料：空弦练习、全指板爬格子和 1234 组合爬格子。
- `assets/jazz_stage/video/` 和 `assets/skylight_studio/video/` 中的舞台成片，仅授权项目有权授权的布景、渲染及剪辑等原创部分。成片中的第三方元素适用各自的权利和许可。
- `native/portable/` 中项目自行训练的权重数据，包括 `guitar_attack_bank_weights.h`、`harmonic_attack_weights.h`、`joint_dyad_weights.h`、`score_target_v2_weights.h`、`string_vibration_weights.h` 和 `technique_forest_model.h` 中本项目有权授权的参数。训练来源见下方。

### 品牌

保留 **Gugu Groove** 游戏名及官方 Logo（包括 `assets/icon.svg`、`assets/icon.icns`、`assets/icon.ico` 和带有官方标识的主题字标）的权利。MIT 和 CC BY 4.0 均不授予使用这些标识为其他版本或产品冠名、或暗示官方背书的权利。关于页的权利保留声明适用于品牌及本仓库中未明确授权的内容，源码及素材的明确授权范围见上文。

### 第三方素材及来源

- **Meta Steel Guitar**（Meta Platforms, Inc.，CC0 1.0）。`assets/audio/menu_strings/` 用六根弦各约 800 毫秒的空弦录音做提示音。[原始采样](https://github.com/facebookincubator/Meta-open-sound/blob/251c0be57d5d1b3242b91f53e0cde62ab1cb42d9/systems/instruments/meta-steel-guitar/README.md) · [CC0 文本](assets/audio/menu_strings/LICENSE-CC0.txt)
- **SONiVOX GM SoundFont**（Sonic Network Inc.，Apache-2.0）。伴奏音色库原样取自 alphaTab 1.8.4。[原版权声明](assets/audio/soundfonts/SONiVOX-LICENSE.txt) · [Apache-2.0 文本](assets/audio/soundfonts/APACHE-2.0.txt)
- **Bravura**（Steinberg Media Technologies GmbH，SIL OFL 1.1）。用于绘制乐谱符号。[字体来源](https://github.com/steinbergmedia/bravura) · [OFL 文本](assets/notation/Bravura-OFL.txt)
- **MuseJazz Text** (Torsten Hämmerle, Abraham Lee, SIL OFL 1.1). [OFL](assets/notation/MuseJazz-OFL.txt)
- **Lucide** · [图标许可与修改说明](assets/ui/actions/LICENSE.txt)
- **爵士酒吧成片**采用 Frank Heuver 的 *Guitar, Gibson ES-335 Studio*（CC BY 4.0）。项目调整了红色清漆和摆位。成片亦使用 Poly Haven 的幕布、木材、砖墙和椅子素材。其他已记录的布景来源包括 Innerscene 的钢琴、鼓组和桌灯，以及 Grab3D 的立式贝斯。[ES-335 原模型](https://sketchfab.com/3d-models/guitar-gibson-es-335-studio-5d5e8d3259bd46a6ae1a63c8d9497727) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [Poly Haven CC0](https://polyhaven.com/license)
- **天窗排练棚成片**使用 Poly Haven 的 *White Oak Veneer*（Jenelle van Heerden）、*Dirty Carpet*（Rohit Seervi）和 *Kloofendal Overcast (Pure Sky)*（Greg Zaal）。项目调整了板材木纹方向，给地毯铺加绒圈几何，并另加暖色日光。[木纹](https://polyhaven.com/a/white_oak_veneer) · [地毯](https://polyhaven.com/a/dirty_carpet) · [天光](https://polyhaven.com/a/kloofendal_overcast_puresky) · [Poly Haven CC0](https://polyhaven.com/license)
- **JIT-MPE**（Yoshiyuki Kobayashi / Frieve-A，MIT）。`causal_pitch_weights.h` 和 `causal_onset_weights.h` 使用上游 S-s3 模型中转换成 C 数组的参数。[上游模型](https://github.com/Frieve-A/jit-mpe) · [MIT 声明](native/third_party/jit_mpe/LICENSE)
- **训练数据**。拨弦、谐波和双音权重使用 GuitarSet（Qingyang Xi、Rachel M. Bittner、Johan Pauwels、Xuzhou Ye、Juan P. Bello）。掌根闷音权重使用 Guitar-TECHS、AG-PT-set 和 EG-IPT 的数据，四套数据均为 CC BY 4.0。[GuitarSet](https://zenodo.org/records/3371780) · [Guitar-TECHS](https://zenodo.org/records/14963133) · [AG-PT-set](https://zenodo.org/records/10159492) · [EG-IPT 数据](https://zenodo.org/records/15205644)
- **识别模型**使用的片段经过截取、重采样和增益调整。滑音落点参数使用上列 EG-IPT。其他 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 来源包括 [Guitar-TECHS](https://zenodo.org/records/14963133) (Hegel Pedroza et al.), [EGFxSet v1](https://zenodo.org/records/7044411) (Hegel Pedroza, Gerardo Meza, Iran R. Roman), [Isolated Guitar Chords](https://huggingface.co/datasets/severyn-k/isolated-guitar-chords) (severyn-k), [CGEffex](https://freesound.org/people/CGEffex/sounds/123034/), [digifishmusic](https://freesound.org/people/digifishmusic/sounds/41990/).

随源码提供的第三方组件及其原始许可包括 [cJSON](native/third_party/cjson/LICENSE)、[Airwindows Cabs](native/third_party/airwindows_cabs/LICENSE)、[Freeverb 调音参数](native/third_party/freeverb/LICENSE.txt)、[libspecbleach](native/third_party/libspecbleach/LICENSE)、[PFFFT](native/third_party/libspecbleach/thirdparty/pffft/LICENSE.txt)、[TinySoundFont](tools/vendor/tiny_soundfont/LICENSE) 和 [TinyMidiLoader](tools/vendor/tiny_soundfont/LICENSE-ZLIB.txt)。另见随本项目提供的 [libspecbleach 修改说明](native/third_party/libspecbleach/GUGU-GROOVE-NOTICE.md)和安装时取得的 [alphaTab 许可](tools/guitar_pro/ALPHATAB-LICENSE.txt)。

## English

The polyphonic companion and its AGPL-marked sources use [AGPL-3.0-only](tools/polyphonic_witness/LICENSE). Its companion model data uses training data from [GuitarSet (CC BY 4.0)](https://zenodo.org/records/3371780). The build fetches a pinned revision of [SoundShed Guitar](https://github.com/webprofusion/soundshed-guitar/tree/7b39014decb59c57dcfa0a0cfa724b87c6fddebb) and retains upstream licenses and notices for its source and weights. See [Lucide](assets/ui/library-icons-LICENSE.txt) and the [Software Mansion search icon](assets/ui/search-magnifier-LICENSE.txt) for library icon license and modification notices.

The original software and accompanying software documentation that the Gugu Groove project has the rights to license are available under [MIT](LICENSE). This page identifies the terms for assets, runtime data, and third-party content.

### Original assets and runtime data

The portions of the following works created by the Gugu Groove project that it has the rights to license are available under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). When sharing or adapting them, credit **Gugu Groove / GuGuGu-coocoo**, link to the work and the license, and identify any changes you made.

- Effects artwork layers under `assets/effects/` and interface images, theme textures, and decorative graphics under `assets/ui/` and `assets/vault/`. The effects and some themes use generated images, with selected layers cropped, recolored, or redrawn as vectors. See the branding terms below for official marks.
- The three original practice MusicXML files and their accompanying metadata in `songs/`: the open-string exercise and the two chromatic exercises.
- Original staging, rendering, and editing in the finished videos under `assets/jazz_stage/video/` and `assets/skylight_studio/video/`, to the extent the project holds the rights to license them. Third-party elements in the videos retain their own rights and terms.
- Original trained parameter data in `native/portable/guitar_attack_bank_weights.h`, `harmonic_attack_weights.h`, `joint_dyad_weights.h`, `score_target_v2_weights.h`, `string_vibration_weights.h`, and `technique_forest_model.h`, to the extent the project holds the rights to license the data. See below for the training sources.

### Branding

Rights in the **Gugu Groove** game name and official logo (including `assets/icon.svg`, `assets/icon.icns`, `assets/icon.ico`, and theme wordmarks carrying official marks) are reserved. The MIT and CC BY 4.0 licenses do not grant the right to brand another version or product with those marks or to imply official endorsement. The About page's reservation applies to the brand and content without an express license in this repository. The code and asset licenses apply as described above.

### Third-party assets and sources

- **Meta Steel Guitar** (Meta Platforms, Inc., CC0 1.0). The six menu sounds under `assets/audio/menu_strings/` use approximately 800 ms of each recorded open string. [Original samples](https://github.com/facebookincubator/Meta-open-sound/blob/251c0be57d5d1b3242b91f53e0cde62ab1cb42d9/systems/instruments/meta-steel-guitar/README.md) · [CC0 text](assets/audio/menu_strings/LICENSE-CC0.txt)
- **SONiVOX GM SoundFont** (Sonic Network Inc., Apache-2.0). The accompaniment SoundFont comes from alphaTab 1.8.4, unchanged. [Original notice](assets/audio/soundfonts/SONiVOX-LICENSE.txt) · [Apache-2.0 text](assets/audio/soundfonts/APACHE-2.0.txt)
- **Bravura** (Steinberg Media Technologies GmbH, SIL OFL 1.1). Used for music notation. [Font source](https://github.com/steinbergmedia/bravura) · [OFL text](assets/notation/Bravura-OFL.txt)
- **MuseJazz Text** (Torsten Hämmerle, Abraham Lee, SIL OFL 1.1). [OFL](assets/notation/MuseJazz-OFL.txt)
- **Lucide** · [Icon licenses and adaptations](assets/ui/actions/LICENSE.txt)
- **Jazz bar videos** use *Guitar, Gibson ES-335 Studio* by Frank Heuver (CC BY 4.0). The project adjusted its red lacquer finish and placement. The videos also use Poly Haven curtain, wood, brick, and chair assets. Other recorded set sources include the Innerscene piano, drum kit, and table lamp, and the Grab3D double bass. [Original ES-335 model](https://sketchfab.com/3d-models/guitar-gibson-es-335-studio-5d5e8d3259bd46a6ae1a63c8d9497727) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [Poly Haven CC0](https://polyhaven.com/license)
- **Skylight rehearsal studio videos** use *White Oak Veneer* (Jenelle van Heerden), *Dirty Carpet* (Rohit Seervi), and *Kloofendal Overcast (Pure Sky)* (Greg Zaal) from Poly Haven. The project oriented the wood grain per panel, added modeled carpet loops, and added warm sunlight. [Oak veneer](https://polyhaven.com/a/white_oak_veneer) · [Carpet](https://polyhaven.com/a/dirty_carpet) · [Sky](https://polyhaven.com/a/kloofendal_overcast_puresky) · [Poly Haven CC0](https://polyhaven.com/license)
- **JIT-MPE** (Yoshiyuki Kobayashi / Frieve-A, MIT). `causal_pitch_weights.h` and `causal_onset_weights.h` use parameters from the upstream S-s3 model converted to C arrays. [Upstream model](https://github.com/Frieve-A/jit-mpe) · [MIT notice](native/third_party/jit_mpe/LICENSE)
- **Training data**. The attack, harmonic, and dyad weights use GuitarSet (Qingyang Xi, Rachel M. Bittner, Johan Pauwels, Xuzhou Ye, and Juan P. Bello). The palm-mute weights use Guitar-TECHS, AG-PT-set, and EG-IPT data. All four datasets are CC BY 4.0. [GuitarSet](https://zenodo.org/records/3371780) · [Guitar-TECHS](https://zenodo.org/records/14963133) · [AG-PT-set](https://zenodo.org/records/10159492) · [EG-IPT data](https://zenodo.org/records/15205644)
- **Recognition models** use trimmed, resampled and gain-adjusted clips. The slide landing model uses EG-IPT listed above. Additional [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) sources include [Guitar-TECHS](https://zenodo.org/records/14963133) (Hegel Pedroza et al.), [EGFxSet v1](https://zenodo.org/records/7044411) (Hegel Pedroza, Gerardo Meza, Iran R. Roman), [Isolated Guitar Chords](https://huggingface.co/datasets/severyn-k/isolated-guitar-chords) (severyn-k), [CGEffex](https://freesound.org/people/CGEffex/sounds/123034/), [digifishmusic](https://freesound.org/people/digifishmusic/sounds/41990/).

Third-party code ships with its original notices for [cJSON](native/third_party/cjson/LICENSE), [Airwindows Cabs](native/third_party/airwindows_cabs/LICENSE), [Freeverb tuning values](native/third_party/freeverb/LICENSE.txt), [libspecbleach](native/third_party/libspecbleach/LICENSE), [PFFFT](native/third_party/libspecbleach/thirdparty/pffft/LICENSE.txt), [TinySoundFont](tools/vendor/tiny_soundfont/LICENSE), and [TinyMidiLoader](tools/vendor/tiny_soundfont/LICENSE-ZLIB.txt). See also the project's [libspecbleach change notice](native/third_party/libspecbleach/GUGU-GROOVE-NOTICE.md) and the [alphaTab license](tools/guitar_pro/ALPHATAB-LICENSE.txt) for the dependency installed during setup.
