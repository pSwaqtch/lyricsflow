/// Verifies the generated server setup and which speakers count as extra.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/together/together_controller.dart';

void main() {
  test('the server takes captured sound at the Mac’s own rate, locally', () {
    final config = renderTogetherConfig(dataDir: '/data', rate: 44100);
    expect(config, contains('pipe:///data/sound.pipe'));
    expect(config, contains('sampleformat=44100:16:2'));
    expect(config, contains('buffer = $togetherBufferMs'));
  });

  test('pausing leaves speakers alone that the user muted', () {
    expect(
        unmutedGroups({
          'result': {
            'server': {
              'groups': [
                {'id': 'a', 'muted': false},
                {'id': 'b', 'muted': true}
              ]
            }
          }
        }),
        ['a']);
    expect(unmutedGroups({'error': 'x'}), isEmpty);
  });

  test('only other connected speakers are extra', () {
    Map<String, Object?> client(String id, bool connected,
            {String name = '', String host = ''}) =>
        {
          'id': id,
          'connected': connected,
          'config': {'name': name},
          'host': {'name': host}
        };
    expect(
        extraSpeakers({
          'result': {
            'server': {
              'groups': [
                {
                  'clients': [
                    client(macSpeakerId, true, host: 'mac'),
                    client('1', true, host: 'Pixel'),
                    client('2', false, host: 'Gone')
                  ]
                },
                {
                  'clients': [client('3', true, name: 'Desk', host: 'PC')]
                }
              ]
            }
          }
        }),
        ['Pixel', 'Desk']);
    expect(extraSpeakers({'error': 'x'}), isEmpty);
  });
}
