import 'dart:math';

enum WorkHintKind {
  thinking,
  reading,
  searching,
  editing,
  writing,
  testing,
  building,
  terminal,
  delegating,
  planning,
  reviewing,
  working,
}

enum WorkHintStyle {
  plain('正经'),
  light('轻松'),
  geek('极客'),
  banter('玩梗');

  const WorkHintStyle(this.label);
  final String label;
}

const defaultWorkHintStyles = {WorkHintStyle.light};

Set<WorkHintStyle> parseWorkHintStyles(Iterable<String> ids) {
  final selected = WorkHintStyle.values
      .where((style) => ids.contains(style.name))
      .toSet();
  return selected.isEmpty ? defaultWorkHintStyles : Set.unmodifiable(selected);
}

const _plain = <WorkHintKind, String>{
  WorkHintKind.thinking: '正在梳理思路',
  WorkHintKind.reading: '正在读取资料',
  WorkHintKind.searching: '正在检索信息',
  WorkHintKind.editing: '正在修改内容',
  WorkHintKind.writing: '正在写入内容',
  WorkHintKind.testing: '正在运行测试',
  WorkHintKind.building: '正在构建',
  WorkHintKind.terminal: '正在执行命令',
  WorkHintKind.delegating: '正在处理子任务',
  WorkHintKind.planning: '正在拆解任务',
  WorkHintKind.reviewing: '正在检查改动',
  WorkHintKind.working: '任务还在运行',
};

const _light = <WorkHintKind, List<String>>{
  WorkHintKind.thinking: ['给大脑热个身', '慢慢把思路捋顺', '把想到的线索串起来', '给脑袋里的问号排排队'],
  WorkHintKind.reading: ['把资料摊开慢慢看', '顺着注释找找前情', '读到哪儿，书签就跟到哪儿', '把相关的几页放到一起'],
  WorkHintKind.searching: ['翻箱倒柜找信息', '顺着线索再找一找', '把搜索结果筛一遍', '换个角度找找看'],
  WorkHintKind.editing: ['给原来的内容修修边', '把绕弯的地方捋直', '尽量只动该动的几行', '把这一小块修齐整'],
  WorkHintKind.writing: ['把思路一点点落到纸上', '先搭骨架，再添细节', '给空白页写个开头', '把草稿里的想法写下来'],
  WorkHintKind.testing: ['先跑一圈，看看哪儿硌脚', '让边界值也来排个队', '一项一项过门槛', '结果回来再松口气'],
  WorkHintKind.building: ['还在编译，先别掀锅盖', '等零件一件件拼上', '让构建流程走完这一趟', '还没出炉，再等一下'],
  WorkHintKind.terminal: ['命令先跑，等它捎个话', '给下一行输出留个位置', '听终端把话说完', '等小黑窗回个话'],
  WorkHintKind.delegating: [
    '小队分头去看，待会儿碰头',
    '让搭档从另一边看看',
    '等队友把线索捎回来',
    '把一大摞活分到几张桌上',
  ],
  WorkHintKind.planning: ['把需求拼成方案', '给下一步画个路标', '把大任务拆成几小步', '把零散的需求拼成一张图'],
  WorkHintKind.reviewing: ['把改前改后摆一块儿看', '从头到尾再对一遍', '边边角角也顺手瞧瞧', '看看有没有哪步漏了'],
  WorkHintKind.working: ['活还在跑，等下一步回音', '手头这一步还在做', '先把这一小步走完', '这边还没收工'],
};

const _geek = <WorkHintKind, List<String>>{
  WorkHintKind.thinking: ['编译思路（并没有真的编译）', '给脑内逻辑跑个演练'],
  WorkHintKind.reading: ['沿调用栈往上翻', '先读接口，再看实现'],
  WorkHintKind.searching: ['沿引用关系找入口', '给候选结果再加一道筛子'],
  WorkHintKind.editing: ['把变更收在最小范围', '给补丁留条回退路径'],
  WorkHintKind.writing: ['先把输入和输出接上', '给新逻辑找个合适的入口'],
  WorkHintKind.testing: ['断言开始点名', '边界用例准备上场'],
  WorkHintKind.building: ['等构建流程交回产物', '编译这次是真的在跑'],
  WorkHintKind.terminal: ['等待下一行标准输出', '进程还没交回退出码'],
  WorkHintKind.delegating: ['子任务各走各的分支', '等并行任务回报'],
  WorkHintKind.planning: ['把依赖关系理出顺序', '先给任务排个执行序'],
  WorkHintKind.reviewing: ['把差异逐段摊开', '带着边界条件回查'],
  WorkHintKind.working: ['等待下一条运行事件', '桌面还在推进这一轮'],
};

