import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:chenglu_recorder/controller.dart';
import 'package:chenglu_recorder/models.dart';
import 'package:chenglu_recorder/screens/home_shell.dart';
import 'package:chenglu_recorder/theme.dart';

const _rates = <int>[8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000];

Future<void> _openDrawerPage(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const ValueKey('open_drawer_button')));
  await tester.pumpAndSettle();
  final item = find.byKey(ValueKey('drawer_$label'));
  await tester.ensureVisible(item);
  await tester.pumpAndSettle();
  await tester.tap(item);
  await tester.pumpAndSettle();
}

Map<String, dynamic> _mockMetric(String key, String group, String label, String unit, dynamic value, String display, String range, String note) => <String, dynamic>{
      'key': key,
      'group': group,
      'label': label,
      'unit': unit,
      'display': display,
      'value': value,
      'range': range,
      'note': note,
    };

Map<String, dynamic> _mockAnalysis(String name, {double f0 = 160, String gender = ''}) {
  final metrics = <Map<String, dynamic>>[
    _mockMetric('sampleRateKHz', '电平与录音质量', '源采样率', 'kHz', 48.0, '48.0 kHz', '44.1 / 48 kHz 常见', '文件采样率决定可分析最高频率。'),
    _mockMetric('peakDbfs', '电平与录音质量', '采样峰值电平', 'dBFS', -3.2, '-3.20 dBFS', '-12 ~ -3 dBFS 较合适', '最高采样点电平，反映录音增益与峰值余量。'),
    _mockMetric('lufsIntegrated', '电平与录音质量', '综合响度（K 计权近似）', 'LUFS', -16.4, '-16.40 LUFS', '播客人声约 -18 ~ -14 LUFS', '用于多文件响度对齐。'),
    _mockMetric('snrDb', '电平与录音质量', '信噪比', 'dB', 38.5, '38.5 dB', '≥35 干净；25–35 可用；<20 偏吵', '语音有效电平与本底噪声之差。'),
    _mockMetric('f0Median', '音高与韵律', 'F0 中位数', 'Hz', f0, '${f0.toStringAsFixed(1)} Hz', '成年男声约 85–180；女声约 165–255', '基频中心，反映整体音高。'),
    _mockMetric('f0P5', '音高与韵律', 'F0 第 5 百分位', 'Hz', f0 * 0.82, '${(f0 * 0.82).toStringAsFixed(1)} Hz', '—', '低音端参考。'),
    _mockMetric('f0P95', '音高与韵律', 'F0 第 95 百分位', 'Hz', f0 * 1.24, '${(f0 * 1.24).toStringAsFixed(1)} Hz', '—', '高音端参考。'),
    _mockMetric('f0Min', '音高与韵律', 'F0 最低值', 'Hz', f0 * 0.72, '${(f0 * 0.72).toStringAsFixed(1)} Hz', '—', '最低浊音帧基频。'),
    _mockMetric('f0Max', '音高与韵律', 'F0 最高值', 'Hz', f0 * 1.4, '${(f0 * 1.4).toStringAsFixed(1)} Hz', '—', '最高浊音帧基频。'),
    _mockMetric('hnrDb', '声门闭合、气声与稳定性', '谐噪比（HNR）', 'dB', 21.2, '21.2 dB', '≥20 干净；10–20 轻度噪', '越高声门闭合越好。'),
    _mockMetric('centroidHz', '频谱形状与亮度', '频谱重心', 'Hz', 1850.0, '1850 Hz', '语音常见 1000–3000 Hz', '功率谱的频率重心。'),
    _mockMetric('f1', '共鸣与声道', 'F1 中位数', 'Hz', 520.0, '520 Hz', '约 250–1000 Hz', '第一共振峰。'),
    _mockMetric('overallScore', '动态、表情与评分', '综合评分', '分', 78.0, '78 分', '0–100（启发式）', '仅用于同一批素材横向比较。'),
  ];
  return <String, dynamic>{
    'ok': true,
    'name': name,
    'format': name.endsWith('.flac') ? 'FLAC' : 'WAV',
    'sampleRate': 48000,
    'sourceChannels': 2,
    'durationSec': 12.4,
    'metrics': metrics,
    'scores': <String, dynamic>{'recording': 82.0, 'stability': 76.0, 'closure': 71.0, 'brightness': 64.0, 'resonance': 69.0, 'overall': 74.0},
    'ltasHz': List<double>.generate(32, (i) => 40.0 * (400.0 * i / 31.0 + 1.0)),
    'ltasDb': List<double>.generate(32, (i) => -40.0 + 18.0 * (i / 31.0) - 8.0 * ((i - 12) * (i - 12) / 200.0)),
    'f0T': <double>[0.0, 0.5, 1.0],
    'f0Hz': <double>[f0, f0 * 1.1, f0 * 0.95],
    'waveform': List<double>.generate(60, (i) => (i % 7) / 7.0),
    'spectrogram': <String, dynamic>{
      'rows': 64,
      'cols': List<List<double>>.generate(24, (c) => List<double>.generate(64, (r) => ((r + c) % 64) / 63.0)),
    },
    'bands': <String, dynamic>{'100_300': 18.5, '300_1k': 31.2, '1_2k': 20.4, '2_4k': 14.1, '4_8k': 8.8, '8_16k': 7.0},
    'warnings': <String>['所有参数为本机信号处理估计，非临床诊断。'],
    'profile': <String, dynamic>{
      'gender': <String, dynamic>{
        'label': gender == 'male' ? '男' : gender == 'female' ? '女' : '未选择',
        'short': gender == 'male' ? '男（人工选填）' : gender == 'female' ? '女（人工选填）' : '未选择',
        'confidence': null,
        'basis': gender.isEmpty ? '性别由用户人工选填；未选择时不估算年龄感与音色标签' : '人工选填：${gender == 'male' ? '男' : '女'}',
      },
      'age': <String, dynamic>{
        'label': gender.isEmpty ? '未选择性别 · 不估算' : '青年感',
        'range': gender.isEmpty ? '—' : '约 22–32 岁',
        'confidence': gender.isEmpty ? null : 63,
        'basis': gender.isEmpty ? '请先选择性别后再估算' : 'F0 / 频谱重心 / 稳定性综合估计',
      },
      'timbre': <String, dynamic>{'label': gender.isEmpty ? '未选择性别 · 不估算' : '清亮 · 均衡', 'desc': '按人工选填性别基线生成'},
      'cavity': <String, dynamic>{'label': '口腔为主 · 混合共鸣', 'desc': '低中频与中高频能量较均衡'},
      'placement': <String, dynamic>{'label': '居中 · 口腔为主', 'short': '居中', 'desc': '前靠指数 52 / 100'},
      'foldThickness': <String, dynamic>{'label': '适中', 'desc': '由 F0 / H1-H2 / 声道尺度估计'},
      'coarseness': <String, dynamic>{'label': '适中', 'desc': '粗细指数 48 / 100'},
      'brightness': <String, dynamic>{'label': '中性', 'desc': '频谱重心与谱斜率'},
      'breathiness': <String, dynamic>{'label': '微气声', 'desc': 'H1-H2 / H1-A1 / 气声帧'},
      'radar': <String, dynamic>{
        'labels': <String>['明亮', '厚度', '粗度', '气声', '前靠', '稳定'],
        'values': <double>[60.0, 50.0, 48.0, 32.0, 52.0, 74.0],
      },
      'summary': gender.isEmpty ? '未选择性别，暂不估算年龄与音色。' : '按人工选填性别基线估算的声音画像。',
      'disclaimer': '声音画像是启发式估计，不是医学诊断、身份鉴定或真实年龄判断。',
    },
    'analysisVersion': '1.0',
  };
}

