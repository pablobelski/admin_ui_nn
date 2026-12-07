import 'package:flutter/material.dart';

/// Text content of a confirm/info dialog. AlertDialog sizes itself to the intrinsic (one-line) width of its
/// content, so a long plain Text stretches the dialog across the screen; this wraps it at a compact width.
class DialogMessage extends StatelessWidget {
  const DialogMessage(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Text(text),
    );
  }
}
