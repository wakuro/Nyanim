import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'brand_mark.dart';
import 'clay/clay_button.dart';

/// Les écrans hôtes gèrent le défilement, y compris quand le clavier est ouvert.
class NyanimState extends StatelessWidget {
  const NyanimState({
    super.key,
    required this.title,
    required this.message,
    required this.action,
    required this.onAction,
    this.mascot = false,
    this.icon = Icons.info_outline_rounded,
    this.compact = false,
  });

  final String title;
  final String message;
  final String action;
  final VoidCallback onAction;
  final bool mascot;
  final IconData icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: Space.sm,
            vertical: compact ? Space.sm : Space.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (mascot)
                BrandMark(width: compact ? 72 : 116)
              else
                Icon(
                  icon,
                  size: compact ? 32 : 44,
                  color: theme.colorScheme.primary,
                ),
              SizedBox(height: compact ? Space.xs : Space.md),
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(
                  title,
                  style: compact
                      ? theme.textTheme.titleLarge
                      : theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: Space.xs),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: context.palette.textMid,
                ),
              ),
              SizedBox(height: compact ? Space.md : Space.lg),
              ClayButton(
                label: action,
                wrapLabel: true,
                onPressed: onAction,
                variant: compact ? ClayVariant.soft : ClayVariant.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
