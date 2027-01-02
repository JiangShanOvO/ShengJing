import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart' as mui;
import 'package:material_ui/material_ui.dart'
    hide Text, SelectableText;

import 'i18n.dart';

export 'package:material_ui/material_ui.dart' hide Text, SelectableText;
export 'i18n.dart';

/// 全局自动翻译的 Text：业务代码可继续写 `Text('中文')` / `const Text('中文')`，
/// 构建时按当前语言自动翻译；中文模式原样返回，不影响原有界面与测试。
class Text extends StatelessWidget {
  const Text(
    this.data, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.semanticsIdentifier,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
  }) : textSpan = null;

  const Text.rich(
    mui.InlineSpan this.textSpan, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.semanticsIdentifier,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
  }) : data = null;

  final String? data;
  final mui.InlineSpan? textSpan;
  final mui.TextStyle? style;
  final mui.StrutStyle? strutStyle;
  final mui.TextAlign? textAlign;
  final mui.TextDirection? textDirection;
  final mui.Locale? locale;
  final bool? softWrap;
  final mui.TextOverflow? overflow;
  final mui.TextScaler? textScaler;
  final int? maxLines;
  final String? semanticsLabel;
  final String? semanticsIdentifier;
  final mui.TextWidthBasis? textWidthBasis;
  final mui.TextHeightBehavior? textHeightBehavior;
  final mui.Color? selectionColor;

  @override
  Widget build(BuildContext context) {
    final translatedSemantics = semanticsLabel == null ? null : tr(semanticsLabel!);
    if (textSpan != null) {
      return mui.Text.rich(
        translateInlineSpan(textSpan!),
        style: style,
        strutStyle: strutStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        locale: locale,
        softWrap: softWrap,
        overflow: overflow,
        textScaler: textScaler,
        maxLines: maxLines,
        semanticsLabel: translatedSemantics,
        semanticsIdentifier: semanticsIdentifier,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        selectionColor: selectionColor,
      );
    }
    return mui.Text(
      tr(data ?? ''),
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      semanticsLabel: translatedSemantics,
      semanticsIdentifier: semanticsIdentifier,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
  }
}

/// 递归翻译 TextSpan 树；WidgetSpan 等非文本 span 原样保留。
mui.InlineSpan translateInlineSpan(mui.InlineSpan span) {
  if (span is mui.TextSpan) {
    return mui.TextSpan(
      text: span.text == null ? null : tr(span.text!),
      style: span.style,
      recognizer: span.recognizer,
      mouseCursor: span.mouseCursor,
      semanticsLabel: span.semanticsLabel == null ? null : tr(span.semanticsLabel!),
      semanticsIdentifier: span.semanticsIdentifier,
      locale: span.locale,
      spellOut: span.spellOut,
      children: span.children
          ?.map<mui.InlineSpan>((child) => translateInlineSpan(child))
          .toList(growable: false),
    );
  }
  return span;
}

