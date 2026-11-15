// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

class AuthState {
  const AuthState({
    required this.accountId,
    required this.isAuthenticated,
    this.token,
  });

  final String accountId;
  final bool isAuthenticated;
  final String? token;

  /// The headers that identify this account on every request to the
  /// server.
  Map<String, String> get requestHeaders => {
    'x-account-id': accountId,
    if (isAuthenticated && token != null && token!.isNotEmpty)
      'authorization': 'Bearer $token',
  };

  AuthState copyWith({
    String? accountId,
    bool? isAuthenticated,
    String? token,
  }) {
    return AuthState(
      accountId: accountId ?? this.accountId,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      token: token ?? this.token,
    );
  }

  static const AuthState localUnauthenticated = AuthState(
    accountId: 'local',
    isAuthenticated: false,
    token: null,
  );
}
