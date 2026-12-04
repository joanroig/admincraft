import 'package:admincraft/data/generated/java_registries.g.dart';

/// Java identifiers per registry, generated from Mojang's server reports.
///
/// The data lives in `generated/java_registries.g.dart`, which
/// `tool/minecraft_data/generate.py` rewrites for each Minecraft release, so
/// nothing here needs editing when Mojang adds items or mobs.
class JavaRegistry {
  static final Map<String, List<String>> _cache = {};

  /// Identifiers in [registry] (for example `item` or `worldgen/biome`),
  /// without the `minecraft:` namespace. Empty for an unknown registry.
  static List<String> ids(String registry) => _cache.putIfAbsent(registry, () {
    final data = javaRegistryData[registry];
    if (data == null || data.isEmpty) return const [];
    return List.unmodifiable(data.split(' '));
  });

  static List<String> get items => ids('item');
  static List<String> get blocks => ids('block');
  static List<String> get entities => ids('entity_type');
  static List<String> get effects => ids('mob_effect');
  static List<String> get enchantments => ids('enchantment');
}
