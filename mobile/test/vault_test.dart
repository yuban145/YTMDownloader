import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_vault/main.dart';
import 'package:music_vault/media.dart';

void main() {
  test('restrict links to canonical YouTube media endpoints', () {
    expect(
      youtubeLink('https://music.youtube.com/playlist?list=PL123&si=test'),
      'https://www.youtube.com/playlist?list=PL123',
    );
    expect(
      youtubeLink('https://youtu.be/abcdefghijk?t=20'),
      'https://www.youtube.com/watch?v=abcdefghijk',
    );
    expect(
      youtubeLink('https://www.youtube.com.example.org/watch?v=abcdefghijk'),
      isNull,
    );
    expect(youtubeLink('https://youtube.com/playlist?list=abc%0A'), isNull);
  });

  test('session fields keep padding and reject multiline input', () {
    expect(
      cookieJar('Cookie: __Secure-3PAPISID=test==; SID=value'),
      contains('test==\n'),
    );
    expect(cookieJar('SID=value'), isNull);
    expect(cookieJar('__Secure-3PAPISID=x\r\nSID=value'), isNull);
  });

  testWidgets('song selection, queue, persistent downloads and open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (call) async {
          calls.add(call.method);
          if (call.method == 'load') {
            return [
              {'id': 'abcdefghijk', 'title': 'First', 'artist': 'A'},
              {'id': 'abcd1234567', 'title': 'Second', 'artist': 'B'},
            ];
          }
          if (call.method == 'download') {
            expect(call.arguments['url'], endsWith('abcd1234567'));
            expect(call.arguments['format'], 'mp3');
            return 'content://downloads/1';
          }
          if (call.method == 'history') {
            return [
              {'name': 'Second.mp3', 'uri': 'content://downloads/1'},
            ];
          }
          return null;
        });
    await tester.pumpWidget(const Vault());
    await tester.enterText(
      find.byType(TextField),
      'https://music.youtube.com/playlist?list=PL123',
    );
    await tester.tap(find.byTooltip('解析链接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('First'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载 1 首'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已完成'), findsOneWidget);
    await tester.tap(find.text('本地'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second.mp3'));
    await tester.pump();
    expect(calls, ['load', 'download', 'history', 'open']);
  });
}
