import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'media.dart';

void main() => runApp(const Vault());

const mint = Color(0xffa5f3d0);

class Vault extends StatelessWidget {
  const Vault({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'YtMusicVault',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: mint,
        brightness: Brightness.dark,
      ).copyWith(primary: mint, onPrimary: const Color(0xff072a24)),
      scaffoldBackgroundColor: const Color(0xff111318),
      appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xff20232c),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
      ),
    ),
    home: const Library(),
  );
}

class Library extends StatefulWidget {
  const Library({super.key});
  @override
  State<Library> createState() => _LibraryState();
}

class _LibraryState extends State<Library> {
  final input = TextEditingController();
  final search = TextEditingController();
  final selected = <String>{};
  final jobs = <Job>[];
  List<Track> tracks = [];
  List<Map> files = [];
  int page = 0;
  Format format = Format.mp3;
  String cookies = '';
  bool loading = false, draining = false;

  @override
  void initState() {
    super.initState();
    bridge.setMethodCallHandler((call) async {
      if (call.method != 'progress' || !mounted) return;
      final values = call.arguments as List;
      final job = jobs
          .where((j) => j.key == values.first && j.stage == Stage.running)
          .firstOrNull;
      if (job != null) {
        setState(() => job.progress = (values.last as num).clamp(0, 100) / 100);
      }
    });
  }