Map<String, dynamic> _device({
  required String key,
  required int id,
  required int type,
  required String address,
  required String name,
  required String detail,
  required String category,
  required String badge,
  required List<int> channelCounts,
  required List<int> bitDepths,
  String productName = '',
}) {
  return <String, dynamic>{
    'key': key,
    'id': id,
    'type': type,
    'address': address,
    'productName': productName,
    'name': name,
    'shortName': name,
    'detail': detail,
    'category': category,
    'badge': badge,
    'sampleRates': _rates,
    'encodings': <int>[1, 2, 3, 4],
    'channelCounts': channelCounts,
    'bitDepths': bitDepths,
    'maxChannels': channelCounts.reduce((a, b) => a > b ? a : b),
  };
}

void main() {
  final devices = <Map<String, dynamic>>[
    _device(
      key: 'builtin:bottom',
      id: 24,
      type: 15,
      address: 'bottom',
      name: '内置主麦',
      detail: '底部主通道',
      category: 'builtin',
      badge: '内置',
      channelCounts: <int>[1, 2],
      bitDepths: <int>[16, 24],
    ),
    _device(
      key: 'builtin:back',
      id: 25,
      type: 15,
      address: 'back',
      name: '内置副麦',
      detail: '背部副通道',
      category: 'builtin',
      badge: '内置',
      channelCounts: <int>[1],
      bitDepths: <int>[16],
    ),
    <String, dynamic>{
      'key': 'bluetooth:C8:24:78:21:58:98',
      'id': 8774,
      'type': 7,
      'address': 'C8:24:78:21:58:98',
      'productName': 'EDIFIER W280NB Pro',
      'name': 'EDIFIER W280NB Pro',
      'shortName': 'EDIFIER W280NB Pro',
      'detail': '系统蓝牙 SCO 输入',
      'category': 'bluetooth',
      'badge': '蓝牙',
      'sampleRates': <int>[8000, 16000],
      'encodings': <int>[1],
      'channelCounts': <int>[1],
      'bitDepths': <int>[16],
      'maxChannels': 1,
    },
  ];

  final now = DateTime.now().millisecondsSinceEpoch;
  var liveTitle = '测试录音';
  var playbackState = <String, dynamic>{'mode': 'idle', 'target': '', 'positionMs': 0, 'durationMs': 0};
  final sessions = <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 's1',
      'title': '测试录音',
      'autoNamed': true,
      'folderName': '测试录音',
      'downloadPath': 'Download/声屿/测试录音',
      'createdAtMs': now - 600000,
      'durationMs': 65000,
      'status': 'completed',
      'error': null,
      'trackCount': 2,
      'totalBytes': 12345678,
      'presetName': '原声基准',
      'sampleRate': 48000,
      'bitDepth': 24,
      'channels': 1,
      'container': 'wav',
    },
  ];

  Map<String, dynamic> detail() => <String, dynamic>{
        'ok': true,
        'session': <String, dynamic>{
          'id': 's1',
          'title': liveTitle,
          'autoNamed': liveTitle == '测试录音',
          'folderName': liveTitle,
          'downloadPath': 'Download/声屿/$liveTitle',
          'createdAtMs': now - 600000,
          'stoppedAtMs': now - 535000,
          'durationMs': 65000,
          'status': 'completed',
          'error': null,
          'presetName': '原声基准',
          'requestedSpec': <String, dynamic>{'sampleRate': 48000, 'bitDepth': 24, 'channels': 1, 'container': 'wav'},
          'processingPolicy': '应用层不处理任何音频样本',
          'splitPolicy': '双麦阵列拆分为 L / R 两条独立单声道分轨',
          'device': <String, dynamic>{'manufacturer': 'Test', 'model': 'Mock Phone', 'androidRelease': '16', 'sdk': 36},
          'streams': <Map<String, dynamic>>[],
          'tracks': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 't1',
              'index': 1,
              'name': '内置主麦 · L',
              'fileName': '01_L.wav',
              'baseName': '测试录音_01_内置主麦_L',
              'downloadName': '测试录音_01_内置主麦_L.wav',
              'downloadPath': 'Download/声屿/$liveTitle/tracks/测试录音_01_内置主麦_L.wav',
              'downloadUri': 'content://downloads/mock/1',
              'deviceLabel': '内置主麦',
              'category': 'builtin',
              'streamIndex': 0,
              'streamChannel': 'L',
              'sampleRate': 48000,
              'channels': 1,
              'bitDepth': 24,
              'encoding': 'pcm24',
              'container': 'wav',
              'bytes': 6172839,
              'frames': 3120000,
              'durationMs': 65000,
              'peakDbfs': -6.2,
              'sourceName': 'UNPROCESSED',
              'routedDevice': 'bottom',
              'routedOk': true,
              'warnings': <String>[],
            },
            <String, dynamic>{
              'id': 't2',
              'index': 2,
              'name': '内置副麦 · R',
              'fileName': '02_R.wav',
              'baseName': '测试录音_02_内置副麦_R',
              'downloadName': '测试录音_02_内置副麦_R.wav',
              'downloadPath': 'Download/声屿/$liveTitle/tracks/测试录音_02_内置副麦_R.wav',
              'downloadUri': 'content://downloads/mock/2',
              'deviceLabel': '内置副麦',
              'category': 'builtin',
              'streamIndex': 0,
              'streamChannel': 'R',
              'sampleRate': 48000,
              'channels': 1,
              'bitDepth': 24,
              'encoding': 'pcm24',
              'container': 'wav',
              'bytes': 6172839,
              'frames': 3120000,
              'durationMs': 65000,
              'peakDbfs': -12.4,
              'sourceName': 'UNPROCESSED',
              'routedDevice': 'bottom',
              'routedOk': true,
              'warnings': <String>[],
            },
          ],
        },
      };

  final sessionTemplate = jsonDecode(jsonEncode(sessions.first)) as Map<String, dynamic>;

  setUp(() {
    if (sessions.isEmpty) {
      sessions.add(jsonDecode(jsonEncode(sessionTemplate)) as Map<String, dynamic>);
    }
    liveTitle = '测试录音';
    sessions.first['title'] = liveTitle;
    playbackState = <String, dynamic>{'mode': 'idle', 'target': '', 'positionMs': 0, 'durationMs': 0};
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), (call) async {
      switch (call.method) {
        case 'studioListProjects':
          return <String, dynamic>{'ok': true, 'projects': <Map<String, dynamic>>[]};
        case 'studioGetPresets':
          return <String, dynamic>{'ok': true, 'defaults': <String, dynamic>{}, 'builtin': <Map<String, dynamic>>[], 'custom': <Map<String, dynamic>>[]};
        case 'studioPreviewStatus':
          return <String, dynamic>{'ok': true, 'active': false, 'playing': false};
        default:
          return <String, dynamic>{'ok': false, 'error': '未在测试中模拟：${call.method}'};
      }
    });
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/events'), (call) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/recorder'), (call) async {
      switch (call.method) {
        case 'getPermissions':
          return <String, dynamic>{'microphone': true, 'bluetooth': true, 'notifications': true, 'sdk': 36};
        case 'requestPermissions':
          return <String, dynamic>{'microphone': true, 'bluetooth': true, 'notifications': true, 'sdk': 36};
        case 'bootstrap':
          return <String, dynamic>{
            'ok': true,
            'sdk': 36,
            'model': 'Mock Phone',
            'manufacturer': 'Test',
            'androidRelease': '16',
            'unprocessedSupported': true,
            'bluetoothScoAvailable': true,
            'flacEncoderAvailable': true,
            'devices': devices,
            'sessions': sessions,
            'state': 'idle',
          };
        case 'getDevices':
          return <String, dynamic>{'ok': true, 'devices': devices};
        case 'getSessions':
          return <String, dynamic>{'ok': true, 'sessions': sessions};
        case 'getSession':
          return detail();
        case 'startRecording':
          return <String, dynamic>{
            'ok': true,
            'session': <String, dynamic>{
              'id': 's2',
              'title': '新录音',
              'presetName': '原声基准',
              'sampleRate': 48000,
              'bitDepth': 24,
              'channels': 1,
              'container': 'wav',
            },
            'tracks': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 't1',
                'index': 1,
                'name': '内置主麦 · L',
                'deviceLabel': '内置主麦',
                'category': 'builtin',
                'streamChannel': 'L',
                'sampleRate': 48000,
                'channels': 1,
                'bitDepth': 24,
                'container': 'wav',
                'fileName': '01_L.wav',
                'levelDb': -12.5,
                'peakHoldDb': -4.0,
                'frames': 0,
                'durationMs': 0,
                'bytes': 0,
                'error': null,
                'warnings': <String>[],
              },
              <String, dynamic>{
                'id': 't2',
                'index': 2,
                'name': '内置副麦 · R',
                'deviceLabel': '内置副麦',
                'category': 'builtin',
                'streamChannel': 'R',
                'sampleRate': 48000,
                'channels': 1,
                'bitDepth': 24,
                'container': 'wav',
                'fileName': '02_R.wav',
                'levelDb': -20.0,
                'peakHoldDb': -9.5,
                'frames': 0,
                'durationMs': 0,
                'bytes': 0,
                'error': null,
                'warnings': <String>[],
              },
            ],
          };
        case 'pauseRecording':
        case 'resumeRecording':
          return <String, dynamic>{'ok': true};
        case 'stopRecording':
          return <String, dynamic>{'ok': true, 'session': sessions.first};
        case 'renameSession':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final title = args['title'].toString();
          liveTitle = title;
          sessions.first['title'] = title;
          return <String, dynamic>{'ok': true, 'session': <String, dynamic>{'id': 's1', 'title': title, 'autoNamed': false}};
        case 'deleteSession':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          sessions.removeWhere((s) => s['id'] == args['id']);
          return <String, dynamic>{'ok': true};
        case 'playSession':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final ids = (args['trackIds'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final target = ids.isEmpty || ids.length > 1 ? 'group' : ids.first;
          playbackState = <String, dynamic>{'mode': 'playing', 'target': target, 'positionMs': 0, 'durationMs': 65000};
          return <String, dynamic>{'ok': true, ...playbackState};
        case 'pausePlayback':
          playbackState = <String, dynamic>{...playbackState, 'mode': 'paused'};
          return <String, dynamic>{'ok': true, ...playbackState};
        case 'resumePlayback':
          playbackState = <String, dynamic>{...playbackState, 'mode': 'playing'};
          return <String, dynamic>{'ok': true, ...playbackState};
        case 'seekPlayback':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          playbackState = <String, dynamic>{...playbackState, 'positionMs': (args['positionMs'] as num?)?.toInt() ?? 0};
          return <String, dynamic>{'ok': true, ...playbackState};
        case 'stopPlayback':
          playbackState = <String, dynamic>{'mode': 'idle', 'target': '', 'positionMs': 0, 'durationMs': 0};
          return <String, dynamic>{'ok': true, ...playbackState};
        case 'getPlaybackState':
          return <String, dynamic>{'ok': true, ...playbackState, 'spectrum': <double>[0.2, 0.5, 0.8]};
        case 'setMonitor':
          final m = Map<String, dynamic>.from(call.arguments as Map);
          return <String, dynamic>{'ok': true, 'enabled': m['enabled'] == true};
        case 'requestScreenCapture':
          return <String, dynamic>{'ok': true, 'granted': true};
        case 'releaseScreenCapture':
          return <String, dynamic>{'ok': true};
        case 'screenCaptureStatus':
          return <String, dynamic>{'ok': true, 'granted': false, 'supported': true};
        case 'exportSession':
          return <String, dynamic>{'ok': true, 'folder': 'Download/声屿/导出/测试录音-导出-20261229_120000', 'count': 1, 'mode': 'tracks', 'container': 'wav'};
        case 'openDocumentPicker':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final kind = args['kind']?.toString() ?? 'audio';
          if (kind == 'video') {
            return <String, dynamic>{
              'ok': true,
              'files': <Map<String, dynamic>>[
                <String, dynamic>{'name': '视频示例.mp4', 'path': 'content://test/video-1', 'uri': 'content://test/video-1', 'size': 2048000, 'mime': 'video/mp4', 'kind': 'video', 'container': 'video'},
              ],
            };
          }
          return <String, dynamic>{
            'ok': true,
            'files': <Map<String, dynamic>>[
              <String, dynamic>{'name': '人声样本A.wav', 'path': 'content://test/audio-1', 'uri': 'content://test/audio-1', 'size': 1024000, 'mime': 'audio/wav', 'kind': 'audio', 'container': 'wav'},
              <String, dynamic>{'name': '人声样本B.flac', 'path': 'content://test/audio-2', 'uri': 'content://test/audio-2', 'size': 512000, 'mime': 'audio/flac', 'kind': 'audio', 'container': 'flac'},
            ],
          };
        case 'analyzeAudio':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final files = (args['files'] as List?) ?? <dynamic>[];
          final results = <Map<String, dynamic>>[];
          for (var i = 0; i < files.length; i++) {
            final f = Map<String, dynamic>.from(files[i] as Map);
            results.add(_mockAnalysis(f['name']?.toString() ?? '音频${i + 1}', f0: 158.0 + i * 54.0, gender: f['gender']?.toString() ?? ''));
          }
          return <String, dynamic>{'ok': true, 'files': results};
        case 'exportAnalysisPdf':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final payload = args['json']?.toString() ?? '';
          if (payload.isEmpty || !payload.contains('metrics')) {
            return <String, dynamic>{'ok': false, 'error': '分析报告数据为空'};
          }
          return <String, dynamic>{
            'ok': true,
            'path': 'Download/声屿/分析报告/分析报告_20261229_180000/声镜音频分析报告_2个音频_20261229_180000.pdf',
            'uri': 'content://test/pdf-1',
            'bytes': 20480,
            'shared': args['share'] == true,
          };
        case 'convertAudio':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final items = (args['items'] as List?) ?? <dynamic>[];
          final first = items.isEmpty ? null : Map<String, dynamic>.from(items.first as Map);
          final container = args['container']?.toString() ?? 'wav';
          final outName = '1.${(first?['name']?.toString() ?? '音频').split('.').first}_${container.toUpperCase()}_48kHz_16bit.${container == 'pcm' ? 'pcm' : container}';
          return <String, dynamic>{
            'ok': true,
            'folder': 'Download/声屿/转换/音频-转换-20261229_180000',
            'count': items.length,
            'files': <Map<String, dynamic>>[
              <String, dynamic>{'name': outName, 'sourceName': first?['name']?.toString() ?? '', 'path': 'Download/声屿/转换/音频-转换-20261229_180000/$outName', 'bytes': 123456},
            ],
            'errors': <String>[],
            'container': container,
            'sampleRate': args['sampleRate'] ?? 48000,
            'bitDepth': args['bitDepth'] ?? 16,
            'bitrateKbps': args['bitrateKbps'] ?? 0,
            'channels': args['channels'] ?? 1,
          };
        default:
          return <String, dynamic>{'ok': false, 'error': 'unmocked ${call.method}'};
      }
    });
  });

  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/events'), null);
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/studio'), null);
    messenger.setMockMethodCallHandler(const MethodChannel('chenglu/recorder'), null);
  });

  testWidgets('home shell renders studio, spec sheet, library and devices', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = RecorderController();
    addTearDown(controller.dispose);
    await controller.init();
    expect(controller.initialized, isTrue);
    expect(controller.devices.length, 3);

    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: HomeShell(controller: controller)));
    await tester.pumpAndSettle();

    // 默认首页：顶部品牌 + 工程概览 + 工作台入口 + 抽屉入口
    expect(find.text('声镜'), findsWidgets);
    expect(find.text('首页'), findsWidgets);
    expect(find.text('工程文件'), findsOneWidget);
    expect(find.text('录音台'), findsOneWidget);
    expect(find.text('调音器'), findsWidgets);
    expect(find.text('编曲'), findsWidgets);
    expect(tester.takeException(), isNull);

    // 打开左侧抽屉进入录音台
    await _openDrawerPage(tester, '录音');
    expect(find.text('声镜'), findsWidgets);
    expect(find.text('开始录音'), findsOneWidget);
    expect(find.text('原声基准'), findsOneWidget);
    expect(find.text('背景音'), findsOneWidget);
    expect(find.text('内置主麦'), findsWidgets);
    expect(find.text('内置副麦'), findsWidgets);
    expect(find.text('EDIFIER W280NB Pro'), findsWidgets);
    expect(find.text('预计生成分轨'), findsOneWidget);
    expect(find.text('内置主麦 · L'), findsOneWidget);
    expect(find.text('内置副麦 · R'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Open spec sheet and switch to custom form.
    await tester.tap(find.text('更改'));
    await tester.pumpAndSettle();
    expect(find.text('常用预设'), findsOneWidget);
    expect(find.text('自定义规格'), findsWidgets);
    expect(find.text('原声基准'), findsWidgets);
    await tester.tap(find.text('自定义规格').first);
    await tester.pumpAndSettle();
    expect(find.text('采样率'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -420));
    await tester.pumpAndSettle();
    expect(find.text('保存格式'), findsOneWidget);
    expect(find.text('M4A'), findsOneWidget);
    expect(find.text('OGG'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -900));
    await tester.pumpAndSettle();    expect(find.text('应用自定义规格'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // Library page and detail screen
    await _openDrawerPage(tester, '录音库');
    expect(find.text('录音库'), findsWidgets);
    expect(find.text('测试录音'), findsOneWidget);
    await tester.tap(find.text('测试录音'));
    await tester.pumpAndSettle();
    expect(find.text('录音详情'), findsOneWidget);
    expect(find.text('分轨文件'), findsOneWidget);
    expect(find.text('内置主麦 · L'), findsOneWidget);
    expect(find.text('已自动保存到手机「下载」文件夹'), findsOneWidget);
    expect(find.text('整组试听'), findsOneWidget);
    expect(find.text('播放整组'), findsOneWidget);
    expect(find.text('试听此轨'), findsNWidgets(2));
    expect(find.text('导出此轨'), findsNothing);
    expect(find.text('导出整包分轨（ZIP）'), findsNothing);
    expect(find.byType(Slider), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 单轨试听：出现暂停状态与可拖动进度条
    await tester.ensureVisible(find.text('试听此轨').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('试听此轨').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('暂停整组'), findsNothing);
    expect(find.byType(Slider), findsNWidgets(2));
    expect(tester.takeException(), isNull);

    // 暂停后再整组试听
    await tester.tap(find.text('暂停').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('继续'), findsWidgets);
    await tester.ensureVisible(find.text('播放整组'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放整组'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('暂停整组'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    await tester.ensureVisible(find.text('停止').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('停止').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('播放整组'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 人工重命名：对话框保存后刷新标题
    await tester.ensureVisible(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    expect(find.text('重命名录音'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '我的成片');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(liveTitle, '我的成片');
    expect(find.text('我的成片'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recording session shows live tracks, pause state and saved sheet', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = RecorderController();
    addTearDown(controller.dispose);
    await controller.init();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: HomeShell(controller: controller)));
    await tester.pumpAndSettle();
    await _openDrawerPage(tester, '录音');

    await controller.startRecording();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.phase, RecorderPhase.recording);
    expect(find.text('正在录音'), findsWidgets);
    expect(find.text('录音中'), findsOneWidget);
    expect(find.text('实时分轨'), findsOneWidget);
    expect(find.text('内置主麦 · L'), findsOneWidget);
    expect(find.text('内置副麦 · R'), findsOneWidget);
    expect(find.text('停止保存'), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);

    await controller.pauseRecording();
    await tester.pumpAndSettle();
    expect(controller.phase, RecorderPhase.paused);
    expect(find.text('已暂停'), findsWidgets);
    expect(find.text('继续'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await controller.resumeRecording();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.phase, RecorderPhase.recording);

    await controller.stopRecording();
    await tester.pumpAndSettle();
    expect(find.text('录音已自动保存'), findsOneWidget);
    expect(find.text('已自动保存到手机「下载」文件夹'), findsOneWidget);
    expect(find.text('查看录音'), findsOneWidget);
    expect(find.text('导出整包分轨（ZIP）'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('录音已自动保存'), findsNothing);
    expect(find.text('开始录音'), findsOneWidget);
  });

  testWidgets('compact 360dp layout survives every tab and live recording', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = RecorderController();
    addTearDown(controller.dispose);
    await controller.init();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: HomeShell(controller: controller)));
    await tester.pumpAndSettle();
    expect(find.text('工程文件'), findsOneWidget);
    expect(find.text('录音台'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _openDrawerPage(tester, '录音');
    expect(find.text('开始录音'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await controller.startRecording();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('正在录音'), findsWidgets);
    expect(tester.takeException(), isNull);

    await controller.pauseRecording();
    await tester.pumpAndSettle();
    expect(find.text('继续'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await controller.stopRecording();
    await tester.pumpAndSettle();
    expect(find.text('录音已自动保存'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    await _openDrawerPage(tester, '录音库');
    expect(find.text('测试录音'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('测试录音'));
    await tester.pumpAndSettle();
    expect(find.text('整组试听'), findsOneWidget);
    expect(find.text('试听此轨'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
  });

  testWidgets('drawer navigation reaches analysis, convert and roadmap pages', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = RecorderController();
    addTearDown(controller.dispose);
    await controller.init();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: HomeShell(controller: controller)));
    await tester.pumpAndSettle();

    await _openDrawerPage(tester, '音频分析');
    expect(find.text('选择要分析的音频'), findsOneWidget);
    expect(find.text('分析能力总览'), findsOneWidget);
    expect(find.text('81 项指标 + 声音画像'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _openDrawerPage(tester, '文件转换');
    expect(find.text('视频转音频'), findsOneWidget);
    expect(find.text('音频格式转换'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _openDrawerPage(tester, '音频处理');
    expect(find.text('音频处理'), findsWidgets);
    expect(find.text('单轨精修'), findsOneWidget);
    expect(find.text('导入音频新建工程'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _openDrawerPage(tester, '多轨音频处理');
    expect(find.text('多轨混音'), findsOneWidget);
    expect(find.text('导入多条音频'), findsWidgets);
    expect(tester.takeException(), isNull);

    // v0.0.10 音乐工具：调音器 / 和声检测（抽屉新增分组）
    await _openDrawerPage(tester, '调音器');
    expect(find.byKey(const ValueKey('tuner_toggle')), findsOneWidget);
    expect(find.text('十二平均律'), findsWidgets);
    expect(tester.takeException(), isNull);

    await _openDrawerPage(tester, '和声检测');
    expect(find.text('实时和声检测'), findsOneWidget);
    expect(find.byKey(const ValueKey('harmony_toggle')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 设备页已删除，抽屉不再包含“设备”入口
    await tester.tap(find.byKey(const ValueKey('open_drawer_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drawer_设备')), findsNothing);
    expect(find.byKey(const ValueKey('drawer_编曲')), findsOneWidget);
    await tester.tapAt(const Offset(390, 450));
    await tester.pumpAndSettle();
  });

  testWidgets('capability shortfall negotiates down and USB stereo splits into two tracks', (tester) async {
    final controller = RecorderController();
    addTearDown(controller.dispose);
    await controller.init();
    final usb = _device(
      key: 'usb:card',
      id: 77,
      type: 25,
      address: 'card',
      name: 'USB 声卡',
      detail: 'Type-C 双路输入',
      category: 'usb',
      badge: 'USB-C',
      channelCounts: <int>[2],
      bitDepths: <int>[16],
    );
    usb['sampleRates'] = <int>[44100];
    devices.add(usb);
    addTearDown(() => devices.remove(usb));
    await controller.refreshDevices(silent: true);
    await tester.pump();

    // 请求 96k / 32-bit float / 立体声 PCM，远高于内置主麦与 USB 声卡能力，不应阻断。
    controller.applySpec(
      const RecorderSpec(
        id: 'custom',
        name: '自定义规格',
        desc: '',
        tag: '自定义',
        sampleRate: 96000,
        bitDepth: 32,
        channels: 2,
        container: 'pcm',
        isCustom: true,
      ),
    );
    // 只保留内置主麦 + USB 声卡。
    controller.toggleDevice('builtin:back');
    controller.toggleDevice('usb:card');
    expect(controller.compatibilityWarning, isNull);
    final tracks = controller.plannedTracks;
    expect(tracks.length, 3);
    // 内置主麦降级到 48 kHz / 24-bit，保留设备声明的立体声；
    expect(tracks[0].name, contains('内置主麦'));
    expect(tracks[0].format, contains('48 kHz'));
    expect(tracks[0].format, contains('24-bit'));
    expect(tracks[0].format, contains('PCM'));
    // USB 声卡声明 2 路输入：拆成两条独立单声道分轨，并降级到 44.1 kHz / 16-bit。
    expect(tracks[1].name, 'USB 声卡 · 输入 1');
    expect(tracks[2].name, 'USB 声卡 · 输入 2');
    expect(tracks[1].format, contains('44.1 kHz'));
    expect(tracks[1].format, contains('16-bit'));
    expect(tracks[2].format, contains('单声道'));
    expect(controller.nextTitlePreview, contains('录音-1-内置主麦+USB 声卡'));
  });

  testWidgets('library card left swipe reveals rename and delete actions on the right', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = RecorderController();
    addTearDown(controller.dispose);
    await controller.init();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: HomeShell(controller: controller)));
    await tester.pumpAndSettle();

    await _openDrawerPage(tester, '录音库');
    expect(find.text('测试录音'), findsOneWidget);
    expect(find.text('重命名'), findsNothing);
    expect(find.text('删除'), findsNothing);

    // 左滑露出右侧操作按钮
    await tester.drag(find.text('测试录音'), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    final renameRect = tester.getRect(find.text('重命名'));
    final deleteRect = tester.getRect(find.text('删除'));
    expect(renameRect.left, greaterThan(412 * 0.55));
    expect(renameRect.left, lessThan(deleteRect.left));

    // 重命名
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    expect(find.text('重命名录音'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '左滑改名');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(controller.sessions.first.title, '左滑改名');
    expect(find.text('左滑改名'), findsOneWidget);
    expect(find.text('重命名'), findsNothing);

    // 再次左滑并删除
    await tester.drag(find.text('左滑改名'), const Offset(-150, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除这条录音？'), findsOneWidget);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(controller.sessions, isEmpty);
    expect(find.text('还没有录音'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('analysis screen imports two audios, renders chart/table and exports PDF', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = RecorderController();
    addTearDown(controller.dispose);
    await controller.init();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: HomeShell(controller: controller)));
    await tester.pumpAndSettle();

    await _openDrawerPage(tester, '音频分析');
    expect(find.text('选择要分析的音频'), findsOneWidget);

    await tester.tap(find.text('导入音频文件'));
    await tester.pumpAndSettle();
    expect(find.text('人声样本A.wav'), findsOneWidget);
    expect(find.text('人声样本B.flac'), findsOneWidget);
    expect(find.text('开始分析 2 个音频'), findsOneWidget);

    await tester.tap(find.text('开始分析 2 个音频'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('分析对比结果'), findsOneWidget);
    expect(find.text('长期平均频谱 LTAS 对比'), findsNothing, reason: '结果区按视口懒加载，未滚动时不应提前构建长列表图表');

    // 结果区为懒加载 Sliver：滚动按需构建并逐段验证图表与对比表
    final vScroll = find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
        )
        .first;
    Future<void> scrollTo(String text) async {
      for (var i = 0; i < 80 && find.text(text).evaluate().isEmpty; i++) {
        await tester.drag(vScroll, const Offset(0, -280));
        await tester.pumpAndSettle();
      }
      expect(find.text(text), findsWidgets, reason: '滚动后应构建“$text”所在分区');
      await tester.ensureVisible(find.text(text).first);
      await tester.pumpAndSettle();
    }

    // 声音画像置前 + 性别为人工选填
    await scrollTo('声音画像');
    expect(find.text('性别（人工选填）'), findsWidgets);
    expect(find.text('未选择'), findsWidgets);
    expect(find.text('未选择性别 · 不估算'), findsWidgets);
    // 点选第一张画像卡片的「男」，mock 按新性别重算
    await tester.tap(find.text('男').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('已按人工选填「男」'), findsOneWidget);
    expect(find.textContaining('约 22–32 岁'), findsWidgets);
    expect(tester.takeException(), isNull);

    // 导出 PDF（导出条位于评分卡之后）
    await scrollTo('导出对比报告 PDF');
    await tester.tap(find.text('导出 PDF'));
    await tester.pumpAndSettle();
    expect(find.text('分析报告已导出'), findsOneWidget);
    expect(find.textContaining('声镜音频分析报告_2个音频'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    await scrollTo('长期平均频谱 LTAS 对比');
    await scrollTo('频段能量占比对比');
    await scrollTo('五维评分对比');
    await scrollTo('音高分布对比（F0）');
    await scrollTo('波形图（Waveform）');
    await scrollTo('基频 F0 与共振峰 F1–F4 随时间变化');
    await scrollTo('H1 系列指标随时间变化');
    await scrollTo('语谱图（Spectrogram）');
    await scrollTo('参数对比表');
    expect(tester.takeException(), isNull);

    // 打开指标备注弹层
    await scrollTo('F0 中位数 (Hz)');
    await tester.tap(find.text('F0 中位数 (Hz)').first);
    await tester.pumpAndSettle();
    expect(find.text('它是用来做什么的 / 算法口径'), findsOneWidget);
    expect(find.text('标准值 / 参考范围'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();
  });

  testWidgets('convert screen supports video/audio modes and runs conversion with custom target', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = RecorderController();
    addTearDown(controller.dispose);
    await controller.init();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: HomeShell(controller: controller)));
    await tester.pumpAndSettle();

    await _openDrawerPage(tester, '文件转换');
    expect(find.text('导入视频文件'), findsOneWidget);

    // 视频模式先导入一段视频
    await tester.tap(find.text('导入视频文件'));
    await tester.pumpAndSettle();
    expect(find.text('视频示例.mp4'), findsOneWidget);
    expect(find.text('开始转换 1 个文件'), findsOneWidget);

    // 切到音频格式转换并清空队列后导入音频
    await tester.tap(find.text('音频格式转换'));
    await tester.pumpAndSettle();
    expect(find.text('导入音频文件'), findsOneWidget);
    expect(find.text('视频示例.mp4'), findsNothing);
    await tester.tap(find.text('导入音频文件'));
    await tester.pumpAndSettle();
    expect(find.text('人声样本A.wav'), findsOneWidget);
    expect(find.text('人声样本B.flac'), findsOneWidget);

    // 选择 MP3 320k 快捷输出规格并转换
    await tester.ensureVisible(find.text('MP3 320k'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MP3 320k'));
    await tester.pumpAndSettle();
    expect(find.text('MP3 · 320 kbps'), findsOneWidget);

    await tester.ensureVisible(find.text('开始转换 2 个文件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始转换 2 个文件'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('转换完成 · 2 个文件'), findsOneWidget);
    expect(find.textContaining('声屿/转换/音频-转换-20261229_180000'), findsOneWidget);
  });

  testWidgets('home workspace card switches with one tap and transitions settle quickly', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = RecorderController();
    addTearDown(controller.dispose);
    await controller.init();
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: HomeShell(controller: controller)));
    await tester.pumpAndSettle();

    // 首页点「录音台」：一次点击就切页，且点击后第一帧已挂载录音台页面。
    expect(find.text('录音台'), findsOneWidget);
    await tester.tap(find.text('录音台'));
    await tester.pump();
    expect(find.text('开始录音'), findsOneWidget);
    // 转场 360ms 内落定。
    await tester.pump(const Duration(milliseconds: 380));
    expect(tester.takeException(), isNull);
    expect(find.text('开始录音'), findsOneWidget);

    // 顶栏「首页」回去（300ms 转场），再单击「录音库」进入。
    await tester.tap(find.byKey(const ValueKey('topbar_back_home')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 345));
    expect(find.text('录音台'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(GridView), matching: find.text('录音库')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.takeException(), isNull);
    expect(find.text('录音库'), findsWidgets);
  });
}


