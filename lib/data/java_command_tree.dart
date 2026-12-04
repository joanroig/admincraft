import 'dart:convert';

import 'package:admincraft/data/generated/java_commands.g.dart';
import 'package:admincraft/models/bedrock_command.dart';

/// One node of Minecraft's Brigadier command tree.
class JavaNode {
  final String name;

  /// Null for a literal word; otherwise the argument parser, for example
  /// `entity`, `block_pos` or `brigadier:integer`.
  final String? parser;

  /// Parser properties kept by the generator (`registry`, `type`, `amount`).
  final Map<String, String> properties;
  final bool executable;

  /// Path of the node parsing continues from, such as `teleport` for `tp`.
  final List<String>? redirect;
  final Map<String, JavaNode> children;

  const JavaNode({
    required this.name,
    this.parser,
    this.properties = const {},
    this.executable = false,
    this.redirect,
    this.children = const {},
  });

  bool get isLiteral => parser == null;

  factory JavaNode.fromJson(String name, Map<String, dynamic> json) {
    final children = (json['c'] as Map<String, dynamic>?) ?? const {};
    final redirect = json['r'] as String?;
    return JavaNode(
      name: name,
      parser: json['p'] as String?,
      properties: {
        for (final entry
            in ((json['o'] as Map<String, dynamic>?) ?? const {}).entries)
          entry.key: '${entry.value}',
      },
      executable: json['x'] == 1,
      redirect: redirect?.split(' '),
      children: {
        for (final entry in children.entries)
          entry.key: JavaNode.fromJson(
            entry.key,
            entry.value as Map<String, dynamic>,
          ),
      },
    );
  }

  /// How many space-separated words this argument takes. Zero means the rest
  /// of the line.
  int get width {
    switch (parser) {
      case 'block_pos':
      case 'vec3':
        return 3;
      case 'vec2':
      case 'column_pos':
      case 'rotation':
        return 2;
      case 'message':
        return 0;
      case 'brigadier:string':
        return properties['type'] == 'greedy' ? 0 : 1;
      default:
        return 1;
    }
  }

  bool get isPosition => const {
    'block_pos',
    'vec3',
    'vec2',
    'column_pos',
    'rotation',
  }.contains(parser);

  String get hint => isLiteral ? name : '<$name>';
}

/// Where the word being typed sits in the command tree.
class JavaCursor {
  /// Nodes matched so far, starting with the command name.
  final List<JavaNode> path;

  /// The node whose children the word being typed can be.
  final JavaNode parent;

  /// Set while typing the second or third word of a coordinate argument.
  final JavaNode? partial;
  final int partialOffset;

  const JavaCursor(
    this.path,
    this.parent, {
    this.partial,
    this.partialOffset = 0,
  });
}

/// Reads Minecraft's own command tree, generated from the server's
/// `commands.json` report, so every vanilla command and argument is known
/// without hand-written definitions.
class JavaCommandTree {
  static JavaNode? _root;

  static JavaNode get root => _root ??= JavaNode.fromJson(
    '',
    jsonDecode(javaCommandTreeJson) as Map<String, dynamic>,
  );

  static Iterable<String> get commandNames => root.children.keys;

  static JavaNode? _resolve(List<String> path) {
    var node = root;
    for (final name in path) {
      final next = node.children[name];
      if (next == null) return null;
      node = next;
    }
    return node;
  }

  /// The node whose children follow [node]. A redirect continues elsewhere,
  /// and a bare literal such as `execute ... run` starts a whole new command.
  static JavaNode _continuation(JavaNode node) {
    if (node.redirect != null) return _resolve(node.redirect!) ?? node;
    if (node.isLiteral &&
        node.children.isEmpty &&
        !node.executable &&
        !identical(node, root)) {
      return root;
    }
    return node;
  }

