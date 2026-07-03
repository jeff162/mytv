class AppProfile {
  const AppProfile({
    required this.id,
    required this.name,
    this.avatar,
  });

  final String id;
  final String name;
  final String? avatar;

  factory AppProfile.fromJson(Map<String, Object?> json) {
    return AppProfile(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? 'Unnamed',
      avatar: json['avatar'] as String?,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'name': name,
      'avatar': avatar,
    };
  }
}

class SessionBootstrapResult {
  const SessionBootstrapResult({
    required this.authorizationRequired,
    required this.accountId,
    required this.instanceId,
    required this.mdnsName,
    required this.profiles,
    required this.activeProfileId,
  });

  final bool authorizationRequired;
  final String accountId;
  final String instanceId;
  final String? mdnsName;
  final List<AppProfile> profiles;
  final String? activeProfileId;
}
