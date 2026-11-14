// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:io';

import 'package:flutter/foundation.dart';

/// Best-effort development `.env` reader.
///
/// Native devices should get their runtime configuration from persisted device
/// settings. This reader exists only to reduce typing during local development,
/// so missing or unreadable files are treated the same as an empty environment.
class DevEnv {
  DevEnv({this.fileName = '.env'});

  final String fileName;
  Map<String, String>? _values;

  Future<String?> read(String key) async {
    final values = _values ??= await _load();
    final value = values[key]?.trim();
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<Map<String, String>> _load() async {
    // A browser has no files to read.
    if (kIsWeb) return const {};
    final file = File(fileName);
    try {
      if (!await file.exists()) return const {};
      final lines = await file.readAsLines();
      return _parse(lines);
    } catch (_) {
      return const {};
    }
  }

  Map<String, String> _parse(List<String> lines) {
    final values = <String, String>{};
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

      final normalized = trimmed.startsWith('export ')
          ? trimmed.substring('export '.length).trim()
          : trimmed;
      final separator = normalized.indexOf('=');
      if (separator <= 0) continue;

      final key = normalized.substring(0, separator).trim();
      final value = _unquote(normalized.substring(separator + 1).trim());
      if (key.isNotEmpty) values[key] = value;
    }
    return values;
  }

  String _unquote(String value) {
    if (value.length < 2) return value;
    final first = value[0];
    final last = value[value.length - 1];
    if ((first == '"' && last == '"') || (first == "'" && last == "'")) {
      return value.substring(1, value.length - 1);
    }
    return value;
  }
}
