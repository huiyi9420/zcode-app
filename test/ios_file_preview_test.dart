import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/features/files/services/ios_file_preview.dart';

void main() {
  late Directory scratch;

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('preview-test-');
  });
  tearDown(() => scratch.delete(recursive: true));

  test('separates HTML and supported Apple media from source files', () {
    expect(nativePreviewKind(r'C:\work\REPORT.HTML'), NativePreviewKind.html);
    expect(nativePreviewKind('/work/图.HEIC'), NativePreviewKind.image);
    expect(nativePreviewKind('clip.MOV'), NativePreviewKind.media);
    expect(nativePreviewKind('voice.m4a'), NativePreviewKind.media);
    expect(nativePreviewKind('readme.md'), isNull);
    expect(nativePreviewKind('image.svg'), isNull);
    expect(nativePreviewKind('/folder.html/noext'), isNull);
  });

  test(
    'reads binary sequentially into a file, keeping fast bounded chunks',
    () async {
      final bytes = Uint8List.fromList(List.generate(262150, (i) => i % 256));
      final output = File('${scratch.path}/preview.mp4');
      final offsets = <int>[];
      var stats = 0;
      await downloadPreviewFile(
        remotePath: '/work/video.mp4',
        destination: output,
        isActive: () => true,
        call: (method, args) async {
          expect(args['path'], '/work/video.mp4');
          if (method == 'stat') {
            stats++;
            return {'size': bytes.length};
          }
          expect(method, 'readFileRange');
          final offset = args['offset']! as int;
          final length = args['length']! as int;
          expect(length, lessThanOrEqualTo(262144));
          offsets.add(offset);
          return Uint8List.sublistView(bytes, offset, offset + length);
        },
      );
      expect(stats, 2);
      expect(offsets, [0, 262144]);
      expect(await output.readAsBytes(), bytes);
    },
  );

  test(
    'oversized file is refused before requesting binary or writing',
    () async {
      final calls = <String>[];
      final output = File('${scratch.path}/preview.mov');
      await expectLater(
        downloadPreviewFile(
          remotePath: 'video.mov',
          destination: output,
          isActive: () => true,
          call: (method, _) async {
            calls.add(method);
            return {'size': previewMaxBinaryBytes + 1};
          },
        ),
        throwsA(isA<RemotePreviewException>()),
      );
      expect(calls, ['stat']);
      expect(await output.exists(), isFalse);
    },
  );

  test(
    'empty data and malformed responses are not treated as a complete file',
    () async {
      for (final invalid in [
        Uint8List(0),
        Uint8List(11),
        [42],
      ]) {
        await expectLater(
          downloadPreviewFile(
            remotePath: 'pic.png',
            destination: File('${scratch.path}/preview.png'),
            isActive: () => true,
            call: (method, _) async =>
                method == 'stat' ? {'size': 10} : invalid,
          ),
          throwsA(isA<RemotePreviewException>()),
        );
      }
    },
  );

  test(
    'rejects the result if the declared remote file grows while loading',
    () async {
      var stats = 0;
      await expectLater(
        downloadPreviewFile(
          remotePath: 'audio.mp3',
          destination: File('${scratch.path}/preview.mp3'),
          isActive: () => true,
          call: (method, _) async =>
              method == 'stat' ? {'size': ++stats == 1 ? 1 : 2} : Uint8List(1),
        ),
        throwsA(isA<RemotePreviewException>()),
      );
    },
  );

  test(
    'cancelled transfer does not issue another request or write the reply',
    () async {
      var active = true;
      final calls = <String>[];
      final output = File('${scratch.path}/preview.png');
      await expectLater(
        downloadPreviewFile(
          remotePath: 'image.png',
          destination: output,
          isActive: () => active,
          call: (method, _) async {
            calls.add(method);
            if (method == 'stat') return {'size': 10};
            active = false;
            return Uint8List(10);
          },
        ),
        throwsA(isA<RemotePreviewException>()),
      );
      expect(calls, ['stat', 'readFileRange']);
      expect(await output.length(), 0);
    },
  );
}
