import 'dart:io';

import 'package:admincraft/data/java_registry.dart';
import 'package:admincraft/views/widgets/item_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  bool bundled(String path) => File(path).existsSync();

  test('the icon index matches the bundled files', () {
    for (final kind in IconKind.values) {
      for (final id in [...JavaRegistry.items, ...JavaRegistry.entities]) {
        final path = MinecraftIconAssets.pathFor(id, kind);
        if (path != null) expect(bundled(path), isTrue, reason: path);
      }
    }
  });

  test('every Java item, mob and effect has generated artwork', () {
    final items = JavaRegistry.items.where((id) => id != 'air');
    expect(
      items.where((id) => !bundled('assets/minecraft_icons/$id.png')),
      isEmpty,
    );
    final eggs = JavaRegistry.entities.where(
      (id) => bundled('assets/minecraft_icons/${id}_spawn_egg.png'),
    );
    expect(eggs, isNotEmpty);
    expect(
      eggs.where((id) => !bundled('assets/minecraft_icons/entity/$id.png')),
      isEmpty,
    );
    expect(
      JavaRegistry.effects.where(
        (id) => !bundled('assets/minecraft_icons/effect/$id.png'),
      ),
      isEmpty,
    );
  });

  testWidgets('icons resolve from the generated index', (tester) async {
    expect(
      MinecraftIconAssets.pathFor('minecraft:diamond_sword', IconKind.item),
      'assets/mcicons/diamond_sword.png',
    );
    expect(
      MinecraftIconAssets.pathFor('copper_golem_statue', IconKind.item),
      'assets/minecraft_icons/copper_golem_statue.png',
    );
    expect(
      MinecraftIconAssets.pathFor('zombie', IconKind.entity),
      'assets/minecraft_icons/entity/zombie.png',
    );
    expect(MinecraftIconAssets.pathFor('plugin_thing', IconKind.item), isNull);

    await tester.pumpWidget(const MaterialApp(home: ItemIcon('plugin_thing')));
    expect(find.byType(Icon), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(home: ItemIcon('copper_golem_statue')),
    );
    expect(find.byType(Image), findsOneWidget);
  });
}
