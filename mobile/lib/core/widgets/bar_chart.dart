import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// Minimal dependency-free bar chart for dashboard trends. The latest bar is highlighted.
class SimpleBarChart extends StatelessWidget {
  const SimpleBarChart(
      {super.key,
      required this.values,
      required this.labels,
      this.height = 140,
      this.format});

  final List<num> values;
  final List<String> labels;
  final double height;
  final String Function(num)? format;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (values.isEmpty) return SizedBox(height: height);
    final max = values.reduce((a, b) => a > b ? a : b);
    return Semantics(
      label: [
        for (var i = 0; i < values.length; i++)
          '${labels[i]}: ${format?.call(values[i]) ?? values[i]}'
      ].join(', '),
      child: SizedBox(
        height: height + 20,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < values.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child:
                    Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Tooltip(
                    message: format?.call(values[i]) ?? '${values[i]}',
                    child: Container(
                      height: max == 0
                          ? 2
                          : (values[i] / max * height)
                              .clamp(2, height)
                              .toDouble(),
                      decoration: BoxDecoration(
                        color: i == values.length - 1
                            ? FnColors.lime
                            : FnColors.ink.withValues(
                                alpha: 0.18 + 0.5 * i / values.length),
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(labels[i],
                      style: t.bodySmall?.copyWith(fontSize: 10),
                      maxLines: 1,
                      overflow: TextOverflow.clip),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
