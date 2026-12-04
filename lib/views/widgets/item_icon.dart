import 'package:admincraft/data/generated/minecraft_icons.g.dart';
import 'package:admincraft/utils/completion_icons.dart';
import 'package:flutter/material.dart';

/// What a Minecraft identifier names, which decides where its artwork lives.
enum IconKind { item, entity, effect }

/// Finds bundled artwork for Minecraft identifiers.
///
/// `assets/minecraft_icons` is rendered from the game by
/// `tool/minecraft_data/render_icons.py` and regenerated with each Minecraft
/// release, so new items get icons without code changes. The hand-picked
/// mcicons renders are preferred where they exist. Which files exist comes
/// from the generated index, so nothing is probed at runtime.
class MinecraftIconAssets {
  static Set<String> _set(String names) =>
      names.isEmpty ? const {} : names.split(' ').toSet();

  static final _curated = _set(curatedItemIcons);
  static final _generated = _set(generatedItemIcons);
  static final _entities = _set(entityIcons);
  static final _effects = _set(effectIcons);

  /// The asset for [id], or null when there is none.
  static String? pathFor(String id, IconKind kind) {
    final name = id.startsWith('minecraft:')
        ? id.substring('minecraft:'.length)
        : id;
    switch (kind) {
      case IconKind.item:
        if (_curated.contains(name)) return 'assets/mcicons/$name.png';
        if (_generated.contains(name)) {
          return 'assets/minecraft_icons/$name.png';
        }
      case IconKind.entity:
        if (_entities.contains(name)) {
          return 'assets/minecraft_icons/entity/$name.png';
        }
      case IconKind.effect:
        if (_effects.contains(name)) {
          return 'assets/minecraft_icons/effect/$name.png';
        }
    }
    return null;
  }
}

/// The pixel icon for a Minecraft identifier, falling back to a Material icon
/// for anything without artwork (plugin items, Bedrock-only identifiers).
class ItemIcon extends StatelessWidget {
  final String id;
  final IconKind kind;
  final double size;
  final Color? fallbackColor;
  final IconData? fallbackIcon;

  const ItemIcon(
    this.id, {
    super.key,
    this.kind = IconKind.item,
    this.size = 20,
    this.fallbackColor,
    this.fallbackIcon,
  });

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      fallbackIcon ?? CompletionIcons.forItem(id),
      size: size,
      color: fallbackColor,
    );
    final path = MinecraftIconAssets.pathFor(id, kind);
    if (path == null) return fallback;
    return Image.asset(
      path,
      width: size,
      height: size,
      // Pixel art: keep the hard edges instead of smoothing them away.
      filterQuality: FilterQuality.none,
      isAntiAlias: false,
      errorBuilder: (context, error, stack) => fallback,
    );
  }
}
