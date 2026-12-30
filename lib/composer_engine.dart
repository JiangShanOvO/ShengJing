import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

const int kComposerRate = 48000;

/// 编曲内置乐器描述。
///
/// 除名称与音域外，[engine] 及包络/音色参数交给 `_renderTone` 的合成器族使用，
/// 这样可以用同一套可测试的合成框架覆盖尽可能多的真实乐器音色，而不必为每个
/// 乐器复制整段渲染循环。旧工程只持久化 [id]，新增乐器不会影响已有工程。
class ComposerInstrumentInfo {
  final String id;
  final String name;
  final String desc;
  final String category;
  final bool drum;
  final int baseMidi;
  final String engine;
  final double attack;
  final double release;
  final double sustain;
  final double decayTau;
  final double bright;
  final double detune;
  final double noise;
  final double drive;
  final double fmRatio;
  final double fmIndex;
  final double vibCents;
  final double vibRate;
  /// 滤波包络强度（0 = 用默认，按 [bright] 派生）：起音时截止频率从高往低收。
  final double filterEnv;
  /// 滤波器共振量 0–0.95（越大越"哇"、越有峰）。
  final double resonance;

  const ComposerInstrumentInfo(
    this.id,
    this.name,
    this.desc, {
    this.category = '常用',
    this.drum = false,
    this.baseMidi = 48,
    this.engine = 'piano',
    this.attack = 0.006,
    this.release = 0.12,
    this.sustain = 0.65,
    this.decayTau = 1.2,
    this.bright = 0.5,
    this.detune = 0.0,
    this.noise = 0.0,
    this.drive = 0.0,
    this.fmRatio = 2.0,
    this.fmIndex = 1.2,
    this.vibCents = 0.0,
    this.vibRate = 5.3,
    this.filterEnv = 0.0,
    this.resonance = 0.0,
  });
}

/// 乐器选择器里的分类顺序（与 [kComposerInstruments] 中的定义保持一致）。
const List<String> kComposerInstrumentCategories = ['常用', '键盘', '弦乐', '管乐', '民族', '合成器', '人声', '打击'];

