import 'dart:io';

import '../../core/logging/app_logger.dart';
import '../../core/relay/relay_client.dart';
import '../../core/relay/relay_events.dart';
import '../../core/storage/secure_storage.dart';
import '../../data/models/saved_connection.dart';
import '../../data/models/zcode_account.dart';
import '../../data/models/zcode_session.dart';

/// 认证 Repository
class AuthRepository {
  final SecureStorageService _storage;

  AuthRepository(this._storage);

  Future<ZcodeSession?> restoreSession() async {
    return _storage.getSession();
  }

  Future<void> saveSession(ZcodeSession session) =>
      _storage.saveSession(session);

  Future<void> clearSession() => _storage.clearSession();

  // ── 账号登录 (桌面端 3.16+/4.x OAuth) ──────────────────

  /// 恢复已存储的账号凭据 (未登录返回 null)
  Future<ZcodeAccount?> restoreAccount() => _storage.getAccount();

  /// 持久化账号凭据 (OAuth 换票成功后调用)
  Future<void> saveAccount(ZcodeAccount account) =>
      _storage.saveAccount(account);

  /// 清除账号凭据 (退出账号登录)
  Future<void> clearAccount() => _storage.clearAccount();

  /// HTTP GET 拿 Set-Cookie (acw_tc 等)
  ///
  /// APP 不需要用户手动输入 cookie — 访问连接地址时服务器自动下发。
  Future<String> _fetchCookie(String urlString) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(urlString));
      req.headers.set('user-agent', 'Mozilla/5.0');
      final res = await req.close();
      await res.drain<void>();

      // 收集所有 set-cookie
      final cookies = <String>[];
      for (final h in res.headers[HttpHeaders.setCookieHeader] ?? <String>[]) {
        final part = h.split(';').first.trim();
        if (part.isNotEmpty) cookies.add(part);
      }
      appLog.d(
        '[Auth] _fetchCookie: HTTP ${res.statusCode}, set-cookie ${cookies.length} 条',
      );
      return cookies.join('; ');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> logout() async {
    await _storage.clearSession();
  }

  // ── 多远程连接 ──────────────────────────────────────────

  /// 已保存的连接列表 (按最近使用倒序)
  Future<List<SavedConnection>> listConnections() {
    return _storage.getConnections();
  }

  /// 保存/更新一条连接 (按 deviceSid 去重, 更新 lastUsedAt 与最新 URL)
  Future<void> addConnection(String loginUrl, ZcodeSession session) async {
    final conns = await _storage.getConnections();
    final fresh = SavedConnection.fromUrl(loginUrl);
    final idx = conns.indexWhere((c) => c.id == fresh.id);
    if (idx >= 0) {
      // 保留用户改过的 label, 更新 URL 与时间
      conns[idx] = conns[idx].copyWith(
        loginUrl: fresh.loginUrl,
        lastUsedAt: DateTime.now(),
      );
    } else {
      conns.insert(0, fresh);
    }
    await _storage.saveConnections(conns);
  }

  Future<void> deleteConnection(String id) async {
    final conns = await _storage.getConnections();
    await _storage.saveConnections([
      for (final c in conns)
        if (c.id != id) c,
    ]);
  }

  Future<void> renameConnection(String id, String label) async {
    final conns = await _storage.getConnections();
    final idx = conns.indexWhere((c) => c.id == id);
    if (idx < 0) return;
    conns[idx] = conns[idx].copyWith(label: label.trim());
    await _storage.saveConnections(conns);
  }

  /// 旧链路的「切换连接」已随扫码/hash 认证一并退役 (桌面端 4.x) —
  /// 现在换设备走账号链路的设备选择页 (AppRoutes.devicePicker)。
  @Deprecated('4.x 改用账号链路: 请走设备选择页')
  Future<ZcodeSession> reconnect(SavedConnection conn) async {
    throw UnsupportedError('旧连接链路已退役, 请在设备选择页切换设备');
  }
}

/// 工作区 Repository
class WorkspaceRepository {
  final RelayClient _relay;

  WorkspaceRepository(this._relay);

  /// Bootstrap — 获取工作区和任务列表
  Future<Map<String, dynamic>> bootstrap() async {
    await _relay.connect();
    return _relay.bootstrap();
  }

  /// 刷新工作区列表
  Future<Map<String, dynamic>> refresh() async {
    return _relay.requestWorkspaceList();
  }

  /// 打开工作区桥接
  Future<Map<String, dynamic>> openWorkspace(
    String workspaceKey, {
    String? taskId,
  }) async {
    return _relay.openWorkspaceBridge(workspaceKey, taskId: taskId);
  }
}

/// 聊天 Repository (实测 2026-06-15)
///
/// 发消息: zcode-task.enqueueTaskCommand → 立即入队, 流式回复走事件订阅
/// 加载历史: zcode-task.getTaskSnapshotWithEtag → snapshot.messages[]
class ChatRepository {
  final RelayClient _relay;

  ChatRepository(this._relay);

  /// 发送消息
  ///
  /// 返回 {accepted:true, command:{commandId, taskId, traceId, queryId}}。
  /// AI 的回复通过 [RelayClient.onSessionEvent] 流接收。
  Future<Map<String, dynamic>> sendMessage({
    required String taskId,
    required String workspacePath,
    required String content,
  }) {
    return _relay.enqueueTaskCommand(
      taskId: taskId,
      workspacePath: workspacePath,
      content: content,
    );
  }

  /// 加载历史消息
  ///
  /// 返回 {snapshot:{meta, messages[]}, etag}。
  /// messages 含 role/content/thought/parts/model/turnIndex。
  Future<Map<String, dynamic>> loadHistory({
    required String taskId,
    required String workspacePath,
    int messageLimit = 50,
    String? etag,
  }) {
    return _relay.getTaskSnapshot(
      taskId: taskId,
      workspacePath: workspacePath,
      messageLimit: messageLimit,
      etag: etag,
    );
  }

  /// 订阅 session 事件流 (AI 回复)
  Future<Stream<SessionEvent>> subscribeEvents({
    required String workspacePath,
    required String sessionId,
  }) {
    return _relay.subscribeSessionEvents(
      workspacePath: workspacePath,
      sessionId: sessionId,
    );
  }
}
