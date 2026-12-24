import 'package:ai_finance_app/services/backend_endpoint_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('allows private-network HTTP in debug builds', () {
    expect(
      parseBackendBaseUrl('http://192.168.1.20:5000', debugBuild: true),
      Uri.parse('http://192.168.1.20:5000'),
    );
  });

  test('rejects HTTP outside debug builds', () {
    expect(
      parseBackendBaseUrl('http://192.168.1.20:5000', debugBuild: false),
      isNull,
    );
  });

  test('rejects non-private HTTP hosts even in debug builds', () {
    expect(
      parseBackendBaseUrl('http://api.example.test', debugBuild: true),
      isNull,
    );
  });

  test('accepts HTTPS and rejects malformed or credentialed URLs', () {
    expect(
      parseBackendBaseUrl('https://api.example.test', debugBuild: false),
      Uri.parse('https://api.example.test'),
    );
    expect(parseBackendBaseUrl('not a URL', debugBuild: true), isNull);
    expect(
      parseBackendBaseUrl('https://user:password@example.test', debugBuild: true),
      isNull,
    );
  });
}
