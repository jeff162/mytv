// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../server/server_connection_service.dart';

class TaskErrorPolicy {
  const TaskErrorPolicy._();

  static Duration retryDelayForTask(String taskKind) {
    switch (taskKind) {
      case 'sync':
        return const Duration(minutes: 5);
      case 'tmdb-refresh':
        return const Duration(minutes: 15);
      default:
        return const Duration(minutes: 5);
    }
  }

  static bool isLikelyOfflineError(Object error) {
    if (error is SocketException || error is TimeoutException) {
      return true;
    }
    // A different server at the address: this device is not connected to
    // its own until the user agrees to switch, so it is handled as offline.
    if (error is ServerIdentityMismatchException) return true;
    // A server that speaks another protocol refuses every request until one
    // side is updated, so it is handled as offline and nothing is dropped.
    if (error is ProtocolMismatchException) return true;

    if (error is http.ClientException) {
      final message = error.message.toLowerCase();
      return message.contains('failed host lookup') ||
          message.contains('connection refused') ||
          message.contains('network is unreachable') ||
          message.contains('socketexception') ||
          message.contains('timed out') ||
          _isBrowserNetworkError(message);
    }

    final text = error.toString().toLowerCase();
    return text.contains('failed host lookup') ||
        text.contains('socketexception') ||
        text.contains('timed out') ||
        text.contains('connection refused') ||
        text.contains('network is unreachable') ||
        text.contains('expected json') ||
        text.contains('received html') ||
        text.contains('invalid response') ||
        _isBrowserNetworkError(text);
  }

  // In the web build a failed request reports the browser's own message,
  // which says nothing about why: Chrome's "Failed to fetch", Safari's
  // "Load failed", Firefox's "NetworkError when attempting to fetch".
  static bool _isBrowserNetworkError(String message) {
    return message.contains('failed to fetch') ||
        message.contains('load failed') ||
        message.contains('networkerror') ||
        message.contains('xmlhttprequest error');
  }
}
