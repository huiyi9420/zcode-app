// 登录/连接流程测试 — 扫码与粘贴链接直接关联、设备选择页的空状态与失败横幅、
// 登录页的三个入口、账号体系选择页的顺序与提示。
//
// 背景: 桌面端 4.x 设备列表按账号隔离。桌面端与 App 的 userId 同取换票响应的
// user.user_id, 设备记录也不会因为停止远程控制被删 —— 「账号登录后提示没有
// 桌面端设备」基本就是两边登录的不是同一个账号。二维码/链接里带着设备编号,
// 所以扫码这条路不依赖设备列表: 直接连, 由握手时的服务端裁决, 失败时再把
// 「握手上说的」和「设备列表看到的」合起来给出原因与出路 (见 connect_failure_test)。
// 这里用 dio 拦截器打桩设备列表接口 (不触网), 验证界面把身份、原因和出路都摆出来。
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zcode_app/core/network/remote_pairing_url.dart';
import 'package:zcode_app/core/network/zcode_account_api.dart';
import 'package:zcode_app/core/network/zcode_account_identity.dart';
import 'package:zcode_app/core/relay/relay_auth_error.dart';
import 'package:zcode_app/core/storage/secure_storage.dart';
import 'package:zcode_app/data/models/zcode_account.dart';
import 'package:zcode_app/features/auth/connect_device.dart';
import 'package:zcode_app/features/auth/connect_failure.dart';
import 'package:zcode_app/features/auth/screens/account_login_screen.dart';
import 'package:zcode_app/features/auth/screens/connect_failure_view.dart';
import 'package:zcode_app/features/auth/screens/device_picker_screen.dart';
import 'package:zcode_app/features/auth/screens/login_screen.dart';
import 'package:zcode_app/providers/app_providers.dart';
import 'package:zcode_app/shared/theme/app_design_tokens.dart';
import 'package:zcode_app/shared/theme/app_router.dart';

/// 内存版 FlutterSecureStorage (只覆写 read/write/delete, 不触 platform channel)
class _FakeSecureStorage extends FlutterSecureStorage {
  final Map<String, String> store = {};

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => store[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    store.remove(key);
  }
}

/// 设备列表接口的一条设备 (GET /api/v1/remote/device 的元素形状)
Map<String, dynamic> deviceJson(
  String sid, {
  bool online = true,
  String mid = 'mid_1',
}) => {
  'device_sid': sid,
  'device_mid': mid,
  'online': online,
  'created_at': 1700000000,
  'meta': {'name': '示例的 Mac', 'platform': 'darwin', 'version': '4.2.0'},
};

Map<String, dynamic> listOf(List<Map<String, dynamic>> devices) => {
  'code': 0,
  'msg': 'ok',
  'data': devices,
};

/// 应答可变的打桩 (自动刷新的测试要中途换应答)
ZcodeAccountApi stubApiWith(Object Function() reply) => ZcodeAccountApi()
  ..dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) => handler.resolve(
        Response<dynamic>(
          requestOptions: options,
          statusCode: 200,
          data: reply(),
        ),
      ),
    ),
  );

/// 任意请求都直接回 [reply] 的账号 API (不触网)
ZcodeAccountApi stubApi(Object reply) => stubApiWith(() => reply);

ZcodeAccountApi failingApi() => ZcodeAccountApi()
  ..dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) => handler.reject(
        DioException(requestOptions: options, error: 'network down'),
      ),
    ),
  );

/// 一律回某个 HTTP 状态码的账号 API
ZcodeAccountApi statusApi(int status) => ZcodeAccountApi()
  ..dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) => handler.resolve(
        Response<dynamic>(requestOptions: options, statusCode: status),
      ),
    ),
  );

/// 已用 BigModel 账号登录过的本地存储
Map<String, String> bigmodelStore() => {
  'zcode_account_jwt': 'jwt_stub',
  'zcode_account_provider': 'bigmodel',
  'zcode_account_user': jsonEncode({
    'name': '阿测',
    'user_id': '70000000000001234',
  }),
};

const _sid = 'd_A1b2C3d4E5f6G7h8I9j0K1';
const _target = RemotePairingUrl(
  deviceSid: _sid,
  deviceMid: 'mid_1',
  deviceName: '示例的 Mac',
  appVersion: '4.2.0',
);
const _account = ZcodeAccount(
  jwt: 'jwt_stub',
  provider: 'bigmodel',
  userInfo: {'name': '阿测', 'user_id': '70000000000001234'},
);
const _identity = AccountIdentity(
  providerLabel: 'BigModel',
  provider: 'bigmodel',
  name: '阿测',
  id: '70000000000001234',
);