List<String> wordsForWorkHintStyle(WorkHintKind kind, WorkHintStyle style) =>
    switch (style) {
      WorkHintStyle.plain => [_plain[kind]!],
      WorkHintStyle.light => _light[kind]!,
      WorkHintStyle.geek => _geek[kind]!,
      WorkHintStyle.banter => workHintWords[kind]!,
    };

/// Original Chinese copy, separate from the actual execution label.
/// Each line is a complete phrase; not assembled from interchangeable fragments.
const _banks = <WorkHintKind, String>{
  WorkHintKind.thinking: '''
脑内鸭子投了反对票
灵感探头：叫我吗
给问号挠挠下巴
两种想法在抢小板凳
小脑瓜正在掉头
脑内弹幕：再想想
把直觉请到旁听席
脑内开庭，直觉先坐
思路拐弯，尾巴收好
假设排队，不许插队
脑内小灯泡眨了只眼
问号长腿了，追一下
在岔路口支个小路牌
给没想通的地方留个座
把绕弯的想法捋直一点
想法太多，先叫它们排队
把难啃的地方掰成小块
试着从另一头绕过去
问问脑内那只橡皮鸭
给最古怪的猜想留盏灯
敲敲思路，看哪块是空心的
把零碎点子拢成一堆
先不拍板，脑内再盘两圈
把问号翻过来看一眼
小灯泡闪了一下，再等等
让几条思路各走两步
往想法的地基下面看看
把脑内的桌子腾出一角
拐个小弯，也许近一点
''',
  WorkHintKind.reading: '''
这行注释有前情提要
给旧代码递杯茶，您继续
代码没说话，缩进招了
翻页小爪，轻拿轻放
这段函数有点面熟
书签坐稳，往下一页
点开下一集：调用方
旧代码：你听我解释
从缩进里认认亲戚
读到一行，眉毛动了
变量名说它有故事
翻到背面，看看谁在敲门
书页沙沙，代码也有前情
给奇怪的常量贴个便签
掀开注释角落瞧一眼
先和这几个函数打声招呼
对着目录找章节
读到关键处，压个书签
摸一摸代码的针脚
看看这行和隔壁怎么接头
给晦涩的命名画个小圈
来翻翻这叠技术小账本
把前因后果用书签夹住
缩进往哪边走，我往哪边看
慢一点，边角也有信息
把看懂的页折个角
让旧代码说完再动笔
看看门后有没有下一扇门
从目录一路翻到那行字
''',
  WorkHintKind.searching: '''
线索呢？刚才还在这儿
关键词正在挨家敲门
放大镜已伸出半个脑袋
摸到根线头，先别扯
括号底下藏人了吗
可疑文件请举一下手
线索别跑，我穿着拖鞋
关键词换件衣服再进场
结果太多，先找说人话的
找到了影子，再找脚印
这条线索怎么还带尾巴
看一眼文件堆的沙发底
搜到一片森林，先认路
翻过这页搜索草丛
换条小径继续找
给可能的命中挂个小旗
去角落里碰碰运气
大小写也逃不过放大镜
挨个问文件夹见过它没有
缩小圈子，不漏边角
让文件名自己报到
沿着名字找它的亲戚
去文件缝里找掉落的线索
沿着调用留下的脚印跑
把一篮结果筛一筛
给可疑线索盖个待查章
把不搭界的结果请出去
沿着细线，找另一端
搜索网再轻轻抖两下
''',
  WorkHintKind.editing: '''
括号先生，您站歪了
变量名试穿新衣服
多余那行，请去休息室
咔嚓，剪的是线头
把这一行从夹缝里捞出来
只动一针，不拆毛衣
分支撞肩了，各退一步
让这俩括号牵好手
补丁小裁缝上线
这颗螺丝只拧半圈哦
把路修直，给旁边留草坪
给错位的逻辑搬把椅子
给代码补一块小补丁
把打结的分支分开
细改这里，不掀整张桌
给函数换件合身的小外套
把多余的弯顺手捋平
给入口挪一挪门槛
先拆一颗钉子，再装回去
给旧接口缝一个新扣眼
改动不贪多，一针就好
让重复的几行合住一扇门
把碰歪的边缘轻轻掰回来
给空着的分支搭块踏板
让这几行互相别踩脚
把长句逻辑剪成短句
补一针，留好回头路
代码小扳手转半圈
改动落在该落的那一行
''',
  WorkHintKind.writing: '''
空文件：现在轮到我啦
给新函数铺条小红毯
键盘叮当，新行报到
参数们排排坐，别抢位
给返回值派个接球手
先给第一行发把钥匙
花括号：给中间留个位
小模块搬家，箱子别丢
草稿长脚了，走进文件里
空白页收到一封长短信
新函数门牌写好了吗
光标搓搓手，落第一笔
把入口和出口先画明白
给还没填的地方留个格
从第一行开始搭台阶
在新文件里铺一条小路
让参数一个个坐到位
给返回值放个接球手
新行报到，缩进整齐
给新接口按个门铃
把构思落进文件里
给下一位读者留点路标
用几行代码搭个小棚
把占位处换成真零件
给共用逻辑安个新家
给文档添上一块清楚的牌
把空白页写出点动静
一小段新代码正在落座
让想法从草稿搬进文件
''',
  WorkHintKind.testing: '''
边界值来踹踹门
空字符串也领了号码牌
断言拿着小本本点名
先不撒花，等绿灯
让最不讲理的输入先答
坏输入：听说你找我
回归小队又去巡山了
测试用例排队过安检
把极端值叫来加试一题
看结果前先眯一只眼
给临界点挠一下痒
红灯绿灯，断言说了算
让断言站在门口验票
再跑一次，看看会不会偶尔闹脾气
给回归路线摆上路锥
把正常和异常分两队
试试这扇门会不会夹手
给中途断掉的情况留个座
把边界值推到门槛边
先测好走的，再测硌脚的
让测试替我们踢踢轮胎
把改动前后摆一起比比
最短的和最长的都得排队
先别庆祝，红绿灯还没亮
给漏网用例补张票
戴上护目镜，试试极端值
小小断言一条条报到
测一测临界点的脾气
把疑难样本送上试验台
''',
  WorkHintKind.building: '''
编译器系上了小围裙
给依赖挨个发工牌
链接器正在给线头找对象
叮还没响，别开炉门
构建号贴在盒子正面
有请源码选手进烤箱
打包台在找胶带头
零件们请按架构站队
两个依赖在门口对暗号
产物还没到，纸箱到了
编译炉：我再焖一会儿
先点零件，别把螺丝落下
先数数零件齐不齐
把语言零件组装一下
编译器正在量尺寸
等构建的最后一颗铆钉
让依赖自己找到工位
看构建号贴没贴歪
生产线过弯，放慢一点
还没出炉，先别揭盖
源码上秤，产物待标
让不同架构各走各的线
给待打包的零件理理队伍
等打包台把箱口合上
打包胶带准备就绪
给配置单对一下工位
让编译器再过一道尺
装箱前给零件点个数
等流水线交回一枚产物
''',
  WorkHintKind.terminal: '''
终端敲了敲小话筒
光标说：先听它讲完
嘘，小黑窗还在回话
给下一行输出腾个凳子
命令出门了，鞋还没换回
这一趟跑腿还在路上
小黑窗探出半个脑袋
光标独自练习眨眼
回车键刚发走一封信
终端在忙，不催它说话
输出还没写到句号
给终端留一格呼吸位
先给输出留张空白纸
等这一趟命令到站
终端有动静，先听听
小键盘先停手，等回音
让运行中的命令把手续走完
命令在前台，光标在门口
这次交给终端跑个腿
准备接住下一行输出
把回来的结果放上桌
跑腿的命令还没到家
终端在忙，先不给它添活
数着进度等一条回音
看看这趟跑腿带回什么
给终端倒杯虚拟水
小黑窗没闲着
给输出窗留条透气缝
终端这边还没收工
''',
  WorkHintKind.delegating: '''
小分队领走了手电筒
队友拎着小纸条出发
一桌干活，一桌挑刺
分头行动，别都挤一条路
给队友预留碰头小板凳
接力棒绕了一小圈
二号桌负责扮演怀疑派
主桌还在忙，等队友回话
这块拼图交给另一只爪
侦察员去看另一扇门
先不抢答，听听队友的
每人一只放大镜，出发
先把分工摆在黑板上
有人查线索，有人守入口
等小队把各自的拼图带回
给独立核查员留个位
把相邻任务分开放一放
让队友帮忙看看盲点
每个小分队各领一只手电
一条路不够，分两条看看
给并行的几摞事各贴标签
主桌继续忙，边桌接着查
先等队友自己的结论
把回来的线索拼到一起
让小队各照亮一个角
不抢着答，等同伴看完
给接力棒找下一双手
分头去忙，回这里碰头
队友的回音还在路上
''',
  WorkHintKind.planning: '''
待办们请按顺序站好
困难户领一颗星星
在岔路口插面小旗
把大饼切成能咬的块
给回头路留个小门
计划本偷偷加了一格
最难那步，先别装没看见
先摆路锥，再开小车
给最后一步留个出口
给迷路的待办发张地图
路线画好，鞋带系上
小目标正在领取号码牌
把零散小事放进同一张图
给动手之前留个检查点
待办在白板上站好队
一格一格填，不着急跳
先把会卡住的地方画出来
给回头路也画一笔
先看地图，再看脚下
把琐碎的事挪出主路
给大目标切一片薄的先做
把任务的先后摆清楚
给最难的格子留点空
看看这一小步接哪下一步
把不确定的地方圈出来
用小旗标出该停一下的地方
先搭阶梯，再往上走
计划本翻到下一页
给今天的这一程画条线
''',
  WorkHintKind.reviewing: '''
挑刺模式，带了镊子
改动：怎么还有复试
把两版摆好，不许串座
给可疑的一行递张问卷
小审查员推了推眼镜
别光看正面，翻过来瞧
这截边角也要过安检
没改的地方也瞄一眼
让前后两版当面对质
挑个最容易摔跤的岔口
差异表里有个小问号
给退路也照一下手电
把看似一样的两段放大
问问这行真的需要改吗
盯一下容易被略过的边缘
从使用者那头走一遍
对着改动的脚印往回查
看看例外有没有自己的门
给含糊的结论划个圈
把可能的退路也检查一遍
让相似处和不同处分开站
把顺手的改动也摊开看看
别只看正面，再翻一面
看看遗漏是不是躲在角落
沿着输入输出各点一次名
拿一把小刷子扫扫死角
读读同一改动的另一面
给潜在的小麻烦留个标记
从最容易走错的路查起
''',
  WorkHintKind.working: '''
Z 把袖子又卷了一圈
手还在忙，尾巴先休息
小工位不大，动静不少
这颗螺丝先别催
小齿轮咔哒，没下班
借我多半格小板凳
工位亮着，Z 没溜号
一方小桌，活还没收摊
Z 戴着歪歪的小工帽
先把手边的结解开
悄悄挪一下工位上的杯子
耳朵摸鱼，手没摸鱼
边走边把小石子挪开
把注意力收回这张桌
小板凳往前挪一格
顺手把绊脚的线理好
动静不大，手没停
先顾眼前这颗小螺丝
小灯还亮着，别急
桌角那张便签还没收
不摆花架子，埋头做
给这件事留点慢工
小小进度往前走一点
挪挪位置，接着忙
把眼前这段先捋顺
这里有点绕，慢慢过弯
注意力正蹲在角落干活
手头还差几下细活
忙自己的，不吵你看正文
''',
};

