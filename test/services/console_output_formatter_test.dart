import 'package:admincraft/services/console_output_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('routine server noise is hidden conservatively by default', () {
    const output = '''
[2026-08-16 17:00:00:000 INFO] Running AutoCompaction...
[2026-08-16 17:00:01:000 INFO] There are 0/10 players online:
[2026-08-16 17:00:01:100 INFO] Daytime is 7000
[2026-08-16 17:00:01:200 INFO] keepInventory = true
Admincraft connected to bedrock bridge (commands, logs, restart)
[2026-08-16 17:00:02:000 WARN] Keepalive timeout
''';

    final lines = ConsoleOutputFormatter.visibleLines(
      output,
      hideCommonNoise: true,
    );

    expect(lines, hasLength(1));
    expect(lines.join('\n'), isNot(contains('AutoCompaction')));
    expect(lines.join('\n'), isNot(contains('players online')));
    expect(lines.join('\n'), isNot(contains('Daytime')));
    expect(lines.join('\n'), isNot(contains('keepInventory')));
    expect(lines.join('\n'), isNot(contains('connected to bedrock bridge')));
    expect(lines.join('\n'), contains('Keepalive timeout'));
  });

  test('noise can be restored and text filtering remains available', () {
    const output = 'Running AutoCompaction...\nPlayer joined\n';

    expect(
      ConsoleOutputFormatter.visibleLines(
        output,
        hideCommonNoise: false,
        containing: 'auto',
      ),
      ['Running AutoCompaction...'],
    );
  });

  test('Paper RCON lifecycle noise is optional and useful output remains', () {
    const started =
        '>....\r\x1b[K[09:20:19 INFO]: Thread RCON Client /172.22.0.2 started';
    const stopped =
        '>....\r\x1b[K[09:20:19 INFO]: Thread RCON Client /172.22.0.2 shutting down';
    const warning =
        '>....\r\x1b[K[09:20:19 WARN]: Thread RCON Client /172.22.0.2 failed';
    const joined = '>....\r\x1b[K[09:20:19 INFO]: Alex joined the game';
    final command = ConsoleOutputFormatter.markUserCommand(
      'Thread RCON Client /172.22.0.2 started',
    );
    final output = '$started\n$stopped\n$warning\n$joined\n$command';

    final filtered = ConsoleOutputFormatter.visibleLines(
      output,
      hideCommonNoise: true,
    );
    expect(filtered, hasLength(3));
    expect(filtered.join('\n'), contains('failed'));
    expect(filtered.join('\n'), contains('Alex joined'));
    expect(filtered.last, command);
    final all = ConsoleOutputFormatter.visibleLines(
      output,
      hideCommonNoise: false,
    );
    expect(all, hasLength(5));
    expect(
      all.first,
      '[09:20:19 INFO]: Thread RCON Client /172.22.0.2 started',
    );
    expect(
      ConsoleOutputFormatter.formatLine(all[3], 'hidden'),
      'Alex joined the game',
    );
  });

  test(
    'relevant view hides startup and backup clutter but retains warnings',
    () {
      const output = '''
DEBU[0000] Using /data to match uid and gid
############################
#       LOADING VANILLA WORLD       #
Contents of server.properties: {many settings}
2026-12-03T21:02:51.075Z INFO mc-server-runner Remote console session accepted (bedrockifier)
Moaiworld/db/0123.ldb:2130041, Moaiworld/db/0456.ldb:1500
[2026-12-03 23:00:00 WARN] Remote console session failed
[2026-12-03 23:00:01 INFO] Server started.
''';
      final relevant = ConsoleOutputFormatter.visibleLines(
        output,
        hideCommonNoise: true,
      );
      expect(relevant, hasLength(2));
      expect(relevant.first, contains('WARN'));
      expect(relevant.last, contains('Server started'));
      expect(
        ConsoleOutputFormatter.visibleLines(output, hideCommonNoise: false),
        hasLength(8),
      );
    },
  );

  test('warning filter includes Java decoder exceptions', () {
    const output =
        '[21:22:30 INFO]: lost connection: DecoderException: Packet too large\n[21:23:00 INFO]: Server ready';
    final lines = ConsoleOutputFormatter.visibleLines(
      output,
      hideCommonNoise: false,
      filter: ConsoleLogFilter.warnings,
    );
    expect(lines, hasLength(1));
    expect(lines.single, contains('DecoderException'));
  });

  test('timestamp formatting is shared across server output surfaces', () {
    const line = '[2026-08-16 17:03:22:125 INFO] Server ready';

    expect(ConsoleOutputFormatter.formatLine(line, 'hidden'), 'Server ready');
    expect(
      ConsoleOutputFormatter.formatLine(line, 'short'),
      '[17:03 INFO] Server ready',
    );
    expect(ConsoleOutputFormatter.formatLine(line, 'full'), line);
  });

  test('ANSI colors and terminal control bytes are never rendered', () {
    const decorated = '\x1B[37mDEBUG\x1B[0m[7944] Forwarding signal\x00\x07';

    expect(
      ConsoleOutputFormatter.formatLine(decorated, 'full'),
      'DEBUG[7944] Forwarding signal',
    );
    expect(
      ConsoleOutputFormatter.visibleLines(
        '$decorated\n',
        hideCommonNoise: false,
      ),
      ['DEBUG[7944] Forwarding signal'],
    );
  });

  test(
    'locally echoed commands retain identity without rendering a marker',
    () {
      final marked = ConsoleOutputFormatter.markUserCommand('admincraft help');

      expect(ConsoleOutputFormatter.isUserCommand(marked), isTrue);
      expect(
        ConsoleOutputFormatter.formatLine(marked, 'hidden'),
        'admincraft help',
      );
      expect(ConsoleOutputFormatter.isUserCommand('admincraft help'), isFalse);
    },
  );
}
