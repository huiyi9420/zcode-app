// 登录/连接流程测试 — 扫码后的归属核对、设备选择页的空状态与身份横幅、
// 选中设备后保存会话并进入连接流程、登录页的两个入口。
//
// 背景: 桌面端 4.x 设备列表按账号隔离, 「账号登录后提示没有桌面端设备」的
// 头号原因是 App 与桌面端登录的不是同一个账号。这里用 dio 拦截器打桩设备
// 列表接口 (不触网), 验证界面把身份、原因和出路都摆出来。
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zcode_app/core/network/remote_pairing_url.dart';
import 'package:zcode_app/core/network/zcode_account_api.dart';
import 'package:zcode_app/core/storage/secure_storage.dart';
import 'package:zcode_app/data/models/zcode_account.dart';
import 'package:zcode_app/features/auth/connect_device.dart';
import 'package:zcode_app/features/auth/screens/device_picker_screen.dart';
import 'package:zcode_app/features/auth/screens/login_screen.dart';
import 'package:zcode_app/providers/app_providers.dart';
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

/// 任意请求都直接回 [reply] 的账号 API (不触网)
ZcodeAccountApi stubApi(Object reply) => ZcodeAccountApi()
  ..dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) => handler.resolve(
        Response<dynamic>(requestOptions: options, statusCode: 200, data: reply),
      ),
    ),
  );

