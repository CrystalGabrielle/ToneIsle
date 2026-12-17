import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toneisle/infrastructure/file_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel('com.toneisle/files');

  setUp(() {
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('createDocument 按原生 Map 契约解析 uri', () async {
    MethodCall? seen;
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      seen = call;
      return <Object?, Object?>{
        'uri': 'content://com.android.externalstorage.documents/document/primary%3ADownload%2Fa.mp3',
        'displayName': 'a.mp3',
        'sizeBytes': 140600,
      };
    });

    final String? uri = await const NativeFileService()
        .createDocument(fileName: 'a.mp3', mime: 'audio/mpeg');

    expect(seen?.method, 'createDocument');
    expect(seen?.arguments, <String, Object?>{'fileName': 'a.mp3', 'mime': 'audio/mpeg'});
    expect(uri, contains('Download'));
  });

  test('createDocument 用户取消时返回 null', () async {
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async => null);

    expect(await const NativeFileService().createDocument(fileName: 'a.mp3', mime: 'audio/mpeg'),
        isNull);
  });

  test('createDocument 返回空 uri 时返回 null（不触发写回）', () async {
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      return <Object?, Object?>{'uri': '', 'displayName': 'a.mp3'};
    });

    expect(await const NativeFileService().createDocument(fileName: 'a.mp3', mime: 'audio/mpeg'),
        isNull);
  });
}
