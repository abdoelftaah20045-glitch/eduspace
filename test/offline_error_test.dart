import 'dart:async';
import 'dart:io';

import 'package:eduspace_app/features/tenancy/limit_messages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// A phone with no signal must not be told that "something went wrong": the
/// same tap cannot work, so the sentence has to say what to fix.
void main() {
  test('a socket failure is the connection', () {
    expect(isOfflineError(const SocketException('nope')), isTrue);
  });

  test('an http client failure is the connection', () {
    expect(isOfflineError(http.ClientException('closed')), isTrue);
  });

  test('a timeout is the connection', () {
    expect(isOfflineError(TimeoutException('slow')), isTrue);
  });

  test('a wrapped socket message is still the connection', () {
    expect(isOfflineError(Exception('SocketException: Failed host lookup')), isTrue);
    expect(isOfflineError(Exception('Connection refused')), isTrue);
  });

  test('the other ways a phone loses the network are the connection too', () {
    expect(isOfflineError(Exception('Connection reset by peer')), isTrue);
    expect(isOfflineError(Exception('Broken pipe')), isTrue);
    expect(
        isOfflineError(Exception('Temporary failure in name resolution')),
        isTrue);
    expect(isOfflineError(Exception('XMLHttpRequest error.')), isTrue);
    expect(isOfflineError(Exception('TimeoutException after 0:00:15')), isTrue);
  });

  test('a refusal from the server is not the connection', () {
    expect(isOfflineError(Exception('row level security')), isFalse);
    expect(isOfflineError(Exception('duplicate key value')), isFalse);
    expect(isOfflineError(Exception('limit_students')), isFalse);
    // The server's own statement timeout is not the phone's connection.
    expect(
        isOfflineError(Exception('canceling statement due to statement timeout')),
        isFalse);
  });
}
