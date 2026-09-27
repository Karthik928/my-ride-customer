import 'package:flutter_test/flutter_test.dart';
import 'package:myride/core/launch_flow.dart';
import 'package:myride/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no token at all sends a fresh install to login', () async {
    SharedPreferences.setMockInitialValues({});

    expect(await LaunchFlow.initialRoute(), '/login');
  });

  test('a verified OTP with an unfinished profile resumes Create Account',
      () async {
    SharedPreferences.setMockInitialValues({
      StorageService.legacyTokenKey: 'tok',
      StorageService.profileCompleteKey: false,
    });

    expect(await LaunchFlow.initialRoute(), '/create-account');
  });

  test('a finished account opens Home', () async {
    SharedPreferences.setMockInitialValues({
      StorageService.legacyTokenKey: 'tok',
      StorageService.profileCompleteKey: true,
    });

    expect(await LaunchFlow.initialRoute(), '/home');
  });

  test('an install predating the flag is left alone', () async {
    SharedPreferences.setMockInitialValues({StorageService.legacyTokenKey: 'tok'});

    expect(await LaunchFlow.initialRoute(), '/home');
  });

  test('logging out drops the flag with the token', () async {
    SharedPreferences.setMockInitialValues({
      StorageService.legacyTokenKey: 'tok',
      StorageService.profileCompleteKey: false,
    });

    await StorageService.clear();

    expect(await LaunchFlow.initialRoute(), '/login');
  });
}