/// 「扫码后被服务端拒绝, 且设备不在当前账号名下」的定性
final _accountMismatch = explainConnectFailure(
  relayAuthExceptionFor('AUTH_FAILED'),
  evidence: const ConnectEvidence(
    deviceSid: _sid,
    deviceName: '示例的 Mac',
    ownership: DeviceOwnership.notOwned,
    identity: _identity,
    source: ConnectSource.scan,
  ),
);

/// 扫码得到的完整旁证: 带着完整目标, 换账号后能自动回到这一台
const _scanEvidence = ConnectEvidence(
  deviceSid: _sid,
  deviceName: '示例的 Mac',
  ownership: DeviceOwnership.notOwned,
  identity: _identity,
  source: ConnectSource.scan,
  pairingTarget: _target,
);

/// 换过账号体系后仍被拒 (多半二维码刷新了)
final _staleTarget = explainConnectFailure(
  relayAuthExceptionFor('AUTH_FAILED'),
  evidence: const ConnectEvidence(
    deviceSid: _sid,
    deviceName: '示例的 Mac',
    ownership: DeviceOwnership.notOwned,
    identity: _identity,
    source: ConnectSource.scan,
    pairingTarget: _target,
    afterProviderSwitch: true,
  ),
);

/// 落点桩页面: 文本是路由名
Widget _stub(String text) => Scaffold(body: Center(child: Text(text)));

/// 一个按钮触发 [onPress] 的页面
Widget _launcher(VoidCallback onPress, {String label = 'LAUNCH'}) => Scaffold(
  body: Center(
    child: FilledButton(onPressed: onPress, child: Text(label)),
  ),
);