/// 内置乐器库：旧版 8 种保留原 id/名称/默认描述，新增音色按类别分组。
/// 搜索支持中文名、描述、类别与英文关键词（写在 desc 中）。
const List<ComposerInstrumentInfo> kComposerInstruments = [
  // ── 常用（v0.0.10 以前已有的 8 种，id 不可改）────────────────────────────
  ComposerInstrumentInfo('piano', '钢琴', '明亮击弦 · 宽动态 grand piano', baseMidi: 48, engine: 'piano', attack: 0.004, release: 0.25, sustain: 0.18, decayTau: 1.5, bright: 0.55),
  ComposerInstrumentInfo('epiano', '电钢琴', 'FM 电钢 · 温暖 electric piano', baseMidi: 48, engine: 'epiano', attack: 0.008, release: 0.25, sustain: 0.45, decayTau: 1.7, bright: 0.55),
  ComposerInstrumentInfo('bass', '贝斯', '低沉拨弦 · 基频厚 bass', baseMidi: 36, engine: 'bass', attack: 0.006, release: 0.08, sustain: 0.72, decayTau: 0.55, bright: 0.5),
  ComposerInstrumentInfo('synthLead', '合成主音', '锯齿波 · 带颤音 synth lead', baseMidi: 60, engine: 'synthLead', attack: 0.006, release: 0.12, sustain: 0.65, decayTau: 1.2, bright: 0.6),
  ComposerInstrumentInfo('pad', '合成铺底', '慢起音 · 空气感 synth pad', baseMidi: 48, engine: 'pad', attack: 0.28, release: 0.55, sustain: 0.72, decayTau: 9.0, bright: 0.5, detune: 0.003),
  ComposerInstrumentInfo('pluck', '拨弦 Pluck', '短促颗粒 · 节奏型 pluck synth', baseMidi: 60, engine: 'pluck', attack: 0.003, release: 0.12, sustain: 0.04, decayTau: 0.26, bright: 0.55, noise: 0.15),
  ComposerInstrumentInfo('strings', '弦乐组', '合奏弦乐 · 慢起音 string ensemble', baseMidi: 48, engine: 'strings', attack: 0.12, release: 0.45, sustain: 0.75, decayTau: 6.0, bright: 0.5, detune: 0.003),
  ComposerInstrumentInfo('drums', '鼓组', '底鼓/军鼓/镲片 acoustic drum kit', drum: true, baseMidi: 36, engine: 'drum'),

  // ── 键盘 ───────────────────────────────────────────────────────────────
  ComposerInstrumentInfo('piano_bright', '明亮钢琴', '流行钢琴 · 泛音通透 bright piano', category: '键盘', baseMidi: 48, engine: 'piano', attack: 0.003, release: 0.22, sustain: 0.16, decayTau: 1.8, bright: 0.9),
  ComposerInstrumentInfo('piano_soft', '柔和钢琴', '抒情柔音 · 温暖毛毡 soft piano', category: '键盘', baseMidi: 48, engine: 'piano', attack: 0.008, release: 0.35, sustain: 0.22, decayTau: 1.9, bright: 0.25),
  ComposerInstrumentInfo('epiano_wurli', '簧片电钢', '簧片音头 · 复古 Wurlitzer', category: '键盘', baseMidi: 48, engine: 'fm', attack: 0.006, release: 0.22, sustain: 0.5, decayTau: 1.8, fmRatio: 1.0, fmIndex: 2.2, bright: 0.55, noise: 0.04),
  ComposerInstrumentInfo('harpsichord', '羽管键琴', '巴洛克拨弦 · 明亮 harpsichord', category: '键盘', baseMidi: 48, engine: 'pluck', attack: 0.002, release: 0.12, sustain: 0.08, decayTau: 0.9, bright: 0.88, noise: 0.06),
  ComposerInstrumentInfo('organ', '风琴', '拉杆风琴 · 稳态 organ', category: '键盘', baseMidi: 48, engine: 'organ', attack: 0.015, release: 0.1, sustain: 0.95, decayTau: 8.0, bright: 0.55),
  ComposerInstrumentInfo('pipe_organ', '管风琴', '教堂管风琴 · 宏大 pipe organ', category: '键盘', baseMidi: 48, engine: 'organ', attack: 0.12, release: 0.5, sustain: 0.92, decayTau: 10.0, bright: 0.78, detune: 0.003),
  ComposerInstrumentInfo('accordion', '手风琴', '呼吸簧片 · 法式 accordion', category: '键盘', baseMidi: 48, engine: 'reed', attack: 0.04, release: 0.18, sustain: 0.85, decayTau: 4.0, bright: 0.55, detune: 0.004, noise: 0.02),
  ComposerInstrumentInfo('celesta', '钢片琴', 'FM 金属片 · 晶莹 celesta', category: '键盘', baseMidi: 60, engine: 'fm', attack: 0.002, release: 0.3, sustain: 0.12, decayTau: 1.2, fmRatio: 3.0, fmIndex: 1.1, bright: 0.6),
  ComposerInstrumentInfo('music_box', '音乐盒', '八音盒 · 高频铃音 music box', category: '键盘', baseMidi: 72, engine: 'bell', attack: 0.001, release: 0.35, sustain: 0.05, decayTau: 1.3, bright: 0.9),
  ComposerInstrumentInfo('glockenspiel', '钟琴', '清亮金属 · 高音 glockenspiel', category: '键盘', baseMidi: 72, engine: 'bell', attack: 0.001, release: 0.4, sustain: 0.1, decayTau: 2.2, bright: 0.95),
  ComposerInstrumentInfo('vibraphone', '颤音琴', '柔金属片 · 长余音 vibraphone', category: '键盘', baseMidi: 60, engine: 'fm', attack: 0.003, release: 0.4, sustain: 0.25, decayTau: 2.6, fmRatio: 4.0, fmIndex: 0.7, bright: 0.5, vibCents: 6, vibRate: 5.5),
  ComposerInstrumentInfo('marimba', '马林巴', '木质打击 · 圆润 marimba', category: '键盘', baseMidi: 48, engine: 'mallet', attack: 0.002, release: 0.18, sustain: 0.08, decayTau: 0.9, bright: 0.35),
  ComposerInstrumentInfo('xylophone', '木琴', '硬木打击 · 清脆 xylophone', category: '键盘', baseMidi: 60, engine: 'mallet', attack: 0.001, release: 0.15, sustain: 0.04, decayTau: 0.55, bright: 0.8),

  // ── 弦乐 ───────────────────────────────────────────────────────────────
  ComposerInstrumentInfo('strings_soft', '弦乐铺底', '慢起音 · 电影感 string pad', category: '弦乐', baseMidi: 48, engine: 'strings', attack: 0.35, release: 0.8, sustain: 0.8, decayTau: 8.0, bright: 0.3, detune: 0.006),
  ComposerInstrumentInfo('solo_violin', '小提琴', '独奏 · 揉弦 solo violin', category: '弦乐', baseMidi: 60, engine: 'bowed', attack: 0.09, release: 0.2, sustain: 0.82, decayTau: 5.0, bright: 0.55, detune: 0.003, vibCents: 14, vibRate: 5.6),
  ComposerInstrumentInfo('solo_viola', '中提琴', '中音独奏 · 醇厚 viola', category: '弦乐', baseMidi: 48, engine: 'bowed', attack: 0.1, release: 0.22, sustain: 0.8, decayTau: 5.0, bright: 0.4, detune: 0.003, vibCents: 12, vibRate: 5.4),
  ComposerInstrumentInfo('solo_cello', '大提琴', '低音独奏 · 深情 cello', category: '弦乐', baseMidi: 36, engine: 'bowed', attack: 0.12, release: 0.25, sustain: 0.82, decayTau: 5.5, bright: 0.35, detune: 0.003, vibCents: 12, vibRate: 5.2),
  ComposerInstrumentInfo('double_bass', '低音提琴', '弓弦低音 · 厚重 double bass', category: '弦乐', baseMidi: 36, engine: 'bowed', attack: 0.14, release: 0.28, sustain: 0.75, decayTau: 4.0, bright: 0.22, detune: 0.002),
  ComposerInstrumentInfo('pizzicato', '拨弦弦乐', '短促拨弦 · 室内乐 pizzicato', category: '弦乐', baseMidi: 48, engine: 'ks', attack: 0.003, release: 0.15, sustain: 0.03, decayTau: 0.45, bright: 0.55, noise: 0.05),
  ComposerInstrumentInfo('harp', '竖琴', '大珠小珠 · 竖琴 harp', category: '弦乐', baseMidi: 48, engine: 'ks', attack: 0.002, release: 0.4, sustain: 0.12, decayTau: 1.8, bright: 0.5, noise: 0.02),
  ComposerInstrumentInfo('guitar_nylon', '古典吉他', '尼龙弦 · 温暖指弹 nylon guitar', category: '弦乐', baseMidi: 48, engine: 'ks', attack: 0.003, release: 0.18, sustain: 0.03, decayTau: 1.3, bright: 0.45, noise: 0.08),
  ComposerInstrumentInfo('guitar_steel', '民谣吉他', '钢弦 · 明亮扫弦 acoustic guitar', category: '弦乐', baseMidi: 48, engine: 'ks', attack: 0.002, release: 0.18, sustain: 0.03, decayTau: 1.5, bright: 0.78, noise: 0.12),
  ComposerInstrumentInfo('guitar_elec', '电吉他清音', '清音 · 带压缩 clean electric guitar', category: '弦乐', baseMidi: 48, engine: 'ks', attack: 0.003, release: 0.22, sustain: 0.06, decayTau: 1.7, bright: 0.65, drive: 0.18, noise: 0.04),
  ComposerInstrumentInfo('guitar_dist', '电吉他失真', '高增益失真 · 摇滚 distortion guitar', category: '弦乐', baseMidi: 48, engine: 'ks', attack: 0.002, release: 0.2, sustain: 0.2, decayTau: 3.0, bright: 0.85, drive: 0.85, noise: 0.05),
  ComposerInstrumentInfo('guitar_muted', '闷音吉他', '掌根闷音 · 短促 palm mute', category: '弦乐', baseMidi: 48, engine: 'ks', attack: 0.001, release: 0.06, sustain: 0.01, decayTau: 0.18, bright: 0.55, drive: 0.25, noise: 0.1),
  ComposerInstrumentInfo('ukulele', '尤克里里', '四弦小吉他 · 轻快 ukulele', category: '弦乐', baseMidi: 60, engine: 'ks', attack: 0.002, release: 0.12, sustain: 0.02, decayTau: 0.6, bright: 0.8, noise: 0.08),
  ComposerInstrumentInfo('banjo', '班卓琴', '清脆拨弦 · 乡村 banjo', category: '弦乐', baseMidi: 55, engine: 'ks', attack: 0.001, release: 0.12, sustain: 0.02, decayTau: 0.5, bright: 0.95, noise: 0.15),
  ComposerInstrumentInfo('bass_finger', '指弹贝斯', '指弹电贝斯 · 圆厚 finger bass', category: '弦乐', baseMidi: 36, engine: 'ks', attack: 0.004, release: 0.1, sustain: 0.18, decayTau: 0.9, bright: 0.32, drive: 0.1, noise: 0.05),
  ComposerInstrumentInfo('bass_synth', '合成贝斯', '锯齿合成 · 电子 synth bass', category: '弦乐', baseMidi: 36, engine: 'reese', attack: 0.004, release: 0.1, sustain: 0.8, decayTau: 1.5, bright: 0.5, detune: 0.006, drive: 0.2),

  // ── 管乐 ───────────────────────────────────────────────────────────────
  ComposerInstrumentInfo('flute', '长笛', '柔美木管 · 气声 flute', category: '管乐', baseMidi: 60, engine: 'wind', attack: 0.045, release: 0.14, sustain: 0.86, decayTau: 6.0, bright: 0.35, noise: 0.16),
  ComposerInstrumentInfo('piccolo', '短笛', '高音木管 · 明亮 piccolo', category: '管乐', baseMidi: 72, engine: 'wind', attack: 0.03, release: 0.12, sustain: 0.85, decayTau: 5.0, bright: 0.55, noise: 0.12),
  ComposerInstrumentInfo('clarinet', '单簧管', '奇数泛音 · 圆润 clarinet', category: '管乐', baseMidi: 60, engine: 'reed', attack: 0.04, release: 0.12, sustain: 0.86, decayTau: 6.0, bright: 0.35, noise: 0.03),
  ComposerInstrumentInfo('oboe', '双簧管', '鼻音簧片 · 穿透 oboe', category: '管乐', baseMidi: 60, engine: 'reed', attack: 0.025, release: 0.12, sustain: 0.82, decayTau: 5.0, bright: 0.7, noise: 0.03),
  ComposerInstrumentInfo('bassoon', '巴松', '低音簧片 · 幽默 bassoon', category: '管乐', baseMidi: 36, engine: 'reed', attack: 0.04, release: 0.16, sustain: 0.8, decayTau: 5.0, bright: 0.45, noise: 0.04),
  ComposerInstrumentInfo('sax_alt', '中音萨克斯', '中音萨克斯 · 流行 alto sax', category: '管乐', baseMidi: 55, engine: 'reed', attack: 0.025, release: 0.12, sustain: 0.82, decayTau: 4.5, bright: 0.62, noise: 0.08, vibCents: 6, vibRate: 5.2),
  ComposerInstrumentInfo('sax_tenor', '次中音萨克斯', '次中音 · 爵士 tenor sax', category: '管乐', baseMidi: 48, engine: 'reed', attack: 0.03, release: 0.14, sustain: 0.82, decayTau: 5.0, bright: 0.55, noise: 0.09, vibCents: 5, vibRate: 5.0),
  ComposerInstrumentInfo('trumpet', '小号', '铜管高音 · 嘹亮 trumpet', category: '管乐', baseMidi: 60, engine: 'brass', attack: 0.03, release: 0.12, sustain: 0.8, decayTau: 4.0, bright: 0.8),
  ComposerInstrumentInfo('trombone', '长号', '铜管中低音 · 饱满 trombone', category: '管乐', baseMidi: 48, engine: 'brass', attack: 0.035, release: 0.14, sustain: 0.82, decayTau: 4.5, bright: 0.6),
  ComposerInstrumentInfo('french_horn', '圆号', '温暖铜管 · 圆号 french horn', category: '管乐', baseMidi: 48, engine: 'brass', attack: 0.06, release: 0.2, sustain: 0.8, decayTau: 5.0, bright: 0.42, vibCents: 4, vibRate: 4.8),
  ComposerInstrumentInfo('tuba', '大号', '低音铜管 · 浑厚 tuba', category: '管乐', baseMidi: 36, engine: 'brass', attack: 0.05, release: 0.18, sustain: 0.82, decayTau: 4.0, bright: 0.3),
  ComposerInstrumentInfo('harmonica', '口琴', '簧片口琴 · 民谣 blues harmonica', category: '管乐', baseMidi: 60, engine: 'reed', attack: 0.015, release: 0.1, sustain: 0.78, decayTau: 2.5, bright: 0.72, noise: 0.06, detune: 0.005),
  ComposerInstrumentInfo('ocarina', '陶笛', '圆润陶笛 · 田园 ocarina', category: '管乐', baseMidi: 60, engine: 'wind', attack: 0.03, release: 0.15, sustain: 0.82, decayTau: 4.0, bright: 0.25, noise: 0.1),
  ComposerInstrumentInfo('dizi', '笛子', '竹笛 · 清亮中国笛 dizi', category: '管乐', baseMidi: 60, engine: 'wind', attack: 0.02, release: 0.1, sustain: 0.8, decayTau: 4.0, bright: 0.65, noise: 0.15, vibCents: 8, vibRate: 5.8),
  ComposerInstrumentInfo('xiao', '箫', '洞箫 · 低沉气声 xiao', category: '管乐', baseMidi: 48, engine: 'wind', attack: 0.06, release: 0.2, sustain: 0.82, decayTau: 5.0, bright: 0.28, noise: 0.22, vibCents: 4, vibRate: 4.6),
  ComposerInstrumentInfo('shakuhachi', '尺八', '竹制尺八 · 气声 shakuhachi', category: '管乐', baseMidi: 48, engine: 'wind', attack: 0.05, release: 0.18, sustain: 0.78, decayTau: 4.0, bright: 0.4, noise: 0.3, vibCents: 5, vibRate: 4.4),

  // ── 民族 / 世界 ────────────────────────────────────────────────────────
  ComposerInstrumentInfo('guzheng', '古筝', '古筝 · 明亮扫弦 guzheng', category: '民族', baseMidi: 48, engine: 'ks', attack: 0.002, release: 0.3, sustain: 0.04, decayTau: 1.3, bright: 0.82, noise: 0.1),
  ComposerInstrumentInfo('pipa', '琵琶', '琵琶 · 轮指弹拨 pipa', category: '民族', baseMidi: 60, engine: 'ks', attack: 0.002, release: 0.2, sustain: 0.03, decayTau: 0.7, bright: 0.88, noise: 0.14),
  ComposerInstrumentInfo('erhu', '二胡', '二胡 · 揉弦如歌 erhu', category: '民族', baseMidi: 55, engine: 'bowed', attack: 0.07, release: 0.2, sustain: 0.8, decayTau: 4.0, bright: 0.5, detune: 0.002, vibCents: 18, vibRate: 5.8),
  ComposerInstrumentInfo('sitar', '西塔琴', '印度西塔 · 共鸣 sitar', category: '民族', baseMidi: 48, engine: 'ks', attack: 0.002, release: 0.3, sustain: 0.05, decayTau: 1.4, bright: 0.9, noise: 0.18, drive: 0.25),
  ComposerInstrumentInfo('kalimba', '卡林巴', '拇指琴 · 清脆 kalimba', category: '民族', baseMidi: 60, engine: 'mallet', attack: 0.001, release: 0.25, sustain: 0.08, decayTau: 0.8, bright: 0.65),
  ComposerInstrumentInfo('steel_drum', '钢鼓', '加勒比钢鼓 · 明亮 steel drum', category: '民族', baseMidi: 60, engine: 'steel', attack: 0.002, release: 0.25, sustain: 0.2, decayTau: 1.0, bright: 0.7),
  ComposerInstrumentInfo('koto', '日本筝', '日本筝 · 拨弦 koto', category: '民族', baseMidi: 48, engine: 'ks', attack: 0.002, release: 0.25, sustain: 0.04, decayTau: 0.8, bright: 0.85, noise: 0.1),
  ComposerInstrumentInfo('pan_flute', '排箫', '排箫 · 空灵 pan flute', category: '民族', baseMidi: 60, engine: 'wind', attack: 0.05, release: 0.18, sustain: 0.8, decayTau: 4.0, bright: 0.3, noise: 0.24, vibCents: 4, vibRate: 4.8),

  // ── 合成器 ─────────────────────────────────────────────────────────────
  ComposerInstrumentInfo('synth_supersaw', '超级锯齿', '失谐锯齿 · Trance supersaw', category: '合成器', baseMidi: 48, engine: 'supersaw', attack: 0.01, release: 0.2, sustain: 0.85, decayTau: 2.0, bright: 0.7, detune: 0.012),
  ComposerInstrumentInfo('synth_square', '方波主音', '8-bit 方波 · 游戏主音 square lead', category: '合成器', baseMidi: 60, engine: 'square', attack: 0.004, release: 0.1, sustain: 0.75, decayTau: 1.5, bright: 0.5),
  ComposerInstrumentInfo('synth_tri', '三角波主音', '柔和三角波 · 温暖主音 triangle lead', category: '合成器', baseMidi: 60, engine: 'tri', attack: 0.01, release: 0.15, sustain: 0.8, decayTau: 2.0, bright: 0.45),
  ComposerInstrumentInfo('synth_sine', '正弦主音', '纯净正弦 · 柔和 lead', category: '合成器', baseMidi: 60, engine: 'sine', attack: 0.01, release: 0.2, sustain: 0.8, decayTau: 3.0, bright: 0.5),
  ComposerInstrumentInfo('synth_fm_bell', 'FM 铃音', 'FM 金属铃 · 数字 bell', category: '合成器', baseMidi: 60, engine: 'fm', attack: 0.002, release: 0.4, sustain: 0.15, decayTau: 1.6, fmRatio: 3.5, fmIndex: 2.4, bright: 0.7),
  ComposerInstrumentInfo('synth_reese', 'Reese 低音', '失谐锯齿低音 · DnB Reese bass', category: '合成器', baseMidi: 36, engine: 'reese', attack: 0.01, release: 0.15, sustain: 0.85, decayTau: 2.0, bright: 0.5, detune: 0.012, drive: 0.3),
  ComposerInstrumentInfo('synth_acid', 'Acid 低音', '共振酸味 · 303 acid bass', category: '合成器', baseMidi: 36, engine: 'acid', attack: 0.003, release: 0.06, sustain: 0.45, decayTau: 0.35, bright: 0.8, drive: 0.55),
  ComposerInstrumentInfo('synth_choir', '合成合唱', '合成人声铺底 · synth choir', category: '合成器', baseMidi: 48, engine: 'vocal', attack: 0.25, release: 0.6, sustain: 0.85, decayTau: 6.0, bright: 0.6, detune: 0.004, noise: 0.02),
  ComposerInstrumentInfo('synth_arp', '合成琶音', '短促颗粒 · arp pluck', category: '合成器', baseMidi: 60, engine: 'saw', attack: 0.002, release: 0.1, sustain: 0.15, decayTau: 0.3, bright: 0.7),
  ComposerInstrumentInfo('synth_brass', '合成铜管', '模拟铜管 · synth brass', category: '合成器', baseMidi: 48, engine: 'saw', attack: 0.03, release: 0.15, sustain: 0.8, decayTau: 2.0, bright: 0.72, detune: 0.004),
  ComposerInstrumentInfo('synth_glass', '玻璃音色', '玻璃质感 · 空灵 glass', category: '合成器', baseMidi: 60, engine: 'glass', attack: 0.005, release: 0.5, sustain: 0.2, decayTau: 2.2, bright: 0.8),
  ComposerInstrumentInfo('pad_warm', '温暖铺底', '温暖模拟垫 · warm analog pad', category: '合成器', baseMidi: 48, engine: 'pad', attack: 0.4, release: 0.8, sustain: 0.8, decayTau: 9.0, bright: 0.35, detune: 0.008),

  // ── 人声 ───────────────────────────────────────────────────────────────
  ComposerInstrumentInfo('choir_aah', '合唱 Aah', '人声合唱 · 元音 Ah choir aah', category: '人声', baseMidi: 48, engine: 'vocal', attack: 0.18, release: 0.5, sustain: 0.85, decayTau: 7.0, bright: 0.85, detune: 0.004, noise: 0.025, vibCents: 6, vibRate: 5.0),
  ComposerInstrumentInfo('choir_ooh', '合唱 Ooh', '人声合唱 · 元音 Oo choir ooh', category: '人声', baseMidi: 48, engine: 'vocal', attack: 0.2, release: 0.5, sustain: 0.85, decayTau: 7.0, bright: 0.25, detune: 0.004, noise: 0.02, vibCents: 5, vibRate: 4.8),

  // ── 打击乐 ─────────────────────────────────────────────────────────────
  ComposerInstrumentInfo('edrums', '电子鼓组', '808/909 · 合成鼓机 electronic drums', category: '打击', drum: true, baseMidi: 36, engine: 'drum'),
  ComposerInstrumentInfo('percussion', '打击乐组', '手鼓/沙锤/木鱼 · percussion', category: '打击', drum: true, baseMidi: 36, engine: 'drum'),
];