/// 全局自动翻译的 SelectableText（路径、署名等可复制文本）。
class SelectableText extends StatelessWidget {
  const SelectableText(
    this.data, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.textScaler,
    this.showCursor = false,
    this.autofocus = false,
    this.minLines,
    this.maxLines,
    this.cursorWidth = 2.0,
    this.cursorHeight,
    this.cursorRadius,
    this.cursorColor,
    this.selectionColor,
    this.dragStartBehavior = DragStartBehavior.start,
    this.enableInteractiveSelection = true,
    this.onTap,
    this.scrollPhysics,
    this.scrollBehavior,
    this.semanticsLabel,
    this.textHeightBehavior,
    this.textWidthBasis,
    this.onSelectionChanged,
    this.contextMenuBuilder,
    this.magnifierConfiguration,
  }) : textSpan = null;

  const SelectableText.rich(
    mui.TextSpan this.textSpan, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.textScaler,
    this.showCursor = false,
    this.autofocus = false,
    this.minLines,
    this.maxLines,
    this.cursorWidth = 2.0,
    this.cursorHeight,
    this.cursorRadius,
    this.cursorColor,
    this.selectionColor,
    this.dragStartBehavior = DragStartBehavior.start,
    this.enableInteractiveSelection = true,
    this.onTap,
    this.scrollPhysics,
    this.scrollBehavior,
    this.semanticsLabel,
    this.textHeightBehavior,
    this.textWidthBasis,
    this.onSelectionChanged,
    this.contextMenuBuilder,
    this.magnifierConfiguration,
  }) : data = null;

  final String? data;
  final mui.TextSpan? textSpan;
  final mui.TextStyle? style;
  final mui.StrutStyle? strutStyle;
  final mui.TextAlign? textAlign;
  final mui.TextDirection? textDirection;
  final mui.TextScaler? textScaler;
  final bool showCursor;
  final bool autofocus;
  final int? minLines;
  final int? maxLines;
  final double cursorWidth;
  final double? cursorHeight;
  final mui.Radius? cursorRadius;
  final mui.Color? cursorColor;
  final mui.Color? selectionColor;
  final DragStartBehavior dragStartBehavior;
  final bool enableInteractiveSelection;
  final GestureTapCallback? onTap;
  final ScrollPhysics? scrollPhysics;
  final ScrollBehavior? scrollBehavior;
  final String? semanticsLabel;
  final mui.TextHeightBehavior? textHeightBehavior;
  final mui.TextWidthBasis? textWidthBasis;
  final mui.SelectionChangedCallback? onSelectionChanged;
  final mui.EditableTextContextMenuBuilder? contextMenuBuilder;
  final mui.TextMagnifierConfiguration? magnifierConfiguration;

  @override
  Widget build(BuildContext context) {
    final translatedSemantics = semanticsLabel == null ? null : tr(semanticsLabel!);
    if (textSpan != null) {
      return mui.SelectableText.rich(
        translateInlineSpan(textSpan!) as mui.TextSpan,
        style: style,
        strutStyle: strutStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        textScaler: textScaler,
        showCursor: showCursor,
        autofocus: autofocus,
        minLines: minLines,
        maxLines: maxLines,
        cursorWidth: cursorWidth,
        cursorHeight: cursorHeight,
        cursorRadius: cursorRadius,
        cursorColor: cursorColor,
        selectionColor: selectionColor,
        dragStartBehavior: dragStartBehavior,
        enableInteractiveSelection: enableInteractiveSelection,
        onTap: onTap,
        scrollPhysics: scrollPhysics,
        scrollBehavior: scrollBehavior,
        semanticsLabel: translatedSemantics,
        textHeightBehavior: textHeightBehavior,
        textWidthBasis: textWidthBasis,
        onSelectionChanged: onSelectionChanged,
        contextMenuBuilder: contextMenuBuilder,
        magnifierConfiguration: magnifierConfiguration,
      );
    }
    return mui.SelectableText(
      tr(data ?? ''),
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      textScaler: textScaler,
      showCursor: showCursor,
      autofocus: autofocus,
      minLines: minLines,
      maxLines: maxLines,
      cursorWidth: cursorWidth,
      cursorHeight: cursorHeight,
      cursorRadius: cursorRadius,
      cursorColor: cursorColor,
      selectionColor: selectionColor,
      dragStartBehavior: dragStartBehavior,
      enableInteractiveSelection: enableInteractiveSelection,
      onTap: onTap,
      scrollPhysics: scrollPhysics,
      scrollBehavior: scrollBehavior,
      semanticsLabel: translatedSemantics,
      textHeightBehavior: textHeightBehavior,
      textWidthBasis: textWidthBasis,
      onSelectionChanged: onSelectionChanged,
      contextMenuBuilder: contextMenuBuilder,
      magnifierConfiguration: magnifierConfiguration,
    );
  }
}