GoRouter _router({required Widget home}) => GoRouter(
  initialLocation: '/home',
  routes: [
    GoRoute(path: '/home', builder: (_, __) => home),
    GoRoute(path: AppRoutes.splash, builder: (_, __) => _stub('SPLASH_STUB')),
    GoRoute(
      path: AppRoutes.accountLogin,
      builder: (_, __) => _stub('LOGIN_STUB'),
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester,
  GoRouter router, {
  Map<String, String> store = const {},
  List<Override> overrides = const [],
}) async {
  final fake = _FakeSecureStorage()..store.addAll(store);
  // 手机尺寸的视口: 空状态内容较高, 默认的 800×600 里底部按钮会落到屏幕外
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        secureStorageProvider.overrideWithValue(SecureStorageService(fake)),
        ...overrides,
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

ProviderContainer _containerOf(WidgetTester tester, String text) =>
    ProviderScope.containerOf(tester.element(find.text(text)));

/// 打桩系统剪贴板通道: [onCall] 返回该方法调用的应答 (其余回 null)
void _stubClipboard(WidgetTester tester, Object? Function(MethodCall) onCall) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => onCall(call),
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

void main() {
  group('归属核对 checkDeviceOwnership', () {
    test('设备在账号名下: 在线 / 离线', () async {
      final api = stubApi(
        listOf([deviceJson('d_online'), deviceJson('d_off', online: false)]),
      );
      expect(
        await checkDeviceOwnership(jwt: 'j', deviceSid: 'd_online', api: api),
        DeviceOwnership.ownedOnline,
      );
      expect(
        await checkDeviceOwnership(jwt: 'j', deviceSid: 'd_off', api: api),
        DeviceOwnership.ownedOffline,
      );
    });

    test('列表为空 / 不含该设备 → notOwned (账号不一致的直接表现)', () async {
      final empty = stubApi(listOf([]));
      expect(
        await checkDeviceOwnership(jwt: 'j', deviceSid: 'd_x', api: empty),
        DeviceOwnership.notOwned,
      );
      final other = stubApi(listOf([deviceJson('d_other')]));
      expect(
        await checkDeviceOwnership(jwt: 'j', deviceSid: 'd_x', api: other),
        DeviceOwnership.notOwned,
      );
    });

    test('列表查询失败 → unknown (不阻塞, 放行直连)', () async {
      expect(
        await checkDeviceOwnership(jwt: 'j', deviceSid: 'd_x', api: failingApi()),
        DeviceOwnership.unknown,
      );
    });
  });

  group('设备选择页', () {
    Future<void> pumpPicker(
      WidgetTester tester, {
      required ZcodeAccountApi api,
      String? notice,
      ConnectFailure? failure,
      ConnectEvidence? evidence,
    }) async {
      final router = GoRouter(
        initialLocation: '/picker',
        routes: [
          GoRoute(
            path: '/picker',
            builder: (_, __) => DevicePickerScreen(api: api),
          ),
          GoRoute(
            path: AppRoutes.splash,
            builder: (_, __) => _stub('SPLASH_STUB'),
          ),
          GoRoute(
            path: AppRoutes.accountLogin,
            builder: (_, __) => _stub('LOGIN_STUB'),
          ),
        ],
      );
      await _pump(
        tester,
        router,
        store: bigmodelStore(),
        overrides: [
          if (notice != null)
            devicePickerNoticeProvider.overrideWith((_) => notice),
          if (failure != null)
            connectFailureProvider.overrideWith((_) => failure),
          if (evidence != null)
            connectEvidenceProvider.overrideWith((_) => evidence),
        ],
      );
    }

    testWidgets('列表为空: 当前登录身份、服务器返回几台、原因与出路', (tester) async {
      await pumpPicker(tester, api: stubApi(listOf([])));

      expect(find.text('当前账号下没有桌面端'), findsOneWidget);
      // 页首横幅 + 空状态各写一次「当前登录的是谁」— 用户据此判断该不该换账号
      expect(find.textContaining('当前登录：BigModel · 阿测'), findsNWidgets(2));
      // 事实: 服务器确实返回了 0 台 (不是加载失败的含糊话)
      expect(find.textContaining('服务器返回 0 台设备'), findsOneWidget);
      expect(find.textContaining('同一个账号'), findsOneWidget);
      // 出路: 扫码连接 / 粘贴链接 / 刷新 / 改用另一个账号体系 / 切换账号
      expect(find.text('扫码连接'), findsOneWidget);
      expect(find.text('粘贴链接'), findsOneWidget);
      expect(find.text('刷新'), findsOneWidget);
      // 当前是 BigModel → 直接给出「改用 Z.ai 登录」
      expect(find.text('改用 Z.ai 登录'), findsOneWidget);
      expect(find.text('切换账号'), findsNWidgets(2));
      expect(find.text('复制诊断信息'), findsOneWidget);
    });

    testWidgets('返回形状与预期不符: 如实说明, 不装作「就是没有设备」', (tester) async {
      await pumpPicker(
        tester,
        api: stubApi({'code': 0, 'msg': 'ok', 'data': null}),
      );
      expect(find.text('当前账号下没有桌面端'), findsOneWidget);
      expect(find.textContaining('data=null'), findsOneWidget);
      expect(find.textContaining('服务器返回 0 台设备'), findsNothing);
    });

    testWidgets('服务器有返回但记录认不出: 如实说「返回了几条」, 不说成 0 台', (
      tester,
    ) async {
      await pumpPicker(
        tester,
        api: stubApi({'code': 0, 'msg': 'ok', 'data': ['x']}),
      );
      expect(find.text('当前账号下没有桌面端'), findsOneWidget);
      expect(find.textContaining('服务器返回了 1 条记录'), findsOneWidget);
      expect(find.textContaining('服务器返回 0 台设备'), findsNothing);
    });

    testWidgets('列表为空时自动刷新: 桌面端上报后自己出现', (tester) async {
      var reply = listOf([]);
      await pumpPicker(tester, api: stubApiWith(() => reply));
      expect(find.text('当前账号下没有桌面端'), findsOneWidget);

      // 用户去电脑上打开了「移动端远程控制」→ 设备出现在列表里
      reply = listOf([deviceJson(_sid)]);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      expect(find.text('示例的 Mac'), findsOneWidget);
      expect(find.text('当前账号下没有桌面端'), findsNothing);
    });

    testWidgets('启动握手失败转来时: 顶部显示失败原因', (tester) async {
      await pumpPicker(
        tester,
        api: stubApi(listOf([])),
        notice: '桌面端不在线: 请在电脑上的 ZCode 桌面端打开「移动端远程控制」',
      );
      expect(find.textContaining('上次连接失败：桌面端不在线'), findsOneWidget);
      // 没有可重试的会话 → 不给「重试」
      expect(find.text('重试'), findsNothing);
    });

    testWidgets('定性为账号不一致: 横幅给「改用 Z.ai 登录」, 点了带着原因去登录页', (
      tester,
    ) async {
      await pumpPicker(
        tester,
        api: stubApi(listOf([])),
        notice: _accountMismatch.message,
        failure: _accountMismatch,
      );
      expect(find.textContaining('上次连接失败：服务端拒绝了连接'), findsOneWidget);

      // 横幅一个 + 空状态一个 (当前是 BigModel → 改用 Z.ai)
      expect(find.text('改用 Z.ai 登录'), findsNWidgets(2));
      await tester.tap(find.text('改用 Z.ai 登录').first);
      await tester.pumpAndSettle();

      expect(find.text('LOGIN_STUB'), findsOneWidget);
      final container = _containerOf(tester, 'LOGIN_STUB');
      final hint = container.read(loginHintProvider)!;
      expect(hint.suggested, OAuthProvider.zai);
      expect(hint.previous, OAuthProvider.bigmodel);
      expect(hint.reason, _accountMismatch.message);
      // 登录已清除
      expect(await container.read(secureStorageProvider).getAccount(), isNull);
    });

    testWidgets('扫码来源的失败: 「改用 Z.ai 登录」换完账号自动回到刚才那台 (登记为待接力)', (
      tester,
    ) async {
      await pumpPicker(
        tester,
        api: stubApi(listOf([])),
        notice: _accountMismatch.message,
        failure: _accountMismatch,
        evidence: _scanEvidence,
      );

      await tester.tap(find.text('改用 Z.ai 登录').first);
      await tester.pumpAndSettle();

      expect(find.text('LOGIN_STUB'), findsOneWidget);
      final container = _containerOf(tester, 'LOGIN_STUB');
      // 刚才扫到的那台重新登记: 登录成功后直接连它, 不经过设备列表
      expect(container.read(pendingScanTargetProvider)?.deviceSid, _sid);
      expect(
        container.read(pendingScanTargetProvider)?.deviceMid,
        _target.deviceMid,
      );
      expect(container.read(pendingPairingSourceProvider), ConnectSource.scan);
      expect(container.read(relayAfterProviderSwitchProvider), isTrue);
      expect(container.read(loginHintProvider)?.suggested, OAuthProvider.zai);
      expect(await container.read(secureStorageProvider).getAccount(), isNull);
    });

    testWidgets('换过账号仍被拒 (多半二维码刷新了): 给「重新扫码」, 不给「重试」', (
      tester,
    ) async {
      await pumpPicker(
        tester,
        api: stubApi(listOf([])),
        notice: _staleTarget.message,
        failure: _staleTarget,
        evidence: _scanEvidence,
      );
      expect(find.textContaining('换了账号后仍然连不上'), findsOneWidget);
      expect(find.text('重新扫码'), findsOneWidget);
      // 保存过会话也不给「重试」: 同一个二维码再试还是被拒
      expect(find.text('重试'), findsNothing);
      // 不再建议换到另一个账号体系
      expect(find.text('改用 Z.ai 登录'), findsOneWidget); // 只剩空状态里那个
    });

    testWidgets('保存过会话时握手失败: 横幅给「重试」, 回到启动流程重连', (
      tester,
    ) async {
      final router = GoRouter(
        initialLocation: '/picker',
        routes: [
          GoRoute(
            path: '/picker',
            builder: (_, __) =>
                DevicePickerScreen(api: stubApi(listOf([]))),
          ),
          GoRoute(
            path: AppRoutes.splash,
            builder: (_, __) => _stub('SPLASH_STUB'),
          ),
        ],
      );
      await _pump(
        tester,
        router,
        store: {
          ...bigmodelStore(),
          'zcode_session': jsonEncode({
            'mid': 'mid_1',
            'deviceSid': _sid,
            'deviceName': '示例的 Mac',
            'appVersion': '4.2.0',
          }),
        },
        overrides: [
          devicePickerNoticeProvider.overrideWith(
            (_) => _accountMismatch.message,
          ),
          connectFailureProvider.overrideWith((_) => _accountMismatch),
        ],
      );
      expect(find.text('重试'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('SPLASH_STUB'), findsOneWidget);
    });

    testWidgets('列表有设备: 显示设备卡片; 点选后保存会话并进入连接流程', (
      tester,
    ) async {
      await pumpPicker(tester, api: stubApi(listOf([deviceJson(_sid)])));
      expect(find.text('示例的 Mac'), findsOneWidget);
      expect(find.text('当前账号下没有桌面端'), findsNothing);

      await tester.tap(find.text('示例的 Mac'));
      await tester.pumpAndSettle();

      // 进入连接流程 (splash 的落点桩)
      expect(find.text('SPLASH_STUB'), findsOneWidget);
      // 列表本身就是旁证: 在当前账号名下且在线
      final evidence = _containerOf(
        tester,
        'SPLASH_STUB',
      ).read(connectEvidenceProvider)!;
      expect(evidence.deviceSid, _sid);
      expect(evidence.ownership, DeviceOwnership.ownedOnline);
      expect(evidence.source, ConnectSource.list);
    });

    testWidgets('账号过期 (401): 给「重新登录」, 登录页把上次的账号体系排在最前', (
      tester,
    ) async {
      await pumpPicker(tester, api: statusApi(401));
      expect(find.text('账号登录已过期'), findsOneWidget);

      await tester.tap(find.text('重新登录'));
      await tester.pumpAndSettle();
      expect(find.text('LOGIN_STUB'), findsOneWidget);
      final hint = _containerOf(tester, 'LOGIN_STUB').read(loginHintProvider)!;
      expect(hint.suggested, OAuthProvider.bigmodel);
      expect(hint.reason, contains('登录已过期'));
    });

    testWidgets('复制诊断信息: 账号 / 服务器怎么答的 / 失败原因, 标识只露尾号', (
      tester,
    ) async {
      String? copied;
      _stubClipboard(tester, (call) {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      await pumpPicker(
        tester,
        api: stubApi(listOf([])),
        notice: _accountMismatch.message,
        failure: _accountMismatch,
      );

      await tester.tap(find.text('复制诊断信息'));
      await tester.pumpAndSettle();

      expect(copied, contains('账号体系: BigModel'));
      expect(copied, contains('账号: BigModel · 阿测 · ID …001234'));
      expect(copied, contains('设备列表: HTTP 200 · code=0 · 0 台'));
      expect(copied, contains('上次连接失败: [accountMismatch]'));
      expect(copied, isNot(contains('70000000000001234')));
      expect(copied, isNot(contains('jwt_stub')));
    });

    testWidgets('没有账号凭据 → 转账号登录页', (tester) async {
      final router = GoRouter(
        initialLocation: '/picker',
        routes: [
          GoRoute(
            path: '/picker',
            builder: (_, __) => DevicePickerScreen(api: stubApi(listOf([]))),
          ),
          GoRoute(
            path: AppRoutes.accountLogin,
            builder: (_, __) => _stub('LOGIN_STUB'),
          ),
        ],
      );
      await _pump(tester, router);
      expect(find.text('LOGIN_STUB'), findsOneWidget);
    });
  });

  group('扫码 / 粘贴链接关联 (不依赖设备列表)', () {
    /// 一个按钮触发 [onPress] 的页面, 已用 BigModel 账号登录
    Future<void> pumpLauncher(
      WidgetTester tester,
      void Function(BuildContext context, WidgetRef ref) onPress, {
      String label = 'LAUNCH',
      bool signedIn = true,
    }) async {
      await _pump(
        tester,
        _router(
          home: Consumer(
            builder: (context, ref, _) =>
                _launcher(() => onPress(context, ref), label: label),
          ),
        ),
        store: signedIn ? bigmodelStore() : const {},
      );
    }

    testWidgets('设备不在当前账号的列表里: 不拦截, 直接进入连接流程', (tester) async {
      await pumpLauncher(
        tester,
        (context, ref) => connectScannedTarget(
          context,
          ref,
          _target,
          _account,
          api: stubApi(listOf([])),
        ),
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();
      expect(find.text('SPLASH_STUB'), findsOneWidget);

      // 会话已保存, 字段与二维码一致
      final storage = _containerOf(tester, 'SPLASH_STUB').read(secureStorageProvider);
      final session = (await storage.getSession())!;
      expect(session.deviceSid, _sid);
      expect(session.mid, 'mid_1');
      // 旁证已记下: 握手被拒时据此说「多半是账号不一致」
      final evidence = _containerOf(
        tester,
        'SPLASH_STUB',
      ).read(connectEvidenceProvider)!;
      expect(evidence.ownership, DeviceOwnership.notOwned);
      expect(evidence.identity?.summary, 'BigModel · 阿测 · ID …001234');
      expect(evidence.source, ConnectSource.scan);
    });

    testWidgets('设备在列表里但离线: 同样直接连接, 在线与否由握手裁决', (tester) async {
      await pumpLauncher(
        tester,
        (context, ref) => connectScannedTarget(
          context,
          ref,
          _target,
          _account,
          api: stubApi(listOf([deviceJson(_sid, online: false)])),
        ),
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();
      expect(find.text('SPLASH_STUB'), findsOneWidget);
      expect(
        _containerOf(tester, 'SPLASH_STUB').read(connectEvidenceProvider)?.ownership,
        DeviceOwnership.ownedOffline,
      );
    });

    testWidgets('换账号后的自动再试: 旁证带上完整目标与「再试」标记', (tester) async {
      await pumpLauncher(
        tester,
        (context, ref) => connectScannedTarget(
          context,
          ref,
          _target,
          _account,
          api: stubApi(listOf([])),
          afterProviderSwitch: true,
        ),
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();

      final evidence = _containerOf(
        tester,
        'SPLASH_STUB',
      ).read(connectEvidenceProvider)!;
      expect(evidence.pairingTarget?.deviceSid, _sid);
      expect(evidence.afterProviderSwitch, isTrue);
      // 这次被拒 → 定性为「二维码可能已刷新」, 不再让用户换账号体系
      final failure = explainConnectFailure(
        relayAuthExceptionFor('AUTH_FAILED'),
        evidence: evidence,
      );
      expect(failure.kind, ConnectFailureKind.staleTarget);
      expect(failure.switchProvider, isFalse);
    });

    testWidgets('粘贴链接与扫码等价: 读剪贴板里的连接地址, 直接进入连接流程', (
      tester,
    ) async {
      const link =
          'https://zcode.z.ai/remote/v4?sid=$_sid&mid=mid_1'
          '&name=%E7%A4%BA%E4%BE%8B%E7%9A%84+Mac&app_version=4.2.0';
      _stubClipboard(
        tester,
        (call) => call.method == 'Clipboard.getData' ? {'text': link} : null,
      );
      await pumpLauncher(
        tester,
        (context, ref) => pasteAndConnect(context, ref),
        label: 'PASTE',
      );
      await tester.tap(find.text('PASTE'));
      await tester.pumpAndSettle();

      expect(find.text('SPLASH_STUB'), findsOneWidget);
      final evidence = _containerOf(tester, 'SPLASH_STUB').read(connectEvidenceProvider)!;
      expect(evidence.deviceSid, _sid);
      expect(evidence.deviceName, '示例的 Mac');
      expect(evidence.source, ConnectSource.paste);
    });

    testWidgets('剪贴板里没有链接: 说明怎么拿到链接, 不动登录', (tester) async {
      _stubClipboard(tester, (_) => null);
      await pumpLauncher(
        tester,
        (context, ref) => pasteAndConnect(context, ref),
        label: 'PASTE',
      );
      await tester.tap(find.text('PASTE'));
      await tester.pumpAndSettle();

      expect(find.text('剪贴板里没有连接链接'), findsOneWidget);
      expect(find.textContaining('复制链接'), findsOneWidget);
      expect(find.text('SPLASH_STUB'), findsNothing);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.text('PASTE'), findsOneWidget);
    });

    testWidgets('未登录时扫到桌面端: 记下它并转账号登录页 (登录后接力连接)', (
      tester,
    ) async {
      await pumpLauncher(
        tester,
        (context, ref) => connectWithPairingText(
          context,
          ref,
          'https://zcode.z.ai/remote/v4?sid=$_sid&mid=mid_1',
          source: ConnectSource.paste,
        ),
        signedIn: false,
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();

      expect(find.text('LOGIN_STUB'), findsOneWidget);
      final container = _containerOf(tester, 'LOGIN_STUB');
      expect(container.read(pendingScanTargetProvider)?.deviceSid, _sid);
      expect(container.read(pendingPairingSourceProvider), ConnectSource.paste);
    });

    testWidgets('登录成功后的接力: 有待连接的扫码目标 → 进入连接流程, 不停在设备选择页', (
      tester,
    ) async {
      await pumpLauncher(
        tester,
        (context, ref) async {
          ref.read(pendingScanTargetProvider.notifier).state = _target;
          ref.read(pendingPairingSourceProvider.notifier).state =
              ConnectSource.paste;
          await continueAfterLogin(
            context,
            ref,
            _account,
            api: stubApi(listOf([])),
          );
        },
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();

      // 关键: 必须停在启动页 (由它发起连接), 不能被随后的「去设备选择页」覆盖
      expect(find.text('SPLASH_STUB'), findsOneWidget);
      expect(find.text('LAUNCH'), findsNothing);
      // 待接力目标用掉即清; 旁证带着完整目标与来源
      final container = _containerOf(tester, 'SPLASH_STUB');
      expect(container.read(pendingScanTargetProvider), isNull);
      final evidence = container.read(connectEvidenceProvider)!;
      expect(evidence.pairingTarget?.deviceSid, _sid);
      expect(evidence.source, ConnectSource.paste);
      expect(evidence.afterProviderSwitch, isFalse);
    });

    testWidgets('登录成功但不是扫码进来的: 去设备选择页', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageProvider.overrideWithValue(
              SecureStorageService(_FakeSecureStorage()),
            ),
          ],
          child: MaterialApp.router(
            routerConfig: GoRouter(
              initialLocation: '/home',
              routes: [
                GoRoute(
                  path: '/home',
                  builder: (_, __) => Consumer(
                    builder: (context, ref, _) => _launcher(
                      () => continueAfterLogin(context, ref, _account),
                    ),
                  ),
                ),
                GoRoute(
                  path: AppRoutes.splash,
                  builder: (_, __) => _stub('SPLASH_STUB'),
                ),
                GoRoute(
                  path: AppRoutes.devicePicker,
                  builder: (_, __) => _stub('PICKER_STUB'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();

      expect(find.text('PICKER_STUB'), findsOneWidget);
      expect(find.text('SPLASH_STUB'), findsNothing);
    });

    testWidgets('换账号后的再试: 「再试」标记传给旁证, 用完即清', (tester) async {
      await pumpLauncher(
        tester,
        (context, ref) async {
          ref.read(pendingScanTargetProvider.notifier).state = _target;
          ref.read(relayAfterProviderSwitchProvider.notifier).state = true;
          await continueAfterLogin(
            context,
            ref,
            _account,
            api: stubApi(listOf([])),
          );
        },
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();

      final container = _containerOf(tester, 'SPLASH_STUB');
      final evidence = container.read(connectEvidenceProvider)!;
      expect(evidence.afterProviderSwitch, isTrue);
      expect(container.read(relayAfterProviderSwitchProvider), isFalse);
    });

    testWidgets('关掉登录页 = 放弃接力: 待连接的桌面端清掉, 不劫持之后的登录', (
      tester,
    ) async {
      await _pump(
        tester,
        GoRouter(
          initialLocation: '/home',
          routes: [
            GoRoute(
              path: '/home',
              builder: (_, __) => Consumer(
                builder: (context, ref, _) => _launcher(
                  () => connectWithPairingText(
                    context,
                    ref,
                    'https://zcode.z.ai/remote/v4?sid=$_sid&mid=mid_1',
                  ),
                  label: 'LAUNCH',
                ),
              ),
            ),
            GoRoute(
              path: AppRoutes.accountLogin,
              builder: (_, __) => const AccountLoginScreen(),
            ),
            GoRoute(
              path: AppRoutes.login,
              builder: (_, __) => _stub('LOGIN_PAGE_STUB'),
            ),
          ],
        ),
        store: const {},
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();
      expect(find.text('选择账号体系'), findsOneWidget);
      expect(
        _containerOf(
          tester,
          '选择账号体系',
        ).read(pendingScanTargetProvider)?.deviceSid,
        _sid,
      );

      await tester.tap(find.byTooltip('取消'));
      await tester.pumpAndSettle();
      expect(find.text('LOGIN_PAGE_STUB'), findsOneWidget);
      expect(
        _containerOf(tester, 'LOGIN_PAGE_STUB').read(pendingScanTargetProvider),
        isNull,
      );
    });

    testWidgets('内容不是连接链接: 说明原因', (tester) async {
      await pumpLauncher(
        tester,
        (context, ref) => connectWithPairingText(context, ref, '随便一段文字'),
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();

      expect(find.text('无法使用这个二维码'), findsOneWidget);
      expect(find.text('SPLASH_STUB'), findsNothing);
    });
  });

  group('登录页', () {
    testWidgets('扫码关联是主入口; 另有账号登录与粘贴链接', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: LoginScreen())),
      );
      await tester.pumpAndSettle();
      expect(find.text('连接 ZCode'), findsOneWidget);
      expect(find.text('扫码关联桌面端'), findsOneWidget);
      expect(find.text('账号登录'), findsOneWidget);
      expect(find.text('无法扫码？粘贴桌面端复制的链接'), findsOneWidget);
      // 为什么必须登录, 写在页面上 (桌面端面板的原文要求: 手机和电脑登录同一账号)
      expect(find.text('为什么要登录'), findsOneWidget);
      expect(find.textContaining('同一个账号才能关联'), findsOneWidget);
    });

    testWidgets('「账号登录」不接力扫码留下的旧目标: 进登录页前先清掉', (tester) async {
      // 首页上留着一条待接力的旧目标 (之前扫码后没登录完)
      await _pump(
        tester,
        GoRouter(
          initialLocation: '/home',
          routes: [
            GoRoute(
              path: '/home',
              builder: (_, __) => Consumer(
                builder: (context, ref, _) => _launcher(() {
                  ref.read(pendingScanTargetProvider.notifier).state = _target;
                  context.go(AppRoutes.login);
                }),
              ),
            ),
            GoRoute(
              path: AppRoutes.login,
              builder: (_, __) => const LoginScreen(),
            ),
            GoRoute(
              path: AppRoutes.accountLogin,
              builder: (_, __) => _stub('LOGIN_STUB'),
            ),
          ],
        ),
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();
      expect(find.text('连接 ZCode'), findsOneWidget);
      expect(
        _containerOf(tester, '连接 ZCode').read(pendingScanTargetProvider),
        isNotNull,
      );

      await tester.tap(find.text('账号登录'));
      await tester.pumpAndSettle();
      expect(find.text('LOGIN_STUB'), findsOneWidget);
      expect(
        _containerOf(tester, 'LOGIN_STUB').read(pendingScanTargetProvider),
        isNull,
      );
    });
  });

  group('账号体系选择页', () {
    Future<void> pumpLogin(WidgetTester tester, {LoginHint? hint}) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [loginHintProvider.overrideWith((_) => hint)],
          child: const MaterialApp(home: AccountLoginScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// 两张卡片各自的纵坐标 (小的是排在前面的)
    (double, double) cardY(WidgetTester tester) => (
      tester.getTopLeft(find.text('BigModel')).dy,
      tester.getTopLeft(find.text('Z.ai')).dy,
    );

    testWidgets('默认与桌面端登录页同序: BigModel 在前; 叫法对得上桌面端的按钮', (
      tester,
    ) async {
      await pumpLogin(tester);
      final (bigmodelY, zaiY) = cardY(tester);
      expect(bigmodelY, lessThan(zaiY));
      expect(find.text('中国'), findsOneWidget);
      expect(find.text('全球'), findsOneWidget);
      expect(find.textContaining('连接 BigModel 继续使用'), findsOneWidget);
      expect(find.textContaining('连接 Z.ai 继续使用'), findsOneWidget);
      expect(find.text('建议'), findsNothing);
      expect(find.text('上次使用'), findsNothing);
    });

    testWidgets('带着建议进来: 建议的排最前并标「建议」, 上次的标「上次使用」, 顶部写原因', (
      tester,
    ) async {
      await pumpLogin(
        tester,
        hint: const LoginHint(
          reason: '当前账号名下没有那台桌面端',
          suggested: OAuthProvider.zai,
          previous: OAuthProvider.bigmodel,
        ),
      );
      final (bigmodelY, zaiY) = cardY(tester);
      expect(zaiY, lessThan(bigmodelY));
      expect(find.text('建议'), findsOneWidget);
      expect(find.text('上次使用'), findsOneWidget);
      expect(find.text('当前账号名下没有那台桌面端'), findsOneWidget);
    });

    testWidgets('只是换账号 (同一体系): 上次的体系排最前, 只标「上次使用」', (
      tester,
    ) async {
      await pumpLogin(
        tester,
        hint: const LoginHint(
          reason: '换一个账号登录',
          suggested: OAuthProvider.bigmodel,
          previous: OAuthProvider.bigmodel,
        ),
      );
      final (bigmodelY, zaiY) = cardY(tester);
      expect(bigmodelY, lessThan(zaiY));
      expect(find.text('建议'), findsNothing);
      expect(find.text('上次使用'), findsOneWidget);
    });
  });

  group('连接失败页 (路由兜底)', () {
    /// 渲染失败页, 返回「点了哪些按钮」的记录
    Future<List<String>> pumpView(
      WidgetTester tester, {
      required ConnectFailure failure,
      ConnectEvidence? evidence,
    }) async {
      final tapped = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: AppColors.darkBg,
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: ConnectFailureView(
                  message: failure.message,
                  failure: failure,
                  evidence: evidence,
                  onRetry: () => tapped.add('retry'),
                  onPickDevice: () => tapped.add('pick'),
                  onRescan: () => tapped.add('rescan'),
                  onSwitchAccount: () => tapped.add('switch'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tapped;
    }

    testWidgets('账号不一致 + 扫码来源: 多给「重新扫码」, 换账号写作「改用 Z.ai 登录」', (
      tester,
    ) async {
      final tapped = await pumpView(
        tester,
        failure: _accountMismatch,
        evidence: _scanEvidence,
      );
      expect(find.text('重新扫码'), findsOneWidget);
      expect(find.text('改用 Z.ai 登录'), findsOneWidget);
      expect(find.text('选择设备'), findsOneWidget);

      await tester.tap(find.text('重新扫码'));
      await tester.tap(find.text('改用 Z.ai 登录'));
      await tester.tap(find.text('选择设备'));
      expect(tapped, ['rescan', 'switch', 'pick']);
    });

    testWidgets('设备列表来源的账号不一致: 给「改用 Z.ai 登录」, 没有「重新扫码」', (
      tester,
    ) async {
      final tapped = await pumpView(tester, failure: _accountMismatch);
      expect(find.text('重新扫码'), findsNothing);
      expect(find.text('改用 Z.ai 登录'), findsOneWidget);

      await tester.tap(find.text('重试'));
      expect(tapped, ['retry']);
    });

    testWidgets('与账号无关的失败 (桌面端离线): 换账号只是「重新登录 / 切换账号」', (
      tester,
    ) async {
      final tapped = await pumpView(tester, failure: desktopOfflineFailure);
      expect(find.text('重新扫码'), findsNothing);
      expect(find.text('重新登录 / 切换账号'), findsOneWidget);
      expect(find.textContaining('改用'), findsNothing);

      await tester.tap(find.text('重新登录 / 切换账号'));
      expect(tapped, ['switch']);
    });

    testWidgets('换过账号仍被拒: 主按钮换成「重新扫码」, 不再建议换账号体系', (
      tester,
    ) async {
      final tapped = await pumpView(tester, failure: _staleTarget);
      expect(find.text('重新扫码'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
      expect(find.textContaining('改用'), findsNothing);
      expect(find.text('重新登录 / 切换账号'), findsOneWidget);

      await tester.tap(find.text('重新扫码'));
      expect(tapped, ['rescan']);
    });
  });
}