final Map<WorkHintKind, List<String>> workHintWords = Map.unmodifiable({
  for (final entry in _banks.entries)
    entry.key: List<String>.unmodifiable(entry.value.trim().split('\n')),
});

/// A per-turn shuffle bag. A category is exhausted before any of its words can
/// repeat, even if another category briefly takes over.
class WorkHintDeck {
  WorkHintDeck([Random? random]) : _random = random ?? Random();
  final Random _random;
  final _bags = <(WorkHintKind, WorkHintStyle), List<String>>{};
  String? _previous;

  String next(
    WorkHintKind kind, [
    Set<WorkHintStyle> styles = defaultWorkHintStyles,
  ]) {
    final active = WorkHintStyle.values.where(styles.contains).toList();
    if (active.isEmpty) active.add(WorkHintStyle.light);
    if (active.length > 1) {
      active.removeWhere((style) {
        final words = wordsForWorkHintStyle(kind, style);
        return words.length == 1 && words.single == _previous;
      });
    }
    final style = active[_random.nextInt(active.length)];
    final bag = _bags.putIfAbsent((kind, style), () => <String>[]);
    if (bag.isEmpty) {
      bag.addAll(wordsForWorkHintStyle(kind, style));
      bag.shuffle(_random);
      if (bag.length > 1 && bag.last == _previous) {
        final first = bag.first;
        bag[0] = bag.last;
        bag[bag.length - 1] = first;
      }
    }
    return _previous = bag.removeLast();
  }
}

