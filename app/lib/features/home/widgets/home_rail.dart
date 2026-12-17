import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/media/media_rail.dart';

/// Sur une petite fenêtre, le titre et sa légende précèdent le rail sur
/// deux lignes libres. Le rail bureau conserve ses flèches et son survol.
class HomeRail extends StatelessWidget {
  const HomeRail({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.itemCount,
    required this.itemWidth,
    this.itemWidthAt,
    required this.itemHeight,
    required this.itemBuilder,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final int itemCount;
  final double itemWidth;
  final double Function(int index)? itemWidthAt;
  final double itemHeight;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scale = MediaQuery.textScalerOf(context);
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 1000 && scale.scale(16) <= 16) {
      return MediaRail(
        title: title,
        subtitle: subtitle,
        trailing: trailing,
        itemCount: itemCount,
        itemWidth: itemWidth,
        itemWidthAt: itemWidthAt,
        itemHeight: itemHeight,
        itemBuilder: itemBuilder,
      );
    }
    final phone = AppShell.isPhone(context);
    final gutter = phone
        ? 20.0
        : width < 720
        ? Space.md
        : Space.gutter;
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: phone
            ? text.headlineSmall?.copyWith(
                letterSpacing: -.65,
                fontWeight: FontWeight.w700,
              )
            : text.headlineSmall,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (phone && scale.scale(16) > 22) ...[
                heading,
                ?trailing,
              ] else
                Row(
                  children: [
                    Expanded(child: heading),
                    ?trailing,
                  ],
                ),
              if (subtitle != null) ...[
                const SizedBox(height: Space.xxs),
                Text(subtitle!, style: text.bodySmall),
              ],
            ],
          ),
        ),
        SizedBox(height: phone ? Space.xxs : Space.md),
        SizedBox(
          height: itemHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: gutter),
            itemCount: itemCount,
            separatorBuilder: (_, __) =>
                SizedBox(width: phone ? Space.sm : Space.md),
            itemBuilder: (context, index) => SizedBox(
              width: itemWidthAt?.call(index) ?? itemWidth,
              child: itemBuilder(context, index),
            ),
          ),
        ),
      ],
    );
  }
}
