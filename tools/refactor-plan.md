# 声镜 · 架构重构方案（状态管理 + 巨型文件）

> 这是 0.2.0 之后的**专项重构指引**。0.2.0 已把「能安全修且可验证」的问题全部落地；
> 本文件记录剩余的结构性债的现状、根因与可执行的迁移路径，按编辑器逐个推进，
> 每完成一个就跑 `flutter test`（58 项）+ release 构建 + 真机验证，避免一次性大改。

## 1. 现状盘点（已有基础）

项目**并非**「零状态管理」——跨页面全局状态已用 `ChangeNotifier` 分层：

| Controller | 文件 | 职责 |
| --- | --- | --- |
| `RecorderController` | `lib/controller.dart` | 录音引擎、设备、分轨 |
| `AppThemeController` | `lib/theme.dart` | 主题 / 夜间模式 |
| `LabController` | `lib/lab_controller.dart` | 音频分析任务 |
| `HumJobController` | `lib/hum_job.dart` | 哼作后台生成任务 |

遗留问题集中在**三个编辑器页面**：`audio_process_screen.dart`、`multitrack_screen.dart`、
`composer_screen.dart`。它们把「UI 构建 + 局部状态 + 业务逻辑」都塞进单个 `State`，
靠 `setState` 全量重建，导致：

1. 单文件过大（拆分前 183KB / 143KB / 119KB），定位与改动困难；
2. 一次 `setState` 会重建整个编辑器子树，滚动 / 拖动时存在无谓重建；
3. 状态与 UI 强耦合，无法独立测试，也无法被其他页面复用。

## 2. 迁移路径（每个编辑器一轮，勿同时改三个）

### 阶段 A：提取 EditorController（ChangeNotifier）
把编辑器里「不依赖 BuildContext 的纯状态 + 变更逻辑」下沉到一个 Controller：

- 单轨：选区范围、视图模式、播放头、标记列表、效果机架状态；
- 多轨：clip 集合、选中 clip、吸附开关、总线/自动化、轨道增益/声像；
- 编曲：工程 Map（`_project`）、选中轨道/音符、八度、步长、撤销/重做栈。

变更点统一走 `controller.mutate(() {...})`（内部 `notifyListeners()`），
替代现在的 `setState(fn)`；`_scheduleSave` 也移进 Controller。

### 阶段 B：UI 拆分子 Widget + 订阅
把 State 里的大块 `build` 拆成独立 Widget（如时间线、混音台、卷帘、顶栏），
用 `ListenableBuilder(listenable: controller, builder: ...)` 或轻量 InheritedWidget 订阅，
只重建受影响的小块，替代整棵子树重建。

### 阶段 C：文件拆分
状态下沉后，巨型 State 自然瘦身，再按「子 Widget / Painter / 数据类」分文件。
已完成的样例：`audio_process_screen.dart` 的 4 个 CustomPainter + 3 个绘制工具函数
已拆到 `audio_process_painters.dart`（`part` 机制，零 API 变化）。

## 3. 验收标准（每个编辑器迁移后必须全过）

- `flutter analyze lib`：0 error；
- `flutter test`：58 项全过；
- release 构建成功并真机安装；
- 该编辑器核心操作回归：打开工程、滚动/拖动不卡顿、撤销/重做、导出、自动保存。

## 4. 建议排期

| 顺序 | 对象 | 理由 |
| --- | --- | --- |
| 1 | 编曲（composer） | 体积最小、状态边界最清晰（已引入撤销/重做栈） |
| 2 | 单轨（audio_process） | 已拆 Painter，剩余是 State 瘦身 |
| 3 | 多轨（multitrack） | 最复杂，放最后、经验最多时做 |

> 不建议在「0.2.0 一次性大修」里仓促做阶段 A/B/C——这三处是用户高频使用的核心编辑器，
> 任何回归都直接表现为卡顿或崩溃。按上表顺序每轮单独构建验证，风险可控且每轮都可交付。
