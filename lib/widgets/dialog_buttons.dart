import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'pressable.dart';

/// Width of what is inside a dialog.
double dialogWidth(BuildContext context) => (MediaQuery.sizeOf(context).width - 128).clamp(200.0, 420.0);

/// The buttons at the foot of a dialog, the main one last: equally wide on one line or, when their
/// text needs more room, one below the other with the main one on top.
class DialogButtons extends StatelessWidget {
  const DialogButtons(this.buttons, {super.key});
  final List<PillButton> buttons;

  static const _gap = 10.0;

  @override
  Widget build(BuildContext context) {
    final width = dialogWidth(context);
    final widest = buttons.map((b) => b.widthOf(context)).reduce(math.max);
    final oneLine = widest * buttons.length + _gap * (buttons.length - 1) <= width;
    return SizedBox(
      width: width,
      child: oneLine
          ? Row(
              spacing: _gap,
              children: [for (final b in buttons) Expanded(child: b)],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: _gap,
              children: buttons.reversed.toList(),
            ),
    );
  }
}
