# Gugu Groove · 第三方许可与署名 / Third-party licenses and credits

[中文](#中文) · [English](#english)

## 中文

### 第三方素材及来源

- **Meta Steel Guitar**（Meta Platforms, Inc.，CC0 1.0）。`assets/audio/menu_strings/` 用六根弦各约 800 毫秒的空弦录音做提示音。[原始采样](https://github.com/facebookincubator/Meta-open-sound/blob/251c0be57d5d1b3242b91f53e0cde62ab1cb42d9/systems/instruments/meta-steel-guitar/README.md) · [CC0 文本](assets/audio/menu_strings/LICENSE-CC0.txt)
- **SONiVOX GM SoundFont**（Sonic Network Inc.，Apache-2.0）。伴奏音色库原样取自 alphaTab 1.8.4。[原版权声明](assets/audio/soundfonts/SONiVOX-LICENSE.txt) · [Apache-2.0 文本](assets/audio/soundfonts/APACHE-2.0.txt)
- **Bravura**（Steinberg Media Technologies GmbH，SIL OFL 1.1）。用于绘制乐谱符号。[字体来源](https://github.com/steinbergmedia/bravura) · [OFL 文本](assets/notation/Bravura-OFL.txt)
- **MuseJazz Text** (Torsten Hämmerle, Abraham Lee, SIL OFL 1.1). [OFL](assets/notation/MuseJazz-OFL.txt)
- **Lucide** 的[操作图标](assets/ui/actions/LICENSE.txt)和[曲库图标](assets/ui/library-icons-LICENSE.txt)按各文件中的 ISC、MIT 声明使用。[Software Mansion 搜索图标](assets/ui/search-magnifier-LICENSE.txt)采用 MIT。各链接包含来源和修改说明。
- **爵士酒吧成片**采用 Frank Heuver 的 *Guitar, Gibson ES-335 Studio*（CC BY 4.0）。项目调整了红色清漆和摆位。成片亦使用 Poly Haven 的幕布、木材、砖墙和椅子素材。其他已记录的布景来源包括 Innerscene 的钢琴、鼓组和桌灯，以及 Grab3D 的立式贝斯。[ES-335 原模型](https://sketchfab.com/3d-models/guitar-gibson-es-335-studio-5d5e8d3259bd46a6ae1a63c8d9497727) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [Poly Haven CC0](https://polyhaven.com/license)
- **天窗排练棚成片**使用 Poly Haven 的 *White Oak Veneer*（Jenelle van Heerden）、*Dirty Carpet*（Rohit Seervi）和 *Kloofendal Overcast (Pure Sky)*（Greg Zaal）。项目调整了板材木纹方向，给地毯铺加绒圈几何，并另加暖色日光。[木纹](https://polyhaven.com/a/white_oak_veneer) · [地毯](https://polyhaven.com/a/dirty_carpet) · [天光](https://polyhaven.com/a/kloofendal_overcast_puresky) · [Poly Haven CC0](https://polyhaven.com/license)

### 第三方数据集与录音

以下来源均采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。部分音频片段经过截取、重采样或增益调整。

- [GuitarSet](https://zenodo.org/records/3371780) — Qingyang Xi、Rachel M. Bittner、Johan Pauwels、Xuzhou Ye、Juan P. Bello。
- [Guitar-TECHS](https://zenodo.org/records/14963133) — Hegel Pedroza 等。
- [AG-PT-set](https://zenodo.org/records/10159492) 和 [EG-IPT](https://zenodo.org/records/15205644)。
- [EGFxSet v1](https://zenodo.org/records/7044411) (Hegel Pedroza, Gerardo Meza, Iran R. Roman)
- [Isolated Guitar Chords](https://huggingface.co/datasets/severyn-k/isolated-guitar-chords) (severyn-k)
- [CGEffex](https://freesound.org/people/CGEffex/sounds/123034/)
- [digifishmusic](https://freesound.org/people/digifishmusic/sounds/41990/).

### 曲谱与音频组件

- **alphaTab 1.8.4** 由 npm 安装，使用 [MPL-2.0](tools/guitar_pro/ALPHATAB-LICENSE.txt)。[安装脚本](tools/guitar_pro/prepare_alphatab.cjs)对曲谱解析和反复播放作本地修正。[内含组件声明](tools/guitar_pro/ALPHATAB-LICENSE.header.txt)
- **libspecbleach** 以可替换的动态库加载，使用 [LGPL-2.1-or-later](native/third_party/libspecbleach/LICENSE)。[修改及重建说明](native/third_party/libspecbleach/GUGU-GROOVE-NOTICE.md) · [PFFFT 许可](native/third_party/libspecbleach/thirdparty/pffft/LICENSE.txt)
- **其他随附组件**包括 [cJSON](native/third_party/cjson/LICENSE)、[Airwindows Cabs](native/third_party/airwindows_cabs/LICENSE)、[Freeverb 调音参数](native/third_party/freeverb/LICENSE.txt)、[TinySoundFont](tools/vendor/tiny_soundfont/LICENSE) 和 [TinyMidiLoader](tools/vendor/tiny_soundfont/LICENSE-ZLIB.txt)。

## English

### Third-party assets and sources

- **Meta Steel Guitar** (Meta Platforms, Inc., CC0 1.0). The six menu sounds under `assets/audio/menu_strings/` use approximately 800 ms of each recorded open string. [Original samples](https://github.com/facebookincubator/Meta-open-sound/blob/251c0be57d5d1b3242b91f53e0cde62ab1cb42d9/systems/instruments/meta-steel-guitar/README.md) · [CC0 text](assets/audio/menu_strings/LICENSE-CC0.txt)
- **SONiVOX GM SoundFont** (Sonic Network Inc., Apache-2.0). The accompaniment SoundFont comes from alphaTab 1.8.4, unchanged. [Original notice](assets/audio/soundfonts/SONiVOX-LICENSE.txt) · [Apache-2.0 text](assets/audio/soundfonts/APACHE-2.0.txt)
- **Bravura** (Steinberg Media Technologies GmbH, SIL OFL 1.1). Used for music notation. [Font source](https://github.com/steinbergmedia/bravura) · [OFL text](assets/notation/Bravura-OFL.txt)
- **MuseJazz Text** (Torsten Hämmerle, Abraham Lee, SIL OFL 1.1). [OFL](assets/notation/MuseJazz-OFL.txt)
- **Lucide** [action icons](assets/ui/actions/LICENSE.txt) and [library icons](assets/ui/library-icons-LICENSE.txt) retain their respective ISC and MIT notices. The [Software Mansion search icon](assets/ui/search-magnifier-LICENSE.txt) uses MIT. Each notice includes sources and modifications.
- **Jazz bar videos** use *Guitar, Gibson ES-335 Studio* by Frank Heuver (CC BY 4.0). The project adjusted its red lacquer finish and placement. The videos also use Poly Haven curtain, wood, brick, and chair assets. Other recorded set sources include the Innerscene piano, drum kit, and table lamp, and the Grab3D double bass. [Original ES-335 model](https://sketchfab.com/3d-models/guitar-gibson-es-335-studio-5d5e8d3259bd46a6ae1a63c8d9497727) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [Poly Haven CC0](https://polyhaven.com/license)
- **Skylight rehearsal studio videos** use *White Oak Veneer* (Jenelle van Heerden), *Dirty Carpet* (Rohit Seervi), and *Kloofendal Overcast (Pure Sky)* (Greg Zaal) from Poly Haven. The project oriented the wood grain per panel, added modeled carpet loops, and added warm sunlight. [Oak veneer](https://polyhaven.com/a/white_oak_veneer) · [Carpet](https://polyhaven.com/a/dirty_carpet) · [Sky](https://polyhaven.com/a/kloofendal_overcast_puresky) · [Poly Haven CC0](https://polyhaven.com/license)

### Third-party datasets and recordings

The following sources are licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Some audio clips were trimmed, resampled or adjusted for gain.

- [GuitarSet](https://zenodo.org/records/3371780) — Qingyang Xi, Rachel M. Bittner, Johan Pauwels, Xuzhou Ye and Juan P. Bello.
- [Guitar-TECHS](https://zenodo.org/records/14963133) — Hegel Pedroza et al.
- [AG-PT-set](https://zenodo.org/records/10159492) and [EG-IPT](https://zenodo.org/records/15205644).
- [EGFxSet v1](https://zenodo.org/records/7044411) (Hegel Pedroza, Gerardo Meza, Iran R. Roman)
- [Isolated Guitar Chords](https://huggingface.co/datasets/severyn-k/isolated-guitar-chords) (severyn-k)
- [CGEffex](https://freesound.org/people/CGEffex/sounds/123034/)
- [digifishmusic](https://freesound.org/people/digifishmusic/sounds/41990/).

### Score and audio components

- **alphaTab 1.8.4** is installed via npm under [MPL-2.0](tools/guitar_pro/ALPHATAB-LICENSE.txt). The [setup script](tools/guitar_pro/prepare_alphatab.cjs) applies local fixes to score parsing and repeat playback. [Integrated library notices](tools/guitar_pro/ALPHATAB-LICENSE.header.txt)
- **libspecbleach** is a replaceable shared library under [LGPL-2.1-or-later](native/third_party/libspecbleach/LICENSE). [Changes and rebuild notes](native/third_party/libspecbleach/GUGU-GROOVE-NOTICE.md) · [PFFFT license](native/third_party/libspecbleach/thirdparty/pffft/LICENSE.txt)
- **Other bundled components** include [cJSON](native/third_party/cjson/LICENSE), [Airwindows Cabs](native/third_party/airwindows_cabs/LICENSE), [Freeverb tuning values](native/third_party/freeverb/LICENSE.txt), [TinySoundFont](tools/vendor/tiny_soundfont/LICENSE), and [TinyMidiLoader](tools/vendor/tiny_soundfont/LICENSE-ZLIB.txt).