ZcodeAccountApi failingApi() => ZcodeAccountApi()
  ..dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) => handler.reject(
        DioException(requestOptions: options, error: 'network down'),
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

void main() {
  group('归属核对 checkDeviceOwnership', () {
    test('设备在账号名下: 在线 / 离线', () async {
      final api = stubApi({
        'code': 0,
        'msg': 'ok',
        'data': [deviceJson('d_online'), deviceJson('d_off', online: false)],
      });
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
      final empty = stubApi({'code': 0, 'msg': 'ok', 'data': []});
      expect(
        await checkDeviceOwnership(jwt: 'j', deviceSid: 'd_x', api: empty),
        DeviceOwnership.notOwned,
      );
      final other = stubApi({
        'code': 0,
        'msg': 'ok',
        'data': [deviceJson('d_other')],
      });
      expect(
        await checkDeviceOwnership(jwt: 'j', deviceSid: 'd_x', api: other),
        DeviceOwnership.notOwned,
      );
    });

    test('列表查询失败 → unknown (不阻塞, 放行直连)', () async {
      expect(
        await checkDeviceOwnership(
          jwt: 'j',
          deviceSid: 'd_x',
          api: failingApi(),
        ),
        DeviceOwnership.unknown,
      );
    });
  });

  group('设备选择页', () {
    Future<_FakeSecureStorage> pumpPicker(
      WidgetTester tester, {
      required ZcodeAccountApi api,
      String? notice,
    }) async {
      final fake = _FakeSecureStorage()..store.addAll(bigmodelStore());
      final router = GoRouter(
        initialLocation: '/picker',
        routes: [
          GoRoute(
            path: '/picker',
            builder: (_, __) => DevicePickerScreen(api: api),
          ),
          GoRoute(
            path: AppRoutes.splash,
            builder: (_, __) =>
                const Scaffold(body: Center(child: Text('SPLASH_STUB'))),
          ),
          GoRoute(
            path: AppRoutes.accountLogin,
            builder: (_, __) =>
                const Scaffold(body: Center(child: Text('LOGIN_STUB'))),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageProvider.overrideWithValue(
              SecureStorageService(fake),
            ),
            if (notice != null)
              devicePickerNoticeProvider.overrideWith((_) => notice),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      return fake;
    }

    testWidgets('列表为空: 显示当前登录身份、原因与两条出路', (tester) async {
      await pumpPicker(
        tester,
        api: stubApi({'code': 0, 'msg': 'ok', 'data': []}),
      );

      expect(find.text('没有找到桌面端设备'), findsOneWidget);
      // 页首常驻「当前登录的是谁」— 用户据此判断该不该换账号
      expect(find.textContaining('当前登录：BigModel · 阿测'), findsOneWidget);
      expect(find.textContaining('同一个账号'), findsOneWidget);
      // 出路: 扫码连接 / 刷新 / 切换账号 (横幅 + 空状态各一个)
      expect(find.text('扫码连接'), findsOneWidget);
      expect(find.text('刷新'), findsOneWidget);
      expect(find.text('切换账号'), findsNWidgets(2));
    });

    testWidgets('启动握手失败转来时: 顶部显示失败原因', (tester) async {
      await pumpPicker(
        tester,
        api: stubApi({'code': 0, 'msg': 'ok', 'data': []}),
        notice: '桌面端不在线: 请在电脑上的 ZCode 桌面端打开「远程控制」',
      );
      expect(find.textContaining('上次连接失败：桌面端不在线'), findsOneWidget);
    });

    testWidgets('列表有设备: 显示设备卡片; 点选后保存会话并进入连接流程', (
      tester,
    ) async {
      final fake = await pumpPicker(
        tester,
        api: stubApi({
          'code': 0,
          'msg': 'ok',
          'data': [deviceJson('d_A1b2C3d4E5f6G7h8I9j0K1')],
        }),
      );
      expect(find.text('示例的 Mac'), findsOneWidget);
      expect(find.text('没有找到桌面端设备'), findsNothing);

      await tester.tap(find.text('示例的 Mac'));
      await tester.pumpAndSettle();

      // 进入连接流程 (splash 的落点桩)
      expect(find.text('SPLASH_STUB'), findsOneWidget);
      // 会话与「上次设备」已落盘, 字段与设备列表一致
      final session = jsonDecode(fake.store['zcode_session']!) as Map;
      expect(session['deviceSid'], 'd_A1b2C3d4E5f6G7h8I9j0K1');
      expect(session['mid'], 'mid_1');
      expect(session['appVersion'], '4.2.0');
      final last = jsonDecode(fake.store['zcode_last_device']!) as Map;
      expect(last['deviceSid'], 'd_A1b2C3d4E5f6G7h8I9j0K1');
    });

    testWidgets('没有账号凭据 → 转账号登录页', (tester) async {
      final api = stubApi({'code': 0, 'msg': 'ok', 'data': []});
      final fake = _FakeSecureStorage();
      final router = GoRouter(
        initialLocation: '/picker',
        routes: [
          GoRoute(
            path: '/picker',
            builder: (_, __) => DevicePickerScreen(api: api),
          ),
          GoRoute(
            path: AppRoutes.accountLogin,
            builder: (_, __) =>
                const Scaffold(body: Center(child: Text('LOGIN_STUB'))),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageProvider.overrideWithValue(
              SecureStorageService(fake),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('LOGIN_STUB'), findsOneWidget);
    });
  });

  group('扫码连接: 设备不在当前账号的列表里', () {
    const sid = 'd_A1b2C3d4E5f6G7h8I9j0K1';
    const target = RemotePairingUrl(
      deviceSid: sid,
      deviceMid: 'mid_1',
      deviceName: '示例的 Mac',
      appVersion: '4.2.0',
    );
    // 与真实流程一致: 账号带已存的 userInfo, 提示里才说得出「当前登录的是谁」
    const account = ZcodeAccount(
      jwt: 'jwt_stub',
      provider: 'bigmodel',
      userInfo: {'name': '阿测', 'user_id': '70000000000001234'},
    );

    /// 一个按钮触发 connectScannedTarget 的页面 (设备列表接口回空)
    Future<_FakeSecureStorage> pumpLauncher(WidgetTester tester) async {
      final fake = _FakeSecureStorage()..store.addAll(bigmodelStore());
      final router = GoRouter(
        initialLocation: '/launcher',
        routes: [
          GoRoute(
            path: '/launcher',
            builder: (_, __) => Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => connectScannedTarget(
                      context,
                      ref,
                      target,
                      account,
                      api: stubApi({'code': 0, 'msg': 'ok', 'data': []}),
                    ),
                    child: const Text('LAUNCH'),
                  ),
                ),
              ),
            ),
          ),
          GoRoute(
            path: AppRoutes.splash,
            builder: (_, __) =>
                const Scaffold(body: Center(child: Text('SPLASH_STUB'))),
          ),
          GoRoute(
            path: AppRoutes.accountLogin,
            builder: (_, __) =>
                const Scaffold(body: Center(child: Text('LOGIN_STUB'))),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageProvider.overrideWithValue(
              SecureStorageService(fake),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('LAUNCH'));
      await tester.pumpAndSettle();
      return fake;
    }

    testWidgets('提示账号可能不一致, 并给出「切换账号」与「仍然连接」两条路', (
      tester,
    ) async {
      await pumpLauncher(tester);

      expect(find.text('这台桌面端不在当前登录的账号下'), findsOneWidget);
      expect(find.textContaining('当前登录：BigModel · 阿测'), findsOneWidget);
      expect(find.text('切换账号'), findsOneWidget);
      // 归属核对只是推断: 列表为空还可能是上报时机或列表延迟, 不能把扫码这条路堵死
      expect(find.text('仍然连接'), findsOneWidget);
    });

    testWidgets('点「仍然连接」: 保存会话并进入连接流程, 交给服务端判定', (
      tester,
    ) async {
      final fake = await pumpLauncher(tester);

      await tester.tap(find.text('仍然连接'));
      await tester.pumpAndSettle();

      expect(find.text('SPLASH_STUB'), findsOneWidget);
      final session = jsonDecode(fake.store['zcode_session']!) as Map;
      expect(session['deviceSid'], sid);
      expect(session['mid'], 'mid_1');
    });

    testWidgets('点「切换账号」: 清除登录、保留扫到的设备、转到账号登录页', (
      tester,
    ) async {
      final fake = await pumpLauncher(tester);

      await tester.tap(find.text('切换账号'));
      await tester.pumpAndSettle();

      expect(find.text('LOGIN_STUB'), findsOneWidget);
      expect(fake.store.containsKey('zcode_account_jwt'), isFalse);
      final container = ProviderScope.containerOf(
        tester.element(find.text('LOGIN_STUB')),
      );
      expect(container.read(pendingScanTargetProvider)?.deviceSid, sid);
    });

    testWidgets('点「取消」: 原地不动, 不清除登录', (tester) async {
      final fake = await pumpLauncher(tester);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(find.text('LAUNCH'), findsOneWidget);
      expect(fake.store['zcode_account_jwt'], 'jwt_stub');
    });
  });

  group('登录页', () {
    testWidgets('同时提供「账号登录」与「扫码连接」两个入口', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: LoginScreen())),
      );
      await tester.pumpAndSettle();
      expect(find.text('连接 ZCode'), findsOneWidget);
      expect(find.text('账号登录'), findsOneWidget);
      expect(find.text('扫码连接'), findsOneWidget);
    });
  });
}