  /// Splits [input] into words, keeping `{...}`, `[...]` and quoted text
  /// together. The second value tells whether the input ends between words.
  static (List<String>, bool) tokenize(String input) {
    final words = <String>[];
    final current = StringBuffer();
    var depth = 0;
    String? quote;
    for (var i = 0; i < input.length; i++) {
      final char = input[i];
      if (quote != null) {
        current.write(char);
        if (char == '\\' && i + 1 < input.length) {
          current.write(input[++i]);
        } else if (char == quote) {
          quote = null;
        }
        continue;
      }
      if (char == '"' || char == "'") {
        quote = char;
      } else if (char == '{' || char == '[') {
        depth++;
      } else if ((char == '}' || char == ']') && depth > 0) {
        depth--;
      } else if (char == ' ' && depth == 0) {
        if (current.isNotEmpty) words.add(current.toString());
        current.clear();
        continue;
      }
      current.write(char);
    }
    final atNewWord = current.isEmpty;
    if (!atNewWord) words.add(current.toString());
    return (words, atNewWord);
  }

  static final _number = RegExp(r'^-?(\d+\.?\d*|\.\d+)$');
  static final _coordinate = RegExp(
    r'^([~^]-?(\d+\.?\d*|\.\d+)?|-?(\d+\.?\d*|\.\d+))$',
  );
  static final _identifier = RegExp(
    r'^#?[a-z0-9_.\-]+(:[a-z0-9_.\-/]+)?[a-z0-9_.\-/]*([\[{].*)?$',
  );
  static final _time = RegExp(r'^(\d+\.?\d*|\.\d+)[dst]?$');
  static final _range = RegExp(r'^-?[\d.]*(\.\.)?-?[\d.]*$');

  /// Whether [words] can be [node]. Lenient where Minecraft accepts free
  /// input, strict where a wrong guess would send completion down a branch.
  static bool _accepts(JavaNode node, List<String> words) {
    if (node.isLiteral) return words.single == node.name;
    if (node.isPosition) return words.every(_coordinate.hasMatch);
    final word = words.first;
    switch (node.parser) {
      case 'brigadier:bool':
        return word == 'true' || word == 'false';
      case 'brigadier:integer':
      case 'brigadier:long':
      case 'brigadier:float':
      case 'brigadier:double':
        return _number.hasMatch(word);
      case 'int_range':
      case 'float_range':
        return _range.hasMatch(word) && word.isNotEmpty;
      case 'time':
        return _time.hasMatch(word);
      case 'gamemode':
        return _gamemodes.contains(word);
      case 'item_stack':
      case 'item_predicate':
      case 'block_state':
      case 'block_predicate':
      case 'resource':
      case 'resource_key':
      case 'resource_or_tag':
      case 'resource_or_tag_key':
      case 'resource_location':
      case 'dimension':
      case 'particle':
      case 'loot_table':
      case 'function':
        return _identifier.hasMatch(word);
      default:
        return true;
    }
  }

  /// Every place in the tree the word being typed can be. Brigadier tries a
  /// matching literal before arguments, and so does this walk.
  static List<JavaCursor> locate(List<String> complete) {
    final found = <JavaCursor>[];
    var budget = 20000;

    void walk(JavaNode node, int index, List<JavaNode> path) {
      if (--budget < 0) return;
      if (index == complete.length) {
        found.add(JavaCursor(path, node));
        return;
      }
      final next = _continuation(node);
      final literal = next.children[complete[index]];
      if (literal != null && literal.isLiteral) {
        walk(literal, index + 1, [...path, literal]);
        return;
      }
      for (final child in next.children.values) {
        if (child.isLiteral) continue;
        final width = child.width;
        if (width == 0) {
          // A message takes everything left, including the word being typed.
          found.add(JavaCursor([...path, child], child, partial: child));
          continue;
        }
        final end = index + width;
        if (end <= complete.length) {
          if (_accepts(child, complete.sublist(index, end))) {
            walk(child, end, [...path, child]);
          }
        } else if (_accepts(child, complete.sublist(index))) {
          found.add(
            JavaCursor(
              [...path, child],
              node,
              partial: child,
              partialOffset: complete.length - index,
            ),
          );
        }
      }
    }

    walk(root, 0, const []);
    return found;
  }

