import 'package:flutter/foundation.dart';

/// Parses an API base URL and allows plain HTTP only in debug builds.
Uri? parseBackendBaseUrl(String value, {bool? debugBuild}) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.scheme != 'https' && uri.scheme != 'http')) {
    return null;
  }
  if (uri.scheme == 'http' && !(debugBuild ?? kDebugMode)) return null;
  if (uri.scheme == 'http' && !_isPrivateDevelopmentHost(uri.host)) return null;
  return uri;
}

bool _isPrivateDevelopmentHost(String host) {
  if (host == 'localhost' || host == '::1') return true;
  final parts = host.split('.').map((part) => int.tryParse(part)).toList();
  if (parts.length != 4 ||
      parts.any((part) => part == null || part < 0 || part > 255)) {
    return false;
  }
  final first = parts[0]!;
  final second = parts[1]!;
  return first == 10 ||
      (first == 192 && second == 168) ||
      (first == 172 && second >= 16 && second <= 31) ||
      first == 127;
}
