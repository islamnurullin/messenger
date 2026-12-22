/// Модели данных, совпадающие с сериализаторами бэкенда.
///
/// Имена полей — ровно как в JSON API (snake_case), чтобы не держать в голове
/// два словаря при чтении `web/src/lib/api/types.ts` и этого файла.
library;

class User {
  const User({
    required this.id,
    required this.username,
    required this.displayName,
    required this.name,
    required this.bio,
    this.avatar,
  });

  final int id;
  final String username;
  final String displayName;
  final String name;
  final String bio;
  final String? avatar;

  factory User.fromJson(Map<String, dynamic> json) {
    final username = json['username'] as String? ?? '';
    return User(
      id: json['id'] as int,
      username: username,
      displayName: json['display_name'] as String? ?? '',
      // Бэкенд отдаёт name сам (display_name или username), но старые
      // кэшированные записи могли этого поля не иметь.
      name: json['name'] as String? ?? username,
      bio: json['bio'] as String? ?? '',
      avatar: json['avatar'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'display_name': displayName,
    'name': name,
    'bio': bio,
    'avatar': avatar,
  };
}

class AuthResponse {
  const AuthResponse({
    required this.user,
    required this.access,
    required this.refresh,
  });

  final User user;
  final String access;
  final String refresh;

  factory AuthResponse.fromJson(Map<String, dynamic> json) => AuthResponse(
    user: User.fromJson(json['user'] as Map<String, dynamic>),
    access: json['access'] as String,
    refresh: json['refresh'] as String,
  );
}

class Chat {
  const Chat({
    required this.id,
    required this.type,
    required this.title,
    required this.lastSeq,
    required this.unread,
    required this.lastReadSeq,
    required this.peer,
    required this.memberCount,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String type;
  final String title;
  final int lastSeq;
  final int unread;
  final int lastReadSeq;
  final User? peer;
  final int memberCount;
  final String createdAt;
  final String updatedAt;

  bool get isDirect => type == 'direct';

  factory Chat.fromJson(Map<String, dynamic> json) => Chat(
    id: json['id'] as int,
    type: json['type'] as String? ?? 'direct',
    title: json['title'] as String? ?? '',
    lastSeq: json['last_seq'] as int? ?? 0,
    unread: json['unread'] as int? ?? 0,
    lastReadSeq: json['last_read_seq'] as int? ?? 0,
    peer: json['peer'] == null
        ? null
        : User.fromJson(json['peer'] as Map<String, dynamic>),
    memberCount: json['member_count'] as int? ?? 0,
    createdAt: json['created_at'] as String? ?? '',
    updatedAt: json['updated_at'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'title': title,
    'last_seq': lastSeq,
    'unread': unread,
    'last_read_seq': lastReadSeq,
    'peer': peer?.toJson(),
    'member_count': memberCount,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };

  Chat copyWith({
    int? lastSeq,
    int? unread,
    int? lastReadSeq,
    int? memberCount,
    String? updatedAt,
  }) => Chat(
    id: id,
    type: type,
    title: title,
    lastSeq: lastSeq ?? this.lastSeq,
    unread: unread ?? this.unread,
    lastReadSeq: lastReadSeq ?? this.lastReadSeq,
    peer: peer,
    memberCount: memberCount ?? this.memberCount,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

class ChatMember {
  const ChatMember({
    required this.user,
    required this.role,
    required this.lastReadSeq,
    required this.joinedAt,
  });

  final User user;
  final String role;
  final int lastReadSeq;
  final String joinedAt;

  factory ChatMember.fromJson(Map<String, dynamic> json) => ChatMember(
    user: User.fromJson(json['user'] as Map<String, dynamic>),
    role: json['role'] as String? ?? 'member',
    lastReadSeq: json['last_read_seq'] as int? ?? 0,
    joinedAt: json['joined_at'] as String? ?? '',
  );
}

class Message {
  const Message({
    required this.id,
    required this.seq,
    required this.sender,
    required this.body,
    required this.createdAt,
  });

  final int id;
  final int seq;
  final User? sender;
  final String body;
  final String createdAt;

  factory Message.fromJson(Map<String, dynamic> json) => Message(
    id: json['id'] as int,
    seq: json['seq'] as int,
    sender: json['sender'] == null
        ? null
        : User.fromJson(json['sender'] as Map<String, dynamic>),
    body: json['body'] as String? ?? '',
    createdAt: json['created_at'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'seq': seq,
    'sender': sender?.toJson(),
    'body': body,
    'created_at': createdAt,
  };
}

class MessagesPage {
  const MessagesPage({
    required this.messages,
    required this.hasMore,
    this.oldestSeq,
    this.newestSeq,
  });

  final List<Message> messages;
  final bool hasMore;
  final int? oldestSeq;
  final int? newestSeq;

  factory MessagesPage.fromJson(Map<String, dynamic> json) => MessagesPage(
    messages: (json['messages'] as List<dynamic>? ?? const [])
        .map((e) => Message.fromJson(e as Map<String, dynamic>))
        .toList(),
    hasMore: json['has_more'] as bool? ?? false,
    oldestSeq: json['oldest_seq'] as int?,
    newestSeq: json['newest_seq'] as int?,
  );
}

class RealtimeToken {
  const RealtimeToken({required this.token, required this.wsUrl});

  final String token;
  final String wsUrl;

  factory RealtimeToken.fromJson(Map<String, dynamic> json) => RealtimeToken(
    token: json['token'] as String,
    wsUrl: json['ws_url'] as String,
  );
}

class MarkReadResult {
  const MarkReadResult({
    required this.lastReadSeq,
    required this.unread,
    required this.updated,
  });

  final int lastReadSeq;
  final int unread;
  final bool updated;

  factory MarkReadResult.fromJson(Map<String, dynamic> json) => MarkReadResult(
    lastReadSeq: json['last_read_seq'] as int? ?? 0,
    unread: json['unread'] as int? ?? 0,
    updated: json['updated'] as bool? ?? false,
  );
}