  /// The children that may come next at [cursor], or just the node being
  /// completed while inside a coordinate or message.
  static List<JavaNode> candidates(JavaCursor cursor) {
    if (cursor.partial != null) return [cursor.partial!];
    if (cursor.path.isEmpty) return root.children.values.toList();
    return _continuation(cursor.parent).children.values.toList();
  }

  /// A syntax line for the command being typed: what has been matched, then
  /// the shortest way to carry on from there.
  static BedrockCommand? syntaxFor(
    String input,
    String description,
    String category,
  ) {
    final (words, atNewWord) = tokenize(input.trimLeft());
    if (words.isEmpty) return null;
    final complete = atNewWord ? words : words.sublist(0, words.length - 1);
    final cursors = locate(complete.isEmpty ? [words.first] : complete);
    if (cursors.isEmpty) return null;
    final cursor = cursors.first;
    if (cursor.path.isEmpty) return null;

    final args = <CommandArg>[];
    for (final node in cursor.path.skip(1)) {
      args.add(_arg(node, required: true));
    }
    var node = cursor.partial ?? cursor.path.last;
    if (cursor.partial == null) {
      // Follow the first child until the command could be sent.
      var depth = 0;
      var required = !node.executable;
      while (depth++ < 8) {
        final next = _continuation(node);
        if (identical(next, root) || next.children.isEmpty) break;
        final children = next.children.values.toList();
        final arguments = children.where((child) => !child.isLiteral).toList();
        final literals = children.where((child) => child.isLiteral).toList();
        if (arguments.isEmpty && literals.length > 1) {
          args.add(
            CommandArg(
              literals.length <= 3
                  ? literals.map((child) => child.name).join('|')
                  : 'subcommand',
              ArgType.literal,
              required: required,
              options: [for (final child in literals) child.name],
            ),
          );
          break;
        }
        node = arguments.isNotEmpty ? arguments.first : literals.first;
        args.add(_arg(node, required: required));
        required = required && !node.executable;
        if (!required && node.executable) break;
      }
    }
    return BedrockCommand(
      cursor.path.first.name,
      description,
      category,
      args: args,
    );
  }

  /// Index in [syntaxFor]'s arguments of the word being typed.
  static int activeArgIndex(String input) {
    final (words, atNewWord) = tokenize(input.trimLeft());
    if (words.isEmpty || (words.length == 1 && !atNewWord)) return -1;
    final complete = atNewWord ? words : words.sublist(0, words.length - 1);
    final cursors = locate(complete);
    if (cursors.isEmpty) return -1;
    final cursor = cursors.first;
    return cursor.partial != null
        ? cursor.path.length - 2
        : cursor.path.length - 1;
  }

  /// The first argument still needed before [input] can run, or null when it
  /// is complete or cannot be checked (plugin syntax, unusual input).
  static CommandArg? missingArgument(String input) {
    final (words, _) = tokenize(input.trim());
    if (words.isEmpty || !root.children.containsKey(words.first)) return null;
    final cursors = locate(words);
    if (cursors.isEmpty) return null;
    CommandArg? missing;
    for (final cursor in cursors) {
      if (cursor.partial != null) {
        if (cursor.partial!.width == 0) return null;
        missing ??= _arg(cursor.partial!, required: true);
        continue;
      }
      final node = cursor.path.last;
      if (node.executable) return null;
      final next = _continuation(node);
      if (identical(next, root)) {
        missing ??= const CommandArg('command', ArgType.text);
        continue;
      }
      if (next.children.isEmpty) return null;
      final child =
          next.children.values.where((child) => !child.isLiteral).firstOrNull ??
          next.children.values.first;
      missing ??= _arg(child, required: true);
    }
    return missing;
  }

