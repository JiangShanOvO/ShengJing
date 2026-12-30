import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

/// 声镜「果冻感」动效系统。
///
/// 设计参考（公开可查的弹性交互实现思路）：
/// - iOS 风格流体按压（如 flutter 包 `ios_fluid_interactions`）：按压时用高刚度弹簧
///   （mass 1.2 / stiffness 500 / damping 15）快速下压，松手时用低刚度、低阻尼弹簧
///   （mass 1.0 / stiffness 180~220 / damping 13~24）带过冲地回弹，形成「按压—回弹」的果冻节奏；
/// - 体积保持（volume preservation）：横向拉伸时纵向压缩、纵向压缩时横向鼓起，避免单纯等比缩放；
/// - 按压位置感知：按压偏移哪一侧，那一侧压缩得更多，回弹时整体反向鼓起；
/// - 全局页面转场：淡入 + 轻微上滑 + 0.965→1.0 的弹性放大（easeOutBack 过冲）；
/// - 呼吸式脉冲（如 `jelly_animation` 的 ±振幅呼吸）：用于录音键等主视觉，幅度克制；
/// - 系统开启「减弱动态效果」时自动降级为静态，不做动画。

/// 果冻按压容器：包住任意可点击控件，不拦截手势（用 [Listener] 旁路监听指针）。
class JellyPress extends StatefulWidget {
  final Widget child;

  /// 关闭后完全不参与动画（用于禁用态）。
  final bool enabled;

  /// 按压到底时的基础缩放（数值越小按压越深）。
  final double pressScale;

  /// 按压弹簧刚度（越大越干脆）。
  final double pressStiffness;

  /// 回弹弹簧刚度（越小回弹越慢、越软）。
  final double releaseStiffness;

  /// 回弹阻尼（越小过冲越明显，果冻感越强）。
  final double releaseDamping;

  const JellyPress({
    super.key,
    required this.child,
    this.enabled = true,
    this.pressScale = 0.94,
    this.pressStiffness = 500,
    this.releaseStiffness = 220,
    this.releaseDamping = 13,
  });

  @override
  State<JellyPress> createState() => _JellyPressState();
}

class _JellyPressState extends State<JellyPress> with SingleTickerProviderStateMixin {
  late final AnimationController _c; // 无界：0 = 静止，1 = 完全按下；回弹时会过冲到负值（鼓起）
  Offset _pressFrac = Offset.zero; // 按压点相对中心的归一化偏移（-1..1）
  bool _down = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController.unbounded(vsync: this);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _onDown(PointerDownEvent e) {
    if (!widget.enabled) return;
    _down = true;
    final ro = context.findRenderObject();
    if (ro is RenderBox && ro.hasSize && ro.size.width > 0 && ro.size.height > 0) {
      final local = ro.globalToLocal(e.position);
      _pressFrac = Offset(
        ((local.dx / ro.size.width) * 2 - 1).clamp(-1.0, 1.0),
        ((local.dy / ro.size.height) * 2 - 1).clamp(-1.0, 1.0),
      );
    } else {
      _pressFrac = Offset.zero;
    }
    _c.animateWith(
      SpringSimulation(
        SpringDescription(mass: 1.2, stiffness: widget.pressStiffness, damping: 15),
        _c.value,
        1.0,
        _c.velocity,
      ),
    );
  }

  void _release() {
    if (!_down) return;
    _down = false;
    if (!widget.enabled) {
      _c.value = 0;
      return;
    }
    _c.animateWith(
      SpringSimulation(
        SpringDescription(mass: 1.0, stiffness: widget.releaseStiffness, damping: widget.releaseDamping),
        _c.value,
        0.0,
        _c.velocity,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final enabled = widget.enabled && !reduceMotion;
    final child = Listener(
      behavior: HitTestBehavior.deferToChild,
      onPointerDown: enabled ? _onDown : null,
      onPointerUp: enabled ? (_) => _release() : null,
      onPointerCancel: enabled ? (_) => _release() : null,
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          // 关键：无论是否在动画中都保持同一棵控件树（始终是 Transform 包住 child）。
          // 之前静止时直接返回 child、动画时才套 Transform，会在按下瞬间把里层 InkWell/按钮的
          // State 卸载重建，导致这次点击的手势识别器被丢掉——表现就是任何按钮都要按两下才生效。
          final v = enabled ? _c.value : 0.0;
          var sx = 1.0;
          var sy = 1.0;
          if (v.abs() >= 0.001) {
            final depth = (1.0 - widget.pressScale).clamp(0.0, 0.2);
            // 体积保持：总缩放随 v 线性变化，回弹时的负 v 会带来轻微的「鼓起」
            final base = 1.0 - depth * v;
            final fx = _pressFrac.dx;
            final fy = _pressFrac.dy;
            // 按压点所在的轴压得更多，另一轴略鼓起（模拟不可压缩的果冻）
            sx = base * (1.0 - 0.05 * v * fx.abs() + 0.028 * v * (1.0 - fx.abs()));
            sy = base * (1.0 - 0.05 * v * fy.abs() + 0.028 * v * (1.0 - fy.abs()));
          }
          return Transform(
            alignment: Alignment(_pressFrac.dx * 0.75, _pressFrac.dy * 0.75),
            transform: Matrix4.diagonal3Values(sx, sy, 1.0),
            child: child,
          );
        },
      ),
    );
    return child;
  }
}

