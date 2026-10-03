import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/token_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const key = 'spotify_refresh_token';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('write then read uses the secure store, not preferences', () async {
    final store = TokenStore();
    await store.write('abc');
    expect(await store.read(), 'abc');
    expect((await SharedPreferences.getInstance()).getString(key), isNull);
    expect(await const FlutterSecureStorage().read(key: key), 'abc');
  });

  test('a token saved by an older version is migrated out of preferences',
      () async {
    SharedPreferences.setMockInitialValues({key: 'old-token'});
    final store = TokenStore();
    expect(await store.read(), 'old-token');
    expect((await SharedPreferences.getInstance()).getString(key), isNull);
    expect(await const FlutterSecureStorage().read(key: key), 'old-token');
  });

  test('delete clears both stores', () async {
    SharedPreferences.setMockInitialValues({key: 'old-token'});
    FlutterSecureStorage.setMockInitialValues({key: 'new-token'});
    final store = TokenStore();
    await store.delete();
    expect(await store.read(), isNull);
  });
}
