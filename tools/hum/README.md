# 哼作 V0.2 · 两端契约（真相源）

本目录记录「声镜」App 设备端与桌面训练端（`D:\哼作`）之间必须保持一致的关键约定。
词表、token 语义、采样参数与解码规则一旦改动，必须**同步两端**，否则会表现为
「轨数不对 / 轨道号漂移 / 只出 1 条伴奏」等难查问题。

## 1. 两端文件对应关系

| 约定 | 设备端（`D:\录音`） | 桌面端（`D:\哼作`） |
| --- | --- | --- |
| 词表 / token 定义 | `lib/hum_model.dart` → `_buildVocabulary()` | `src/tokenizer.py` → `HumTokenizer` |
| 乐器 ID 列表 | `lib/hum_model.dart` → `instrumentIds`（77 项） | `src/tokenizer.py` → `INSTRUMENT_IDS` |
| 采样器 | `android/.../HumModel.kt` → `sampleNext()` | `scripts/sim_app_prompt.py` → `sample()` |
| Prompt 构建 | `lib/hum_model.dart` → `buildPromptIds()` | `scripts/sim_app_prompt.py` → `build_prompt()` |
| Token → 编曲解码 | `lib/hum_model.dart` → `arrangementFromTokens()` | `src/midi_utils.py` → `tokens_to_arrangement()` |
| 权重文件 | `android/app/src/main/assets/hum_v0.2_kv.onnx` | `checkpoints/hum_v0.2_finetune/hum_v0.2_kv_int8.onnx` |

## 2. 词表（479 token，两端一致）

构成（顺序即 ID，从 0 开始）：

| 段 | token | 数量 |
| --- | --- | --- |
| 特殊 | `<PAD> <BOS> <EOS> <SEP> <MELODY> <TRACKS> <BAR> <TRACK_END> <UNK>` | 9 |
| 曲风 | `<STYLE_pop/electronic/guofeng/jazz/orchestral/lofi>` | 6 |
| 情绪 | `<MOOD_bright/gentle/hype/melancholy>` | 4 |
| 速度 | `<BPM_40>` … `<BPM_220>` | 181 |
| 调性 | `<KEY_0_major>` … `<KEY_11_minor>`（大调先、小调后） | 24 |
| 乐器 | `<INST_*>`（77 项，见下） | 77 |
| 轨道 | `<TRACK_0>` … `<TRACK_4>` | 5 |
| 位置 | `<POS_0>` … `<POS_15>`（16 分音符网格） | 16 |
| 音高 | `<P_24>` … `<P_108>` | 85 |
| 时值 | `<D_1>` … `<D_64>`（步） | 64 |
| 力度 | `<V_1>` … `<V_8>` | 8 |
| **合计** | | **479** |

关键 ID：`<EOS>=2`、`<SEP>=3`、`<MELODY>=4`、`<TRACKS>=5`、`<BAR>=6`、`<TRACK_END>=7`。

## 3. 采样参数（两端一致）

`temperature=0.85 · topK=50 · topP=0.95 · seed=42`

采样算法两端已对齐：对 `logits/temperature` 做 top-K + top-P 截断，再在保留下来的
候选集合上做 softmax 后按概率抽取；`banIndex`（禁用 EOS 等）只影响候选集合。

> 注意：设备端 RNG 为 `java.util.Random`（48-bit LCG），桌面端为
> `np.random.default_rng`（PCG64）。两者**采样分布一致**，但随机数序列不同，
> 因此同一 prompt 两端逐 token 结果不可复现。这**不影响**「编配分布正确性」，
> 只影响「逐位可复现」。若未来需要严格可复现，需在 Kotlin 侧移植 PCG64。

## 4. 乐器 ID（77 项）

`piano, epiano, bass, synthLead, pad, pluck, strings, drums, piano_bright,
piano_soft, epiano_wurli, harpsichord, organ, pipe_organ, accordion, celesta,
music_box, glockenspiel, vibraphone, marimba, xylophone, strings_soft,
solo_violin, solo_viola, solo_cello, double_bass, pizzicato, harp, guitar_nylon,
guitar_steel, guitar_elec, guitar_dist, guitar_muted, ukulele, banjo, bass_finger,
bass_synth, flute, piccolo, clarinet, oboe, bassoon, sax_alt, sax_tenor, trumpet,
trombone, french_horn, tuba, harmonica, ocarina, dizi, xiao, shakuhachi, guzheng,
pipa, erhu, sitar, kalimba, steel_drum, koto, pan_flute, synth_supersaw,
synth_square, synth_tri, synth_sine, synth_fm_bell, synth_reese, synth_acid,
synth_choir, synth_arp, synth_brass, synth_glass, pad_warm, choir_aah, choir_ooh,
edrums, percussion`

## 5. Prompt 结构约定

```
<BOS> <STYLE_x> <MOOD_x> <BPM_n> <KEY_pc_mode>
<MELODY> <BAR> [<POS_i> <P_i> <D_i> <V_i> ...] <BAR> [...] <SEP>
<TRACKS> <TRACK_0> <INST_x> <TRACK_1> <INST_x> ...
<BAR> <TRACK_0> events... <TRACK_1> events... <BAR> ... <EOS>
```

- 旋律段固定补齐到 **16 个 `<BAR>`**（V0.2 训练分布），短旋律属于分布外，会导致模型提前 EOS 丢伴奏轨。
- 正文起始预填一个 `<BAR>`，把模型锚定到「写第 1 小节」，避免 2/3 件伴奏时轨号漂移。

## 6. 轨数兜底规则（设备端解码）

`arrangementFromTokens()` 解码后：
- 模型写多了轨道 → 合并回用户要求的条数；
- 模型写少了轨道（偶发只出 1 条）→ 用规则基线引擎（`HumComposerEngine.arrange`）
  按「乐器去重」补齐缺失声部，得到真正的多声部编配，而不是按音高拆轨凑数。

## 7. 权重文件

- 权重为 int8 量化 ONNX（约 59 MB），**不纳入 Git**（已在 `.gitignore` 忽略）。
- 设备端 `hum_v0.2_kv.onnx` 与桌面端 `hum_v0.2_kv_int8.onnx` 应为同一份权重导出的两份副本；
  重新训练 / 导出后需同步覆盖两端，否则两端生成结果会漂移。

## 8. 修改同步约定

改动以下任一内容时，必须**同时**检查并同步上表对应文件，并跑 `flutter test` 与桌面端
`_diag_app_prompt.py` 校验：

1. 乐器 ID 增删 → `hum_model.dart` + `tokenizer.py` + `composer_engine.dart`（乐器音色库）；
2. 词表结构变化 → 重新导出 ONNX 并同步权重；
3. 采样参数变化 → `HumModel.kt` + `sim_app_prompt.py`；
4. Prompt 结构变化 → `buildPromptIds()` + `build_prompt()`。