/// 果冻呼吸：在主视觉上做小幅度的周期性缩放（只动 scale，不改变布局）。
///
/// 只「呼吸」有限的几次（默认 6 次，约 13 秒）后自然停在静息态，避免长时间常驻动画耗电，
/// 也让界面在用户开始操作前稳定下来；需要时可由父级改变 key 重新触发。
class JellyPulse extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final double amplitude;
  final Duration period;

  /// 呼吸次数（一次 = 放大再回到原大小）。
  final int cycles;

  const JellyPulse({
    super.key,
    required this.child,
    this.enabled = true,
    this.amplitude = 0.025,
    this.period = const Duration(milliseconds: 2400),
    this.cycles = 6,
  });

  @override
  State<JellyPulse> createState() => _JellyPulseState();
}

class _JellyPulseState extends State<JellyPulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  int _done = 0;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: widget.period);
    _c.addStatusListener(_onStatus);
    if (widget.enabled) _c.forward();
  }

  void _onStatus(AnimationStatus s) {
    if (!mounted) return;
    if (s == AnimationStatus.completed) {
      _done++;
      if (_done >= widget.cycles) {
        _finishing = true;
        _c.reverse();
      } else {
        _c.reverse();
      }
    } else if (s == AnimationStatus.dismissed) {
      if (_finishing) {
        _finishing = false;
        return;
      }
      if (widget.enabled) _c.forward();
    }
  }

  @override
  void didUpdateWidget(covariant JellyPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.period != widget.period) _c.duration = widget.period;
    if (oldWidget.cycles != widget.cycles) {
      _done = 0;
      _finishing = false;
    }
    if (widget.enabled && !_c.isAnimating) {
      _done = 0;
      _finishing = false;
      _c.forward(from: 0);
    } else if (!widget.enabled && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.removeStatusListener(_onStatus);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!widget.enabled || reduceMotion) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = Curves.easeInOutSine.transform(_c.value);
        final s = 1.0 + widget.amplitude * t;
        return Transform.scale(scale: s, child: child);
      },
    );
  }
}

/// 全局果冻页面转场：淡入 + 轻微上滑 + 弹性放大（easeOutBack），旧页轻微缩小淡出。
class JellyPageTransitionsBuilder extends PageTransitionsBuilder {
  const JellyPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion || route.isFirst) return child;
    final fade = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    final slide = animation.drive(
      Tween<Offset>(begin: const Offset(0, 0.05), end: Offset.zero).chain(CurveTween(curve: Curves.easeOutQuart)),
    );
    final scale = animation.drive(
      Tween<double>(begin: 0.955, end: 1.0).chain(CurveTween(curve: Curves.easeOutBack)),
    );
    final secondaryFade = secondaryAnimation.drive(
      Tween<double>(begin: 1.0, end: 0.86).chain(CurveTween(curve: Curves.easeOutCubic)),
    );
    final secondaryScale = secondaryAnimation.drive(
      Tween<double>(begin: 1.0, end: 0.985).chain(CurveTween(curve: Curves.easeOutCubic)),
    );
    return FadeTransition(
      opacity: fade,
      child: SlideTransition(
        position: slide,
        child: ScaleTransition(
          scale: scale,
          child: FadeTransition(
            opacity: secondaryFade,
            child: ScaleTransition(scale: secondaryScale, child: child),
          ),
        ),
      ),
    );
  }
}

/// 弹入（用于卡片/标签的首次出现、列表项刷新时轻微果冻出现）。
class JellyAppear extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final Duration duration;
  final double fromScale;

  const JellyAppear({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 420),
    this.fromScale = 0.94,
  });

  @override
  State<JellyAppear> createState() => _JellyAppearState();
}

class _JellyAppearState extends State<JellyAppear> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: widget.duration);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) {
      _c.value = 1;
    } else if (widget.delay == Duration.zero) {
      _c.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value;
        if (t <= 0 || t >= 1) return child!;
        final eased = Curves.easeOutBack.transform(t);
        final scale = widget.fromScale + (1.0 - widget.fromScale) * eased;
        final opacity = Curves.easeOutCubic.transform((t * 1.6).clamp(0.0, 1.0));
        return Opacity(
          opacity: opacity,
          child: Transform.scale(scale: scale, child: child),
        );
      },
    );
  }
}

/// 数值滚动（果冻感的数字变化）：值改变时在旧值与新值之间做带轻微过冲的插值。
class JellyNumber extends StatelessWidget {
  final double value;
  final String Function(double) formatter;
  final TextStyle? style;
  final Duration duration;

  const JellyNumber({
    super.key,
    required this.value,
    required this.formatter,
    this.style,
    this.duration = const Duration(milliseconds: 380),
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: value),
      duration: duration,
      curve: Curves.easeOutBack,
      builder: (context, v, _) => Text(formatter(v), style: style),
    );
  }
}

/// 提供一个轻量的抖动（jiggle）：用于错误提示、录音电平过载等场景。
class JellyShake extends StatefulWidget {
  final Widget child;
  final bool trigger;
  final double amplitude;

  const JellyShake({super.key, required this.child, required this.trigger, this.amplitude = 6});

  @override
  State<JellyShake> createState() => _JellyShakeState();
}

class _JellyShakeState extends State<JellyShake> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  }

  @override
  void didUpdateWidget(covariant JellyShake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger && !oldWidget.trigger) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value;
        if (t <= 0 || t >= 1) return child!;
        final dx = math.sin(t * math.pi * 6) * widget.amplitude * (1 - t);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
    );
  }
}