final _testCommand = RegExp(
  r'^(?:(?:flutter|dart|cargo|go|npm|pnpm|yarn|bun|swift|mvn|gradle|uv)\s+(?:run\s+)?test\b|pytest\b|vitest\b|jest\b|ctest\b|(?:python3?|uv run)\s+-m\s+(?:pytest|unittest)\b|xcodebuild\b[^\n;|&]*\s+test(?:\s|$))',
  caseSensitive: false,
);
final _buildCommand = RegExp(
  r'^(?:(?:flutter|dart|cargo|go|npm|pnpm|yarn|bun|swift)\s+(?:run\s+)?(?:build|compile)\b|xcodebuild\b[^\n;|&]*\s+(?:build|archive)(?:\s|$)|(?:ninja|make|cmake)\b)',
  caseSensitive: false,
);
final _reviewCommand = RegExp(
  r'^(?:git\s+(?:diff|show|status)\b|(?:flutter|dart)\s+analyze\b|cargo\s+clippy\b)',
);

WorkHintKind kindForWorkTool(String tool, Object? command) {
  final name = tool.toLowerCase();
  return switch (name) {
    'read' ||
    'ls' ||
    'view' ||
    'read_file' ||
    'list_directory' ||
    'webfetch' ||
    'bashoutput' => WorkHintKind.reading,
    'grep' ||
    'glob' ||
    'search' ||
    'websearch' ||
    'rg' ||
    'find' => WorkHintKind.searching,
    'edit' ||
    'multiedit' ||
    'apply_patch' ||
    'notebookedit' ||
    'replace' => WorkHintKind.editing,
    'write' || 'write_file' || 'create_file' => WorkHintKind.writing,
    'agent' || 'task' || 'spawn_agent' => WorkHintKind.delegating,
    'test' || 'run_tests' => WorkHintKind.testing,
    'build' || 'compile' => WorkHintKind.building,
    'review' || 'diff' => WorkHintKind.reviewing,
    'bash' ||
    'shell' ||
    'terminal' ||
    'exec_command' ||
    'powershell' ||
    'run_command' ||
    'execute_command' => _terminalKind(command),
    _ => WorkHintKind.working,
  };
}

WorkHintKind _terminalKind(Object? input) {
  if (input is! String) return WorkHintKind.terminal;
  // Read a short prefix locally, but neither save nor show command text.
  final limit = min(input.length, 384);
  var command = input.substring(0, limit).trimLeft();
  // A common prefix changes directory before the actual tool. Only accept a
  // simple literal directory here; never evaluate arbitrary shell fragments.
  command = command.replaceFirst(RegExp(r'^cd +(?:[^\s;&|$]+) *&& *'), '');
  if (_testCommand.hasMatch(command)) return WorkHintKind.testing;
  if (_buildCommand.hasMatch(command)) return WorkHintKind.building;
  if (_reviewCommand.hasMatch(command)) return WorkHintKind.reviewing;
  return WorkHintKind.terminal;
}
