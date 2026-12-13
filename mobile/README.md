# YtMusicVault Android

Android 10（API 29）及以上。Flutter 负责音乐库、队列和本地文件界面。Android 通过 MethodChannel 调用 youtubedl-android 0.18.1 提供的 yt-dlp、QuickJS 和 FFmpeg。

## 使用

1. 复制 YouTube Music 或 YouTube 的歌曲、视频或歌单链接，粘贴到音乐库后点箭头。单曲链接仅解析当前曲目。整张歌单请使用带有 `/playlist?list=` 的分享链接。
2. 私人歌单需要登录。点右上角账号按钮，粘贴本人浏览器访问 music.youtube.com 时的 Cookie 请求头值。必须包含 `__Secure-3PAPISID`。添加后可尝试读取「我的歌单」和「我喜欢的音乐」。登录有效性取决于服务返回的内容。
3. 默认勾选所有解析成功的曲目，最多读取 5000 条。搜索后点全选或取消全选仅影响匹配项。选择 MP3、FLAC 或 MKV 后添加到队列。
4. 在队列中查看进度、取消或重试。请保持应用运行。已完成的文件保存在系统 `Download/YtMusicVault/`，可在「本地」页交给系统播放器打开。

会话保存在内存中，任务执行时使用应用私有缓存中的临时 Cookie 文件，任务结束后清理。点账号按钮可退出登录。仅下载自己有权保存的内容。

当前 Android 版通过 YouTube 歌单页面读取内容，列表可能与桌面版音乐库 API 的结果不同。MKV 使用当前链接的视频，未实现桌面版的专辑音轨匹配 MV、多账号持久化、PAC 代理和进程退出后继续下载。

## 构建与测试

使用 Flutter 3.35.7、JDK 17 和 Android SDK 36。在本目录执行以下命令。

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
```

安装包位于 `build/app/outputs/flutter-apk/app-debug.apk`。连接 Android 设备后用 `adb install -r build/app/outputs/flutter-apk/app-debug.apk` 安装。调试签名仅用于测试。