  static CommandArg _arg(JavaNode node, {required bool required}) =>
      node.isLiteral
      ? CommandArg(
          node.name,
          ArgType.literal,
          required: required,
          options: [node.name],
        )
      : CommandArg(node.name, argType(node), required: required);

  /// The kind of value [node] takes, for icons and completion sources.
  static ArgType argType(JavaNode node) {
    if (node.isLiteral) return ArgType.literal;
    if (node.isPosition) return ArgType.position;
    switch (node.parser) {
      case 'entity':
        return node.properties['type'] == 'players'
            ? ArgType.player
            : ArgType.entity;
      case 'game_profile':
      case 'score_holder':
        return ArgType.player;
      case 'item_stack':
      case 'item_predicate':
        return ArgType.item;
      case 'block_state':
      case 'block_predicate':
        return ArgType.block;
      case 'brigadier:integer':
      case 'brigadier:long':
      case 'brigadier:float':
      case 'brigadier:double':
      case 'time':
      case 'int_range':
      case 'float_range':
        return ArgType.number;
      case 'message':
      case 'component':
      case 'brigadier:string':
      case 'nbt_compound_tag':
      case 'nbt_tag':
      case 'nbt_path':
        return ArgType.text;
    }
    switch (registryOf(node)) {
      case 'item':
        return ArgType.item;
      case 'block':
        return ArgType.block;
      case 'entity_type':
        return ArgType.entity;
      case 'mob_effect':
        return ArgType.effect;
      case 'enchantment':
        return ArgType.enchantment;
      case null:
        return fixedValues(node).isEmpty ? ArgType.text : ArgType.literal;
      default:
        return ArgType.resource;
    }
  }

  /// The registry [node] completes from, if any.
  static String? registryOf(JavaNode node) {
    final registry = node.properties['registry'];
    if (registry != null) return registry;
    switch (node.parser) {
      case 'dimension':
        return 'dimension';
      case 'loot_table':
        return 'loot_table';
      case 'dialog':
        return 'dialog';
      case 'particle':
        return 'particle_type';
      case 'resource_location':
        return node.name == 'sound' ? 'sound_event' : null;
    }
    return null;
  }

  static const _gamemodes = ['survival', 'creative', 'adventure', 'spectator'];
  static const _colors = [
    'black',
    'dark_blue',
    'dark_green',
    'dark_aqua',
    'dark_red',
    'dark_purple',
    'gold',
    'gray',
    'dark_gray',
    'blue',
    'green',
    'aqua',
    'red',
    'light_purple',
    'yellow',
    'white',
  ];

  /// Values an argument only ever takes from a short fixed list.
  static List<String> fixedValues(JavaNode node) {
    switch (node.parser) {
      case 'brigadier:bool':
        return const ['true', 'false'];
      case 'gamemode':
        return _gamemodes;
      case 'team_color':
        return [..._colors, 'reset'];
      case 'entity_anchor':
        return const ['feet', 'eyes'];
      case 'heightmap':
        return const [
          'world_surface',
          'motion_blocking',
          'motion_blocking_no_leaves',
          'ocean_floor',
        ];
      case 'swizzle':
        return const ['xyz', 'xz', 'x', 'y', 'z'];
      case 'operation':
        return const ['=', '+=', '-=', '*=', '/=', '%=', '<', '>', '><'];
      case 'scoreboard_slot':
        return [
          'list',
          'sidebar',
          'below_name',
          for (final color in _colors) 'sidebar.team.$color',
        ];
      case 'template_mirror':
        return const ['none', 'front_back', 'left_right'];
      case 'template_rotation':
        return const ['none', 'clockwise_90', 'counterclockwise_90', '180'];
      case 'objective_criteria':
        return const [
          'dummy',
          'trigger',
          'deathCount',
          'playerKillCount',
          'totalKillCount',
          'health',
          'xp',
          'level',
          'food',
          'air',
          'armor',
        ];
    }
    return const [];
  }
}