class ComposerDrumInfo {
  final int pitch;
  final String name;
  const ComposerDrumInfo(this.pitch, this.name);
}

const List<ComposerDrumInfo> kComposerDrums = [
  ComposerDrumInfo(36, '底鼓'),
  ComposerDrumInfo(38, '军鼓'),
  ComposerDrumInfo(42, '闭镲'),
  ComposerDrumInfo(46, '开镲'),
  ComposerDrumInfo(39, '拍手'),
  ComposerDrumInfo(45, '低通鼓'),
  ComposerDrumInfo(47, '中通鼓'),
  ComposerDrumInfo(50, '高通鼓'),
  ComposerDrumInfo(49, '吊镲'),
  ComposerDrumInfo(37, '边击'),
];

/// 电子鼓机（808/909）在卷帘中的鼓件名，音高值与 [kComposerDrums] 一致。
const List<ComposerDrumInfo> kComposerEDrums = [
  ComposerDrumInfo(36, '底鼓'),
  ComposerDrumInfo(38, '军鼓'),
  ComposerDrumInfo(42, '闭镲'),
  ComposerDrumInfo(46, '开镲'),
  ComposerDrumInfo(39, '拍手'),
  ComposerDrumInfo(45, '低通鼓'),
  ComposerDrumInfo(47, '中通鼓'),
  ComposerDrumInfo(50, '高通鼓'),
  ComposerDrumInfo(49, '吊镲'),
  ComposerDrumInfo(37, '边击'),
];

