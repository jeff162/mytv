// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_database.dart';
import 'auth_models.dart';

class AuthService {
  AuthService({required this.database});

  final LocalDatabase database;
  AuthState _state = AuthState.localUnauthenticated;

  AuthState get currentState => _state;

  Future<void> initialize() async {
    final persisted = await _loadPersistedAuth();
    _state = persisted ?? AuthState.localUnauthenticated;
  }

  Future<void> setAuthenticatedState({
    required String accountId,
    String? token,
  }) async {
    _state = AuthState(
      accountId: accountId,
      isAuthenticated: true,
      token: token,
    );
    await _persistAuth(_state);
  }

  Future<void> clearAuth() async {
    _state = AuthState.localUnauthenticated;
    await database.setSetting(key: 'auth.accountId', value: '');
    await database.setSetting(key: 'auth.token', value: '');
    await database.setSetting(key: 'auth.isAuthenticated', value: 'false');
  }

  Future<AuthState?> _loadPersistedAuth() async {
    final accountId = await database.getSetting('auth.accountId');
    final token = await database.getSetting('auth.token');
    final isAuthStr = await database.getSetting('auth.isAuthenticated');

    if (accountId == null || accountId.isEmpty) {
      return null;
    }

    final isAuth = isAuthStr == 'true';
    if (!isAuth) return null;

    return AuthState(accountId: accountId, isAuthenticated: true, token: token);
  }

  Future<void> _persistAuth(AuthState state) async {
    await database.setSetting(key: 'auth.accountId', value: state.accountId);
    await database.setSetting(
      key: 'auth.isAuthenticated',
      value: state.isAuthenticated ? 'true' : 'false',
    );
    if (state.token != null && state.token!.isNotEmpty) {
      await database.setSetting(key: 'auth.token', value: state.token!);
    } else {
      await database.setSetting(key: 'auth.token', value: '');
    }
  }
}