  @override
  void dispose() {
    bridge.setMethodCallHandler(null);
    input.dispose();
    search.dispose();
    super.dispose();
  }

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> session() async {
    final text = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('本次会话'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '仅访问私人歌单时需要。粘贴自己浏览器中 YouTube 的 Cookie 请求头值。会话仅供本次运行使用。',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: text,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(hintText: 'Cookie'),
              ),
            ],
          ),
        ),
        actions: [
          if (cookies.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('退出登录'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, text.text.trim()),
            child: const Text('使用'),
          ),
        ],
      ),
    );
    if (value == null || !mounted) return;
    final jar = cookieJar(value);
    if (jar == null) {
      message('请检查 Cookie，缺少有效的登录字段');
      return;
    }
    setState(() {
      cookies = jar;
      tracks = [];
      selected.clear();
      search.clear();
      input.clear();
      jobs.clear();
      page = 0;
    });
  }

  Future<void> playlists() async {
    setState(() => loading = true);
    String? id;
    try {
      final rows = await bridge.invokeListMethod<Map>('playlists', {
        'key': nextRequestKey(),
        'url': 'https://www.youtube.com/feed/playlists',
        'cookies': cookies,
      });
      if (!mounted || rows == null) return;
      id = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (_, i) => ListTile(
              leading: const Icon(Icons.queue_music),
              title: Text(rows[i]['title']),
              onTap: () => Navigator.pop(context, rows[i]['id']),
            ),
          ),
        ),
      );
    } on PlatformException catch (e) {
      message(e.message!);
    } finally {
      if (mounted) setState(() => loading = false);
    }
    if (id != null && mounted) {
      input.text = 'https://www.youtube.com/playlist?list=$id';
      await load(input.text);
    }
  }

  Future<void> load(String raw) async {
    FocusScope.of(context).unfocus();
    final url = youtubeLink(raw);
    if (url == null) {
      message('请输入有效的 YouTube 歌曲、视频或歌单链接');
      return;
    }
    setState(() => loading = true);
    try {
      final entries = await bridge.invokeListMethod<Map>('load', {
        'key': nextRequestKey(),
        'url': url,
        'cookies': cookies,
      });
      if (!mounted) return;
      final unique = {
        for (final entry in entries!) entry['id']: Track.fromMap(entry),
      };
      setState(() {
        search.clear();
        tracks = unique.values.toList();
        selected
          ..clear()
          ..addAll(tracks.map((t) => t.id));
      });
    } on PlatformException catch (e) {
      message(e.message!);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void enqueue() {
    final existing = {
      for (final job in jobs)
        if (job.format == format) job.track.id: job,
    };
    for (final track in tracks.where((t) => selected.contains(t.id))) {
      final previous = existing[track.id];
      if (previous == null) {
        jobs.add(Job(track, format));
      } else if (previous.stage == Stage.cancelled ||
          previous.stage == Stage.failed) {
        jobs[jobs.indexOf(previous)] = Job(track, format);
      }
    }
    setState(() => page = 1);
    unawaited(drain());
  }

  Future<void> drain() async {
    if (draining) return;
    draining = true;
    try {
      while (mounted) {
        final job = jobs.where((j) => j.stage == Stage.waiting).firstOrNull;
        if (job == null) break;
        setState(() => job.stage = Stage.running);
        try {
          final title = String.fromCharCodes(
            job.track.title.runes.take(48),
          ).replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '_');
          job.uri = await bridge.invokeMethod<String>('download', {
            'key': job.key,
            'url': 'https://www.youtube.com/watch?v=${job.track.id}',
            'format': job.format.name,
            'name': '$title [${job.track.id}]',
            'cookies': cookies,
          });
          job.stage = Stage.done;
        } on PlatformException catch (e) {
          if (job.stage != Stage.cancelled) {
            job.stage = Stage.failed;
            message(e.message!);
          }
        }
        if (mounted) setState(() {});
        if (mounted && page == 2) await history();
      }
    } finally {
      if (mounted) setState(() => draining = false);
    }
  }

  Future<void> history() async {
    try {
      final rows = await bridge.invokeListMethod<Map>('history');
      if (mounted) setState(() => files = rows!);
    } on PlatformException catch (e) {
      message(e.message!);
    }
  }

  Future<void> open(String uri) async {
    try {
      await bridge.invokeMethod('open', {'uri': uri});
    } on PlatformException catch (e) {
      message(e.message!);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Row(
        children: [
          Icon(Icons.graphic_eq_rounded, color: mint),
          SizedBox(width: 8),
          Text(
            'YtMusicVault',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: '本次会话',
          onPressed: loading || draining ? null : session,
          icon: Icon(
            cookies.isEmpty
                ? Icons.account_circle_outlined
                : Icons.verified_user,
            color: cookies.isEmpty ? null : mint,
          ),
        ),
      ],
    ),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              ['音乐库', '下载队列', '已下载'][page],
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            Expanded(child: [library, queue, downloads][page]()),
            if (page == 0 &&
                tracks.isNotEmpty &&
                MediaQuery.viewInsetsOf(context).bottom == 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    DropdownButton(
                      value: format,
                      items: Format.values
                          .map(
                            (f) => DropdownMenuItem(
                              value: f,
                              child: Text(
                                f == Format.mkv
                                    ? '视频 MKV'
                                    : f.name.toUpperCase(),
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (f) => setState(() => format = f!),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: selected.isEmpty || loading ? null : enqueue,
                        icon: const Icon(Icons.download),
                        label: Text('下载 ${selected.length} 首'),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: page,
      onDestinationSelected: (index) {
        setState(() => page = index);
        if (page == 2) history();
      },
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.library_music_outlined),
          label: '音乐库',
        ),
        NavigationDestination(
          icon: Icon(Icons.downloading_rounded),
          label: '队列',
        ),
        NavigationDestination(icon: Icon(Icons.folder_outlined), label: '本地'),
      ],
    ),
  );

  Widget library() {
    final query = search.text.trim().toLowerCase();
    final visible = tracks
        .where((t) => '${t.title} ${t.artist}'.toLowerCase().contains(query))
        .toList();
    final all = visible.every((t) => selected.contains(t.id));
    return CustomScrollView(
      key: const PageStorageKey('library'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: input,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: loading || draining ? null : load,
                decoration: InputDecoration(
                  hintText: '粘贴歌曲或歌单链接',
                  prefixIcon: const Icon(Icons.link),
                  suffixIcon: IconButton.filled(
                    tooltip: '解析链接',
                    onPressed: loading || draining
                        ? null
                        : () => load(input.text),
                    icon: const Icon(Icons.arrow_forward_rounded),
                  ),
                ),
              ),
              if (cookies.isNotEmpty)
                Wrap(
                  children: [
                    TextButton.icon(
                      onPressed: loading || draining ? null : playlists,
                      icon: const Icon(Icons.queue_music),
                      label: const Text('我的歌单'),
                    ),
                    TextButton.icon(
                      onPressed: loading || draining
                          ? null
                          : () {
                              input.text =
                                  'https://www.youtube.com/playlist?list=LM';
                              load(input.text);
                            },
                      icon: const Icon(Icons.favorite_border),
                      label: const Text('我喜欢的音乐'),
                    ),
                  ],
                ),
              const SizedBox(height: 16),
              if (loading) const LinearProgressIndicator(),
              if (tracks.isNotEmpty) ...[
                TextField(
                  controller: search,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: '搜索歌曲或歌手',
                  ),
                ),
                Row(
                  children: [
                    Text('共 ${tracks.length} 首'),
                    const Spacer(),
                    TextButton(
                      onPressed: visible.isEmpty
                          ? null
                          : () => setState(() {
                              final ids = visible.map((t) => t.id);
                              if (all) {
                                selected.removeAll(ids);
                              } else {
                                selected.addAll(ids);
                              }
                            }),
                      child: Text(all ? '取消全选' : '全选'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (tracks.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: empty(
              Icons.album_outlined,
              loading ? '正在读取曲目…' : '从 YouTube Music 分享菜单复制链接',
              '支持单曲、视频和歌单',
            ),
          ),
        SliverList.builder(
          itemCount: visible.length,
          itemBuilder: (_, i) {
            final t = visible[i];
            return CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: selected.contains(t.id),
              onChanged: (v) => setState(() {
                if (v!) {
                  selected.add(t.id);
                } else {
                  selected.remove(t.id);
                }
              }),
              secondary: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  'https://i.ytimg.com/vi/${t.id}/default.jpg',
                  width: 50,
                  height: 50,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Icon(Icons.music_note),
                ),
              ),
              title: Text(
                t.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                t.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            );
          },
        ),
      ],
    );
  }

  Widget queue() => jobs.isEmpty
      ? empty(Icons.downloading, '暂无任务', '在音乐库选择曲目后添加下载')
      : ListView.builder(
          itemCount: jobs.length,
          itemBuilder: (_, i) {
            final j = jobs[i];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                j.track.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${j.format.name.toUpperCase()}  ·  ${['等待中', '下载与转换中', '已完成', '下载失败', '已取消'][j.stage.index]}',
                  ),
                  if (j.stage == Stage.running)
                    LinearProgressIndicator(value: j.progress),
                ],
              ),
              trailing: switch (j.stage) {
                Stage.done => IconButton(
                  onPressed: () => open(j.uri!),
                  icon: const Icon(Icons.play_circle, color: mint),
                ),
                Stage.failed || Stage.cancelled => IconButton(
                  tooltip: '重试',
                  onPressed: () {
                    setState(() => jobs[i] = Job(j.track, j.format));
                    drain();
                  },
                  icon: const Icon(Icons.refresh),
                ),
                _ => IconButton(
                  tooltip: '取消',
                  onPressed: () {
                    if (j.stage == Stage.running) {
                      bridge.invokeMethod('cancel', {'key': j.key});
                    }
                    setState(() => j.stage = Stage.cancelled);
                  },
                  icon: const Icon(Icons.close),
                ),
              },
            );
          },
        );

  Widget downloads() => files.isEmpty
      ? empty(Icons.folder_open, '暂无本地文件', '下载目录  Download/YtMusicVault')
      : ListView.builder(
          itemCount: files.length,
          itemBuilder: (_, i) => ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.play_circle_outline, color: mint),
            title: Text(files[i]['name']),
            onTap: () => open(files[i]['uri']),
          ),
        );
  Widget empty(IconData icon, String title, String hint) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 78, color: mint),
        const SizedBox(height: 24),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(hint, style: const TextStyle(color: Colors.white60)),
      ],
    ),
  );
}