/// 打击乐组在卷帘中的鼓件名，音高值与 [kComposerDrums] 一致。
const List<ComposerDrumInfo> kComposerPercussion = [
  ComposerDrumInfo(36, '低音康加'),
  ComposerDrumInfo(38, '高音康加'),
  ComposerDrumInfo(42, '沙锤'),
  ComposerDrumInfo(46, '铃鼓'),
  ComposerDrumInfo(39, '响板'),
  ComposerDrumInfo(45, '低邦戈'),
  ComposerDrumInfo(47, '中邦戈'),
  ComposerDrumInfo(50, '高邦戈'),
  ComposerDrumInfo(49, '碰铃'),
  ComposerDrumInfo(37, '木鱼'),
];

/// 根据鼓组音色 id 返回对应的卷帘鼓件列表。
List<ComposerDrumInfo> composerDrumsFor(String instrumentId) {
  if (instrumentId == 'edrums') return kComposerEDrums;
  if (instrumentId == 'percussion') return kComposerPercussion;
  return kComposerDrums;
}

ComposerInstrumentInfo composerInstrumentOf(String id) =>
    kComposerInstruments.firstWhere((i) => i.id == id, orElse: () => kComposerInstruments.first);

/// 乐器搜索：中文名、描述、类别与英文关键词（id/desc）均可匹配。
List<ComposerInstrumentInfo> searchComposerInstruments(String query, {String category = '全部'}) {
  final q = query.trim().toLowerCase();
  return kComposerInstruments.where((i) {
    if (category != '全部' && i.category != category) return false;
    if (q.isEmpty) return true;
    final hay = '${i.name} ${i.desc} ${i.category} ${i.id}'.toLowerCase();
    return hay.contains(q);
  }).toList(growable: false);
}

Map<String, dynamic> newComposerTrack(String instrumentId, int index) {
  final info = composerInstrumentOf(instrumentId);
  return <String, dynamic>{
    'id': 't${DateTime.now().microsecondsSinceEpoch}_$index',
    'name': '${info.name} ${index + 1}',
    'instrument': info.id,
    'gain': 0.85,
    'pan': 0.0,
    'mute': false,
    'solo': false,
    'notes': <Map<String, dynamic>>[],
  };
}

Map<String, dynamic> defaultComposerProject() {
  final t = newComposerTrack('piano', 0);
  final notes = <Map<String, dynamic>>[];
  notes.addAll(<Map<String, dynamic>>[
    <String, dynamic>{'start': 0.0, 'dur': 2.0, 'pitch': 60, 'vel': 0.85},
    <String, dynamic>{'start': 2.0, 'dur': 1.0, 'pitch': 64, 'vel': 0.8},
    <String, dynamic>{'start': 3.0, 'dur': 1.0, 'pitch': 67, 'vel': 0.8},
    <String, dynamic>{'start': 4.0, 'dur': 2.0, 'pitch': 65, 'vel': 0.85},
    <String, dynamic>{'start': 6.0, 'dur': 1.0, 'pitch': 64, 'vel': 0.8},
    <String, dynamic>{'start': 7.0, 'dur': 1.0, 'pitch': 62, 'vel': 0.8},
  ]);
  t['notes'] = notes;
  return <String, dynamic>{
    'version': 1,
    'name': '未命名编曲',
    'bpm': 100.0,
    'steps': 32, // 每列 0.5 拍 → 32 列 = 16 拍 = 4 小节
    'masterGain': 0.9,
    'tracks': [t],
  };
}

double composerDurationSec(Map<String, dynamic> project) {
  final bpm = ((project['bpm'] as num?)?.toDouble() ?? 100.0).clamp(30.0, 300.0);
  final steps = ((project['steps'] as num?)?.toInt() ?? 32).clamp(8, 512);
  final beats = steps * 0.5;
  return beats * 60.0 / bpm;
}

/// 合成工程为立体声 16-bit WAV 字节；[soloTrackId] 非空时仅渲染该轨（用于分轨导出）。
Future<Uint8List> renderComposerWav(Map<String, dynamic> project, {String? onlyTrackId, bool tail = true}) {
  // 用独立 isolate 合成，避免阻塞界面动画与滚动。
  return Isolate.run(() => _renderWavSync(project, onlyTrackId: onlyTrackId, tail: tail));
}

