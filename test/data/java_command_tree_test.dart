import 'package:admincraft/data/generated/java_commands.g.dart';
import 'package:admincraft/data/java_command_tree.dart';
import 'package:admincraft/data/java_commands.dart';
import 'package:admincraft/data/java_registry.dart';
import 'package:admincraft/models/bedrock_command.dart';
import 'package:admincraft/models/minecraft_edition.dart';
import 'package:admincraft/utils/command_completion.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> java(String input, {Set<String> players = const {}}) =>
    CommandCompletion.suggest(
      input,
      edition: MinecraftEdition.java,
      onlinePlayers: players,
    ).map((entry) => entry.value).toList();

CommandArg? missing(String input) => CommandCompletion.missingRequiredArgument(
  input,
  edition: MinecraftEdition.java,
);

void main() {
  test('generated data covers the vanilla command set', () {
    expect(javaDataVersion, isNotEmpty);
    expect(
      JavaCommandTree.commandNames,
      containsAll(['execute', 'give', 'scoreboard', 'teleport', 'tp']),
    );
    expect(JavaRegistry.items, contains('diamond_sword'));
    expect(JavaRegistry.ids('worldgen/biome'), contains('plains'));
    final names = JavaCommands.all.map((command) => command.name).toSet();
    expect(names, containsAll(JavaCommandTree.commandNames));
  });

  test('every argument of every command completes from the tree', () {
    expect(java('scoreboard '), containsAll(['objectives', 'players']));
    expect(java('scoreboard objectives add kills '), contains('playerKillCount'));
    expect(java('locate biome cherry'), contains('cherry_grove'));
    expect(java('playsound minecraft:block.anvil.l'), contains('minecraft:block.anvil.land'));
    expect(java('weather '), containsAll(['clear', 'rain', 'thunder']));
    expect(java('gamemode cr'), ['creative']);
  });

  test('targets offer online players and selectors', () {
    expect(java('give ', players: {'Alex'}), containsAll(['Alex', '@a', '@p']));
    expect(java('give '), isNot(contains('@e')));
    expect(java('kill '), contains('@e'));
  });

  test('coordinates are three words and complete with relative positions', () {
    expect(java('setblock '), contains('~ ~ ~'));
    expect(java('setblock ~ '), ['~']);
    expect(java('setblock 1 2 3 stone '), containsAll(['destroy', 'keep', 'replace']));
  });

  test('aliases and execute chains continue in the right place', () {
    expect(java('tp @s '), contains('~ ~ ~'));
    expect(java('execute as @a '), containsAll(['at', 'run']));
    expect(java('execute as @a at @s run gi'), contains('give'));
    expect(java('execute as @a run give @s diamond_sw'), contains('diamond_sword'));
  });

  test('NBT and component words stay one argument', () {
    expect(
      java('give @s diamond_sword[enchantments={sharpness:5}] '),
      contains('64'),
    );
    expect(java('tellraw @a {"text":"hi there"} '), isEmpty);
  });

  test('the syntax hint follows the branch being typed', () {
    final hint = CommandCompletion.commandFor(
      'scoreboard players set ',
      edition: MinecraftEdition.java,
    )!;
    expect(hint.syntax, 'scoreboard players set <targets> <objective> <score>');
    expect(
      CommandCompletion.activeArgIndex(
        'scoreboard players set ',
        edition: MinecraftEdition.java,
      ),
      2,
    );
    expect(
      CommandCompletion.commandFor('tp', edition: MinecraftEdition.java)!
          .description,
      'Teleport a player',
    );
  });

  test('sending is blocked only when the tree says something is missing', () {
    expect(missing('give')?.name, 'targets');
    expect(missing('give @s')?.name, 'item');
    expect(missing('give @s diamond'), isNull);
    expect(missing('setblock 1 2'), isNotNull);
    expect(missing('say hello everyone'), isNull);
    expect(missing('execute as @a run'), isNotNull);
    expect(missing('weather clear'), isNull);
    // Unusual input the walker cannot follow is left to the server.
    expect(missing('give @s minecraft:stone{weird'), isNull);
    expect(missing('someplugin do thing'), isNull);
  });
}
