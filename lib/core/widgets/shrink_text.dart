import 'package:flutter/material.dart';

/// Se o texto do sistema está grande a ponto de nome e valor não caberem lado a
/// lado.
bool hasLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.4;

/// Texto de uma linha que encolhe para caber, em vez de quebrar.
///
/// Para valores: "R$ 1.234,56" dividido em duas linhas pode ser lido errado.
class ShrinkText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final AlignmentGeometry alignment;

  const ShrinkText(
    this.text, {
    super.key,
    this.style,
    this.alignment = AlignmentDirectional.centerStart,
  });

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: alignment,
    child: Text(text, maxLines: 1, style: style),
  );
}