Uint8List _renderWavSync(Map<String, dynamic> project, {String? onlyTrackId, bool tail = true}) {
  final bpm = ((project['bpm'] as num?)?.toDouble() ?? 100.0).clamp(30.0, 300.0);
  final steps = ((project['steps'] as num?)?.toInt() ?? 32).clamp(8, 512);
  final beats = steps * 0.5;
  final baseDur = beats * 60.0 / bpm;
  final masterGain = ((project['masterGain'] as num?)?.toDouble() ?? 0.9).clamp(0.0, 1.5);
  final tailSec = tail ? 1.4 : 0.15;
  final total = ((baseDur + tailSec) * kComposerRate).ceil();
  final mixL = Float32List(total);
  final mixR = Float32List(total);
  final tracks = <Map<String, dynamic>>[];
  final rawTracks = project['tracks'];
  if (rawTracks is List) {
    for (final t in rawTracks) {
      if (t is Map) tracks.add(Map<String, dynamic>.from(t));
    }
  }
  final anySolo = tracks.any((t) => t['solo'] == true);
  for (final t in tracks) {
    final tid = t['id']?.toString() ?? '';
    if (onlyTrackId != null && onlyTrackId.isNotEmpty && tid != onlyTrackId) continue;
    if (onlyTrackId == null && anySolo && t['solo'] != true) continue;
    if (t['mute'] == true && onlyTrackId == null) continue;
    final inst = t['instrument']?.toString() ?? 'piano';
    final info = composerInstrumentOf(inst);
    final isDrum = info.drum;
    final gain = ((t['gain'] as num?)?.toDouble() ?? 0.85).clamp(0.0, 2.0);
    final pan = ((t['pan'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0);
    final angle = (pan + 1.0) * math.pi / 4.0;
    final panL = math.cos(angle) * gain;
    final panR = math.sin(angle) * gain;
    final notes = t['notes'];
    if (notes is! List) continue;
    final order = <Map>[];
    for (final raw in notes) {
      if (raw is Map) order.add(raw);
    }
    order.sort((a, b) {
      final sa = (a['start'] as num?)?.toDouble() ?? 0.0;
      final sb = (b['start'] as num?)?.toDouble() ?? 0.0;
      return sa.compareTo(sb);
    });
    for (var idx = 0; idx < order.length; idx++) {
      final raw = order[idx];
      final startBeat = (raw['start'] as num?)?.toDouble() ?? 0.0;
      final durBeat = ((raw['dur'] as num?)?.toDouble() ?? 1.0).clamp(0.05, 28.0);
      final pitch = (raw['pitch'] as num?)?.toInt() ?? 60;
      final vel = ((raw['vel'] as num?)?.toDouble() ?? 0.85).clamp(0.05, 1.0);
      final startSec = startBeat * 60.0 / bpm;
      final durSec = durBeat * 60.0 / bpm;
      final s0 = (startSec * kComposerRate).round();
      if (s0 >= total) continue;
      if (isDrum) {
        _renderDrum(mixL, mixR, total, s0, pitch, vel, panL, panR, kit: info.id);
      } else {
        // 滑音参考音：同轨中最近的、与当前音符起点相邻（间隔 ≤ 0.25 拍）的上一音符
        int? prevPitch;
        for (var j = idx - 1; j >= 0; j--) {
          final pj = order[j];
          final ps = (pj['start'] as num?)?.toDouble() ?? 0.0;
          final pd = (pj['dur'] as num?)?.toDouble() ?? 0.5;
          if (ps < startBeat - 1e-6 && ps + pd >= startBeat - 0.25) {
            prevPitch = (pj['pitch'] as num?)?.toInt() ?? 60;
            break;
          }
        }
        final vibCents = ((raw['vib'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 80.0);
        final vibRate = ((raw['vibRate'] as num?)?.toDouble() ?? 5.5).clamp(3.5, 8.5);
        final glideMs = ((raw['glide'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 400.0);
        _renderTone(mixL, mixR, total, s0, durSec, pitch, vel, info, panL, panR, prevPitch: prevPitch, vibCents: vibCents, vibRate: vibRate, glideMs: glideMs);
      }
    }
  }
  // 轻微空间感：短延迟反馈（仅湿声叠加，不干声）；用环形延迟线避免为长曲再分配两条整段缓冲。
  final wet = 0.10;
  final d1 = (0.083 * kComposerRate).round();
  final d2 = (0.127 * kComposerRate).round();
  final ringL = Float32List(d2 + 1);
  final ringR = Float32List(d2 + 1);
  final mask = d2; // d2+1 不是 2 的幂，用取模回绕
  for (var i = 0; i < total; i++) {
    final l = mixL[i];
    final r = mixR[i];
    final wi = i % (mask + 1);
    final ri1 = (i - d1) % (mask + 1);
    final ri2 = (i - d2) % (mask + 1);
    if (i >= d2) {
      mixL[i] += ringR[ri1] * wet;
      mixR[i] += ringL[ri2] * wet * 0.8;
    }
    ringL[wi] = l;
    ringR[wi] = r;
  }
  // 峰值归一/软限幅
  var peak = 1e-9;
  for (var i = 0; i < total; i++) {
    final a = mixL[i].abs();
    final b = mixR[i].abs();
    if (a > peak) peak = a;
    if (b > peak) peak = b;
  }
  var norm = masterGain;
  if (peak * norm > 0.96) norm = 0.96 / peak;
  final out = ByteData(44 + total * 4);
  _writeWavHeader(out, 44 + total * 4, total);
  var off = 44;
  for (var i = 0; i < total; i++) {
    final l = (mixL[i] * norm * 32767.0).clamp(-32768.0, 32767.0).round();
    final r = (mixR[i] * norm * 32767.0).clamp(-32768.0, 32767.0).round();
    out.setInt16(off, l, Endian.little);
    out.setInt16(off + 2, r, Endian.little);
    off += 4;
  }
  return out.buffer.asUint8List();
}

void _writeWavHeader(ByteData d, int totalBytes, int frames) {
  void str(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      d.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  d.setUint32(4, totalBytes - 8, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little);
  d.setUint16(22, 2, Endian.little);
  d.setUint32(24, kComposerRate, Endian.little);
  d.setUint32(28, kComposerRate * 4, Endian.little);
  d.setUint16(32, 4, Endian.little);
  d.setUint16(34, 16, Endian.little);
  str(36, 'data');
  d.setUint32(40, frames * 4, Endian.little);
}

double _saw(double x) {
  final f = (x / (2.0 * math.pi)) % 1.0;
  return 2.0 * f - 1.0;
}

double _square(double x) => ((x / (2.0 * math.pi)) % 1.0) < 0.5 ? 1.0 : -1.0;

double _tri(double x) {
  final f = (x / (2.0 * math.pi)) % 1.0;
  return 1.0 - 4.0 * (f - 0.5).abs();
}

/// 轻量 tanh 近似（Padé），用于失真/过载音色的软削波。
double _softClip(double x) {
  if (x <= -3.0) return -1.0;
  if (x >= 3.0) return 1.0;
  final x2 = x * x;
  return x * (27.0 + x2) / (27.0 + 9.0 * x2);
}

/// 单音合成：支持力度（vel）、颤音（vib/vibRate）、滑音（glideMs）、
/// 以及由 [ComposerInstrumentInfo] 参数驱动的多种合成器族。
void _renderTone(Float32List mixL, Float32List mixR, int total, int s0, double durSec, int pitch, double vel, ComposerInstrumentInfo info, double panL, double panR, {int? prevPitch, double vibCents = 0.0, double vibRate = 5.5, double glideMs = 0.0}) {
  const twoPi = 2.0 * math.pi;
  final inst = info.engine;
  final freq = 440.0 * math.pow(2.0, (pitch - 69) / 12.0).toDouble();
  final attack = math.max(0.0005, info.attack);
  final release = math.max(0.005, info.release);
  final sustain = info.sustain.clamp(0.0, 1.0);
  final decayTau = math.max(0.02, info.decayTau);
  final durSamples = (durSec * kComposerRate).round();
  final relSamples = (release * kComposerRate).round();
  final n = math.min(total - s0, durSamples + relSamples);
  if (n <= 0) return;
  final glideSec = glideMs / 1000.0;
  final glideSemis = (prevPitch != null && prevPitch != pitch) ? (prevPitch - pitch).toDouble() : 0.0;
  final vibSemis = vibCents / 100.0; // 音分 → 半音：100 音分 = 1 半音
  final autoVibSemis = info.vibCents / 100.0;
  var phaseAcc = 0.0;
  var noiseState = (pitch * 7919 + s0 * 104729 + 12345) & 0x7fffffff;
  var breath = 0.0;
  final br = info.bright.clamp(0.0, 1.0);
  final det = info.detune;

  // ── 滤波包络（SVF 低通扫频）：起音截止高、随后衰减到闭合值，共振来自 info.resonance ──
  const filterEngines = <String>{
    'piano', 'epiano', 'bass', 'strings', 'bowed', 'brass', 'reed', 'wind', 'pluck', 'ks',
    'fm', 'organ', 'bell', 'mallet', 'vocal', 'glass', 'steel',
  };
  final useFilter = info.filterEnv > 0.0 || filterEngines.contains(inst);
  final feAmt = info.filterEnv > 0.0 ? info.filterEnv.clamp(0.0, 1.0) : 0.55;
  final fcClosed = 180.0 + 1200.0 * br;
  final fcOpen = fcClosed + 5200.0 * br * feAmt;
  final svfK = math.max(0.22, 2.0 - 1.7 * info.resonance.clamp(0.0, 0.95));
  var svfLow = 0.0;
  var svfBand = 0.0;
  var svfF = 0.0;

  // ── Karplus-Strong 拨弦：延迟线 = 周期，内含低通平均 + 衰减；激励为一小段噪声 ──
  Float32List? ksBuf;
  var ksIdx = 0;
  var ksN = 0;
  var ksDecay = 0.0;
  var ksDamp = 0.5;
  if (inst == 'ks') {
    ksN = math.max(2, (kComposerRate / math.max(20.0, freq)).round());
    ksBuf = Float32List(ksN);
    var st = (pitch * 2654435761 + s0 * 40503 + 17) & 0x7fffffff;
    var prev = 0.0;
    final cut = 0.18 + 0.72 * br; // 激励噪声的低通系数：越亮越多高频
    for (var i = 0; i < ksN; i++) {
      st = (st * 1103515245 + 12345) & 0x7fffffff;
      final nz = st / 0x3fffffff - 1.0;
      prev = prev + cut * (nz - prev);
      ksBuf[i] = prev;
    }
    ksDamp = 0.22 + 0.34 * (1.0 - br); // 低通平均比例：越暗平均越重
    ksDecay = math.exp(-1.0 / math.max(0.03, decayTau * 1.35 * freq));
    // 让衰减落在 0–1 安全区
    if (ksDecay > 0.9995) ksDecay = 0.9995;
  }

  // 人声/合唱：按当前音高的谐波频率预先算好共振峰权重（aah / ooh 两种元音）。
  List<double>? vocalWeights;
  if (inst == 'vocal') {
    final aah = br >= 0.55;
    final centers = aah ? const [700.0, 1220.0, 2600.0] : const [350.0, 750.0, 2400.0];
    final gains = aah ? const [1.0, 0.62, 0.30] : const [1.0, 0.46, 0.12];
    final bw = aah ? 130.0 : 90.0;
    vocalWeights = List<double>.filled(16, 0.0);
    var sum = 0.0;
    for (var k = 1; k <= 15; k++) {
      final fk = freq * k;
      if (fk > 6500.0) break;
      var w = 0.06 / k;
      for (var j = 0; j < 3; j++) {
        final d = (fk - centers[j]) / bw;
        w += gains[j] * math.exp(-d * d) / math.pow(k, 0.35);
      }
      vocalWeights[k] = w;
      sum += w;
    }
    if (sum > 1e-6) {
      for (var k = 1; k <= 15; k++) {
        vocalWeights[k] = vocalWeights[k] / sum;
      }
    }
  }

  for (var i = 0; i < n; i++) {
    final t = i / kComposerRate;
    double env;
    if (t < attack) {
      env = t / attack;
    } else if (i < durSamples) {
      env = sustain + (1.0 - sustain) * math.exp(-(t - attack) / decayTau);
    } else {
      final relPos = (i - durSamples) / math.max(1, relSamples);
      final before = sustain + (1.0 - sustain) * math.exp(-(math.max(attack, durSec) - attack) / decayTau);
      env = before * (1.0 - relPos).clamp(0.0, 1.0);
      env = env * env;
    }
    // 滑音：起音阶段从上一音符音高平滑滑入当前音高（smoothstep，无相位跳变）
    var semis = 0.0;
    if (glideSemis != 0.0 && glideSec > 1e-4) {
      final u = (t / glideSec).clamp(0.0, 1.0);
      final sm = u * u * (3.0 - 2.0 * u);
      semis += glideSemis * (1.0 - sm);
    }
    // 用户颤音：深度（音分）+ 速率（Hz），前 0.12s 渐入
    if (vibSemis > 0.0) {
      final ramp = (t / 0.12).clamp(0.0, 1.0);
      semis += vibSemis * ramp * math.sin(twoPi * vibRate * t);
    }
    // 乐器自带揉弦（独奏弦乐/管乐/合唱等）
    if (autoVibSemis > 0.0) {
      final ramp = (t / 0.18).clamp(0.0, 1.0);
      semis += autoVibSemis * ramp * math.sin(twoPi * info.vibRate * t);
    }
    final freqNow = semis == 0.0 ? freq : freq * math.pow(2.0, semis / 12.0).toDouble();
    phaseAcc += twoPi * freqNow / kComposerRate;
    final ph = phaseAcc;
    final phMain = phaseAcc;
    noiseState = (noiseState * 1103515245 + 12345) & 0x7fffffff;
    final nz = (noiseState / 0x3fffffff - 1.0);
    double s;
    switch (inst) {
      case 'piano':
        s = math.sin(ph) * 0.62 +
            math.sin(ph * 2.002) * 0.24 * math.exp(-t * (2.2 - 1.0 * br)) +
            math.sin(ph * 3.01) * 0.10 * math.exp(-t * (4.0 - 1.8 * br)) +
            math.sin(ph * 4.02) * 0.07 * br * math.exp(-t * 5.5) +
            math.sin(ph * 5.03) * 0.04 * br * math.exp(-t * 7.0);
        break;
      case 'epiano':
        // 简单 FM：载波 sin(ph + I*sin(2ph))
        s = math.sin(ph + 1.35 * math.exp(-t * 2.8) * math.sin(ph * 2.0)) * 0.78 + math.sin(ph * 3.0) * 0.08 * math.exp(-t * 5.0);
        break;
      case 'bass':
        s = math.sin(ph) * 0.72 + math.sin(ph * 2.0) * 0.22 + math.sin(ph * 3.0) * 0.08;
        break;
      case 'synthLead':
        s = _saw(phMain) * 0.45 + math.sin(ph) * 0.3;
        break;
      case 'pad': {
        final saw = _saw(phMain * (1.0 - math.max(0.001, det)));
        final saw2 = _saw(phMain * (1.0 + math.max(0.002, det)) + 1.2);
        s = math.sin(ph) * 0.55 + (saw + saw2) * 0.16;
        break;
      }
      case 'pluck': {
        // 通用弹拨/拨弦族：谐波叠加 + 逐谐波衰减 + 拨片噪声
        var acc = 0.0;
        final hExp = 1.45 - 0.75 * br;
        final tau = math.max(0.05, decayTau);
        for (var k = 1; k <= 7; k++) {
          final amp = math.pow(k.toDouble(), -hExp).toDouble();
          final dec = math.exp(-t * (1.2 + 0.85 * k) / tau);
          acc += math.sin(ph * k) * amp * dec;
        }
        s = acc * 0.58 + nz * info.noise * math.exp(-t * 120.0);
        break;
      }
      case 'strings': {
        final saw = _saw(phMain * (1.0 - math.max(0.001, det)));
        final saw2 = _saw(phMain * (1.0 + math.max(0.002, det)) + 1.9);
        s = (saw + saw2) * 0.2 + math.sin(ph) * 0.42 + math.sin(ph * 2.0) * 0.12;
        break;
      }
      case 'bowed': {
        final saw = _saw(phMain * (1.0 - math.max(0.0005, det)));
        final saw2 = _saw(phMain * (1.0 + math.max(0.0005, det)) + 1.1);
        s = (saw + saw2) * (0.13 + 0.12 * br) + math.sin(ph) * (0.50 - 0.15 * br) + math.sin(ph * 2.0) * (0.10 + 0.12 * br) + math.sin(ph * 3.0) * (0.05 + 0.09 * br);
        break;
      }
      case 'brass': {
        final open = br * (0.55 + 0.45 * (1.0 - math.exp(-t / 0.06)));
        s = math.sin(ph) * 0.55 + math.sin(ph * 2.0) * 0.28 * open + math.sin(ph * 3.0) * 0.20 * open + math.sin(ph * 4.0) * 0.12 * open + math.sin(ph * 5.0) * 0.08 * open + _saw(ph) * 0.12 * open;
        break;
      }
      case 'reed': {
        s = math.sin(ph) * 0.55 +
            math.sin(ph * 2.0) * (0.06 + 0.20 * br) +
            math.sin(ph * 3.0) * (0.30 + 0.20 * br) +
            math.sin(ph * 4.0) * (0.03 + 0.08 * br) +
            math.sin(ph * 5.0) * (0.14 + 0.12 * br) +
            math.sin(ph * 6.0) * (0.02 + 0.04 * br) +
            math.sin(ph * 7.0) * 0.08 * br;
        s += nz * info.noise * 0.35;
        break;
      }
      case 'wind': {
        breath = breath * 0.86 + nz * 0.14;
        final breathAmt = info.noise * (0.55 + 0.45 * math.exp(-t * 8.0));
        s = math.sin(ph) * 0.62 + math.sin(ph * 2.0) * 0.18 * br + math.sin(ph * 3.0) * 0.08 * br + breath * breathAmt * 0.5;
        break;
      }
      case 'organ': {
        final d = 1.0 + math.max(0.0, det);
        s = math.sin(ph) * 0.46 +
            math.sin(ph * 2.0) * 0.26 * (0.3 + br) +
            math.sin(ph * 3.0) * 0.18 * (0.2 + br) +
            math.sin(ph * 4.0) * 0.11 * br +
            math.sin(ph * 5.0) * 0.08 * br +
            math.sin(ph * 6.0) * 0.05 * br +
            math.sin(ph * d) * 0.14 +
            math.sin(ph * d * 2.0 + 0.7) * 0.12;
        break;
      }
      case 'fm': {
        final idx = info.fmIndex * (0.35 + 0.65 * math.exp(-t / 0.35));
        s = math.sin(ph + idx * math.sin(ph * info.fmRatio)) * 0.72 + math.sin(ph) * 0.12;
        break;
      }
      case 'bell': {
        s = math.sin(ph) * 0.52 +
            math.sin(ph * 2.76) * 0.24 * math.exp(-t * 2.4) +
            math.sin(ph * 5.40) * 0.14 * (0.4 + 0.6 * br) * math.exp(-t * 4.2) +
            math.sin(ph * 8.93) * 0.08 * br * math.exp(-t * 6.5);
        break;
      }
      case 'mallet': {
        s = math.sin(ph) * 0.72 +
            math.sin(ph * 4.0) * 0.24 * (0.3 + br) * math.exp(-t * 18.0) +
            math.sin(ph * 10.0) * 0.10 * br * math.exp(-t * 40.0);
        break;
      }
      case 'steel': {
        s = math.sin(ph + 0.9 * math.exp(-t * 5.0) * math.sin(ph * 2.0)) * 0.70 +
            math.sin(ph * 4.0) * 0.14 * br * math.exp(-t * 4.0) +
            nz * 0.05 * math.exp(-t * 60.0);
        break;
      }
      case 'glass': {
        s = math.sin(ph) * 0.52 +
            math.sin(ph * 2.76) * 0.24 * math.exp(-t * 2.2) +
            math.sin(ph * 5.40) * 0.16 * math.exp(-t * 3.8) +
            math.sin(ph * 8.93) * 0.10 * br * math.exp(-t * 5.5);
        break;
      }
      case 'vocal': {
        var acc = 0.0;
        final w = vocalWeights;
        if (w != null) {
          for (var k = 1; k <= 15; k++) {
            final wk = w[k];
            if (wk <= 0.0) continue;
            acc += math.sin(ph * k) * wk;
          }
        }
        s = acc * 1.15 + nz * info.noise * 0.25;
        break;
      }
      case 'saw': {
        final d = 1.0 + (det < 0.001 ? 0.001 : det);
        s = (_saw(ph) + _saw(ph * d + 0.8)) * 0.24 * (0.55 + 0.45 * br) + math.sin(ph) * 0.26 + math.sin(ph * 2.0) * 0.08 * br;
        break;
      }
      case 'square': {
        s = _square(ph) * 0.40 * (0.45 + 0.55 * br) + math.sin(ph) * 0.28 + math.sin(ph * 3.0) * 0.07 * br;
        break;
      }
      case 'tri': {
        s = _tri(ph) * 0.58 + math.sin(ph) * 0.20 + math.sin(ph * 2.0) * 0.05 * br;
        break;
      }
      case 'sine': {
        s = math.sin(ph) * 0.68 + math.sin(ph * 2.0) * 0.10 * br;
        break;
      }
      case 'supersaw': {
        final d = math.max(0.004, det);
        var acc = 0.0;
        for (var k = -2; k <= 2; k++) {
          acc += _saw(ph * (1.0 + k * d) + k * 0.7);
        }
        s = acc * 0.17 + math.sin(ph) * 0.24;
        break;
      }
      case 'reese': {
        final d = math.max(0.004, det);
        s = (_saw(ph * (1.0 - d)) + _saw(ph * (1.0 + d) + 0.9)) * 0.30 + math.sin(ph * 0.5) * 0.34 + math.sin(ph) * 0.12;
        break;
      }
      case 'acid': {
        s = _saw(ph) * 0.42 + _square(ph * 0.5) * 0.18 + math.sin(ph) * 0.22;
        break;
      }
      case 'ks': {
        // Karplus-Strong：读延迟线 → 取相邻两点平均做低通 → 衰减后写回
        final buf = ksBuf;
        if (buf == null || ksN <= 0) {
          s = math.sin(ph) * 0.6;
          break;
        }
        final cur = buf[ksIdx];
        final nxt = buf[(ksIdx + 1) % ksN];
        buf[ksIdx] = ksDecay * ((1.0 - ksDamp) * cur + ksDamp * nxt);
        ksIdx++;
        if (ksIdx >= ksN) ksIdx = 0;
        s = cur * 0.92 + nz * info.noise * math.exp(-t * 55.0) * 0.35;
        break;
      }
      default:
        s = math.sin(ph) * 0.6 + math.sin(ph * 2) * 0.18;
    }
    if (info.drive > 0.0) {
      final g = 1.0 + info.drive * 5.0;
      s = _softClip(s * g) * 0.62;
    }
    if (useFilter) {
      // 每 32 个采样更新一次截止频率（足够平滑，又省算力）
      if ((i & 31) == 0) {
        final fc = fcClosed + (fcOpen - fcClosed) * math.exp(-t / 0.18);
        svfF = math.min(1.05, 2.0 * math.sin(math.pi * fc / kComposerRate));
      }
      svfLow += svfF * svfBand;
      final hpOut = s - svfLow - svfK * svfBand;
      svfBand += svfF * hpOut;
      s = svfLow;
    }
    s *= env * vel;
    final idx = s0 + i;
    mixL[idx] += s * panL;
    mixR[idx] += s * panR;
  }
}

void _renderDrum(Float32List mixL, Float32List mixR, int total, int s0, int pitch, double vel, double panL, double panR, {String kit = 'drums'}) {
  if (kit == 'edrums') {
    _renderEDrum(mixL, mixR, total, s0, pitch, vel, panL, panR);
    return;
  }
  if (kit == 'percussion') {
    _renderPercussion(mixL, mixR, total, s0, pitch, vel, panL, panR);
    return;
  }
  final len = switch (pitch) {
    49 || 51 || 57 => (1.6 * kComposerRate).round(),
    46 => (0.55 * kComposerRate).round(),
    36 || 35 => (0.42 * kComposerRate).round(),
    38 || 40 || 39 => (0.32 * kComposerRate).round(),
    _ => (0.16 * kComposerRate).round(),
  };
  final n = math.min(total - s0, len);
  if (n <= 0) return;
  var noiseState = (pitch * 2654435 + s0 * 40503 + 98765 + 1) & 0x7fffffff;
  var prevNoise = 0.0;
  var phase = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / kComposerRate;
    noiseState = (noiseState * 1103515245 + 12345) & 0x7fffffff;
    final nz = noiseState / 0x3fffffff - 1.0;
    final hp = nz - prevNoise * 0.85;
    prevNoise = nz;
    double s;
    switch (pitch) {
      case 36:
      case 35: {
        final f = 45.0 + 85.0 * math.exp(-t * 28.0);
        phase += 2 * math.pi * f / kComposerRate;
        s = math.sin(phase) * math.exp(-t * 11.0) * 0.95 + nz * 0.12 * math.exp(-t * 120);
        break;
      }
      case 38:
      case 40:
        s = nz * math.exp(-t * 20.0) * 0.55 + math.sin(2 * math.pi * 190 * t) * math.exp(-t * 26.0) * 0.38;
        break;
      case 42:
        s = hp * math.exp(-t * 85.0) * 0.45;
        break;
      case 44:
        s = hp * math.exp(-t * 55.0) * 0.4;
        break;
      case 46:
        s = hp * math.exp(-t * 15.0) * 0.5;
        break;
      case 39:
        s = (nz * math.exp(-t * 16) * (0.55 + 0.45 * math.sin(2 * math.pi * 18 * t))) * 0.55;
        break;
      case 45:
      case 47:
      case 50: {
        final base = pitch == 45 ? 95.0 : (pitch == 47 ? 125.0 : 165.0);
        final f = base * 0.65 + base * 0.7 * math.exp(-t * 16.0);
        phase += 2 * math.pi * f / kComposerRate;
        s = math.sin(phase) * math.exp(-t * 10.0) * 0.8;
        break;
      }
      case 49:
      case 51:
      case 57:
        s = hp * math.exp(-t * 2.8) * 0.42 + nz * math.exp(-t * 5.0) * 0.14;
        break;
      case 37:
        s = math.sin(2 * math.pi * 1700 * t) * math.exp(-t * 110) * 0.45 + hp * math.exp(-t * 90) * 0.22;
        break;
      default:
        s = hp * math.exp(-t * 40) * 0.4;
    }
    s *= vel;
    final idx = s0 + i;
    mixL[idx] += s * panL;
    mixR[idx] += s * panR;
  }
}

/// 电子鼓机（808/909 风格）：更低的底鼓、锋利军鼓与金属感镲片。
void _renderEDrum(Float32List mixL, Float32List mixR, int total, int s0, int pitch, double vel, double panL, double panR) {
  final len = switch (pitch) {
    49 || 51 || 57 => (1.4 * kComposerRate).round(),
    46 => (0.5 * kComposerRate).round(),
    36 || 35 => (0.55 * kComposerRate).round(),
    38 || 40 || 39 => (0.34 * kComposerRate).round(),
    _ => (0.14 * kComposerRate).round(),
  };
  final n = math.min(total - s0, len);
  if (n <= 0) return;
  var noiseState = (pitch * 2246822519 + s0 * 3266489917 + 7777) & 0x7fffffff;
  var prevNoise = 0.0;
  var phase = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / kComposerRate;
    noiseState = (noiseState * 1103515245 + 12345) & 0x7fffffff;
    final nz = noiseState / 0x3fffffff - 1.0;
    final hp = nz - prevNoise * 0.94;
    prevNoise = nz;
    double s;
    switch (pitch) {
      case 36:
      case 35: {
        // 808 长底鼓：音高快速下滑 + 长衰减 + 点击声
        final f = 42.0 + 110.0 * math.exp(-t * 42.0);
        phase += 2 * math.pi * f / kComposerRate;
        s = math.sin(phase) * math.exp(-t * 6.5) * 0.95 + nz * 0.10 * math.exp(-t * 220.0);
        break;
      }
      case 38:
      case 40:
        s = nz * math.exp(-t * 24.0) * 0.48 + hp * math.exp(-t * 40.0) * 0.18 + math.sin(2 * math.pi * 210 * t) * math.exp(-t * 32.0) * 0.30;
        break;
      case 42:
        s = hp * math.exp(-t * 110.0) * 0.38 + math.sin(2 * math.pi * 8200 * t) * math.exp(-t * 150.0) * 0.08;
        break;
      case 44:
        s = hp * math.exp(-t * 70.0) * 0.32;
        break;
      case 46:
        s = hp * math.exp(-t * 13.0) * 0.42 + math.sin(2 * math.pi * 7000 * t) * math.exp(-t * 18.0) * 0.06;
        break;
      case 39: {
        // 拍手：几个错开的噪声脉冲
        final burst = (t < 0.012 ? 0.5 : 1.0) + (t >= 0.012 && t < 0.024 ? 0.45 : 0.0) + (t >= 0.024 && t < 0.036 ? 0.35 : 0.0);
        s = nz * math.exp(-t * 19.0) * burst * 0.42;
        break;
      }
      case 45:
      case 47:
      case 50: {
        final base = pitch == 45 ? 90.0 : (pitch == 47 ? 130.0 : 180.0);
        final f = base * 0.6 + base * 0.75 * math.exp(-t * 24.0);
        phase += 2 * math.pi * f / kComposerRate;
        s = math.sin(phase) * math.exp(-t * 12.0) * 0.78;
        break;
      }
      case 49:
      case 51:
      case 57:
        s = hp * math.exp(-t * 2.3) * 0.34 + math.sin(2 * math.pi * 5200 * t) * math.exp(-t * 3.0) * 0.10;
        break;
      case 37:
        s = math.sin(2 * math.pi * 2400 * t) * math.exp(-t * 160.0) * 0.5 + hp * math.exp(-t * 120.0) * 0.2;
        break;
      default:
        s = hp * math.exp(-t * 55.0) * 0.36;
    }
    s *= vel;
    final idx = s0 + i;
    mixL[idx] += s * panL;
    mixR[idx] += s * panR;
  }
}

/// 打击乐组：康加/邦戈/沙锤/铃鼓/木鱼等手打与小型打击乐。
void _renderPercussion(Float32List mixL, Float32List mixR, int total, int s0, int pitch, double vel, double panL, double panR) {
  final len = switch (pitch) {
    49 || 51 || 57 => (1.2 * kComposerRate).round(),
    46 => (0.45 * kComposerRate).round(),
    36 || 35 => (0.5 * kComposerRate).round(),
    38 || 40 || 39 => (0.3 * kComposerRate).round(),
    _ => (0.2 * kComposerRate).round(),
  };
  final n = math.min(total - s0, len);
  if (n <= 0) return;
  var noiseState = (pitch * 1597334677 + s0 * 2654435 + 3331) & 0x7fffffff;
  var prevNoise = 0.0;
  var phase = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / kComposerRate;
    noiseState = (noiseState * 1103515245 + 12345) & 0x7fffffff;
    final nz = noiseState / 0x3fffffff - 1.0;
    final hp = nz - prevNoise * 0.9;
    prevNoise = nz;
    double s;
    switch (pitch) {
      case 36:
      case 35: {
        // 低音康加：手鼓膜音，音高上扬一点再衰减
        final f = 120.0 + 60.0 * math.exp(-t * 30.0);
        phase += 2 * math.pi * f / kComposerRate;
        s = math.sin(phase) * math.exp(-t * 14.0) * 0.85 + hp * math.exp(-t * 110.0) * 0.18;
        break;
      }
      case 38:
      case 40:
        // 高音康加/邦戈拍击
        s = math.sin(2 * math.pi * 240 * t) * math.exp(-t * 26.0) * 0.35 + nz * math.exp(-t * 38.0) * 0.35;
        break;
      case 42:
      case 44:
        // 沙锤（shaker）：柔和起音后衰减的沙沙声
        s = (hp * 0.5 + nz * 0.2) * math.min(1.0, t * 90.0) * math.exp(-t * (pitch == 42 ? 48.0 : 28.0)) * 0.32;
        break;
      case 46:
        // 铃鼓：明亮金属噪声 + 高频泛音
        s = hp * math.exp(-t * 12.0) * 0.32 + math.sin(2 * math.pi * 6100 * t) * math.exp(-t * 16.0) * 0.08;
        break;
      case 39:
        // 响板/拍手
        s = nz * math.exp(-t * 24.0) * (0.55 + 0.45 * math.sin(2 * math.pi * 22 * t)) * 0.45;
        break;
      case 45:
      case 47:
      case 50: {
        // 邦戈：比康加更高的鼓膜音
        final base = pitch == 45 ? 180.0 : (pitch == 47 ? 230.0 : 300.0);
        final f = base * 0.75 + base * 0.55 * math.exp(-t * 36.0);
        phase += 2 * math.pi * f / kComposerRate;
        s = math.sin(phase) * math.exp(-t * 18.0) * 0.68 + nz * math.exp(-t * 90.0) * 0.10;
        break;
      }
      case 49:
      case 51:
      case 57:
        // 小钹/碰铃
        s = math.sin(2 * math.pi * 3200 * t) * math.exp(-t * 4.0) * 0.22 + math.sin(2 * math.pi * 4800 * t) * math.exp(-t * 5.5) * 0.14 + hp * math.exp(-t * 7.0) * 0.12;
        break;
      case 37:
        // 木鱼
        s = math.sin(2 * math.pi * 1250 * t) * math.exp(-t * 85.0) * 0.48 + math.sin(2 * math.pi * 1900 * t) * math.exp(-t * 120.0) * 0.22 + hp * math.exp(-t * 140.0) * 0.12;
        break;
      default:
        s = hp * math.exp(-t * 60.0) * 0.32;
    }
    s *= vel;
    final idx = s0 + i;
    mixL[idx] += s * panL;
    mixR[idx] += s * panR;
  }
}

Future<void> writeWavFile(String path, Uint8List bytes) async {
  final f = File(path);
  await f.parent.create(recursive: true);
  await f.writeAsBytes(bytes, flush: true);
}